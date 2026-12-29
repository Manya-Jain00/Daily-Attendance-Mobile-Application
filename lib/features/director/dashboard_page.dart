import 'package:material_ui/material_ui.dart';

import '../../core/data/employee_repository.dart';
import '../../core/models/app_user.dart';
import '../../core/models/attendance.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/overview.dart';
import '../../core/models/roster.dart';
import '../../core/models/supervisor_day.dart';
import '../../core/models/team_day.dart';
import '../../core/models/worker_note.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/load_state.dart';
import '../auth/auth_scope.dart';
import '../auth/auth_service.dart';
import '../supervisor/attendance_page.dart';
import 'notes_page.dart';
import 'supervisor_attendance.dart';
import 'employee_history_page.dart';
import 'lock_reminder.dart';
import '../../shared/widgets/role_names_scope.dart';

/// Director: how every team's day is going (today, or any earlier day), and the
/// way into each team's full sheet and each employee's history.
class DashboardPage extends StatefulWidget {
  const DashboardPage({super.key, required this.repository});

  /// Opened for the director ([EmployeeRepository.isDirector]) or an
  /// accountant ([EmployeeRepository.isAccountant]), who only views.
  final EmployeeRepository repository;

  @override
  State<DashboardPage> createState() => _DashboardPageState();
}

class _DashboardPageState extends State<DashboardPage> {
  EmployeeRepository get _repo => widget.repository;

  late final _teams = _repo.watchTeams();
  late final _employees = _repo.watchEmployees();
  late final _settings = _repo.watchSettings();

  /// Supervisors' own attendance (Phase 11). If it can't be read, the rest
  /// of the Dashboard still works.
  late final _supervisors = _repo.watchSupervisors();

  /// Director access only (nobody else may read notes). If they can't be
  /// read, the Dashboard works without them.
  late final Stream<List<WorkerNote>>? _notes = _repo.isDirector
      ? _repo.watchNotes().handleError((Object _) {})
      : null;

  /// Null while showing today, so the page moves on to the next day by
  /// itself.
  Day? _picked;
  late Day _date;
  late Stream<List<Roster>> _rosters;
  late Stream<List<AttendanceSheet>> _sheets;
  late Stream<List<SupervisorDay>> _supervisorDays;

  @override
  void initState() {
    super.initState();
    _watch(Day.today());
  }

  void _watch(Day date) {
    _date = date;
    _rosters = _repo.watchRosters(date.monthOf);
    _sheets = _repo.watchAttendance(date, date);
    _supervisorDays = _repo.watchSupervisorDays(date, date);
  }

  void _show(Day date) {
    final today = Day.today();
    if (date > today) return;
    setState(() {
      _picked = date == today ? null : date;
      _watch(date);
    });
  }

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(2020),
      lastDate: today,
      helpText: 'Show attendance for',
    );
    if (picked != null && mounted) _show(Day.of(picked));
  }

  void _openTeam(String teamId) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) =>
            AttendancePage(repository: _repo, date: _date, teamId: teamId),
      ),
    );
  }

  void _openNotes(AppUser me) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => NotesPage(
          repository: _repo,
          myPhone: me.phone,
          seenBefore: me.notesSeenAt,
        ),
      ),
    );
  }

  /// "Alerts" with the number not yet seen.
  Widget _notesCard(List<WorkerNote> notes, AppUser me) {
    final unseen = WorkerNote.unseenBy(notes, me);
    return Card(
      child: ListTile(
        onTap: () => _openNotes(me),
        leading: Badge(
          isLabelVisible: unseen > 0,
          label: Text('$unseen'),
          child: const Icon(Icons.notifications_outlined),
        ),
        title: const Text('Alerts'),
        subtitle: Text(
          unseen == 0
              ? '${namesOf(context).employee.titles} deactivated, by whom '
                    'and when'
              : unseen == 1
              ? '1 new'
              : '$unseen new',
        ),
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }

  void _openSupervisor(SupervisorRow row) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => SupervisorHistoryPage(
          repository: _repo,
          phone: row.phone,
          name: row.name,
          supervisor: row.user,
        ),
      ),
    );
  }

  /// The supervisors' own day, below the teams.
  Widget _supervisorsSection(
    List<Team> teams,
  ) => StreamBuilder<CompanySettings>(
    stream: _settings,
    builder: (context, settingsSnap) => StreamBuilder<List<AppUser>>(
      stream: _supervisors,
      builder: (context, supervisorsSnap) => StreamBuilder<List<SupervisorDay>>(
        stream: _supervisorDays,
        builder: (context, daysSnap) {
          final loading = loadStateFor([
            settingsSnap,
            supervisorsSnap,
            daysSnap,
          ]);
          if (loading != null) return SizedBox(height: 160, child: loading);
          final settings = settingsSnap.data!;
          final date = _date;
          return SupervisorsSection(
            rows: SupervisorRow.of(supervisorsSnap.data!, daysSnap.data!),
            teams: teams,
            settings: settings,
            onOpen: _openSupervisor,
            onShareHours: supervisorsSnap.data!.isEmpty
                ? null
                : (context) => shareSupervisorHours(
                    context,
                    _repo,
                    supervisorsSnap.data!,
                  ),
            onCorrect: _repo.isDirector
                ? (row) => correctSupervisorDay(
                    context,
                    _repo,
                    phone: row.phone,
                    name: row.name,
                    date: date,
                    current: row.day,
                    settings: settings,
                    supervisor: row.user,
                    teams: teams,
                  )
                : null,
          );
        },
      ),
    ),
  );

  void _openHistory() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmployeeHistoryPage(repository: _repo),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_picked == null && Day.today() != _date) _watch(Day.today());
    return StreamBuilder<List<Team>>(
      stream: _teams,
      builder: (context, teamsSnap) => StreamBuilder<List<Employee>>(
        stream: _employees,
        builder: (context, employeesSnap) => StreamBuilder<List<Roster>>(
          stream: _rosters,
          builder: (context, rostersSnap) =>
              StreamBuilder<List<AttendanceSheet>>(
                stream: _sheets,
                builder: (context, sheetsSnap) {
                  final loading = loadStateFor([
                    teamsSnap,
                    employeesSnap,
                    rostersSnap,
                    sheetsSnap,
                  ]);
                  return ListView(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
                    children: [
                      const SizedBox(height: 16),
                      if (_notes case final notes?)
                        if (AuthScope.of(context).session case SignedIn(
                          :final user,
                        ))
                          StreamBuilder<List<WorkerNote>>(
                            stream: notes,
                            builder: (context, snap) =>
                                _notesCard(snap.data ?? const [], user),
                          ),
                      if (_repo.isDirector) LockReminder(repository: _repo),
                      _DateBar(
                        date: _date,
                        isToday: _picked == null,
                        onPrevious: () => _show(_date.previous),
                        onNext: () => _show(_date.next),
                        onPick: _pickDate,
                        onToday: () => _show(Day.today()),
                      ),
                      if (loading != null)
                        SizedBox(height: 320, child: loading)
                      else
                        ..._overview(
                          teams: teamsSnap.data!,
                          data: DayData(
                            date: _date,
                            sheets: sheetsSnap.data!,
                            rosters: rostersSnap.data!,
                            employees: employeesSnap.data!,
                          ),
                        ),
                      if (loading == null) _supervisorsSection(teamsSnap.data!),
                      const SizedBox(height: 8),
                      Card(
                        child: ListTile(
                          onTap: _openHistory,
                          leading: const Icon(Icons.manage_search),
                          title: Text(
                            '${namesOf(context).employee.title} history',
                          ),
                          subtitle: const Text(
                            "One person's attendance over any dates",
                          ),
                          trailing: const Icon(Icons.chevron_right),
                        ),
                      ),
                    ],
                  );
                },
              ),
        ),
      ),
    );
  }

  List<Widget> _overview({required List<Team> teams, required DayData data}) {
    if (teams.isEmpty) {
      return [
        SizedBox(
          height: 280,
          child: EmptyState(
            icon: Icons.groups_outlined,
            title: 'No teams yet',
            message: _repo.isAccountant
                ? 'The ${namesOf(context).director.word} has not added any teams yet. Each '
                      "team's attendance then shows here."
                : 'Add teams and ${namesOf(context).supervisor.words} on the Teams and People tabs. '
                      "Each team's attendance then shows here.",
          ),
        ),
      ];
    }
    final rows = {for (final t in teams) t.id: data.rows(t.id)};
    final counts = {
      for (final t in teams) t.id: StatusCounts.ofRows(rows[t.id]!),
    };
    final withPeople = teams.where((t) => counts[t.id]!.total > 0).toList();
    final done = withPeople.where((t) => counts[t.id]!.done).length;
    return [
      _CompanyCard(
        counts: StatusCounts.ofCompany(rows.values),
        teamsDone: done,
        teamsWithPeople: withPeople.length,
      ),
      const SizedBox(height: 8),
      Text('Teams', style: Theme.of(context).textTheme.titleMedium),
      const SizedBox(height: 4),
      for (final team in teams)
        _TeamCard(
          team: team,
          counts: counts[team.id]!,
          onTap: () => _openTeam(team.id),
        ),
    ];
  }
}

/// "‹ Sun, 15 Nov 2026 ›", tapping the date opens a calendar.
class _DateBar extends StatelessWidget {
  const _DateBar({
    required this.date,
    required this.isToday,
    required this.onPrevious,
    required this.onNext,
    required this.onPick,
    required this.onToday,
  });

  final Day date;
  final bool isToday;
  final VoidCallback onPrevious;
  final VoidCallback onNext;
  final VoidCallback onPick;
  final VoidCallback onToday;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Previous day',
            icon: const Icon(Icons.chevron_left),
            onPressed: onPrevious,
          ),
          Expanded(
            child: TextButton.icon(
              onPressed: onPick,
              icon: const Icon(Icons.calendar_month_outlined),
              label: Text(
                isToday ? 'Today · ${date.label}' : date.longLabel,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleMedium?.copyWith(
                  color: theme.colorScheme.primary,
                ),
              ),
            ),
          ),
          if (isToday)
            const IconButton(
              tooltip: 'Next day',
              icon: Icon(Icons.chevron_right),
              onPressed: null,
            )
          else ...[
            IconButton(
              tooltip: 'Next day',
              icon: const Icon(Icons.chevron_right),
              onPressed: onNext,
            ),
            TextButton(onPressed: onToday, child: const Text('Today')),
          ],
        ],
      ),
    );
  }
}

/// The whole company's day, each person counted once.
class _CompanyCard extends StatelessWidget {
  const _CompanyCard({
    required this.counts,
    required this.teamsDone,
    required this.teamsWithPeople,
  });

  final StatusCounts counts;
  final int teamsDone;
  final int teamsWithPeople;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final notes = [
      '${counts.total} ${counts.total == 1 ? 'person' : 'people'}',
      '$teamsDone of $teamsWithPeople teams done',
      if (counts.late > 0) '${counts.late} late',
    ];
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Whole company', style: theme.textTheme.titleMedium),
            Text(
              notes.join(' · '),
              style: theme.textTheme.bodyMedium?.copyWith(color: muted),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                _Count('Present', counts.present, AppColors.present),
                _Count('Absent', counts.absent, AppColors.absent),
                _Count('Pending', counts.pending, muted),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.value, this.color);

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Semantics(
        label: '$value $label',
        excludeSemantics: true,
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
      ),
    );
  }
}

/// One team: done or how many are still to be marked, and the counts.
class _TeamCard extends StatelessWidget {
  const _TeamCard({
    required this.team,
    required this.counts,
    required this.onTap,
  });

  final Team team;
  final StatusCounts counts;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = counts;
    final String status;
    if (c.total == 0) {
      status = 'Nobody on the list';
    } else if (c.done) {
      status = 'Done';
    } else if (c.pending == c.total) {
      status = 'Not marked yet';
    } else {
      status = '${c.pending} of ${c.total} not marked';
    }
    final parts = [
      if (c.present > 0) '${c.present} present',
      if (c.absent > 0) '${c.absent} absent',
      if (c.lentOut > 0) '${c.lentOut} in another team',
      if (c.late > 0) '${c.late} late',
    ];
    final ok = c.done;
    return Card(
      margin: const EdgeInsets.only(bottom: 8),
      child: ListTile(
        onTap: onTap,
        leading: Icon(
          ok ? Icons.check_circle : Icons.schedule,
          color: ok ? AppColors.present : AppColors.pending,
        ),
        title: Text(team.name),
        subtitle: Text(
          [status, if (parts.isNotEmpty) parts.join(' · ')].join('\n'),
        ),
        isThreeLine: parts.isNotEmpty,
        trailing: const Icon(Icons.chevron_right),
      ),
    );
  }
}
