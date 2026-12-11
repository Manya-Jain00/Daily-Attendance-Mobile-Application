import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/app_user.dart';
import '../../core/models/company.dart';
import '../../core/models/designation.dart';
import '../../core/models/machine.dart';
import '../../core/phone_number.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/error_banner.dart';
import '../../shared/widgets/person_avatar.dart';
import '../auth/form_validators.dart';

/// People tab: add someone under a designation (name, mobile number, and
/// teams for Supervisor access), or edit them (name, designation, teams,
/// active). The number is their login, so it can't be changed here.
///
/// Someone can also be deleted ([canDelete]): their profile goes, so the
/// number is free again, but their past entries are kept and show their
/// name in red. Adding the number back makes them theirs again.
class PersonFormPage extends StatefulWidget {
  const PersonFormPage({
    super.key,
    required this.repository,
    required this.teams,
    required this.designations,
    required this.people,
    required this.designation,
    this.person,
    this.canEdit = true,
    this.canDeactivate = true,
    this.canDelete = false,
    this.initialName,
    this.initialPhone,
  });

  final CompanyRepository repository;
  final List<Team> teams;

  /// Every designation, to move someone to another.
  final List<Designation> designations;

  /// Everyone already added, to catch a number that's already in the
  /// company before asking the server.
  final List<AppUser> people;

  /// The designation picked when adding, or the person's own.
  final Designation designation;

  /// The person being edited, or null when adding one.
  final AppUser? person;

  /// Change their name, designation, teams and photo (Custom access needs
  /// [Perm.peopleEdit]).
  final bool canEdit;

  /// The Active switch ([Perm.peopleDeactivate] for Custom access).
  final bool canDeactivate;

  /// Offer to delete [person] (not for yourself).
  final bool canDelete;

  /// When adding someone deleted earlier: their name and number (E.164).
  final String? initialName;
  final String? initialPhone;

  @override
  State<PersonFormPage> createState() => _PersonFormPageState();
}

class _PersonFormPageState extends State<PersonFormPage> {
  final _formKey = GlobalKey<FormState>();
  late final _nameController = TextEditingController(
    text: widget.person?.name ?? widget.initialName,
  );
  late final _phoneController = TextEditingController(
    text: _localNumber(widget.initialPhone),
  );

  /// "+919876543210" as typed after the country code: "98765 43210".
  static String? _localNumber(String? phone) {
    if (phone == null) return null;
    final formatted = PhoneNumber.format(phone);
    const code = PhoneNumber.defaultCountryCode;
    return formatted.startsWith(code)
        ? formatted.substring(code.length).trim()
        : formatted;
  }

  late Designation _designation = widget.designation;

  /// Kept in the order of [PersonFormPage.teams], plus any ids the person
  /// has that this list doesn't know about, so saving never drops them.
  late final Set<String> _teamIds = {...?widget.person?.teamIds};
  late bool _active = widget.person?.active ?? true;
  late Uint8List? _photo = widget.person?.photo;

  bool _busy = false;
  String? _error;

  bool get _adding => widget.person == null;

  bool get _hasTeams => _designation.access == UserRole.supervisor;

  @override
  void dispose() {
    _nameController.dispose();
    _phoneController.dispose();
    super.dispose();
  }

  String? _validatePhone(String? value) {
    final problem = validatePhone(value);
    if (problem != null) return problem;
    final phone = PhoneNumber.normalize(value!);
    final taken = widget.people.where((m) => m.phone == phone).firstOrNull;
    if (taken == null) return null;
    return '${taken.name} already has this number';
  }

  List<String> get _orderedTeamIds => [
    if (_hasTeams) ...[
      for (final team in widget.teams)
        if (_teamIds.contains(team.id)) team.id,
      ..._teamIds.where((id) => !widget.teams.any((t) => t.id == id)),
    ],
  ];

  Future<void> _save() async {
    if (_busy || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final person = widget.person;
    final name = _nameController.text.trim();

    final photoChanged = !listEquals(_photo, person?.photo);
    final detailsChanged =
        person == null ||
        name != person.name ||
        _active != person.active ||
        _designation.id != person.designationId ||
        !setEquals(_orderedTeamIds.toSet(), person.teamIds.toSet());
    if (person != null) {
      if (!detailsChanged && !photoChanged) {
        Navigator.pop(context);
        return;
      }
      if (person.active && !_active && !await _confirmDeactivate()) return;
    }

    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      if (person == null) {
        final phone = PhoneNumber.normalize(_phoneController.text)!;
        await widget.repository.addPerson(
          name: name,
          phone: phone,
          designation: _designation,
          teamIds: _orderedTeamIds,
        );
        if (_photo case final photo?) {
          await widget.repository.setPersonPhoto(phone, photo);
        }
        if (!mounted) return;
        setState(() => _busy = false);
        await _showLoginDetails();
      } else {
        if (detailsChanged && widget.canEdit) {
          await widget.repository.updatePerson(
            person.phone,
            name: name,
            designation: _designation,
            teamIds: _orderedTeamIds,
            active: _active,
          );
        } else if (_active != person.active) {
          // Only the Active switch: all a deactivate right allows.
          await widget.repository.setPersonActive(person.phone, _active);
        }
        if (photoChanged) {
          await widget.repository.setPersonPhoto(person.phone, _photo);
        }
      }
      if (mounted) Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "Suresh still has 3 × Drill machine (M-0004). …", or null when no
  /// machines are out with [person] (Phase 18).
  Future<String?> _machinesWarning(AppUser person) async {
    final List<MachineIssue> issues;
    try {
      issues = await widget.repository.machinesWith(person.phone);
    } on DataFailure {
      return null;
    }
    if (issues.isEmpty) return null;
    final out = <String, ({String name, int count})>{};
    for (final i in issues) {
      final had = out[i.machineId]?.count ?? 0;
      out[i.machineId] = (name: i.machineName, count: had + i.out);
    }
    final ids = out.keys.toList()..sort();
    final list = [
      for (final id in ids) '${out[id]!.count} × ${out[id]!.name} ($id)',
    ];
    final what = list.length == 1
        ? list.single
        : '${list.take(list.length - 1).join(', ')} and ${list.last}';
    return '${person.name} still has $what. The machines stay listed under '
        'them until the accountant records them as returned, lost or '
        'broken.';
  }

  Future<void> _delete() async {
    final person = widget.person!;
    final theme = Theme.of(context);
    setState(() => _busy = true);
    final machines = await _machinesWarning(person);
    if (!mounted) return;
    setState(() => _busy = false);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${person.name}?'),
        content: Text(
          [
            ?machines,
            'They are logged out and ${PhoneNumber.format(person.phone)} is '
                'free again, so it can be added to this or another company. '
                'The attendance they marked is kept, with their name in red. '
                'To bring them back, add the number again.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 40),
              backgroundColor: theme.colorScheme.error,
              foregroundColor: theme.colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(machines == null ? 'Delete' : 'Delete anyway'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.repository.deletePerson(person);
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('${person.name} deleted')));
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool> _confirmDeactivate() async {
    final person = widget.person!;
    setState(() => _busy = true);
    final machines = await _machinesWarning(person);
    if (!mounted) return false;
    setState(() => _busy = false);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Deactivate ${person.name}?'),
        content: Text(
          [
            ?machines,
            "They will be logged out and can't use the app until you turn "
                'them back on. Their past attendance entries are kept.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context, true),
            child: Text(machines == null ? 'Deactivate' : 'Deactivate anyway'),
          ),
        ],
      ),
    );
    return sure == true;
  }

  /// Tells the director what to pass on: there's no password, just the
  /// number.
  Future<void> _showLoginDetails() {
    final name = _nameController.text.trim();
    final phone = PhoneNumber.format(
      PhoneNumber.normalize(_phoneController.text)!,
    );
    final message =
        'You can now use the Daily Attendance app. Log in with your mobile '
        'number $phone and the code that comes by SMS.';
    return showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: Text('${_designation.name} added'),
        content: Text(
          '$name can now log in with $phone. The app sends them a code by '
          'SMS each time they log in on a new phone.',
        ),
        actions: [
          TextButton.icon(
            onPressed: () async {
              await Clipboard.setData(ClipboardData(text: message));
              if (context.mounted) {
                ScaffoldMessenger.of(
                  context,
                ).showSnackBar(const SnackBar(content: Text('Message copied')));
              }
            },
            icon: const Icon(Icons.copy_outlined),
            label: const Text('Copy message'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context),
            child: const Text('Done'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final person = widget.person;
    final locked = _busy || !widget.canEdit;
    final designations = [
      ...widget.designations,
      if (!widget.designations.any((d) => d.id == _designation.id))
        _designation,
    ];
    return Scaffold(
      appBar: BrandAppBar(
        title: _adding ? 'Add ${_designation.name}' : 'Edit ${person!.name}',
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            PhotoField(
              name: _nameController.text,
              photo: _photo,
              onChanged: locked ? null : (p) => setState(() => _photo = p),
              hint: 'Shown on their profile. They can also add it themselves.',
            ),
            const SizedBox(height: 16),
            DropdownButtonFormField<String>(
              initialValue: _designation.id,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Designation',
                prefixIcon: Icon(Icons.work_outline),
              ),
              items: [
                for (final d in designations)
                  DropdownMenuItem(value: d.id, child: Text(d.name)),
              ],
              onChanged: locked
                  ? null
                  : (id) => setState(
                      () => _designation = designations.firstWhere(
                        (d) => d.id == id,
                      ),
                    ),
            ),
            const SizedBox(height: 8),
            Text(
              _designation.access == UserRole.accountant
                  ? '${designationSummary(_designation)}: '
                        '${permsDescription(_designation.perms)}'
                  : '${designationSummary(_designation)}. '
                        '${accessDescription(_designation.access)}',
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _nameController,
              enabled: !locked,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              validator: validateName('Enter their name'),
              decoration: const InputDecoration(
                labelText: 'Name',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 16),
            if (person == null)
              TextFormField(
                controller: _phoneController,
                enabled: !_busy,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s\-]')),
                  LengthLimitingTextInputFormatter(16),
                ],
                validator: _validatePhone,
                decoration: const InputDecoration(
                  labelText: 'Mobile number',
                  helperText: 'They log in with this number',
                  prefixText: '${PhoneNumber.defaultCountryCode} ',
                  prefixIcon: Icon(Icons.phone_android_outlined),
                ),
              )
            else
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.phone_android_outlined),
                  title: Text(PhoneNumber.format(person.phone)),
                  subtitle: const Text('Mobile number · their login'),
                ),
              ),
            if (_hasTeams) ...[
              const SizedBox(height: 24),
              Text('Teams', style: theme.textTheme.titleMedium),
              const SizedBox(height: 4),
              Text(
                widget.teams.isEmpty
                    ? 'No teams yet. Add them in the Teams tab, then come back '
                          'to assign them.'
                    : 'The teams they mark attendance for.',
                style: theme.textTheme.bodyMedium?.copyWith(color: muted),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final team in widget.teams)
                    FilterChip(
                      label: Text(team.name),
                      selected: _teamIds.contains(team.id),
                      onSelected: locked
                          ? null
                          : (on) => setState(
                              () => on
                                  ? _teamIds.add(team.id)
                                  : _teamIds.remove(team.id),
                            ),
                    ),
                ],
              ),
            ],
            if (person != null && widget.canDeactivate) ...[
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  title: const Text('Active'),
                  subtitle: const Text("Inactive people can't log in."),
                  value: _active,
                  onChanged: _busy ? null : (v) => setState(() => _active = v),
                ),
              ),
            ],
            const SizedBox(height: 24),
            if (_error != null) ...[
              ErrorBanner(message: _error!),
              const SizedBox(height: 16),
            ],
            if (widget.canEdit || widget.canDeactivate)
              FilledButton(
                onPressed: _busy ? null : _save,
                child: _busy
                    ? const SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(strokeWidth: 2.5),
                      )
                    : Text(
                        _adding ? 'Add ${_designation.name}' : 'Save changes',
                      ),
              ),
            if (person != null && widget.canDelete) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: _busy ? null : _delete,
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                  side: BorderSide(color: theme.colorScheme.error),
                ),
                icon: const Icon(Icons.delete_outline),
                label: Text('Delete ${person.name}'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
