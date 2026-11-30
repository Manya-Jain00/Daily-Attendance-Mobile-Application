import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/models/app_user.dart';
import '../../core/models/designation.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/error_banner.dart';
import '../../shared/widgets/load_state.dart';

/// Settings → Personnel: the kinds of people who log in (designations), each
/// with an access and whether they see pay. People are then added under a
/// designation on the People tab.
class PersonnelPage extends StatefulWidget {
  const PersonnelPage({super.key, required this.repository});

  final CompanyRepository repository;

  @override
  State<PersonnelPage> createState() => _PersonnelPageState();
}

class _PersonnelPageState extends State<PersonnelPage> {
  late final _designations = widget.repository.watchDesignations();
  late final _people = widget.repository.watchPeople();

  void _open(List<Designation> all, [Designation? designation]) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DesignationFormPage(
          repository: widget.repository,
          all: all,
          designation: designation,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const BrandAppBar(title: 'Personnel'),
      body: StreamBuilder<List<Designation>>(
        stream: _designations,
        builder: (context, designationsSnap) => StreamBuilder<List<AppUser>>(
          stream: _people,
          builder: (context, peopleSnap) {
            final loading = loadStateFor([designationsSnap, peopleSnap]);
            if (loading != null) return loading;
            final designations = designationsSnap.data!;
            final people = peopleSnap.data!;
            return Scaffold(
              backgroundColor: Colors.transparent,
              floatingActionButton: FloatingActionButton.extended(
                heroTag: null,
                onPressed: () => _open(designations),
                icon: const Icon(Icons.add),
                label: const Text('Add designation'),
              ),
              body: _buildList(designations, people),
            );
          },
        ),
      ),
    );
  }

  Widget _buildList(List<Designation> designations, List<AppUser> people) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final intro = Text(
      'A designation is a kind of person who logs in, such as Supervisor, '
      'Accountant or HR, with what they can do. Then add the people '
      'themselves on the People tab: several people can share one.',
      style: theme.textTheme.bodyMedium?.copyWith(color: muted),
    );
    if (designations.isEmpty) {
      return ListView(
        padding: const EdgeInsets.all(16),
        children: [
          intro,
          const SizedBox(
            height: 320,
            child: EmptyState(
              icon: Icons.work_outline,
              title: 'No designations yet',
              message:
                  'Add one, e.g. "Supervisor" with Supervisor access, or '
                  '"Accountant" with View only access.',
            ),
          ),
        ],
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 96),
      children: [
        intro,
        const SizedBox(height: 8),
        for (final d in designations)
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              onTap: () => _open(designations, d),
              leading: Icon(_accessIcon(d.access)),
              title: Text(d.name),
              subtitle: Text(
                [
                  designationSummary(d),
                  _peopleCount(
                    people.where((p) => p.designationId == d.id).length,
                  ),
                ].join(' · '),
              ),
              trailing: const Icon(Icons.chevron_right),
            ),
          ),
      ],
    );
  }
}

String _peopleCount(int n) => n == 1 ? '1 person' : '$n people';

IconData _accessIcon(UserRole access) => switch (access) {
  UserRole.director => Icons.workspace_premium_outlined,
  UserRole.accountant => Icons.visibility_outlined,
  UserRole.supervisor => Icons.badge_outlined,
};

/// Adds a designation, or changes or deletes one.
class DesignationFormPage extends StatefulWidget {
  const DesignationFormPage({
    super.key,
    required this.repository,
    required this.all,
    this.designation,
  });

  final CompanyRepository repository;

  /// Every designation, to stop two with the same name.
  final List<Designation> all;

  /// The one being changed, or null when adding.
  final Designation? designation;

  @override
  State<DesignationFormPage> createState() => _DesignationFormPageState();
}

class _DesignationFormPageState extends State<DesignationFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final _nameController = TextEditingController(
    text: widget.designation?.name,
  );
  late UserRole _access = widget.designation?.access ?? UserRole.supervisor;
  late bool _canSeePay = widget.designation?.canSeePay ?? false;
  bool _busy = false;
  String? _error;

  bool get _adding => widget.designation == null;

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  String? _validateName(String? value) {
    final name = (value ?? '').trim();
    if (name.isEmpty) return 'Enter the designation, e.g. Supervisor';
    if (name.length > Designation.maxNameLength) {
      return 'Keep it under ${Designation.maxNameLength} characters';
    }
    final taken = widget.all.any(
      (d) =>
          d.id != widget.designation?.id &&
          d.name.toLowerCase() == name.toLowerCase(),
    );
    return taken ? 'There is already a designation with this name' : null;
  }

  Future<void> _save() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final name = _nameController.text.trim();
    final canSeePay = _access == UserRole.director || _canSeePay;
    final old = widget.designation;
    if (old != null &&
        old.name == name &&
        old.access == _access &&
        old.canSeePay == canSeePay) {
      Navigator.pop(context);
      return;
    }
    if (old != null &&
        old.access == UserRole.supervisor &&
        _access != UserRole.supervisor &&
        !await _confirm(
          'Change ${old.name} access?',
          'Everyone with this designation loses their teams and stops '
              'marking attendance.',
          'Change',
        )) {
      return;
    }
    await _run(
      () => old == null
          ? widget.repository.addDesignation(
              name: name,
              access: _access,
              canSeePay: canSeePay,
            )
          : widget.repository.updateDesignation(
              old.copyWith(name: name, access: _access, canSeePay: canSeePay),
            ),
      old == null ? '$name added' : 'Saved',
    );
  }

  Future<void> _delete() async {
    final d = widget.designation!;
    if (!await _confirm(
      'Delete ${d.name}?',
      'Only a designation nobody has can be deleted.',
      'Delete',
    )) {
      return;
    }
    await _run(
      () => widget.repository.deleteDesignation(d.id),
      '${d.name} deleted',
    );
  }

  Future<bool> _confirm(String title, String message, String action) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    );
    return sure == true;
  }

  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      showMessage(context, done);
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final director = _access == UserRole.director;
    return Scaffold(
      appBar: BrandAppBar(
        title: _adding ? 'Add designation' : 'Edit designation',
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            TextFormField(
              controller: _nameController,
              enabled: !_busy,
              autofocus: _adding,
              maxLength: Designation.maxNameLength,
              textCapitalization: TextCapitalization.words,
              validator: _validateName,
              decoration: const InputDecoration(
                labelText: 'Designation',
                hintText: 'e.g. Supervisor, Accountant, HR',
                counterText: '',
                prefixIcon: Icon(Icons.work_outline),
              ),
            ),
            const SizedBox(height: 24),
            Text('Access', style: theme.textTheme.titleMedium),
            const SizedBox(height: 4),
            RadioGroup<UserRole>(
              groupValue: _access,
              onChanged: (v) {
                if (!_busy && v != null) setState(() => _access = v);
              },
              child: Card(
                margin: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final access in const [
                      UserRole.director,
                      UserRole.accountant,
                      UserRole.supervisor,
                    ])
                      RadioListTile<UserRole>(
                        value: access,
                        title: Text(accessLabel(access)),
                        subtitle: Text(accessDescription(access)),
                      ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 16),
            Card(
              margin: EdgeInsets.zero,
              child: SwitchListTile(
                title: const Text('Can see pay'),
                subtitle: Text(
                  director
                      ? 'Always on for Same as director.'
                      : _access == UserRole.supervisor
                      ? "Daily rates, and Dihadi and pay for their own teams' "
                            'people in a Reports tab.'
                      : 'Daily rates and pay in the reports and the Excel '
                            'file.',
                ),
                value: director || _canSeePay,
                onChanged: _busy || director
                    ? null
                    : (v) => setState(() => _canSeePay = v),
              ),
            ),
            if (!_adding) ...[
              const SizedBox(height: 12),
              Text(
                'Changes apply to everyone with this designation.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
              ),
            ],
            const SizedBox(height: 24),
            if (_error != null) ...[
              ErrorBanner(message: _error!),
              const SizedBox(height: 16),
            ],
            FilledButton(
              onPressed: _busy ? null : _save,
              child: _busy
                  ? const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    )
                  : Text(_adding ? 'Add designation' : 'Save changes'),
            ),
            if (!_adding) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _delete,
                icon: const Icon(Icons.delete_outline),
                label: const Text('Delete designation'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
