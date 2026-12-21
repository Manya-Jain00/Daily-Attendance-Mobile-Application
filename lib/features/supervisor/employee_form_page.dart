import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/pay_period.dart';
import '../../core/models/worker_ids.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/error_banner.dart';
import '../../shared/widgets/person_avatar.dart';
import '../auth/form_validators.dart';
import 'employees_page.dart';
import '../../shared/widgets/role_names_scope.dart';

/// The director adds a new employee to a team's monthly list, or to no team
/// (Phase 17) (Emp ID, name, designation, daily rate), or edits one (name, designation, daily rate,
/// active). The Emp ID can't be changed later. The daily rate is kept apart
/// from the employee record, so supervisors never see it.
///
/// A supervisor only views an employee's details here, and can put them on
/// or take them off their team's list.
///
/// The director can also delete an employee (kept for their past attendance,
/// shown in red) and restore someone deleted.
class EmployeeFormPage extends StatefulWidget {
  const EmployeeFormPage({
    super.key,
    required this.repository,
    required this.list,
    required this.allEmployees,
    this.employee,
    this.teamNames = const [],
  });

  final EmployeeRepository repository;

  /// The team and month on screen. A new employee goes on this list unless
  /// "No team" is chosen.
  final TeamList list;

  /// Everyone in the company, to catch a taken Emp ID before asking the
  /// server (which checks again).
  final List<Employee> allEmployees;

  /// The employee being edited, or null when adding one.
  final Employee? employee;

  /// The teams [employee] is on in the list's month, to show next to "Put
  /// on … list".
  final List<String> teamNames;

  @override
  State<EmployeeFormPage> createState() => _EmployeeFormPageState();
}

class _EmployeeFormPageState extends State<EmployeeFormPage> {
  final _formKey = GlobalKey<FormState>();
  final _empIdController = TextEditingController();
  late final _nameController = TextEditingController(
    text: widget.employee?.name,
  );
  late final _designationController = TextEditingController(
    text: widget.employee?.designation,
  );
  late final _phoneController = TextEditingController(
    text: WorkerPhone.format(widget.employee?.phone ?? ''),
  );
  final _aadhaarController = TextEditingController();

  /// The full Aadhaar number saved before this page opened.
  String? _savedAadhaar;

  /// False until the saved Aadhaar number has been read. Only read by those
  /// who edit workers; everyone else sees it masked.
  late bool _aadhaarLoaded =
      _adding || !_canEdit || widget.employee?.aadhaarLast4 == null;
  late bool _active = widget.employee?.active ?? true;
  late Uint8List? _photo = widget.employee?.photo;
  final _rateController = TextEditingController();

  /// The rate saved before this page opened.
  double? _savedRate;

  /// False until the saved rate has been read (editing someone). Everyone
  /// sees rates.
  late bool _rateLoaded = _adding;

  bool _busy = false;
  String? _error;

  /// Adding: put them on [EmployeeFormPage.list] (the default), or on no
  /// team's list.
  bool _toList = true;

  bool get _adding => widget.employee == null;

  bool get _isDeleted => widget.employee?.deleted ?? false;

  bool _can(Perm perm) => widget.repository.can(perm);

  /// Details and photo: director access, and Custom access with
  /// [Perm.employeesEdit]. Someone deleted is restored first, then changed.
  bool get _canEdit => _can(Perm.employeesEdit) && !_isDeleted;

  /// The daily rate ([Perm.ratesEdit]); when adding, only with
  /// [_canEdit] too.
  bool get _canEditRate =>
      _can(Perm.ratesEdit) && !_isDeleted && (!_adding || _canEdit);

  /// The Active switch ([Perm.employeesDeactivate]).
  bool get _canDeactivate =>
      _can(Perm.employeesDeactivate) && !_isDeleted && !_adding;

  /// Delete and restore ([Perm.employeesDelete]).
  bool get _canDelete => _can(Perm.employeesDelete);

  /// Anything on the form can be saved.
  bool get _canSave => _canEdit || _canEditRate || _canDeactivate;

  /// Taking someone off a list: supervisors (their own teams) and anyone
  /// who adds employees.
  bool get _changesLists =>
      !widget.repository.isAccountant || _can(Perm.employeesEdit);

  @override
  void initState() {
    super.initState();
    if (!_rateLoaded) _loadRate();
    if (!_aadhaarLoaded) _loadAadhaar();
  }

  Future<void> _loadAadhaar() async {
    String? number;
    try {
      number = await widget.repository.readAadhaar(widget.employee!.empId);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    setState(() {
      _savedAadhaar = number;
      if (number != null) _aadhaarController.text = Aadhaar.format(number);
      _aadhaarLoaded = true;
    });
  }

  /// The Aadhaar number typed (12 digits), or null when the field is empty.
  String? get _typedAadhaar {
    final digits = Aadhaar.digitsOf(_aadhaarController.text);
    return digits.isEmpty ? null : digits;
  }

  Future<void> _loadRate() async {
    final empId = widget.employee!.empId;
    double? rate;
    try {
      rate = (await widget.repository.watchRates().first)[empId];
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
      return;
    }
    if (!mounted) return;
    setState(() {
      _savedRate = rate;
      if (rate != null) _rateController.text = rateText(rate);
      _rateLoaded = true;
    });
  }

  /// The rate typed, or null when the field is empty.
  double? get _typedRate {
    final text = _rateController.text.trim();
    return text.isEmpty ? null : double.tryParse(text);
  }

  @override
  void dispose() {
    _rateController.dispose();
    _phoneController.dispose();
    _aadhaarController.dispose();
    _empIdController.dispose();
    _nameController.dispose();
    _designationController.dispose();
    super.dispose();
  }

  String? _validateEmpId(String? value) {
    final id = Employee.normalizeEmpId(value ?? '');
    if (id.isEmpty) return 'Enter the Emp ID';
    if (!Employee.isValidEmpId(id)) {
      return 'Use up to ${Employee.maxEmpIdLength} letters, numbers or '
          'dashes, e.g. EMP-014';
    }
    for (final e in widget.allEmployees) {
      if (e.empId == id) {
        return 'Already used by ${e.name}. To put them on this list, use '
            '"From another team"';
      }
    }
    return null;
  }

  String? _validateDesignation(String? value) =>
      (value ?? '').trim().length > 100 ? 'Keep it under 100 characters' : null;

  Future<void> _save() async {
    if (_busy || !_canSave || !_formKey.currentState!.validate()) return;
    FocusScope.of(context).unfocus();
    final employee = widget.employee;
    final name = _nameController.text.trim();
    final designation = _designationController.text.trim();

    final photo = _photo;
    final photoChanged = !listEquals(photo, employee?.photo);
    final rate = _typedRate;
    final rateChanged = _canEditRate && _rateLoaded && rate != _savedRate;
    final phone = WorkerPhone.digitsOf(_phoneController.text);
    final aadhaar = _typedAadhaar;
    final aadhaarChanged =
        _canEdit && _aadhaarLoaded && aadhaar != _savedAadhaar;
    if (employee != null) {
      final detailsChanged =
          name != employee.name ||
          designation != employee.designation ||
          phone != employee.phone ||
          _active != employee.active;
      if (!detailsChanged && !photoChanged && !rateChanged && !aadhaarChanged) {
        Navigator.pop(context);
        return;
      }
      if (employee.active && !_active && !await _confirmDeactivate()) return;
      if (rateChanged &&
          _savedRate != null &&
          !await _confirmRate(employee.empId)) {
        return;
      }
    }

    await _run(() async {
      final repo = widget.repository;
      if (employee == null) {
        final empId = Employee.normalizeEmpId(_empIdController.text);
        await repo.addEmployee(
          empId: empId,
          name: name,
          designation: designation,
          teamId: _toList ? widget.list.team.id : null,
          month: _toList ? widget.list.month : null,
          listEmpIds: widget.list.empIds,
          phone: phone,
        );
        if (photo != null) await repo.setEmployeePhoto(empId, photo);
        if (aadhaar != null) await repo.setAadhaar(empId, aadhaar);
        if (rate != null && _canEditRate) await repo.setRate(empId, rate);
      } else {
        if (name != employee.name ||
            designation != employee.designation ||
            phone != employee.phone ||
            _active != employee.active) {
          await repo.updateEmployee(
            employee.empId,
            name: name,
            designation: designation,
            phone: phone,
            active: _active,
          );
        }
        if (aadhaarChanged) await repo.setAadhaar(employee.empId, aadhaar);
        if (photoChanged) await repo.setEmployeePhoto(employee.empId, photo);
        if (rateChanged) await repo.setRate(employee.empId, rate);
      }
    }, employee == null ? '$name added' : 'Saved');
  }

  /// Puts someone already in the company on the list on screen (e.g. found
  /// with "No team" on the Employees tab).
  Future<void> _addToList() async {
    final employee = widget.employee!;
    final list = widget.list;
    await _run(
      () => widget.repository.saveRoster(list.team.id, list.month, [
        ...list.empIds,
        employee.empId,
      ]),
      '${employee.name} added to ${list.team.name}',
    );
  }

  Future<void> _removeFromList() async {
    final employee = widget.employee!;
    final list = widget.list;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Take ${employee.name} off ${list.team.name}?'),
        content: Text(
          "They won't be on ${list.team.name}'s attendance sheet from "
          '${list.month.label} on. Their past attendance is kept.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Take off'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(
      () => widget.repository.saveRoster(list.team.id, list.month, [
        for (final id in list.empIds)
          if (id != employee.empId) id,
      ]),
      '${employee.name} taken off ${list.team.name}',
    );
  }

  /// Runs a save, then closes the page with [done], or shows the error.
  Future<void> _run(Future<void> Function() action, String done) async {
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done)));
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) setState(() => _error = e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _delete() async {
    final employee = widget.employee!;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete ${employee.name}?'),
        content: Text(
          "They come off every team's list and won't appear on any "
          'attendance sheet. Their past attendance and pay are kept, with '
          'their name in red, and you can restore them later. '
          'Emp ID ${employee.empId} stays theirs.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              minimumSize: const Size(64, 40),
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    await _run(
      () => widget.repository.deleteEmployee(employee.empId),
      '${employee.name} deleted',
    );
  }

  /// Restores someone deleted, and puts them on the list on screen when it
  /// can still be changed.
  Future<void> _restore() async {
    final employee = widget.employee!;
    final list = widget.list;
    final toList = list.editable && !list.contains(employee.empId);
    await _run(
      () => widget.repository.restoreEmployee(
        employee.empId,
        teamId: toList ? list.team.id : null,
        month: toList ? list.month : null,
        listEmpIds: list.empIds,
      ),
      toList
          ? '${employee.name} restored to ${list.team.name}'
          : '${employee.name} restored',
    );
  }

  /// A period that is over but not locked is still paid at the current rate
  /// (Phase 25), so a raise should wait until it is locked.
  Future<bool> _confirmRate(String empId) async {
    final List<String> open;
    try {
      final repo = widget.repository;
      final saved = await repo
          .watchPayPeriods(firstTrackedPeriod.from, Day.today())
          .first;
      final since = await repo.watchCompanySince().first;
      open = [
        for (final p in periodsToLock(saved, companySince: since))
          // Unlocked again: it keeps the rate saved with it.
          if (saved[payPeriodKey(p.from)]?.workers[empId]?.rate == null)
            payPeriodName(p),
      ];
    } on DataFailure {
      // Only a warning: without it the rate can still be saved.
      return mounted;
    }
    if (!mounted) return false;
    if (open.isEmpty) return true;
    final one = open.length == 1;
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Change the daily rate?'),
        content: Text(
          '${open.join(', ')} ${one ? "isn't" : "aren't"} locked. '
          '${one ? 'Its' : 'Their'} pay will change too. For a raise from '
          'now on, lock ${one ? 'it' : 'them'} first '
          '(Reports, then Pay periods).',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Change anyway'),
          ),
        ],
      ),
    );
    return sure == true && mounted;
  }

  Future<bool> _confirmDeactivate() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Deactivate ${widget.employee!.name}?'),
        content: const Text(
          "Use this for someone who has left the company. They won't appear "
          'on any attendance sheet. Their past attendance is kept, and you '
          'can turn them back on at any time.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(minimumSize: const Size(64, 40)),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Deactivate'),
          ),
        ],
      ),
    );
    return sure == true;
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final employee = widget.employee;
    final list = widget.list;
    final canRemove =
        employee != null &&
        !_isDeleted &&
        list.editable &&
        _changesLists &&
        list.contains(employee.empId);
    final canAddToList =
        employee != null &&
        !_isDeleted &&
        employee.active &&
        list.editable &&
        _changesLists &&
        !list.contains(employee.empId);
    final canEdit = _canEdit;
    final canEditRate = _canEditRate;
    return Scaffold(
      appBar: BrandAppBar(
        title: _adding
            ? 'Add ${namesOf(context).employee.word}'
            : canEdit
            ? 'Edit ${namesOf(context).employee.word}'
            : namesOf(context).employee.title,
      ),
      body: Form(
        key: _formKey,
        child: ListView(
          padding: const EdgeInsets.all(24),
          children: [
            if (canEdit || _photo != null) ...[
              PhotoField(
                name: _nameController.text,
                photo: _photo,
                onChanged: canEdit && !_busy
                    ? (photo) => setState(() => _photo = photo)
                    : null,
                hint:
                    'A photo helps ${namesOf(context).supervisor.words} who cannot read names.',
              ),
              const SizedBox(height: 16),
            ],
            if (employee == null) ...[
              Text('Team', style: theme.textTheme.titleSmall),
              const SizedBox(height: 8),
              SegmentedButton<bool>(
                segments: [
                  ButtonSegment(
                    value: true,
                    label: Text(list.team.name),
                    icon: const Icon(Icons.groups_outlined),
                  ),
                  const ButtonSegment(
                    value: false,
                    label: Text('No team'),
                    icon: Icon(Icons.person_off_outlined),
                  ),
                ],
                selected: {_toList},
                onSelectionChanged: _busy
                    ? null
                    : (v) => setState(() => _toList = v.single),
              ),
              const SizedBox(height: 8),
              Text(
                _toList
                    ? "Goes on ${list.team.name}'s list from "
                          '${list.month.label}.'
                    : "On no team's list, so on no attendance sheet until "
                          "they're put on a team or borrowed for the day. "
                          'Find them with No team on the '
                          '${namesOf(context).employee.titles} tab.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _empIdController,
                enabled: !_busy,
                autofocus: true,
                autocorrect: false,
                enableSuggestions: false,
                textCapitalization: TextCapitalization.characters,
                textInputAction: TextInputAction.next,
                maxLength: Employee.maxEmpIdLength,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp('[A-Za-z0-9-]')),
                ],
                validator: _validateEmpId,
                decoration: const InputDecoration(
                  labelText: 'Emp ID',
                  helperText: "e.g. EMP-014. Can't be changed later",
                  prefixIcon: Icon(Icons.tag),
                ),
              ),
            ] else
              Card(
                margin: const EdgeInsets.only(bottom: 16),
                child: ListTile(
                  leading: const Icon(Icons.tag),
                  title: Text(employee.empId),
                  subtitle: const Text('Emp ID'),
                ),
              ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _nameController,
              enabled: !_busy,
              readOnly: !canEdit,
              textCapitalization: TextCapitalization.words,
              textInputAction: TextInputAction.next,
              validator: validateName(
                "Enter the ${namesOf(context).employee.word}'s name",
              ),
              decoration: const InputDecoration(
                labelText: 'Name',
                prefixIcon: Icon(Icons.person_outline),
              ),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _designationController,
              enabled: !_busy,
              readOnly: !canEdit,
              textCapitalization: TextCapitalization.words,
              textInputAction: canEdit
                  ? TextInputAction.next
                  : TextInputAction.done,
              validator: _validateDesignation,
              decoration: InputDecoration(
                labelText: canEdit ? 'Designation (optional)' : 'Designation',
                hintText: canEdit ? 'e.g. Accountant' : null,
                prefixIcon: Icon(Icons.work_outline),
              ),
            ),
            if (canEdit || (employee?.phone.isNotEmpty ?? false)) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _phoneController,
                enabled: !_busy,
                readOnly: !canEdit,
                keyboardType: TextInputType.phone,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9+\s-]')),
                  LengthLimitingTextInputFormatter(16),
                ],
                validator: WorkerPhone.problem,
                decoration: InputDecoration(
                  labelText: canEdit
                      ? 'Phone number (optional)'
                      : 'Phone number',
                  hintText: canEdit ? '10 digits, e.g. 98765 43210' : null,
                  prefixIcon: const Icon(Icons.phone_outlined),
                ),
              ),
            ],
            if (canEdit) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _aadhaarController,
                enabled: !_busy && _aadhaarLoaded,
                keyboardType: TextInputType.number,
                textInputAction: TextInputAction.next,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9\s]')),
                  LengthLimitingTextInputFormatter(14),
                ],
                validator: Aadhaar.problem,
                decoration: InputDecoration(
                  labelText: 'Aadhaar number (optional)',
                  hintText: '12 digits',
                  helperText:
                      'Shown in full only to the '
                      '${namesOf(context).director.word} and those who edit '
                      '${namesOf(context).employee.words}; others see '
                      'XXXX XXXX and the last 4 digits. Not in the Excel file.',
                  helperMaxLines: 3,
                  prefixIcon: const Icon(Icons.badge_outlined),
                  suffixIcon: _aadhaarLoaded
                      ? null
                      : const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                ),
              ),
            ] else if (employee?.aadhaarLast4 case final last4?) ...[
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: Text(Aadhaar.masked(last4)),
                  subtitle: const Text('Aadhaar number'),
                ),
              ),
            ],
            if (canEditRate || employee != null) ...[
              const SizedBox(height: 16),
              TextFormField(
                controller: _rateController,
                enabled: !_busy && _rateLoaded,
                readOnly: !canEditRate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                textInputAction: TextInputAction.done,
                inputFormatters: [
                  FilteringTextInputFormatter.allow(RegExp(r'[0-9.]')),
                ],
                validator: validateRate,
                onFieldSubmitted: (_) => _save(),
                decoration: InputDecoration(
                  labelText: canEditRate
                      ? 'Daily rate (₹) (optional)'
                      : 'Daily rate (₹)',
                  hintText: canEditRate ? 'e.g. 550' : 'Not set',
                  helperText: 'Pay for 1 Dihadi (8 hours).',
                  helperMaxLines: 2,
                  prefixIcon: const Icon(Icons.currency_rupee),
                  suffixIcon: _rateLoaded
                      ? null
                      : const Padding(
                          padding: EdgeInsets.all(14),
                          child: SizedBox.square(
                            dimension: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                ),
              ),
            ],
            if (_canDeactivate) ...[
              const SizedBox(height: 16),
              Card(
                margin: EdgeInsets.zero,
                child: SwitchListTile(
                  title: const Text('Active'),
                  subtitle: const Text(
                    'Turn off for someone who has left the company. Their '
                    'past attendance is kept.',
                  ),
                  value: _active,
                  onChanged: _busy ? null : (v) => setState(() => _active = v),
                ),
              ),
            ],
            if (_isDeleted) ...[
              const SizedBox(height: 16),
              Text(
                'Deleted. Their past attendance and pay are kept, with their '
                'name in red.',
                style: theme.textTheme.bodyMedium?.copyWith(
                  color: theme.colorScheme.error,
                ),
              ),
            ] else if (employee != null && !_canSave) ...[
              const SizedBox(height: 16),
              Text(
                [
                  if (!employee.active) 'Inactive: has left the company.',
                  'Only the ${namesOf(context).director.word}, and those '
                      'they allow, can change these details or deactivate '
                      '${namesOf(context).employee.aWord}.',
                ].join(' '),
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            const SizedBox(height: 24),
            if (_error != null) ...[
              ErrorBanner(message: _error!),
              const SizedBox(height: 16),
            ],
            if (_canSave)
              FilledButton(
                onPressed: _busy ? null : _save,
                child: _busy
                    ? SizedBox.square(
                        dimension: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.5,
                          color: theme.colorScheme.onPrimary,
                        ),
                      )
                    : Text(
                        _adding
                            ? 'Add ${namesOf(context).employee.word}'
                            : 'Save changes',
                      ),
              ),
            if (_isDeleted && _canDelete)
              FilledButton.icon(
                onPressed: _busy ? null : _restore,
                icon: const Icon(Icons.restore),
                label: Text(
                  list.editable && !list.contains(employee!.empId)
                      ? 'Restore to ${list.team.name}'
                      : 'Restore',
                ),
              ),
            if (canAddToList) ...[
              const SizedBox(height: 12),
              FilledButton.tonalIcon(
                onPressed: _busy ? null : _addToList,
                icon: const Icon(Icons.group_add_outlined),
                label: Text("Put on ${list.team.name}'s list"),
              ),
              const SizedBox(height: 4),
              Text(
                [
                  'From ${list.month.label} on.',
                  if (widget.teamNames.isEmpty)
                    "Not on any team's list this month."
                  else
                    'Now in ${widget.teamNames.join(', ')}.',
                ].join(' '),
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (canRemove) ...[
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: _busy ? null : _removeFromList,
                icon: const Icon(Icons.person_remove_outlined),
                label: Text('Take off ${list.team.name} list'),
              ),
              const SizedBox(height: 4),
              Text(
                'For someone who moved to another team. From '
                '${list.month.label} on.',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (employee != null && !_isDeleted && _canDelete) ...[
              const SizedBox(height: 24),
              OutlinedButton.icon(
                onPressed: _busy ? null : _delete,
                style: OutlinedButton.styleFrom(
                  foregroundColor: theme.colorScheme.error,
                  side: BorderSide(color: theme.colorScheme.error),
                ),
                icon: const Icon(Icons.delete_outline),
                label: Text('Delete ${employee.name}'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Highest daily rate accepted (the security rules allow the same).
const maxDailyRate = 100000;

/// Checks a typed daily rate: empty (no rate), or more than 0 and at most
/// [maxDailyRate], with up to 2 decimal places.
String? validateRate(String? value) {
  final text = (value ?? '').trim();
  if (text.isEmpty) return null;
  if (!RegExp(r'^\d+(\.\d{1,2})?$').hasMatch(text)) {
    return 'Enter rupees, e.g. 550 or 612.50';
  }
  final rate = double.parse(text);
  if (rate <= 0) return 'Enter more than 0, or leave it empty';
  if (rate > maxDailyRate) return 'Enter at most ₹$maxDailyRate';
  return null;
}

/// 550.0 to "550", 612.5 to "612.50".
String rateText(double rate) =>
    rate == rate.roundToDouble() ? '${rate.round()}' : rate.toStringAsFixed(2);
