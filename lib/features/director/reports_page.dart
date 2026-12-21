import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/data/employee_repository.dart';
import '../../core/export/attendance_workbook.dart';
import '../../core/export/xlsx.dart';
import '../../core/models/advance.dart';
import '../../core/models/attendance.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/month.dart';
import '../../core/models/pay_period.dart';
import '../../core/models/roster.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/month_selector.dart';
import '../../shared/widgets/person_avatar.dart';
import '../../shared/widgets/role_names_scope.dart';
import 'advances_page.dart';
import 'pay_periods_page.dart';

/// Hands a finished file to the phone's share sheet (WhatsApp, email,
/// Drive, …). [origin] is where the button is, for tablets.
typedef ShareFile = Future<void> Function({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  required String subject,
  Rect? origin,
});

Future<void> shareWithPhone({
  required String fileName,
  required Uint8List bytes,
  required String mimeType,
  required String subject,
  Rect? origin,
}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType)],
      fileNameOverrides: [fileName],
      subject: subject,
      sharePositionOrigin: origin,
    ),
  );
}

/// 18.0 to "18", 1.0625 to "1.0625".
String dihadiText(double value) =>
    value.toStringAsFixed(4).replaceFirst(RegExp(r'\.?0+$'), '');

/// "₹13,475" or "₹1,23,456.50": rupees with Indian digit grouping, and
/// paise only when there are any.
String moneyText(double value) {
  final paise = (value * 100).round();
  final negative = paise < 0;
  final whole = (paise.abs() ~/ 100).toString();
  final fraction = paise.abs() % 100;
  var grouped = whole;
  if (whole.length > 3) {
    final head = whole.substring(0, whole.length - 3);
    final tail = whole.substring(whole.length - 3);
    final parts = <String>[];
    for (var end = head.length; end > 0; end -= 2) {
      parts.insert(0, head.substring(end - 2 < 0 ? 0 : end - 2, end));
    }
    grouped = '${parts.join(',')},$tail';
  }
  return '${negative ? '-' : ''}₹$grouped'
      '${fraction == 0 ? '' : '.${fraction.toString().padLeft(2, '0')}'}';
}

/// Director: every employee's attendance, Dihadi and pay for a month (or any
/// dates), shared as an Excel file for payroll. Pay is Dihadi × the daily
/// rate the director set on each employee.
class ReportsPage extends StatefulWidget {
  const ReportsPage({
    super.key,
    required this.repository,
    this.share = shareWithPhone,
    this.initialPeriod,
  });

  /// The dates shown first; last month when null.
  final ReportPeriod? initialPeriod;

  /// Opened for director or Custom access (every team), or a supervisor
  /// (their own teams).
  final EmployeeRepository repository;

  final ShareFile share;

  /// Earliest month to step back to.
  static const firstMonth = Month(2020, 1);

  /// Longest custom period, so one report can't read years of sheets.
  static const maxDays = 366;

  @override
  State<ReportsPage> createState() => _ReportsPageState();
}

/// Picked in the Team list for people in no team; never a real team's ID.
const _noTeam = '~no-team';

class _ReportsPageState extends State<ReportsPage> {
  EmployeeRepository get _repo => widget.repository;

  late final _teams = _repo.watchTeams();
  late final _employees = _repo.watchEmployees();

  /// Everyone in the app sees daily rates and pay (director, 2026-12-05).
  late final _rates = _repo.watchRates();

  /// A supervisor sees only their own teams; director and Custom access see
  /// every team.
  bool get _ownTeamsOnly => !_repo.seesAllTeams;

  /// Last month: by the time salaries are done, it's over.
  late ReportPeriod _period =
      widget.initialPeriod ?? ReportPeriod.month(Month.now().previous);
  late Stream<List<Roster>> _rosters;
  late Stream<List<AttendanceSheet>> _sheets;
  late Stream<List<Advance>> _advances;

  /// Locked pay periods keep the rates they were paid at (Phase 25), and
  /// a whole pay period shows who was paid.
  late Stream<Map<String, PayPeriod>> _payPeriods;
  late Stream<List<WagePayment>> _payments;
  bool _sharing = false;

  /// The one team shown, or [_noTeam]; null for all of them.
  String? _teamId;

  @override
  void initState() {
    super.initState();
    _watch(_period);
  }

  void _watch(ReportPeriod period) {
    _period = period;
    // Lists for the period's last month reach back 12 months.
    _rosters = _repo.watchRosters(period.to.monthOf);
    _sheets = _repo.watchAttendance(period.from, period.to);
    _advances = _repo.watchAdvances(period.from, period.to);
    _payPeriods = _repo.watchPayPeriods(period.from, period.to);
    _payments = isPayPeriod(period) && payPeriodEnded(period)
        ? _repo.watchWagePayments(period.from, period.to)
        : Stream.value(const []);
  }

  void _show(ReportPeriod period) => setState(() => _watch(period));

  Future<void> _pickDates() async {
    DateTime asDate(Day d) => DateTime(d.year, d.month, d.day);
    final today = Day.today();
    final end = _period.to > today ? today : _period.to;
    final start = _period.from > end ? end : _period.from;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: asDate(start), end: asDate(end)),
      firstDate: DateTime(ReportsPage.firstMonth.year),
      lastDate: DateTime.now(),
      helpText: 'Report from … to',
    );
    if (picked == null || !mounted) return;
    final period = ReportPeriod(Day.of(picked.start), Day.of(picked.end));
    if (period.days > ReportsPage.maxDays) {
      showMessage(context, 'Pick at most ${ReportsPage.maxDays} days.');
      return;
    }
    _show(period);
  }

  Future<void> _share(
    AttendanceReport report,
    Map<String, String> teamNames,
    Rect? origin,
  ) async {
    setState(() => _sharing = true);
    try {
      await widget.share(
        fileName: report.fileName,
        bytes: attendanceWorkbook(report, teamNames, names: namesOf(context)),
        mimeType: xlsxMimeType,
        subject: [
          'Attendance',
          ?report.teamName,
          report.period.label,
        ].join(', '),
        origin: origin,
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Could not share the report: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Team>>(
      stream: _teams,
      builder: (context, teamsSnap) => StreamBuilder<List<Employee>>(
        stream: _employees,
        builder: (context, employeesSnap) => StreamBuilder<List<Roster>>(
          stream: _rosters,
          builder: (context, rostersSnap) => StreamBuilder<Map<String, double>>(
            stream: _rates,
            builder: (context, ratesSnap) => StreamBuilder<List<AttendanceSheet>>(
              stream: _sheets,
              builder: (context, sheetsSnap) => StreamBuilder<List<Advance>>(
                stream: _advances,
                builder: (context, advancesSnap) =>
                    StreamBuilder<Map<String, PayPeriod>>(
                      stream: _payPeriods,
                      builder: (context, periodsSnap) =>
                          StreamBuilder<List<WagePayment>>(
                            stream: _payments,
                            builder: (context, paymentsSnap) {
                              final loading = loadStateFor([
                                teamsSnap,
                                employeesSnap,
                                rostersSnap,
                                ratesSnap,
                                sheetsSnap,
                                advancesSnap,
                                periodsSnap,
                                paymentsSnap,
                              ]);
                              final header = _PeriodBar(
                                period: _period,
                                onMonth: (m) => _show(ReportPeriod.month(m)),
                                onPickDates: _pickDates,
                                onPeriod: _show,
                              );
                              if (loading != null) {
                                return Column(
                                  children: [
                                    const SizedBox(height: 8),
                                    header,
                                    Expanded(child: loading),
                                  ],
                                );
                              }
                              final mine = _repo.myTeamIds.toSet();
                              final teams = [
                                for (final t in teamsSnap.data!)
                                  if (!_ownTeamsOnly || mine.contains(t.id)) t,
                              ];
                              AttendanceReport reportOf(
                                Iterable<String> teamIds,
                                List<AttendanceSheet> sheets, {
                                AttendanceReport? everyTeam,
                              }) => AttendanceReport(
                                period: _period,
                                employees: employeesSnap.data!,
                                rosters: rostersSnap.data!,
                                teamIds: teamIds,
                                sheets: sheets,
                                rates: ratesSnap.data!,
                                advances: advancesSnap.data!,
                                payPeriods: periodsSnap.data!,
                                payments: paymentsSnap.data!,
                                everyTeam: everyTeam,
                              );
                              final report = _ownTeamsOnly
                                  ? reportOf(
                                      teams.map((t) => t.id),
                                      [
                                        for (final s in sheetsSnap.data!)
                                          if (mine.contains(s.teamId)) s,
                                      ],
                                      // People are paid for all their teams
                                      // together, also those that aren't theirs.
                                      everyTeam:
                                          isPayPeriod(_period) &&
                                              payPeriodEnded(_period)
                                          ? reportOf(
                                              teamsSnap.data!.map((t) => t.id),
                                              sheetsSnap.data!,
                                            )
                                          : null,
                                    )
                                  : reportOf(
                                      teams.map((t) => t.id),
                                      sheetsSnap.data!,
                                    );
                              final teamNames = {
                                for (final t in teams) t.id: t.name,
                              };
                              // A team deleted meanwhile: back to all of them.
                              final teamId =
                                  teamNames.containsKey(_teamId) ||
                                      (_teamId == _noTeam && !_ownTeamsOnly)
                                  ? _teamId
                                  : null;
                              return _buildReport(
                                Column(
                                  children: [
                                    header,
                                    if (teams.length > 1 || !_ownTeamsOnly)
                                      _TeamPicker(
                                        // A supervisor can't tell who is in
                                        // no team: other teams aren't theirs.
                                        withNoTeam: !_ownTeamsOnly,
                                        teams: teams,
                                        teamId: teamId,
                                        onChanged: (id) =>
                                            setState(() => _teamId = id),
                                      ),
                                  ],
                                ),
                                teamId == null
                                    ? report
                                    : teamId == _noTeam
                                    ? report.noTeam()
                                    : report.forTeam(
                                        teamId,
                                        teamNames[teamId]!,
                                      ),
                                teamNames,
                              );
                            },
                          ),
                    ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildReport(
    Widget header,
    AttendanceReport report,
    Map<String, String> teamNames,
  ) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    // Director and Custom access; supervisors see their workers' advances
    // on each card below.
    Widget pageButton(IconData icon, String label, Widget Function() page) =>
        OutlinedButton.icon(
          onPressed: () =>
              Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => page())),
          icon: Icon(icon),
          label: Text(label),
        );
    final advancesButton = _ownTeamsOnly
        ? null
        : Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              pageButton(
                Icons.payments_outlined,
                'Advance payments',
                () => AdvancesPage(repository: _repo, period: report.period),
              ),
              const SizedBox(height: 8),
              pageButton(
                Icons.event_available_outlined,
                'Pay periods',
                () => PayPeriodsPage(repository: _repo),
              ),
            ],
          );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
      children: [
        header,
        if (report.rows.isEmpty && advancesButton != null) ...[
          advancesButton,
          const SizedBox(height: 8),
        ],
        if (report.rows.isEmpty)
          SizedBox(
            height: 320,
            child: EmptyState(
              icon: Icons.insert_chart_outlined,
              title: 'Nothing on these dates',
              message: report.isNoTeam
                  ? 'Every ${namesOf(context).employee.word} was in a team on '
                        'these dates.'
                  : report.teamName == null
                  ? 'No ${namesOf(context).employee.word} was on a team list or marked by a team on '
                        'these dates.'
                  : 'No ${namesOf(context).employee.word} worked in '
                        '${report.teamName} on these dates.',
            ),
          )
        else ...[
          _TotalsCard(report: report, ownTeamsOnly: _ownTeamsOnly),
          const SizedBox(height: 12),
          Builder(
            builder: (context) => FilledButton.icon(
              onPressed: _sharing
                  ? null
                  : () {
                      final box = context.findRenderObject() as RenderBox?;
                      final origin = box == null
                          ? null
                          : box.localToGlobal(Offset.zero) & box.size;
                      _share(report, teamNames, origin);
                    },
              icon: const Icon(Icons.ios_share),
              label: const Text('Share as Excel file'),
            ),
          ),
          if (advancesButton != null) ...[
            const SizedBox(height: 8),
            advancesButton,
          ],
          const SizedBox(height: 8),
          Text(
            [
              'Dihadi: 8 hours is 1 day, rounded to the nearest half hour.',
              'Pay is Dihadi × the daily rate set on each '
                  "${namesOf(context).employee.word}'s details.",
              if (report.hasAdvances)
                'Advances given on these dates come off it: Balance to pay '
                    'is pay less advances.',
              'Days nobody marked are not counted.',
              if (report.isNoTeam)
                'These ${namesOf(context).employee.words} were on no team '
                    "list and marked by no team on these dates, so there's "
                    'no attendance, only any advances.'
              else if (report.teamName case final team?)
                'Only attendance marked in $team is shown: days worked in '
                    "another team are in that team's report.",
              if (_ownTeamsOnly) 'Only your teams are shown.',
              if (!_ownTeamsOnly)
                'In the Excel file a rate can still be changed in the '
                    "first Amount cell of a person's block for a one-off.",
            ].join(' '),
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          const SizedBox(height: 4),
          for (final row in report.rows)
            _EmployeeCard(row: row, teamNames: teamNames),
        ],
      ],
    );
  }
}

/// All teams together, or one team's attendance only.
class _TeamPicker extends StatelessWidget {
  const _TeamPicker({
    required this.teams,
    required this.teamId,
    required this.onChanged,
    required this.withNoTeam,
  });

  /// Whether people in no team can be picked.
  final bool withNoTeam;
  final List<Team> teams;
  final String? teamId;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 4, bottom: 12),
    // Its own button for screen readers, not joined with the dates above.
    child: Semantics(
      container: true,
      child: DropdownButtonFormField<String>(
        // Rebuilt if the team shown is deleted.
        key: ValueKey(teamId),
        initialValue: teamId ?? '',
        isExpanded: true,
        decoration: const InputDecoration(labelText: 'Team'),
        items: [
          const DropdownMenuItem(value: '', child: Text('All teams')),
          for (final t in teams)
            DropdownMenuItem(
              value: t.id,
              child: Text(t.name, overflow: TextOverflow.ellipsis),
            ),
          if (withNoTeam)
            const DropdownMenuItem(value: _noTeam, child: Text('No team')),
        ],
        onChanged: (v) => onChanged(v == null || v.isEmpty ? null : v),
      ),
    ),
  );
}

/// Month arrows (or the custom dates) and the way to switch between them.
class _PeriodBar extends StatelessWidget {
  const _PeriodBar({
    required this.period,
    required this.onMonth,
    required this.onPickDates,
    required this.onPeriod,
  });

  final ReportPeriod period;
  final ValueChanged<Month> onMonth;
  final VoidCallback onPickDates;

  /// A pay period (1–15 or 16–end) of the month shown.
  final ValueChanged<ReportPeriod> onPeriod;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final month = period.month;
    return Column(
      children: [
        if (month != null)
          MonthSelector(
            month: month,
            first: ReportsPage.firstMonth,
            last: Month.now(),
            onChanged: onMonth,
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Text(
              period.label,
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
          ),
        Wrap(
          spacing: 8,
          alignment: WrapAlignment.center,
          children: [
            if (month != null) ...[
              ActionChip(
                label: const Text('1–15'),
                onPressed: () =>
                    onPeriod(payPeriodOf(Day(month.year, month.month, 1))),
              ),
              ActionChip(
                label: const Text('16–end'),
                onPressed: () =>
                    onPeriod(payPeriodOf(Day(month.year, month.month, 16))),
              ),
            ],
            ActionChip(
              avatar: const Icon(Icons.date_range_outlined, size: 18),
              label: const Text('Custom dates'),
              onPressed: onPickDates,
            ),
            if (month == null)
              ActionChip(
                label: const Text('Back to months'),
                onPressed: () => onMonth(period.to.monthOf),
              ),
          ],
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// Everyone together: total Dihadi, and anything that needs a look.
class _TotalsCard extends StatelessWidget {
  const _TotalsCard({required this.report, required this.ownTeamsOnly});

  final AttendanceReport report;

  /// A supervisor's report: advances to other teams' workers aren't theirs.
  final bool ownTeamsOnly;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final people = report.rows.length;
    final missing = report.rows.fold(0, (n, r) => n + r.timesMissing);
    final noRate = report.withoutRate.length;
    final names = namesOf(context);
    final warnings = [
      if (missing > 0)
        '$missing ${missing == 1 ? 'day has' : 'days have'} an in or out '
            'time missing, counted as 0.',
      if (noRate > 0 && !report.isNoTeam)
        '$noRate ${noRate == 1 ? '${names.employee.word} has' : '${names.employee.words} have'} '
            'no daily rate, so their pay is not worked out. The '
            "${names.director.word} sets it on the ${names.employee.word}'s "
            'details.',
      if (!ownTeamsOnly && report.advancesLeftOut.isNotEmpty)
        '${report.advancesLeftOut.length} '
            '${report.advancesLeftOut.length == 1 ? 'advance is' : 'advances are'} '
            'for ${names.employee.words} on no team list and not marked on '
            'these dates, so not taken off here: '
            '${report.advancesLeftOut.map((a) => '${a.empName} ${moneyText(a.amount)}').join(', ')}. '
            'Pick No team above to see them.',
    ];
    Widget figure(String label, String value) => Expanded(
      child: Column(
        children: [
          FittedBox(
            child: Text(
              value,
              style: theme.textTheme.headlineSmall?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(label, style: theme.textTheme.bodySmall?.copyWith(color: muted)),
        ],
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                '$people ${people == 1 ? namesOf(context).employee.word : namesOf(context).employee.words}',
                if (report.period.contains(Day.today())) 'so far, up to today',
              ].join(' · '),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                figure('Total Dihadi', dihadiText(report.dihadi)),
                figure('Total pay', moneyText(report.pay)),
              ],
            ),
            if (report.hasAdvances) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  figure('Advances', moneyText(report.advance)),
                  figure('Balance to pay', moneyText(report.balance)),
                ],
              ),
            ],
            if (report.hasPayments) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  figure('Paid', moneyText(report.paid)),
                  figure(
                    'Left to pay',
                    moneyText(roundMoney(report.balance - report.paid)),
                  ),
                ],
              ),
            ],
            for (final w in warnings) ...[
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    size: 18,
                    color: AppColors.pending,
                  ),
                  const SizedBox(width: 6),
                  Expanded(child: Text(w, style: theme.textTheme.bodySmall)),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// One employee over the period.
class _EmployeeCard extends StatelessWidget {
  const _EmployeeCard({required this.row, required this.teamNames});

  final ReportRow row;
  final Map<String, String> teamNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final e = row.employee;
    final s = row.summary;
    final details = [
      e.empId,
      row.teamIds.isEmpty
          ? 'No team'
          : row.teamIds.map((t) => teamNames[t] ?? 'A deleted team').join(', '),
      if (!e.active && !e.deleted) 'No longer active',
    ];
    final extras = [
      '${s.late} late',
      if (s.minutes > 0) '${displayDuration(s.minutes)} worked',
      if (row.daysRecorded == 0) 'nothing marked',
      if (row.timesMissing > 0) '${row.timesMissing} with a time missing',
    ];
    Widget count(String label, int value, Color color) => Expanded(
      child: Semantics(
        label: '$value $label',
        excludeSemantics: true,
        child: Column(
          children: [
            Text(
              '$value',
              style: theme.textTheme.titleLarge?.copyWith(
                color: color,
                fontWeight: FontWeight.w700,
              ),
            ),
            FittedBox(
              child: Text(
                label,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ],
        ),
      ),
    );
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                PersonAvatar(name: e.name, photo: e.photo),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        e.shownName,
                        style: e.deleted
                            ? theme.textTheme.titleMedium?.copyWith(
                                color: theme.colorScheme.error,
                              )
                            : theme.textTheme.titleMedium,
                      ),
                      Text(
                        details.where((d) => d.isNotEmpty).join(' · '),
                        style: theme.textTheme.bodySmall?.copyWith(
                          color: muted,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                count('Present', s.present, AppColors.present),
                count('Absent', s.absent, AppColors.absent),
              ],
            ),
            const SizedBox(height: 12),
            Text(
              [
                'Dihadi ${dihadiText(row.dihadi)}',
                if (row.pay case final pay?)
                  'Pay ${moneyText(pay)}'
                else
                  'No daily rate',
              ].join(' · '),
              style: theme.textTheme.titleSmall?.copyWith(
                color: row.rate == null ? AppColors.pending : null,
              ),
            ),
            // Worked in more than one team: each team's part (Phase 16).
            if (row.dihadiByTeam case final parts when parts.length > 1)
              Text(
                [
                  for (final MapEntry(key: teamId, value: dihadi)
                      in parts.entries)
                    [
                      '${teamNames[teamId] ?? 'A deleted team'} '
                          '${dihadiText(dihadi)}',
                      if (row.payByTeam[teamId] case final pay?) moneyText(pay),
                    ].join(' = '),
                ].join(' · '),
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            if (row.rate != null || row.hasRates)
              Text(
                // Two rates when a locked pay period kept its own.
                [
                  for (final (i, p) in row.rateParts.indexed)
                    [
                      if (p.rate case final rate?)
                        '${moneyText(rate)} a day'
                      else
                        'no daily rate',
                      if (i > 0)
                        'from ${p.from.day} '
                            '${p.from.monthOf.name.substring(0, 3)}',
                    ].join(' '),
                ].join(', '),
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            if (row.advances.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text(
                [
                  'Advance ${moneyText(row.advance)}',
                  if (row.balance case final balance?)
                    'Balance to pay ${moneyText(balance)}',
                ].join(' · '),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: (row.balance ?? 0) < 0
                      ? theme.colorScheme.error
                      : null,
                ),
              ),
              // One line per advance, with its note and any notes added
              // later, so supervisors (who have no Advance payments page)
              // see them too.
              for (final a in row.advances)
                Text(
                  [
                    '${moneyText(a.amount)} on ${a.date.day} '
                        '${a.date.monthOf.name.substring(0, 3)}'
                        '${a.note.isEmpty ? '' : ': ${a.note}'}',
                    for (final n in a.addedNotesText) '  $n',
                  ].join('\n'),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
            ],
            // A whole pay period that is over (Phase 25).
            if (row.payStatus case final status?
                when status.state != PayState.noRate || status.paid > 0) ...[
              const SizedBox(height: 4),
              Text(
                [
                  if (status.state == PayState.nothing)
                    'Nothing to pay'
                  else ...[
                    'Paid ${moneyText(status.paid)}',
                    if (status.extra > 0)
                      payStatusText(status)
                    else if (status.balance != null)
                      'Left to pay ${moneyText(status.left)}',
                  ],
                ].join(' · '),
                style: theme.textTheme.titleSmall?.copyWith(
                  color: payStatusColor(context, status),
                ),
              ),
              if (status.balance != (row.balance ?? status.balance))
                Text(
                  'For all their teams together',
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
              for (final p in row.payments)
                Text(
                  [
                    '${moneyText(p.amount)} paid on ${p.date.day} '
                        '${p.date.monthOf.name.substring(0, 3)}, '
                        '${p.method.label}'
                        '${p.note.isEmpty ? '' : ': ${p.note}'}',
                    for (final n in p.notes) '  ${n.shownText}',
                  ].join('\n'),
                  style: theme.textTheme.bodySmall?.copyWith(color: muted),
                ),
            ],
            if (row.advancesInTeam case final team?)
              Text(
                'Had an advance of ${moneyText(row.advanceElsewhere)}: it '
                'comes off in the report of '
                '${teamNames[team] ?? 'a deleted team'}',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            const SizedBox(height: 4),
            Text(
              extras.join(' · '),
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
          ],
        ),
      ),
    );
  }
}
