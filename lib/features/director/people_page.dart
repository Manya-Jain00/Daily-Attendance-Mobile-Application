import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/app_user.dart';
import '../../core/models/company.dart';
import '../../core/models/designation.dart';
import '../../core/phone_number.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/person_avatar.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../auth/auth_scope.dart';
import '../auth/auth_service.dart';
import 'personnel_page.dart';
import 'person_form_page.dart';

/// Director's People tab: everyone who logs in, grouped by designation
/// (Settings → Personnel). People are added under a designation that
/// already exists. Tap one to edit them; the director who set up the company
/// is shown first and can't be changed here.
///
/// People who were deleted are listed last, in red: their past entries are
/// kept. Tap one to add their number again.
///
/// Custom access gets only what its designation ticks ([canEdit],
/// [canDeactivate], [canDelete]), never for people with Same as director
/// access or themselves, and can't give anyone Same as director access.
class PeoplePage extends StatefulWidget {
  const PeoplePage({
    super.key,
    required this.repository,
    this.isDirector = true,
    this.canEdit = true,
    this.canDeactivate = true,
    this.canDelete = true,
  });

  final CompanyRepository repository;

  /// Director access: everyone but the director who set up the company can
  /// be changed, and Personnel is offered.
  final bool isDirector;

  /// Add people and change them ([Perm.peopleEdit]).
  final bool canEdit;
  final bool canDeactivate;
  final bool canDelete;

  @override
  State<PeoplePage> createState() => _PeoplePageState();
}

class _PeoplePageState extends State<PeoplePage> {
  late final _company = widget.repository.watchCompany();
  late final _teams = widget.repository.watchTeams();
  late final _people = widget.repository.watchPeople();
  late final _designations = widget.repository.watchDesignations();

  /// Shown under everyone else; if it can't be read, the tab still works.
  late final _deleted = widget.repository.watchDeletedPeople().handleError(
    (Object _) {},
  );

  /// The signed-in person, who can't delete themselves.
  String? get _myPhone => switch (AuthScope.of(context).session) {
    SignedIn(:final user) => user.phone,
    _ => null,
  };

  /// The designations this person may give: Custom access can't give
  /// Same as director.
  List<Designation> _giveable(_Data data) => [
    for (final d in data.designations)
      if (widget.isDirector || d.access != UserRole.director) d,
  ];

  /// Whether [person] can be opened: director access opens everyone else;
  /// Custom access with a right opens no one with director access, and not
  /// themselves.
  bool _canOpen(AppUser person) =>
      widget.isDirector ||
      ((widget.canEdit || widget.canDeactivate || widget.canDelete) &&
          person.role != UserRole.director &&
          person.phone != _myPhone);

  void _open(
    _Data data,
    Designation designation, {
    AppUser? person,
    DeletedPerson? again,
  }) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => PersonFormPage(
          repository: widget.repository,
          teams: data.teams,
          designations: _giveable(data),
          people: data.people,
          designation: designation,
          person: person,
          canEdit: widget.canEdit,
          canDeactivate: widget.canDeactivate,
          canDelete:
              widget.canDelete && person != null && person.phone != _myPhone,
          initialName: again?.name,
          initialPhone: again?.phone,
        ),
      ),
    );
  }

  void _openPersonnel() => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => PersonnelPage(repository: widget.repository),
    ),
  );

  /// Asks which designation the new person has; [again] is someone deleted
  /// earlier, added back.
  Future<void> _add(_Data data, {DeletedPerson? again}) async {
    final designations = _giveable(data);
    final picked = await showModalBottomSheet<Designation>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                child: Text(
                  designations.isEmpty
                      ? 'No designations yet'
                      : again != null
                      ? 'Add ${again.name} again as'
                      : 'Add someone as',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
              ),
              if (designations.isEmpty && widget.isDirector)
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 24, 8),
                  child: Text(
                    'First create a designation, such as Supervisor or '
                    'Accountant, with what it can do: Settings, then '
                    'Personnel.',
                  ),
                ),
              for (final d in designations)
                ListTile(
                  leading: const Icon(Icons.work_outline),
                  title: Text(d.name),
                  subtitle: Text(designationSummary(d)),
                  onTap: () => Navigator.pop(context, d),
                ),
              if (widget.isDirector)
                ListTile(
                  leading: const Icon(Icons.settings_outlined),
                  title: Text(
                    designations.isEmpty
                        ? 'Open Personnel'
                        : 'Another designation…',
                  ),
                  subtitle: const Text('Settings → Personnel'),
                  onTap: () {
                    Navigator.pop(context);
                    _openPersonnel();
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
    if (picked == null || !mounted) return;
    _open(data, picked, again: again);
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<Company>(
      stream: _company,
      builder: (context, companySnap) => StreamBuilder<List<Team>>(
        stream: _teams,
        builder: (context, teamsSnap) => StreamBuilder<List<AppUser>>(
          stream: _people,
          builder: (context, peopleSnap) => StreamBuilder<List<Designation>>(
            stream: _designations,
            builder: (context, designationsSnap) =>
                StreamBuilder<List<DeletedPerson>>(
                  stream: _deleted,
                  builder: (context, deletedSnap) {
                    final loading = loadStateFor([
                      companySnap,
                      teamsSnap,
                      peopleSnap,
                      designationsSnap,
                    ]);
                    final data = loading != null
                        ? null
                        : _Data(
                            owner: companySnap.data!.ownerPhone,
                            teams: teamsSnap.data!,
                            everyone: peopleSnap.data!,
                            designations: designationsSnap.data!,
                            deleted: deletedSnap.data ?? const [],
                          );
                    return Scaffold(
                      backgroundColor: Colors.transparent,
                      floatingActionButton: data == null || !widget.canEdit
                          ? null
                          : FloatingActionButton.extended(
                              heroTag: null,
                              onPressed: () => _add(data),
                              icon: const Icon(Icons.person_add_alt_1_outlined),
                              label: const Text('Add'),
                            ),
                      body: loading ?? _buildList(data!),
                    );
                  },
                ),
          ),
        ),
      ),
    );
  }

  /// [person]'s designation, or for someone from before designations, one
  /// with their access.
  Designation _designationOf(AppUser person, _Data data) {
    final names = namesOf(context);
    return data.designations
            .where((d) => d.id == person.designationId)
            .firstOrNull ??
        data.designations.where((d) => d.access == person.role).firstOrNull ??
        Designation(
          id: person.role == UserRole.accountant
              ? Designation.accountantId
              : Designation.supervisorId,
          name: person.role == UserRole.accountant
              ? names.accountant.title
              : person.role == UserRole.director
              ? names.director.title
              : names.supervisor.title,
          access: person.role,
          perms: person.perms,
        );
  }

  Widget _buildList(_Data data) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final owner = data.everyone.where((p) => p.phone == data.owner).firstOrNull;
    if (data.people.isEmpty && data.deleted.isEmpty) {
      return EmptyState(
        icon: Icons.badge_outlined,
        title: 'No one added yet',
        message: data.designations.isEmpty
            ? 'First create designations such as Supervisor or Accountant in '
                  'Settings, then Personnel. Then add people here by their '
                  'mobile number. They log in with it.'
            : 'Add people by their mobile number, under a designation. They '
                  'log in with it.',
      );
    }
    final teamNames = {for (final t in data.teams) t.id: t.name};
    String teamsOf(AppUser person) {
      final names = [for (final id in person.teamIds) ?teamNames[id]];
      return names.isEmpty ? 'No teams' : names.join(', ');
    }

    // Each designation's people, active first; deactivated ones stay listed
    // so they can be turned back on.
    final groups = <String, (Designation, List<AppUser>)>{};
    for (final person in data.people) {
      final d = _designationOf(person, data);
      (groups[d.id] ??= (d, <AppUser>[])).$2.add(person);
    }
    final sorted = groups.values.toList()
      ..sort((a, b) => Designation.compareByName(a.$1, b.$1));

    Widget heading(String text, [String? detail]) => Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 0),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.baseline,
        textBaseline: TextBaseline.alphabetic,
        children: [
          Text(text, style: theme.textTheme.titleMedium),
          if (detail != null) ...[
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                detail,
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ),
          ],
        ],
      ),
    );
    final items = <Widget>[
      if (owner != null) ...[
        heading(namesOf(context).director.title),
        _PersonCard(person: owner, detail: 'Set up the company', onTap: null),
      ],
      for (final (designation, people) in sorted) ...[
        heading(designation.name, designationSummary(designation)),
        for (final person in [
          ...people.where((m) => m.active),
          ...people.where((m) => !m.active),
        ])
          _PersonCard(
            person: person,
            detail: designation.access == UserRole.supervisor
                ? teamsOf(person)
                : designationSummary(designation),
            onTap: _canOpen(person)
                ? () => _open(data, designation, person: person)
                : null,
          ),
      ],
      if (data.deleted.isNotEmpty) ...[
        heading(
          'Deleted',
          widget.canEdit
              ? 'Their past entries are kept. Tap to add again.'
              : 'Their past entries are kept.',
        ),
        for (final gone in data.deleted)
          Card(
            child: ListTile(
              onTap: widget.canEdit ? () => _add(data, again: gone) : null,
              leading: Icon(
                Icons.person_off_outlined,
                color: theme.colorScheme.error,
              ),
              title: Text(
                '${gone.name} (deleted)',
                style: TextStyle(color: theme.colorScheme.error),
              ),
              subtitle: Text(PhoneNumber.format(gone.phone)),
              trailing: widget.canEdit
                  ? const Icon(Icons.person_add_alt_1_outlined)
                  : null,
            ),
          ),
      ],
    ];
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      itemCount: items.length,
      separatorBuilder: (_, _) => const SizedBox(height: 8),
      itemBuilder: (_, i) => items[i],
    );
  }
}

class _Data {
  _Data({
    required this.owner,
    required this.teams,
    required this.everyone,
    required this.designations,
    required this.deleted,
  });

  final String owner;

  /// People deleted from the company, sorted by name.
  final List<DeletedPerson> deleted;
  final List<Team> teams;

  /// Everyone, the director who set up the company too.
  final List<AppUser> everyone;
  final List<Designation> designations;

  /// Everyone the People tab can change.
  late final people = [
    for (final p in everyone)
      if (p.phone != owner) p,
  ];
}

/// One person: name, number and [detail].
class _PersonCard extends StatelessWidget {
  const _PersonCard({
    required this.person,
    required this.detail,
    required this.onTap,
  });

  final AppUser person;
  final String detail;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Card(
      child: ListTile(
        onTap: onTap,
        leading: PersonAvatar(
          name: person.name,
          photo: person.photo,
          dimmed: !person.active,
          enlargeOnTap: false,
        ),
        title: Text(
          person.name,
          style: person.active ? null : TextStyle(color: muted),
        ),
        subtitle: Text('${PhoneNumber.format(person.phone)} · $detail'),
        trailing: !person.active
            ? const Chip(
                label: Text('Inactive'),
                visualDensity: VisualDensity.compact,
              )
            : onTap == null
            ? null
            : const Icon(Icons.chevron_right),
      ),
    );
  }
}
