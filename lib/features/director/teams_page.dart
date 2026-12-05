import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/location/location_service.dart';
import '../../core/models/app_user.dart';
import '../../core/models/company.dart';
import '../../core/models/geo.dart';
import '../../shared/widgets/enter_location_dialog.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/location_prompt.dart';
import '../auth/form_validators.dart';
import '../../shared/widgets/role_names_scope.dart';

/// Director: create, rename and delete teams, set where each one works, and
/// see who supervises each one. Custom access gets only what its designation
/// ticks: [canEdit] (add, rename, set location) and [canDelete]; without
/// either the teams are only listed.
class TeamsPage extends StatefulWidget {
  const TeamsPage({
    super.key,
    required this.repository,
    this.location,
    this.canEdit = true,
    this.canDelete = true,
  });

  final CompanyRepository repository;

  /// To set a team's site to where the director is. Not needed read-only.
  final LocationService? location;
  final bool canEdit;
  final bool canDelete;

  bool get readOnly => !canEdit && !canDelete;

  @override
  State<TeamsPage> createState() => _TeamsPageState();
}

enum _TeamAction { rename, location, delete }

enum _SiteChoice { here, enter, office }

class _TeamsPageState extends State<TeamsPage> {
  late final _teams = widget.repository.watchTeams();
  late final _supervisors = widget.repository.watchSupervisors();
  late final _company = widget.repository.watchCompany();

  /// Where a team works: where the director stands now, a point entered from
  /// Google Maps, or back to the main office.
  Future<void> _setLocation(Team team) async {
    final choice = await showDialog<_SiteChoice>(
      context: context,
      builder: (context) => SimpleDialog(
        title: Text('Where ${team.name} works'),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
            child: Text(
              team.location == null
                  ? 'Now: the main office (from Settings). Set a location if '
                        'this team works at another office or site.'
                  : 'Now: its own site. Attendance saved far from it is '
                        'flagged.',
            ),
          ),
          if (widget.location != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, _SiteChoice.here),
              child: const ListTile(
                leading: Icon(Icons.my_location),
                title: Text('Use where I am now'),
                subtitle: Text('Stand at the site'),
              ),
            ),
          SimpleDialogOption(
            onPressed: () => Navigator.pop(context, _SiteChoice.enter),
            child: const ListTile(
              leading: Icon(Icons.edit_location_alt_outlined),
              title: Text('Enter location'),
              subtitle: Text('Paste from Google Maps'),
            ),
          ),
          if (team.location != null)
            SimpleDialogOption(
              onPressed: () => Navigator.pop(context, _SiteChoice.office),
              child: const ListTile(
                leading: Icon(Icons.business_outlined),
                title: Text('Use the main office'),
                subtitle: Text("Remove this team's own location"),
              ),
            ),
        ],
      ),
    );
    if (choice == null || !mounted) return;
    switch (choice) {
      case _SiteChoice.here:
        final here = await askLocation(
          context,
          widget.location!,
          why:
              "${team.name}'s location is set to where your phone is now, so "
              'stand at the site.',
        );
        if (here == null || !mounted) return;
        await _run(
          () => widget.repository.setTeamLocation(team.id, here.point),
          "${team.name}'s location set to where you are (accurate to about "
          '${displayDistance(here.accuracy)})',
        );
      case _SiteChoice.enter:
        final point = await showDialog<GeoPoint>(
          context: context,
          builder: (context) => EnterLocationDialog(
            initial: team.location,
            title: 'Location of ${team.name}',
            place: 'the site',
          ),
        );
        if (point == null || !mounted) return;
        await _run(
          () => widget.repository.setTeamLocation(team.id, point),
          "${team.name}'s location saved. Check it with Map.",
        );
      case _SiteChoice.office:
        await _run(
          () => widget.repository.setTeamLocation(team.id, null),
          '${team.name} now uses the main office',
        );
    }
  }

  Future<void> _add(List<Team> teams) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => TeamNameDialog(existing: teams),
    );
    if (name == null || !mounted) return;
    await _run(() => widget.repository.addTeam(name), 'Team "$name" added');
  }

  Future<void> _rename(Team team, List<Team> teams) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => TeamNameDialog(existing: teams, team: team),
    );
    if (name == null || name == team.name || !mounted) return;
    await _run(
      () => widget.repository.renameTeam(team.id, name),
      'Team renamed to "$name"',
    );
  }

  Future<void> _delete(Team team, List<AppUser> supervisors) async {
    final supervisorCount = supervisors
        .where((m) => m.teamIds.contains(team.id))
        .length;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete "${team.name}"?'),
        content: Text(
          supervisorCount == 0
              ? 'This cannot be undone.'
              : 'Its ${supervisorCount == 1 ? namesOf(context).supervisor.word : '$supervisorCount ${namesOf(context).supervisor.words}'} '
                    'will no longer be assigned to it. This cannot be undone.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              minimumSize: const Size(64, 40),
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(
      () => widget.repository.deleteTeam(team.id),
      'Team "${team.name}" deleted',
    );
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    try {
      await action();
      if (mounted) showMessage(context, done);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Team>>(
      stream: _teams,
      builder: (context, teamsSnap) => StreamBuilder<List<AppUser>>(
        stream: _supervisors,
        builder: (context, supervisorsSnap) => StreamBuilder<Company>(
          stream: _company,
          builder: (context, companySnap) {
            final teams = teamsSnap.data;
            return Scaffold(
              backgroundColor: Colors.transparent,
              floatingActionButton: teams == null || !widget.canEdit
                  ? null
                  : FloatingActionButton.extended(
                      heroTag: null,
                      onPressed: () => _add(teams),
                      icon: const Icon(Icons.add),
                      label: const Text('Add team'),
                    ),
              body:
                  loadStateFor([teamsSnap, supervisorsSnap, companySnap]) ??
                  _buildList(
                    teams!,
                    supervisorsSnap.data!,
                    companySnap.data!.settings,
                  ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildList(
    List<Team> teams,
    List<AppUser> supervisors,
    CompanySettings settings,
  ) {
    if (teams.isEmpty) {
      return EmptyState(
        icon: Icons.groups_outlined,
        title: 'No teams yet',
        message: widget.readOnly
            ? 'The ${namesOf(context).director.word} has not added any teams yet.'
            : 'Add your teams, such as Marketing, Finance or Legal. Then add '
                  '${namesOf(context).supervisor.words} and assign them to teams.',
      );
    }
    final theme = Theme.of(context);
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: teams.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (context, i) {
        final team = teams[i];
        final names = [
          for (final m in supervisors)
            if (m.active && m.teamIds.contains(team.id)) m.name,
        ];
        return Card(
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: theme.colorScheme.primaryContainer,
              child: Icon(
                Icons.groups_outlined,
                color: theme.colorScheme.onPrimaryContainer,
              ),
            ),
            title: Text(team.name),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  names.isEmpty
                      ? 'No ${namesOf(context).supervisor.word} yet'
                      : names.join(', '),
                  style: names.isEmpty
                      ? TextStyle(color: theme.colorScheme.error)
                      : null,
                ),
                _SiteLine(team: team, settings: settings),
              ],
            ),
            trailing: widget.readOnly
                ? null
                : PopupMenuButton<_TeamAction>(
                    tooltip: 'Options for ${team.name}',
                    onSelected: (action) => switch (action) {
                      _TeamAction.rename => _rename(team, teams),
                      _TeamAction.location => _setLocation(team),
                      _TeamAction.delete => _delete(team, supervisors),
                    },
                    itemBuilder: (_) => [
                      if (widget.canEdit) ...const [
                        PopupMenuItem(
                          value: _TeamAction.rename,
                          child: ListTile(
                            leading: Icon(Icons.edit_outlined),
                            title: Text('Rename'),
                          ),
                        ),
                        PopupMenuItem(
                          value: _TeamAction.location,
                          child: ListTile(
                            leading: Icon(Icons.place_outlined),
                            title: Text('Set location'),
                          ),
                        ),
                      ],
                      if (widget.canDelete)
                        const PopupMenuItem(
                          value: _TeamAction.delete,
                          child: ListTile(
                            leading: Icon(Icons.delete_outline),
                            title: Text('Delete'),
                          ),
                        ),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// "Own site · Map", "Main office" or "No location set" under a team.
class _SiteLine extends StatelessWidget {
  const _SiteLine({required this.team, required this.settings});

  final Team team;
  final CompanySettings settings;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final own = team.location;
    final text = own != null
        ? 'Own site'
        : settings.office != null
        ? 'Main office'
        : 'No location set';
    return Padding(
      padding: const EdgeInsets.only(top: 2),
      child: Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Icon(
            own != null ? Icons.place_outlined : Icons.business_outlined,
            size: 14,
            color: style?.color,
          ),
          const SizedBox(width: 4),
          Text(text, style: style),
          if (own != null)
            InkWell(
              onTap: () => openMap(context, own),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                child: Text(
                  '· Map',
                  style: style?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Asks for a team name, refusing one that another team already has.
/// Returns the trimmed name, or null if cancelled.
class TeamNameDialog extends StatefulWidget {
  const TeamNameDialog({super.key, required this.existing, this.team});

  final List<Team> existing;

  /// The team being renamed, or null when adding one.
  final Team? team;

  @override
  State<TeamNameDialog> createState() => _TeamNameDialogState();
}

class _TeamNameDialogState extends State<TeamNameDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _controller = TextEditingController(text: widget.team?.name);

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String? _validate(String? value) {
    final problem = validateName('Enter the team name')(value);
    if (problem != null) return problem;
    final name = value!.trim().toLowerCase();
    final taken = widget.existing.any(
      (t) => t.id != widget.team?.id && t.name.trim().toLowerCase() == name,
    );
    return taken ? 'There is already a team with this name' : null;
  }

  void _submit() {
    if (_formKey.currentState!.validate()) {
      Navigator.pop(context, _controller.text.trim());
    }
  }

  @override
  Widget build(BuildContext context) {
    final adding = widget.team == null;
    return AlertDialog(
      title: Text(adding ? 'Add team' : 'Rename team'),
      content: Form(
        key: _formKey,
        child: TextFormField(
          controller: _controller,
          autofocus: true,
          textCapitalization: TextCapitalization.words,
          textInputAction: TextInputAction.done,
          validator: _validate,
          onFieldSubmitted: (_) => _submit(),
          decoration: const InputDecoration(
            labelText: 'Team name',
            hintText: 'e.g. Marketing',
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
          onPressed: _submit,
          child: Text(adding ? 'Add' : 'Save'),
        ),
      ],
    );
  }
}
