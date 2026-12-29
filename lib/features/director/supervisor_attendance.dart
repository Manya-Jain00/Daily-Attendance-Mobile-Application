import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/export/supervisor_hours_workbook.dart';
import '../../core/models/app_user.dart';
import '../../core/models/attendance.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/supervisor_day.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../expenses/expenses_page.dart' show shareExcel;
import '../supervisor/attendance_page.dart'
    show PlaceLine, StampLine, statusColor;
import 'reports_page.dart' show ShareFile, shareWithPhone;

/// One supervisor on one day: who they are (if still in the company) and
/// what they marked (if anything).
class SupervisorRow {
  const SupervisorRow({required this.phone, this.user, this.day});

  final String phone;
  final AppUser? user;
  final SupervisorDay? day;

  String get name {
    final n = user?.name ?? day?.name ?? '';
    return n.isEmpty ? phone : n;
  }

  /// Active supervisors, plus anyone else with an entry on the day (since
  /// deactivated, moved off Supervisor access or deleted), sorted by name.
  static List<SupervisorRow> of(
    List<AppUser> supervisors,
    List<SupervisorDay> days,
  ) {
    final byPhone = {for (final d in days) d.phone: d};
    final users = {for (final u in supervisors) u.phone: u};
    final rows = [
      for (final u in supervisors)
        if (u.active || byPhone.containsKey(u.phone))
          SupervisorRow(phone: u.phone, user: u, day: byPhone[u.phone]),
      for (final d in days)
        if (!users.containsKey(d.phone)) SupervisorRow(phone: d.phone, day: d),
    ];
    rows.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return rows;
  }
}

/// "Present · 9:00 AM – 6:00 PM · 9 h", or "Absent".
String supervisorEntryText(AttendanceEntry entry) => [
  entry.status.label,
  if (entry.status.worked)
    '${entry.inTime == null ? '--:--' : displayTime(entry.inTime!)} – '
        '${entry.outTime == null ? '--:--' : displayTime(entry.outTime!)}',
  if (supervisorMinutes(entry) case final minutes?) displayDuration(minutes),
].join(' · ');

/// "Present · 3 visits · 5 h 30 m at sites" for a day with visits, else
/// [supervisorEntryText].
String supervisorDayText(SupervisorDay day) {
  if (day.visits.isEmpty || !day.entry.status.worked) {
    return supervisorEntryText(day.entry);
  }
  final n = day.visits.length;
  return [
    day.entry.status.label,
    '$n ${n == 1 ? 'visit' : 'visits'}',
    if (day.visitMinutes > 0) '${displayDuration(day.visitMinutes)} at sites',
  ].join(' · ');
}

/// The Dashboard's Supervisors section: each supervisor's own attendance on
/// the day shown, with where it was marked.
class SupervisorsSection extends StatelessWidget {
  const SupervisorsSection({
    super.key,
    required this.rows,
    required this.teams,
    required this.settings,
    required this.onOpen,
    this.onCorrect,
    this.onShareHours,
  });

  final List<SupervisorRow> rows;
  final List<Team> teams;
  final CompanySettings settings;
  final ValueChanged<SupervisorRow> onOpen;

  /// Director access: correct (or fill in) a supervisor's day.
  final ValueChanged<SupervisorRow>? onCorrect;

  /// Shares everyone's hours as an Excel file; gets the button's context.
  final ValueChanged<BuildContext>? onShareHours;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = namesOf(context);
    final marked = rows.where((r) => r.day != null).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 8),
        Row(
          children: [
            Expanded(
              child: Text(
                rows.isEmpty
                    ? names.supervisor.titles
                    : '${names.supervisor.titles} · '
                          '$marked of ${rows.length} marked',
                style: theme.textTheme.titleMedium,
              ),
            ),
            if (onShareHours case final share?)
              Builder(
                builder: (context) => IconButton(
                  tooltip: 'Share hours as Excel',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => share(context),
                ),
              ),
          ],
        ),
        const SizedBox(height: 4),
        if (rows.isEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(
              'No ${names.supervisor.words} yet.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        for (final row in rows)
          SupervisorDayCard(
            name: row.name,
            supervisor: row.user,
            day: row.day,
            teams: teams,
            settings: settings,
            onTap: () => onOpen(row),
            onCorrect: onCorrect == null ? null : () => onCorrect!(row),
          ),
      ],
    );
  }
}

/// One supervisor's own entry for a day (or "Not marked"), with who marked
/// it, when, and how far from their nearest team's site.
class SupervisorDayCard extends StatelessWidget {
  const SupervisorDayCard({
    super.key,
    required this.name,
    required this.supervisor,
    required this.day,
    required this.teams,
    required this.settings,
    this.title,
    this.onTap,
    this.onCorrect,
  });

  final String name;
  final AppUser? supervisor;
  final SupervisorDay? day;
  final List<Team> teams;
  final CompanySettings settings;

  /// Shown instead of [name] (the history page shows the date).
  final String? title;
  final VoidCallback? onTap;
  final VoidCallback? onCorrect;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final entry = day?.entry;
    final stamp = entry?.stamp;
    final site = nearestSiteOf(
      supervisor,
      teams,
      settings,
      stamp?.location?.point,
    );
    final color = entry == null ? AppColors.pending : statusColor(entry.status);
    final hasPlaces = day?.inPlace != null || day?.outPlace != null;
    final visits = entry?.status.worked ?? false
        ? day!.visits
        : const <Visit>[];
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 4, 8),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: CircleAvatar(
                  radius: 18,
                  backgroundColor: color.withValues(alpha: 0.15),
                  foregroundColor: color,
                  child: entry == null
                      ? const Icon(Icons.schedule, size: 20)
                      : Text(
                          entry.status.letter,
                          style: const TextStyle(fontWeight: FontWeight.w700),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title ?? name,
                      style: supervisor == null && title == null
                          ? theme.textTheme.titleMedium?.copyWith(
                              color: theme.colorScheme.error,
                            )
                          : theme.textTheme.titleMedium,
                    ),
                    Text(
                      [
                        day == null ? 'Not marked' : supervisorDayText(day!),
                        if (entry != null && entry.late) 'Late',
                      ].join(' · '),
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: entry == null ? muted : null,
                      ),
                    ),
                    if (stamp != null)
                      // With in and out places, those say where; the stamp
                      // just says who saved it last, and when.
                      StampLine(
                        stamp: stamp,
                        showWhere: !hasPlaces && visits.isEmpty,
                        settings: settings,
                        site: site?.site,
                        siteIsOwn: site?.own ?? false,
                      ),
                    for (final (label, place) in [
                      ('In', day?.inPlace),
                      ('Out', day?.outPlace),
                    ])
                      if (place != null) _placeLine(label, place),
                    for (final v in visits) ..._visitLines(context, v),
                  ],
                ),
              ),
              if (onCorrect != null)
                IconButton(
                  tooltip: 'Correct $name',
                  icon: const Icon(Icons.edit_outlined),
                  onPressed: onCorrect,
                ),
            ],
          ),
        ),
      ),
    );
  }
}

extension on SupervisorDayCard {
  /// "Team A · 9:00 AM – 12:00 PM · 3 h", then where they marked in and
  /// out, measured from that team's site.
  List<Widget> _visitLines(BuildContext context, Visit visit) {
    final theme = Theme.of(context);
    final team = teams.where((t) => t.id == visit.teamId).firstOrNull;
    final name = team?.name ?? visit.teamName;
    final site = team?.siteOr(settings);
    return [
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          [
            name,
            visitTimesText(visit),
            if (visit.minutes != null) displayDuration(visit.minutes!),
          ].join(' · '),
          style: theme.textTheme.bodyMedium?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
      ),
      for (final (label, id) in [
        ('In', visit.inPlaceId),
        ('Out', visit.outPlaceId),
      ])
        if (day!.placeOf(id) case final place?)
          PlaceLine(
            label: label,
            at: place.at,
            location: place.location,
            settings: settings,
            site: site,
            siteIsOwn: team?.location != null,
          ),
    ];
  }

  Widget _placeLine(String label, Place place) {
    final site = nearestSiteOf(
      supervisor,
      teams,
      settings,
      place.location.point,
    );
    return PlaceLine(
      label: label,
      at: place.at,
      location: place.location,
      settings: settings,
      site: site?.site,
      siteIsOwn: site?.own ?? false,
    );
  }
}

/// Director access: sets (or corrects) [name]'s own entry for [date].
/// Returns the new entry, or null when cancelled.
Future<AttendanceEntry?> askSupervisorEntry(
  BuildContext context, {
  required String name,
  required Day date,
  required AttendanceEntry? current,
  required CompanySettings settings,
}) => showDialog<AttendanceEntry>(
  context: context,
  builder: (_) => _SupervisorEntryDialog(
    name: name,
    date: date,
    current: current,
    settings: settings,
  ),
);

class _SupervisorEntryDialog extends StatefulWidget {
  const _SupervisorEntryDialog({
    required this.name,
    required this.date,
    required this.current,
    required this.settings,
  });

  final String name;
  final Day date;
  final AttendanceEntry? current;
  final CompanySettings settings;

  @override
  State<_SupervisorEntryDialog> createState() => _SupervisorEntryDialogState();
}

class _SupervisorEntryDialogState extends State<_SupervisorEntryDialog> {
  late AttendanceStatus _status =
      widget.current?.status ?? AttendanceStatus.present;
  late String? _in = widget.current?.inTime ?? widget.settings.officeStart;
  late String? _out = widget.current?.outTime;
  String? _error;

  Future<void> _pick({required bool isIn}) async {
    final fallback = isIn
        ? widget.settings.officeStart
        : widget.settings.officeEnd;
    final initial = minutesOf(isIn ? _in : _out) ?? minutesOf(fallback)!;
    final picked = await showTimePicker(
      context: context,
      helpText: '${isIn ? 'In' : 'Out'} time · ${widget.name}',
      initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
    );
    if (picked == null || !mounted) return;
    setState(() {
      final value = timeOf(picked.hour * 60 + picked.minute);
      if (isIn) {
        _in = value;
      } else {
        _out = value;
      }
      _error = null;
    });
  }

  void _save() {
    final start = minutesOf(_in);
    final end = minutesOf(_out);
    if (_status.worked && start != null && end != null && end <= start) {
      setState(() => _error = 'The out time must be after the in time.');
      return;
    }
    Navigator.pop(
      context,
      AttendanceEntry.mark(
        _status,
        inTime: _in,
        outTime: _out,
        settings: widget.settings,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    String show(String? t) => t == null ? '--:--' : displayTime(t);
    return AlertDialog(
      title: Text('${widget.name} · ${widget.date.label}'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SegmentedButton<AttendanceStatus>(
            segments: [
              for (final s in AttendanceStatus.values)
                ButtonSegment(value: s, label: Text(s.label)),
            ],
            selected: {_status},
            onSelectionChanged: (s) => setState(() => _status = s.first),
          ),
          if (_status.worked) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: () => _pick(isIn: true),
                  icon: const Icon(Icons.login, size: 18),
                  label: Text('In ${show(_in)}'),
                ),
                TextButton.icon(
                  onPressed: () => _pick(isIn: false),
                  icon: const Icon(Icons.logout, size: 18),
                  label: Text('Out ${show(_out)}'),
                ),
              ],
            ),
          ],
          if (_error != null)
            Text(
              _error!,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// Saves a director's correction of [row]'s day, and says how it went.
/// A supervisor with teams (or a day saved with visits) is corrected visit
/// by visit (Phase 15); one with no team, or a day with one plain in and
/// out, as one entry.
Future<void> correctSupervisorDay(
  BuildContext context,
  EmployeeRepository repo, {
  required String phone,
  required String name,
  required Day date,
  required SupervisorDay? current,
  required CompanySettings settings,
  required AppUser? supervisor,
  required List<Team> teams,
}) async {
  final plain =
      current != null && current.entry.status.worked && current.visits.isEmpty;
  final theirTeams = [
    for (final t in teams)
      if (supervisor?.teamIds.contains(t.id) ?? false) t,
  ];
  final usesVisits =
      (current?.visits.isNotEmpty ?? false) ||
      (!plain && theirTeams.isNotEmpty);
  if (usesVisits) {
    await _correctVisits(
      context,
      repo,
      phone: phone,
      name: name,
      date: date,
      current: current,
      settings: settings,
      teams:
          [
            ...theirTeams,
            // Teams they visited but no longer have (or that were deleted).
            for (final v in current?.visits ?? const <Visit>[])
              if (!theirTeams.any((t) => t.id == v.teamId))
                teams.where((t) => t.id == v.teamId).firstOrNull ??
                    Team(id: v.teamId, name: v.teamName),
          ].fold<List<Team>>(
            [],
            (list, t) => list.any((x) => x.id == t.id) ? list : [...list, t],
          ),
    );
    return;
  }
  final entry = await askSupervisorEntry(
    context,
    name: name,
    date: date,
    current: current?.entry,
    settings: settings,
  );
  if (entry == null || !context.mounted) return;
  // Where the supervisor marked in and out stays as it was; Absent has
  // neither.
  final worked = entry.status.worked;
  try {
    await repo.saveSupervisorDay(
      phone: phone,
      name: name,
      date: date,
      entry: entry,
      inPlace: worked ? current?.inPlace : null,
      outPlace: worked ? current?.outPlace : null,
    );
    if (context.mounted) showMessage(context, '$name saved for ${date.label}');
  } on DataFailure catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

Future<void> _correctVisits(
  BuildContext context,
  EmployeeRepository repo, {
  required String phone,
  required String name,
  required Day date,
  required SupervisorDay? current,
  required CompanySettings settings,
  required List<Team> teams,
}) async {
  final result = await showDialog<_VisitsResult>(
    context: context,
    builder: (_) => _VisitsDialog(
      name: name,
      date: date,
      current: current,
      settings: settings,
      teams: teams,
    ),
  );
  if (result == null || !context.mounted) return;
  try {
    if (result.visits.isEmpty) {
      await repo.saveSupervisorDay(
        phone: phone,
        name: name,
        date: date,
        entry: AttendanceEntry.mark(
          AttendanceStatus.absent,
          settings: settings,
        ),
      );
    } else {
      // Where the supervisor marked each in and out stays as it was.
      await repo.saveSupervisorVisits(
        phone: phone,
        name: name,
        date: date,
        entry: entryOfVisits(result.visits, settings),
        visits: result.visits,
        places: current?.places ?? const {},
      );
    }
    if (context.mounted) showMessage(context, '$name saved for ${date.label}');
  } on DataFailure catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

/// Absent (no visits) or Present with these visits.
typedef _VisitsResult = ({List<Visit> visits});

/// Director access: a supervisor's visits on one day, to add, change or
/// remove, or Absent for the whole day.
class _VisitsDialog extends StatefulWidget {
  const _VisitsDialog({
    required this.name,
    required this.date,
    required this.current,
    required this.settings,
    required this.teams,
  });

  final String name;
  final Day date;
  final SupervisorDay? current;
  final CompanySettings settings;

  /// The teams a visit can be at.
  final List<Team> teams;

  @override
  State<_VisitsDialog> createState() => _VisitsDialogState();
}

class _VisitsDialogState extends State<_VisitsDialog> {
  late AttendanceStatus _status =
      widget.current?.entry.status ?? AttendanceStatus.present;
  late List<Visit> _visits = _status.worked
      ? [...?widget.current?.visits]
      : <Visit>[];
  String? _error;

  Future<String?> _askTime(
    String help,
    String? current,
    String fallback,
  ) async {
    final initial = minutesOf(current) ?? minutesOf(fallback)!;
    final picked = await showTimePicker(
      context: context,
      helpText: help,
      initialTime: TimeOfDay(hour: initial ~/ 60, minute: initial % 60),
    );
    if (picked == null) return null;
    return timeOf(picked.hour * 60 + picked.minute);
  }

  Future<void> _add() async {
    final team = widget.teams.length == 1
        ? widget.teams.single
        : await showDialog<Team>(
            context: context,
            builder: (context) => SimpleDialog(
              title: const Text('Visit to'),
              children: [
                for (final t in widget.teams)
                  SimpleDialogOption(
                    onPressed: () => Navigator.pop(context, t),
                    child: Text(t.name),
                  ),
              ],
            ),
          );
    if (team == null || !mounted) return;
    final last = sortedVisits(_visits).lastOrNull;
    final start = last?.outTime ?? widget.settings.officeStart;
    final inTime = await _askTime('In time · ${team.name}', null, start);
    if (inTime == null || !mounted) return;
    setState(() {
      _visits = sortedVisits([
        ..._visits,
        Visit(teamId: team.id, teamName: team.name, inTime: inTime),
      ]);
      _error = null;
    });
  }

  Future<void> _pick(Visit visit, {required bool isIn}) async {
    final value = await _askTime(
      '${isIn ? 'In' : 'Out'} time · ${visit.teamName}',
      isIn ? visit.inTime : visit.outTime,
      isIn ? widget.settings.officeStart : widget.settings.officeEnd,
    );
    if (value == null || !mounted) return;
    setState(() {
      _visits = sortedVisits([
        for (final v in _visits)
          if (v != visit)
            v
          else if (isIn)
            v.copyWith(inTime: value)
          else
            v.copyWith(outTime: () => value),
      ]);
      _error = null;
    });
  }

  void _save() {
    if (!_status.worked) {
      Navigator.pop(context, (visits: const <Visit>[]));
      return;
    }
    if (_visits.isEmpty) {
      setState(() => _error = 'Add a visit, or mark them Absent.');
      return;
    }
    if (visitsProblem(_visits) case final problem?) {
      setState(() => _error = problem);
      return;
    }
    Navigator.pop(context, (visits: _visits));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    String show(String? t) => t == null ? '--:--' : displayTime(t);
    return AlertDialog(
      title: Text('${widget.name} · ${widget.date.label}'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<AttendanceStatus>(
              segments: [
                for (final s in AttendanceStatus.values)
                  ButtonSegment(value: s, label: Text(s.label)),
              ],
              selected: {_status},
              onSelectionChanged: (s) => setState(() {
                _status = s.first;
                _error = null;
              }),
            ),
            if (_status.worked) ...[
              const SizedBox(height: 8),
              for (final v in _visits)
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(v.teamName, style: theme.textTheme.titleSmall),
                          Wrap(
                            children: [
                              TextButton(
                                onPressed: () => _pick(v, isIn: true),
                                child: Text('In ${show(v.inTime)}'),
                              ),
                              TextButton(
                                onPressed: () => _pick(v, isIn: false),
                                child: Text('Out ${show(v.outTime)}'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Remove ${v.teamName} visit',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () => setState(() {
                        _visits = [..._visits]..remove(v);
                        _error = null;
                      }),
                    ),
                  ],
                ),
              if (_visits.length < Visit.maxPerDay && widget.teams.isNotEmpty)
                TextButton.icon(
                  onPressed: _add,
                  icon: const Icon(Icons.add),
                  label: const Text('Add a visit'),
                ),
            ],
            if (_error != null)
              Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}

/// Asks for the dates, then shares every supervisor's hours in them as an
/// Excel file. [context] is the button's.
Future<void> shareSupervisorHours(
  BuildContext context,
  EmployeeRepository repository,
  List<AppUser> supervisors, {
  ShareFile share = shareWithPhone,
}) async {
  final title = namesOf(context).supervisor.title;
  final today = DateTime.now();
  final picked = await showDateRangePicker(
    context: context,
    initialDateRange: DateTimeRange(
      start: DateTime(today.year, today.month),
      end: DateTime(today.year, today.month, today.day),
    ),
    firstDate: DateTime(2020),
    lastDate: today,
    helpText: 'Share hours from … to',
    saveText: 'Share',
  );
  if (picked == null || !context.mounted) return;
  final period = ReportPeriod(Day.of(picked.start), Day.of(picked.end));
  if (period.days > SupervisorHistoryPage.maxDays) {
    showMessage(
      context,
      'Pick at most ${SupervisorHistoryPage.maxDays} days at a time.',
    );
    return;
  }
  await shareExcel(
    context,
    share,
    name: '$title hours, ${period.label}',
    make: () async {
      final days = await repository.loadSupervisorDays(period.from, period.to);
      final byPhone = <String, List<SupervisorDay>>{};
      for (final d in days) {
        (byPhone[d.phone] ??= []).add(d);
      }
      // One day each, so everyone with an entry is listed once.
      final rows = SupervisorRow.of(supervisors, [
        for (final own in byPhone.values) own.first,
      ]);
      return supervisorHoursWorkbook(period, [
        for (final r in rows)
          (name: r.name, days: byPhone[r.phone] ?? const []),
      ]);
    },
  );
}

/// One supervisor's own attendance over any dates (Phase 11).
class SupervisorHistoryPage extends StatefulWidget {
  const SupervisorHistoryPage({
    super.key,
    required this.repository,
    required this.phone,
    required this.name,
    this.supervisor,
    this.share = shareWithPhone,
  });

  final EmployeeRepository repository;
  final String phone;
  final String name;
  final ShareFile share;

  /// Their profile, while they're still in the company.
  final AppUser? supervisor;

  static const maxDays = 366;

  @override
  State<SupervisorHistoryPage> createState() => _SupervisorHistoryPageState();
}

class _SupervisorHistoryPageState extends State<SupervisorHistoryPage> {
  EmployeeRepository get _repo => widget.repository;

  late final _teams = _repo.watchTeams();
  late final _settings = _repo.watchSettings();

  late Day _from = Day(Day.today().year, Day.today().month, 1);
  late Day _to = Day.today();
  late Stream<List<SupervisorDay>> _days = _repo.watchSupervisorDays(
    _from,
    _to,
  );

  void _setRange(Day from, Day to) {
    if (to.daysSince(from) >= SupervisorHistoryPage.maxDays) {
      showMessage(
        context,
        'Pick at most ${SupervisorHistoryPage.maxDays} days at a time.',
      );
      return;
    }
    setState(() {
      _from = from;
      _to = to;
      _days = _repo.watchSupervisorDays(from, to);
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

  /// Their hours on the dates shown, as an Excel file.
  Future<void> _shareHours(BuildContext context) {
    final period = ReportPeriod(_from, _to);
    return shareExcel(
      context,
      widget.share,
      name: 'Hours of ${widget.name}, ${period.label}',
      make: () async {
        final days = await _repo.loadSupervisorDays(period.from, period.to);
        return supervisorHoursWorkbook(period, [
          (
            name: widget.name,
            days: [
              for (final d in days)
                if (d.phone == widget.phone) d,
            ],
          ),
        ]);
      },
    );
  }

  String get _rangeLabel {
    if (_from == _to) return _from.longLabel;
    final from = _from.year == _to.year ? _from.label : _from.longLabel;
    return '$from – ${_to.longLabel}';
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = Day.today();
    return Scaffold(
      appBar: BrandAppBar(
        title: widget.name,
        actions: [
          Builder(
            builder: (context) => IconButton(
              tooltip: 'Share hours as Excel',
              icon: const Icon(Icons.ios_share),
              onPressed: () => _shareHours(context),
            ),
          ),
        ],
      ),
      body: StreamBuilder<List<Team>>(
        stream: _teams,
        builder: (context, teamsSnap) => StreamBuilder<CompanySettings>(
          stream: _settings,
          builder: (context, settingsSnap) => StreamBuilder<List<SupervisorDay>>(
            stream: _days,
            builder: (context, daysSnap) {
              final loading = loadStateFor([teamsSnap, settingsSnap, daysSnap]);
              final days = loading == null
                  ? [
                      for (final d in daysSnap.data!)
                        if (d.phone == widget.phone) d,
                    ]
                  : const <SupervisorDay>[];
              final present = days.where((d) => d.entry.status.worked).length;
              final late = days.where((d) => d.entry.late).length;
              return ListView(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
                children: [
                  OutlinedButton.icon(
                    onPressed: _pickRange,
                    icon: const Icon(Icons.date_range_outlined),
                    label: Text(_rangeLabel),
                  ),
                  Wrap(
                    spacing: 8,
                    children: [
                      ActionChip(
                        label: const Text('This month'),
                        onPressed: () =>
                            _setRange(Day(today.year, today.month, 1), today),
                      ),
                      ActionChip(
                        label: const Text('Last month'),
                        onPressed: () {
                          final m = today.monthOf.previous;
                          _setRange(
                            Day(m.year, m.month, 1),
                            Day(m.next.year, m.next.month, 1).previous,
                          );
                        },
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  if (loading != null)
                    SizedBox(height: 240, child: loading)
                  else if (days.isEmpty)
                    const SizedBox(
                      height: 240,
                      child: EmptyState(
                        icon: Icons.event_busy_outlined,
                        title: 'Nothing recorded',
                        message: 'They did not mark themselves on these dates.',
                      ),
                    )
                  else ...[
                    Text(
                      [
                        '${days.length} ${days.length == 1 ? 'day' : 'days'} '
                            'recorded',
                        '$present present',
                        '${days.length - present} absent',
                        if (late > 0) '$late late',
                      ].join(' · '),
                      style: theme.textTheme.titleSmall,
                    ),
                    const SizedBox(height: 8),
                    for (final d in days)
                      SupervisorDayCard(
                        name: widget.name,
                        title: d.date.longLabel,
                        supervisor: widget.supervisor,
                        day: d,
                        teams: teamsSnap.data!,
                        settings: settingsSnap.data!,
                        onCorrect: _repo.isDirector
                            ? () => correctSupervisorDay(
                                context,
                                _repo,
                                phone: widget.phone,
                                name: widget.name,
                                date: d.date,
                                current: d,
                                settings: settingsSnap.data!,
                                supervisor: widget.supervisor,
                                teams: teamsSnap.data!,
                              )
                            : null,
                      ),
                  ],
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}
