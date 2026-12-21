import 'package:material_ui/material_ui.dart';

import '../../core/data/employee_repository.dart';
import '../../core/export/worker_workbook.dart';
import '../../core/export/xlsx.dart';
import '../../core/models/access.dart';
import '../../core/models/advance.dart';
import '../../core/models/attendance.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/overview.dart';
import '../../core/models/pay_period.dart';
import '../../core/models/roster.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../supervisor/attendance_page.dart' show statusColor;
import '../../shared/widgets/person_avatar.dart';
import '../../shared/widgets/role_names_scope.dart';
import 'reports_page.dart' show ShareFile, shareWithPhone;

/// Director: one employee's attendance over any dates, across every team they
/// worked in. First pick the person, then the dates. Whoever may see Reports
/// can share it as an Excel file.
class EmployeeHistoryPage extends StatefulWidget {
  const EmployeeHistoryPage({
    super.key,
    required this.repository,
    this.share = shareWithPhone,
  });

  final EmployeeRepository repository;

  final ShareFile share;

  /// Longest range shown at once, so one look can't read years of sheets.
  static const maxDays = 366;

  @override
  State<EmployeeHistoryPage> createState() => _EmployeeHistoryPageState();
}

class _EmployeeHistoryPageState extends State<EmployeeHistoryPage> {
  EmployeeRepository get _repo => widget.repository;

  late final _teams = _repo.watchTeams();
  late final _employees = _repo.watchEmployees();
  final _search = TextEditingController();

  /// Null while picking someone.
  String? _empId;

  /// This month so far.
  late Day _from = Day(Day.today().year, Day.today().month, 1);
  late Day _to = Day.today();
  late Stream<List<AttendanceSheet>> _sheets = _repo.watchAttendance(
    _from,
    _to,
  );

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _setRange(Day from, Day to) {
    if (to.daysSince(from) >= EmployeeHistoryPage.maxDays) {
      showMessage(
        context,
        'Pick at most ${EmployeeHistoryPage.maxDays} days at a time.',
      );
      return;
    }
    setState(() {
      _from = from;
      _to = to;
      _sheets = _repo.watchAttendance(from, to);
    });
  }

  Future<void> _pickRange() async {
    DateTime asDate(Day d) => DateTime(d.year, d.month, d.day);
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: asDate(_from), end: asDate(_to)),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Show attendance from … to',
    );
    if (picked != null && mounted) {
      _setRange(Day.of(picked.start), Day.of(picked.end));
    }
  }

  void _thisMonth() {
    final today = Day.today();
    _setRange(Day(today.year, today.month, 1), today);
  }

  void _lastMonth() {
    final month = Day.today().monthOf.previous;
    final first = Day(month.year, month.month, 1);
    _setRange(first, Day(month.next.year, month.next.month, 1).previous);
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      // Back from someone's history goes back to the list first.
      canPop: _empId == null,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) setState(() => _empId = null);
      },
      child: Scaffold(
        appBar: BrandAppBar(
          title: '${namesOf(context).employee.title} history',
        ),
        body: StreamBuilder<List<Team>>(
          stream: _teams,
          builder: (context, teamsSnap) => StreamBuilder<List<Employee>>(
            stream: _employees,
            builder: (context, employeesSnap) {
              final loading = loadStateFor([teamsSnap, employeesSnap]);
              if (loading != null) return loading;
              final employees = employeesSnap.data!;
              final employee = employees
                  .where((e) => e.empId == _empId)
                  .firstOrNull;
              if (employee == null) return _buildPicker(employees);
              return _buildHistory(employee, {
                for (final t in teamsSnap.data!) t.id: t.name,
              });
            },
          ),
        ),
      ),
    );
  }

  // ---- Picking someone ----------------------------------------------------

  Widget _buildPicker(List<Employee> employees) {
    final query = _search.text.trim().toLowerCase();
    final matches =
        [
          for (final e in employees)
            if (query.isEmpty ||
                e.name.toLowerCase().contains(query) ||
                e.empId.toLowerCase().contains(query))
              e,
        ]..sort((a, b) {
          // People who left go last.
          if (a.active != b.active) return a.active ? -1 : 1;
          return Employee.compareByEmpId(a, b);
        });
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: const InputDecoration(
              labelText: 'Search by name or Emp ID',
              prefixIcon: Icon(Icons.search),
            ),
          ),
        ),
        Expanded(
          child: matches.isEmpty
              ? EmptyState(
                  icon: Icons.person_search_outlined,
                  title: employees.isEmpty
                      ? 'No ${namesOf(context).employee.words} yet'
                      : 'No match',
                  message: employees.isEmpty
                      ? 'The ${namesOf(context).director.word} adds ${namesOf(context).employee.words} on the ${namesOf(context).employee.titles} tab.'
                      : 'Check the spelling of the name or Emp ID.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                  itemCount: matches.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, i) {
                    final e = matches[i];
                    return Card(
                      child: ListTile(
                        onTap: () => setState(() => _empId = e.empId),
                        leading: PersonAvatar(
                          name: e.name,
                          photo: e.photo,
                          enlargeOnTap: false,
                        ),
                        title: Text(
                          e.shownName,
                          style: e.deleted
                              ? TextStyle(
                                  color: Theme.of(context).colorScheme.error,
                                )
                              : null,
                        ),
                        subtitle: Text(
                          [
                            e.empId,
                            if (e.designation.isNotEmpty) e.designation,
                            if (!e.active && !e.deleted) 'No longer active',
                          ].join(' · '),
                        ),
                        trailing: const Icon(Icons.chevron_right),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  // ---- One person's history -----------------------------------------------

  /// "Sun, 1 Nov – Sun, 15 Nov 2026".
  String get _rangeLabel {
    if (_from == _to) return _from.longLabel;
    final from = _from.year == _to.year ? _from.label : _from.longLabel;
    return '$from – ${_to.longLabel}';
  }

  Widget _buildHistory(Employee employee, Map<String, String> teamNames) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final header = <Widget>[
      Card(
        child: ListTile(
          leading: PersonAvatar(name: employee.name, photo: employee.photo),
          title: Text(
            employee.shownName,
            style: employee.deleted
                ? TextStyle(color: theme.colorScheme.error)
                : null,
          ),
          subtitle: Text(
            [
              employee.empId,
              if (employee.designation.isNotEmpty) employee.designation,
              if (!employee.active && !employee.deleted) 'No longer active',
            ].join(' · '),
          ),
          trailing: TextButton(
            onPressed: () => setState(() => _empId = null),
            child: const Text('Change'),
          ),
        ),
      ),
      const SizedBox(height: 8),
      OutlinedButton.icon(
        onPressed: _pickRange,
        icon: const Icon(Icons.date_range_outlined),
        label: Text(_rangeLabel),
      ),
      Wrap(
        spacing: 8,
        children: [
          ActionChip(label: const Text('This month'), onPressed: _thisMonth),
          ActionChip(label: const Text('Last month'), onPressed: _lastMonth),
        ],
      ),
    ];

    return StreamBuilder<List<AttendanceSheet>>(
      stream: _sheets,
      builder: (context, sheetsSnap) {
        final loading = loadStateFor([sheetsSnap]);
        final days = loading == null
            ? historyOf(employee.empId, sheetsSnap.data!)
            : const <EmployeeDay>[];
        final items = <Widget>[
          ...header,
          const SizedBox(height: 8),
          // It has their pay, so it goes with Reports.
          if (loading == null && _repo.can(Perm.reportsSee))
            _ShareWorker(
              key: ValueKey((employee.empId, _from, _to)),
              repository: _repo,
              share: widget.share,
              employee: employee,
              period: ReportPeriod(_from, _to),
              sheets: sheetsSnap.data!,
              teamNames: teamNames,
            ),
          if (loading != null)
            SizedBox(height: 240, child: loading)
          else if (days.isEmpty)
            const SizedBox(
              height: 240,
              child: EmptyState(
                icon: Icons.event_busy_outlined,
                title: 'Nothing recorded',
                message: 'No team marked them on these dates.',
              ),
            )
          else ...[
            _SummaryCard(summary: HistorySummary(days), days: days.length),
            const SizedBox(height: 4),
            Text(
              'Days with nothing recorded are not listed.',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: 4),
            for (final day in days) _DayCard(day: day, teamNames: teamNames),
          ],
        ];
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
          children: items,
        );
      },
    );
  }
}

/// "Share as Excel file" for one worker's [period]. Nothing when there is
/// neither attendance nor an advance to put in it.
class _ShareWorker extends StatefulWidget {
  const _ShareWorker({
    super.key,
    required this.repository,
    required this.share,
    required this.employee,
    required this.period,
    required this.sheets,
    required this.teamNames,
  });

  final EmployeeRepository repository;
  final ShareFile share;
  final Employee employee;
  final ReportPeriod period;
  final List<AttendanceSheet> sheets;
  final Map<String, String> teamNames;

  @override
  State<_ShareWorker> createState() => _ShareWorkerState();
}

class _ShareWorkerState extends State<_ShareWorker> {
  late final _rosters = widget.repository.watchRosters(
    widget.period.to.monthOf,
  );
  late final _rates = widget.repository.watchRates();
  late final _advances = widget.repository.watchAdvances(
    widget.period.from,
    widget.period.to,
  );
  late final _periods = widget.repository.watchPayPeriods(
    widget.period.from,
    widget.period.to,
  );
  bool _sharing = false;

  /// Their row, worked out as in Reports so the figures are the same.
  ReportRow? _row(
    List<Roster> rosters,
    Map<String, double> rates,
    List<Advance> advances,
    Map<String, PayPeriod> periods,
  ) {
    final empId = widget.employee.empId;
    final report = AttendanceReport(
      period: widget.period,
      employees: [widget.employee],
      rosters: rosters,
      teamIds: widget.teamNames.keys,
      sheets: [
        for (final s in widget.sheets)
          if (s.entries.containsKey(empId)) s,
      ],
      rates: rates,
      advances: [
        for (final a in advances)
          if (a.empId == empId) a,
      ],
      payPeriods: periods,
    );
    return [...report.rows, ...report.noTeamRows]
        .where((r) => r.employee.empId == empId)
        .where((r) => r.days.isNotEmpty || r.advances.isNotEmpty)
        .firstOrNull;
  }

  Future<void> _share(ReportRow row, Rect? origin) async {
    setState(() => _sharing = true);
    try {
      await widget.share(
        fileName: workerFileName(widget.period, row),
        bytes: workerWorkbook(widget.period, row, widget.teamNames),
        mimeType: xlsxMimeType,
        subject:
            'Attendance, ${widget.employee.shownName}, ${widget.period.label}',
        origin: origin,
      );
    } catch (e) {
      if (mounted) showMessage(context, 'Could not share the file: $e');
    } finally {
      if (mounted) setState(() => _sharing = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Roster>>(
    stream: _rosters,
    builder: (context, rosters) => StreamBuilder<Map<String, double>>(
      stream: _rates,
      builder: (context, rates) => StreamBuilder<List<Advance>>(
        stream: _advances,
        builder: (context, advances) => StreamBuilder<Map<String, PayPeriod>>(
          stream: _periods,
          builder: (context, periods) {
            final snapshots = [rosters, rates, advances, periods];
            final failed = snapshots.where((s) => s.hasError).firstOrNull;
            if (failed != null) {
              return Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(
                  'The Excel file is not available: ${failed.error}',
                  style: TextStyle(color: Theme.of(context).colorScheme.error),
                ),
              );
            }
            final ready = snapshots.every((s) => s.hasData);
            final row = ready
                ? _row(
                    rosters.data!,
                    rates.data!,
                    advances.data!,
                    periods.data!,
                  )
                : null;
            if (ready && row == null) return const SizedBox.shrink();
            return Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Builder(
                builder: (context) => FilledButton.icon(
                  onPressed: row == null || _sharing
                      ? null
                      : () {
                          final box = context.findRenderObject() as RenderBox?;
                          final origin = box == null
                              ? null
                              : box.localToGlobal(Offset.zero) & box.size;
                          _share(row, origin);
                        },
                  icon: const Icon(Icons.ios_share),
                  label: const Text('Share as Excel file'),
                ),
              ),
            );
          },
        ),
      ),
    ),
  );
}

class _SummaryCard extends StatelessWidget {
  const _SummaryCard({required this.summary, required this.days});

  final HistorySummary summary;
  final int days;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final s = summary;
    Widget count(String label, int value, Color color) => Expanded(
      child: Column(
        children: [
          Text(
            '$value',
            style: theme.textTheme.headlineSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w700,
            ),
          ),
          FittedBox(
            child: Text(
              label,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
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
                '$days ${days == 1 ? 'day' : 'days'} recorded',
                if (s.late > 0) '${s.late} late',
                if (s.minutes > 0) '${displayDuration(s.minutes)} worked',
              ].join(' · '),
              style: theme.textTheme.titleSmall,
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                count('Present', s.present, AppColors.present),
                count('Absent', s.absent, AppColors.absent),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// One day: what each team recorded, with times and hours.
class _DayCard extends StatelessWidget {
  const _DayCard({required this.day, required this.teamNames});

  final EmployeeDay day;
  final Map<String, String> teamNames;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final status = day.status;
    final color = statusColor(status);
    final lines = [for (final e in day.entries) _describe(e)];
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color.withValues(alpha: 0.15),
          foregroundColor: color,
          child: Text(
            status.letter,
            style: const TextStyle(fontWeight: FontWeight.w700),
          ),
        ),
        title: Text('${day.date.longLabel} · ${status.label}'),
        subtitle: Text(lines.join('\n')),
        trailing: day.late
            ? Text(
                'Late',
                style: theme.textTheme.labelLarge?.copyWith(
                  color: const Color(0xFF8D6E00),
                ),
              )
            : null,
      ),
    );
  }

  String _describe(TeamEntry e) {
    final entry = e.entry;
    final team = teamNames[e.teamId] ?? 'A deleted team';
    final parts = [
      entry.forHours
          ? '$team (lent for some hours)'
          : entry.guest
          ? '$team (lent for the day)'
          : team,
      if (day.entries.length > 1) entry.status.label,
      if (entry.status.worked) entry.timesText,
      if (entry.minutes != null) displayDuration(entry.minutes!),
    ];
    return parts.join(' · ');
  }
}
