import 'package:material_ui/material_ui.dart';

import '../../core/data/employee_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/company.dart';
import '../../core/models/employee.dart';
import '../../core/models/month.dart';
import '../../core/models/roster.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/month_selector.dart';
import '../../shared/widgets/team_selector.dart';
import 'employee_form_page.dart';
import 'pick_employee_page.dart';
import '../../shared/widgets/person_avatar.dart';
import '../../shared/widgets/role_names_scope.dart';

export '../../shared/widgets/person_avatar.dart' show initialOf;

/// Who works in each team, month by month. Each month starts as a copy of
/// the month before, so only the people who changed are added or removed.
/// The daily attendance sheet lists these people.
///
/// Everyone can search all the company's workers, or list those on no
/// team's list in the month on screen ("No team", Phase 17), and open one to
/// put them on the team on screen.
///
/// A supervisor sees their own teams and puts people already in the company on
/// or off their lists. The director sees every team, and adds new employees,
/// changes their details or deactivates them; so does Custom access, as far as
/// its designation allows ([Perm.employeesEdit] and the rest).
class EmployeesPage extends StatefulWidget {
  const EmployeesPage({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<EmployeesPage> createState() => _EmployeesPageState();
}

enum _AddChoice { newEmployee, fromAnotherTeam }

class _EmployeesPageState extends State<EmployeesPage> {
  late final _teams = widget.repository.watchTeams();
  late final _employees = widget.repository.watchEmployees();

  /// This month can be changed, and next month planned ahead. Past months
  /// are view only (the director corrects those).
  final _thisMonth = Month.now();
  late Month _month = _thisMonth;
  late Stream<List<Roster>> _rosters = widget.repository.watchRosters(_month);

  /// The team on screen. Null until the teams load.
  String? _teamId;

  /// Searching the whole company instead of showing the team's list.
  final _search = TextEditingController();

  /// Only workers on no team's list this month.
  bool _noTeam = false;

  bool get _searching => _noTeam || _search.text.trim().isNotEmpty;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool get _editable => _month == _thisMonth || _month == _thisMonth.next;

  bool get _seesAll => widget.repository.seesAllTeams;

  /// Adds new employees and changes details: director access, and Custom
  /// access with [Perm.employeesEdit].
  bool get _addsNew => widget.repository.can(Perm.employeesEdit);

  /// Puts people on and off the lists: supervisors (their own teams), and
  /// anyone who adds employees.
  bool get _changesLists => !widget.repository.isAccountant || _addsNew;

  void _showMonth(Month month) => setState(() {
    _month = month;
    _rosters = widget.repository.watchRosters(month);
  });

  /// Keeps the chosen team if it's still one of mine, or picks the first.
  String _selectedFrom(List<Team> myTeams) {
    final current = _teamId;
    if (current != null && myTeams.any((t) => t.id == current)) return current;
    return _teamId = myTeams.first.id;
  }

  Future<void> _add(_View view) async {
    // Supervisors can only put existing staff on their list.
    final choice = !_addsNew
        ? _AddChoice.fromAnotherTeam
        : await showModalBottomSheet<_AddChoice>(
            context: context,
            showDragHandle: true,
            builder: (context) => SafeArea(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    leading: const Icon(Icons.person_add_alt_1_outlined),
                    title: Text('New ${namesOf(context).employee.word}'),
                    subtitle: const Text('Someone not in the app yet'),
                    onTap: () => Navigator.pop(context, _AddChoice.newEmployee),
                  ),
                  ListTile(
                    leading: const Icon(Icons.group_add_outlined),
                    title: const Text('From another team'),
                    subtitle: const Text(
                      'Someone already in the app who works in this team this '
                      'month',
                    ),
                    onTap: () =>
                        Navigator.pop(context, _AddChoice.fromAnotherTeam),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
            ),
          );
    if (choice == null || !mounted) return;
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => switch (choice) {
          _AddChoice.newEmployee => EmployeeFormPage(
            repository: widget.repository,
            list: view.list,
            allEmployees: view.employees,
          ),
          _AddChoice.fromAnotherTeam => PickEmployeePage(
            repository: widget.repository,
            list: view.list,
            allEmployees: view.employees,
            teamsOf: view.teamsOf,
          ),
        },
      ),
    );
  }

  /// The director's list of everyone deleted, to restore one.
  Widget _deletedSection(_View view) {
    final theme = Theme.of(context);
    final deleted = [
      for (final e in view.employees)
        if (e.deleted && !view.list.contains(e.empId)) e,
    ];
    return Card(
      child: ExpansionTile(
        shape: const Border(),
        leading: Icon(Icons.delete_outline, color: theme.colorScheme.error),
        title: Text('Deleted (${deleted.length})'),
        subtitle: const Text('Tap someone to restore them'),
        children: [
          for (final e in deleted)
            ListTile(
              onTap: () => _edit(view, e),
              leading: PersonAvatar(
                name: e.name,
                photo: e.photo,
                dimmed: true,
                enlargeOnTap: false,
              ),
              title: Text(
                e.shownName,
                style: TextStyle(color: theme.colorScheme.error),
              ),
              subtitle: Text(
                [
                  e.empId,
                  if (e.designation.isNotEmpty) e.designation,
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
        ],
      ),
    );
  }

  void _edit(_View view, Employee employee) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => EmployeeFormPage(
          repository: widget.repository,
          list: view.list,
          allEmployees: view.employees,
          employee: employee,
          teamNames: view.teamsOf[employee.empId] ?? const [],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Team>>(
      stream: _teams,
      builder: (context, teamsSnap) => StreamBuilder<List<Employee>>(
        stream: _employees,
        builder: (context, employeesSnap) => StreamBuilder<List<Roster>>(
          stream: _rosters,
          builder: (context, rostersSnap) {
            final loading = loadStateFor([teamsSnap, employeesSnap]);
            if (loading != null) return loading;
            final teams = teamsSnap.data!;
            final mine = widget.repository.myTeamIds;
            final myTeams = _seesAll
                ? teams
                : teams.where((t) => mine.contains(t.id)).toList();
            if (myTeams.isEmpty) {
              return EmptyState(
                icon: Icons.groups_outlined,
                title: 'No teams yet',
                message: _seesAll
                    ? 'Add a team in the Teams tab first, then add its '
                          '${namesOf(context).employee.words} here.'
                    : 'You have not been given a team yet. Ask your '
                          '${namesOf(context).director.word} to assign you one, then add its '
                          '${namesOf(context).employee.words} here.',
              );
            }
            final teamId = _selectedFrom(myTeams);
            final rosters = rostersSnap.data;
            final view = rosters == null
                ? null
                : _View.of(
                    teams: teams,
                    employees: employeesSnap.data!,
                    rosters: rosters,
                    team: myTeams.firstWhere((t) => t.id == teamId),
                    month: _month,
                  );
            return Scaffold(
              backgroundColor: Colors.transparent,
              floatingActionButton: view != null && _editable && _changesLists
                  ? FloatingActionButton.extended(
                      heroTag: null,
                      onPressed: () => _add(view),
                      icon: const Icon(Icons.person_add_alt_1_outlined),
                      label: Text(
                        _addsNew
                            ? 'Add ${namesOf(context).employee.word}'
                            : 'Add to team',
                      ),
                    )
                  : null,
              body: Column(
                children: [
                  TeamSelector(
                    teams: myTeams,
                    selectedId: teamId,
                    onSelected: (id) => setState(() => _teamId = id),
                  ),
                  MonthSelector(
                    month: _month,
                    first: _thisMonth.minus(12),
                    last: _thisMonth.next,
                    onChanged: _showMonth,
                  ),
                  if (view != null) _searchBar(view),
                  Expanded(
                    child:
                        loadStateFor([rostersSnap]) ??
                        (_searching ? _buildSearch(view!) : _buildList(view!)),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  /// Active workers on no team's list in the month on screen.
  List<Employee> _withoutTeam(_View view) => [
    for (final e in view.employees)
      if (e.active && !e.deleted && (view.teamsOf[e.empId] ?? []).isEmpty) e,
  ];

  /// Search across the whole company, and the No team chip.
  Widget _searchBar(_View view) {
    final noTeam = _withoutTeam(view).length;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _search,
              onChanged: (_) => setState(() {}),
              textInputAction: TextInputAction.search,
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Search all ${namesOf(context).employee.words}',
                prefixIcon: const Icon(Icons.search),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Clear',
                        icon: const Icon(Icons.close),
                        onPressed: () => setState(_search.clear),
                      ),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilterChip(
            label: Text('No team ($noTeam)'),
            selected: _noTeam,
            onSelected: (v) => setState(() => _noTeam = v),
          ),
        ],
      ),
    );
  }

  /// Everyone in the company matching the search (by name, Emp ID,
  /// designation or mobile number), or with No team only those on no
  /// team's list this month. Each shows their teams this month.
  Widget _buildSearch(_View view) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final query = _search.text.trim().toLowerCase();
    final digits = query.replaceAll(RegExp(r'[\s-]'), '');
    bool matches(Employee e) =>
        query.isEmpty ||
        e.name.toLowerCase().contains(query) ||
        e.empId.toLowerCase().contains(query) ||
        e.designation.toLowerCase().contains(query) ||
        (RegExp(r'^\d{3,}$').hasMatch(digits) && e.phone.contains(digits));
    final found = [
      for (final e in _noTeam ? _withoutTeam(view) : view.employees)
        if (!e.deleted && matches(e)) e,
    ]..sort(Employee.compareByEmpId);
    final names = namesOf(context);
    if (found.isEmpty) {
      return EmptyState(
        icon: _noTeam ? Icons.groups_outlined : Icons.person_search_outlined,
        title: _noTeam && query.isEmpty ? 'Everyone has a team' : 'No match',
        message: _noTeam && query.isEmpty
            ? "Every active ${names.employee.word} is on a team's list in "
                  '${_month.label}.'
            : 'Check the spelling, or search by Emp ID or mobile number.',
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: found.length + 1,
      separatorBuilder: (_, i) => SizedBox(height: i == 0 ? 4 : 8),
      itemBuilder: (context, i) {
        if (i == 0) {
          return Text(
            [
              found.length == 1
                  ? '1 ${names.employee.word}'
                  : '${found.length} ${names.employee.words}',
              _noTeam
                  ? "on no team's list in ${_month.label}"
                  : 'in the company',
            ].join(' '),
            style: theme.textTheme.bodyMedium?.copyWith(color: muted),
          );
        }
        final e = found[i - 1];
        final teams = view.teamsOf[e.empId] ?? const <String>[];
        return Card(
          child: ListTile(
            onTap: () => _edit(view, e),
            leading: PersonAvatar(
              name: e.name,
              photo: e.photo,
              dimmed: !e.active,
              enlargeOnTap: false,
            ),
            title: Text(
              e.shownName,
              style: e.active ? null : TextStyle(color: muted),
            ),
            subtitle: Text(
              [
                [
                  e.empId,
                  if (e.designation.isNotEmpty) e.designation,
                ].join(' · '),
                if (!e.active)
                  'Inactive'
                else if (teams.isEmpty)
                  'No team'
                else
                  teams.join(', '),
              ].join('\n'),
            ),
            trailing: const Icon(Icons.chevron_right),
          ),
        );
      },
    );
  }

  Widget _buildList(_View view) {
    final list = view.list;
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;

    final notes = <Widget>[
      if (!_editable)
        _Note(
          icon: Icons.lock_outline,
          text: _seesAll
              ? 'A past month: view only.'
              : 'A past month: view only. Ask your ${namesOf(context).director.word} to correct '
                    'it.',
        )
      else if (list.copiedFrom != null && list.empIds.isNotEmpty)
        _Note(
          icon: Icons.content_copy_outlined,
          text:
              'Same people as ${list.copiedFrom!.label}. Add or remove '
              'anyone who has changed; the list is then saved for '
              '${_month.name}.',
        ),
    ];

    final showDeleted =
        widget.repository.can(Perm.employeesDelete) &&
        _editable &&
        view.employees.any((e) => e.deleted);
    final people = view.people;
    if (people.isEmpty) {
      return Column(
        children: [
          ...notes.map(
            (n) => Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: n,
            ),
          ),
          Expanded(
            child: EmptyState(
              icon: Icons.people_outline,
              title: 'Nobody on the list',
              message: _editable && _addsNew
                  ? 'Add the people who work in ${list.team.name} in '
                        '${_month.name}. Next month starts with the same '
                        'people.'
                  : _editable
                  ? 'Add the people who work in ${list.team.name} in '
                        '${_month.name}. Someone new to the company is added '
                        'by your ${namesOf(context).director.word}.'
                  : 'Nobody worked in ${list.team.name} in ${_month.label}.',
            ),
          ),
          if (showDeleted)
            Flexible(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
                child: _deletedSection(view),
              ),
            ),
        ],
      );
    }

    // Active employees first; people who left stay listed so they can be
    // turned back on.
    final sorted = [
      ...people.where((e) => e.active),
      ...people.where((e) => !e.active),
    ];
    final activeCount = people.where((e) => e.active).length;
    final deletedCount = people.where((e) => e.deleted).length;
    final inactiveCount = people.length - activeCount - deletedCount;
    final header = <Widget>[
      ...notes,
      Text(
        [
          activeCount == 1
              ? '1 ${namesOf(context).employee.word}'
              : '$activeCount ${namesOf(context).employee.words}',
          if (inactiveCount > 0) '$inactiveCount inactive',
          if (deletedCount > 0) '$deletedCount deleted',
        ].join(' · '),
        style: theme.textTheme.bodyMedium?.copyWith(color: muted),
      ),
    ];
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 96),
      itemCount: header.length + sorted.length + (showDeleted ? 1 : 0),
      separatorBuilder: (_, i) => SizedBox(height: i < header.length ? 4 : 8),
      itemBuilder: (context, i) {
        if (i < header.length) return header[i];
        if (i == header.length + sorted.length) return _deletedSection(view);
        final employee = sorted[i - header.length];
        final otherTeams = [
          for (final name in view.teamsOf[employee.empId] ?? const <String>[])
            if (name != list.team.name) name,
        ];
        return Card(
          child: ListTile(
            onTap: () => _edit(view, employee),
            leading: PersonAvatar(
              name: employee.name,
              photo: employee.photo,
              dimmed: !employee.active,
              enlargeOnTap: false,
            ),
            title: Text(
              employee.shownName,
              style: employee.deleted
                  ? TextStyle(color: theme.colorScheme.error)
                  : employee.active
                  ? null
                  : TextStyle(color: muted),
            ),
            subtitle: Text(
              [
                [
                  employee.empId,
                  if (employee.designation.isNotEmpty) employee.designation,
                ].join(' · '),
                if (otherTeams.isNotEmpty) 'Also in ${otherTeams.join(', ')}',
              ].join('\n'),
            ),
            trailing: employee.active
                ? const Icon(Icons.chevron_right)
                : Chip(
                    label: Text(employee.deleted ? 'Deleted' : 'Inactive'),
                    labelStyle: employee.deleted
                        ? TextStyle(color: theme.colorScheme.error)
                        : null,
                    visualDensity: VisualDensity.compact,
                  ),
          ),
        );
      },
    );
  }
}

/// One team's list for one month, as the form pages need it.
class TeamList {
  const TeamList({
    required this.team,
    required this.month,
    required this.empIds,
    required this.editable,
    this.copiedFrom,
  });

  final Team team;
  final Month month;

  /// Who's on the list now (copied from [copiedFrom] if this month has no
  /// saved list of its own).
  final List<String> empIds;
  final bool editable;
  final Month? copiedFrom;

  bool contains(String empId) => empIds.contains(empId);
}

/// Everything the page shows for one team and month.
class _View {
  const _View({
    required this.list,
    required this.employees,
    required this.people,
    required this.teamsOf,
  });

  factory _View.of({
    required List<Team> teams,
    required List<Employee> employees,
    required List<Roster> rosters,
    required Team team,
    required Month month,
  }) {
    final now = Month.now();
    final effective = EffectiveRoster.of(rosters, team.id, month);
    final byId = {for (final e in employees) e.empId: e};
    // Which teams each person is on this month, for "Also in ...".
    final teamsOf = <String, List<String>>{};
    for (final t in teams) {
      for (final id in EffectiveRoster.of(rosters, t.id, month).empIds) {
        (teamsOf[id] ??= []).add(t.name);
      }
    }
    return _View(
      list: TeamList(
        team: team,
        month: month,
        empIds: effective.empIds,
        editable: month == now || month == now.next,
        copiedFrom: effective.copiedFrom,
      ),
      employees: employees,
      people: [for (final id in effective.empIds) ?byId[id]]
        ..sort(Employee.compareByEmpId),
      teamsOf: teamsOf,
    );
  }

  final TeamList list;
  final List<Employee> employees;

  /// The employees on [list], sorted by Emp ID.
  final List<Employee> people;

  /// Emp ID -> names of the teams they're on this month.
  final Map<String, List<String>> teamsOf;
}

class _Note extends StatelessWidget {
  const _Note({required this.icon, required this.text});

  final IconData icon;
  final String text;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(12),
      margin: const EdgeInsets.only(bottom: 4),
      decoration: BoxDecoration(
        color: scheme.secondaryContainer,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Icon(icon, size: 20, color: scheme.onSecondaryContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              text,
              style: TextStyle(color: scheme.onSecondaryContainer),
            ),
          ),
        ],
      ),
    );
  }
}
