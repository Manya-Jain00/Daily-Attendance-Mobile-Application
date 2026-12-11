import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/added_note.dart';
import '../../core/models/app_user.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/machine.dart';
import '../../core/photos/photo_picker.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../director/reports_page.dart' show moneyText;

/// Asks for a photo of a bill from the camera or the gallery. Null when
/// cancelled or it couldn't be used (the reason is shown).
Future<Uint8List?> pickBillPhoto(BuildContext context) async {
  final from = await showModalBottomSheet<PhotoFrom>(
    context: context,
    builder: (context) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined),
            title: const Text('Take photo'),
            onTap: () => Navigator.pop(context, PhotoFrom.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined),
            title: const Text('Gallery'),
            onTap: () => Navigator.pop(context, PhotoFrom.gallery),
          ),
        ],
      ),
    ),
  );
  if (from == null || !context.mounted) return null;
  final Uint8List? picked;
  try {
    picked = await PhotoPicker.instance.pickBill(from);
  } on Exception {
    if (context.mounted) {
      showMessage(
        context,
        from == PhotoFrom.camera
            ? 'The camera could not be opened. Allow it in the phone '
                  'settings, or choose from the gallery.'
            : 'The photo could not be opened.',
      );
    }
    return null;
  }
  if (picked == null || !context.mounted) return null;
  if (picked.length > PhotoPicker.maxBillBytes) {
    showMessage(context, 'That photo is too large. Try another one.');
    return null;
  }
  return picked;
}

/// A date row that opens a date picker.
class _DateTile extends StatelessWidget {
  const _DateTile({
    required this.label,
    required this.day,
    required this.first,
    required this.onChanged,
    this.enabled = true,
  });

  final String label;
  final Day day;
  final Day first;
  final ValueChanged<Day> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: const Icon(Icons.event_outlined),
    title: Text(label),
    subtitle: Text(day.longLabel),
    trailing: const Icon(Icons.edit_outlined),
    onTap: !enabled
        ? null
        : () async {
            final picked = await showDatePicker(
              context: context,
              initialDate: DateTime(day.year, day.month, day.day),
              firstDate: DateTime(first.year, first.month, first.day),
              lastDate: DateTime.now(),
              helpText: label,
            );
            if (picked != null) onChanged(Day.of(picked));
          },
  );
}

Widget _busyIcon(bool busy, IconData icon) => busy
    ? const SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      )
    : Icon(icon);

/// Before saving: what will be saved, and that it can't be changed.
Future<bool> _confirmSave(
  BuildContext context, {
  required String title,
  required List<String> lines,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(
          [
            ...lines,
            'Once saved it can\'t be changed: a mistake is written in a note.',
          ].join('\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Save'),
          ),
        ],
      ),
    ) ??
    false;

/// Adds a machine entry: name, quantity bought, purchase date, total price,
/// supplier and a photo of the bill. Pops with its new ID once saved.
class AddMachinePage extends StatefulWidget {
  const AddMachinePage({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<AddMachinePage> createState() => _AddMachinePageState();
}

class _AddMachinePageState extends State<AddMachinePage> {
  final _form = GlobalKey<FormState>();
  final _name = TextEditingController();
  final _quantity = TextEditingController(text: '1');
  final _price = TextEditingController();
  final _supplier = TextEditingController();
  Day _date = Day.today();
  Uint8List? _bill;
  bool _busy = false;

  @override
  void dispose() {
    _name.dispose();
    _quantity.dispose();
    _price.dispose();
    _supplier.dispose();
    super.dispose();
  }

  Future<void> _pickBill() async {
    final bill = await pickBillPhoto(context);
    if (bill != null && mounted) setState(() => _bill = bill);
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final name = _name.text.trim();
    final quantity = int.parse(_quantity.text.trim());
    final price = double.parse(_price.text.trim());
    final supplier = _supplier.text.trim();
    final sure = await _confirmSave(
      context,
      title: 'Save $quantity × $name?',
      lines: [
        'Bought on ${_date.longLabel} for ${moneyText(price)}'
            '${quantity > 1 ? ' (${moneyText(price / quantity)} each)' : ''}'
            '${supplier.isEmpty ? '' : ' from $supplier'}.',
        _bill == null
            ? 'No bill photo (it can be added later).'
            : 'With the bill\'s photo.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      final id = await widget.repository.addMachine(
        name: name,
        quantity: quantity,
        purchaseDate: _date,
        totalPrice: price,
        supplier: supplier,
        bill: _bill,
      );
      if (mounted) Navigator.pop(context, id);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bill = _bill;
    return Scaffold(
      appBar: const BrandAppBar(title: 'Add machine'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              'The app gives it the next ID (M-0001, M-0002, …).',
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              maxLength: Machine.maxName,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Machine',
                hintText: 'e.g. Drill machine',
              ),
              validator: (v) =>
                  (v ?? '').trim().isEmpty ? 'Type what was bought' : null,
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _quantity,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: 'Quantity bought'),
              validator: (v) {
                final n = int.tryParse((v ?? '').trim());
                if (n == null || n < 1) return 'How many: 1 or more';
                if (n > Machine.maxQuantity) {
                  return 'At most ${Machine.maxQuantity}';
                }
                return null;
              },
            ),
            const SizedBox(height: 8),
            _DateTile(
              label: 'Purchase date',
              day: _date,
              first: Day(2000, 1, 1),
              enabled: !_busy,
              onChanged: (d) => setState(() => _date = d),
            ),
            TextFormField(
              controller: _price,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Total price (for all of them)',
                prefixText: '₹ ',
              ),
              validator: (v) {
                final price = double.tryParse((v ?? '').trim());
                if (price == null || price < 0) {
                  return 'Type the price in rupees';
                }
                if (price > Machine.maxPrice) {
                  return 'At most ${moneyText(Machine.maxPrice)}';
                }
                return null;
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _supplier,
              maxLength: Machine.maxSupplier,
              textCapitalization: TextCapitalization.words,
              decoration: const InputDecoration(
                labelText: 'Supplier (optional)',
              ),
            ),
            const SizedBox(height: 8),
            Text("Bill's photo", style: theme.textTheme.titleSmall),
            const SizedBox(height: 8),
            if (bill != null)
              ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.memory(bill, height: 180, fit: BoxFit.contain),
              ),
            Wrap(
              spacing: 8,
              children: [
                TextButton.icon(
                  onPressed: _busy ? null : _pickBill,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: Text(bill == null ? 'Add photo' : 'Another photo'),
                ),
                if (bill != null)
                  TextButton.icon(
                    onPressed: _busy
                        ? null
                        : () => setState(() => _bill = null),
                    icon: const Icon(Icons.delete_outline),
                    label: const Text('Remove'),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: _busyIcon(_busy, Icons.check),
              label: const Text('Save machine'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Issues some of [machine] to a supervisor, who is responsible for them
/// wherever they go (Phase 18). One of their teams can be noted, for
/// information. Pops with true once saved.
class IssueMachinePage extends StatefulWidget {
  const IssueMachinePage({
    super.key,
    required this.repository,
    required this.machine,
    required this.inStore,
  });

  final EmployeeRepository repository;
  final Machine machine;

  /// How many are in the store as the page opens.
  final int inStore;

  @override
  State<IssueMachinePage> createState() => _IssueMachinePageState();
}

class _IssueMachinePageState extends State<IssueMachinePage> {
  EmployeeRepository get _repo => widget.repository;
  final _form = GlobalKey<FormState>();
  late final _quantity = TextEditingController(
    text: widget.inStore == 1 ? '1' : '',
  );
  late final _supervisors = _repo.watchSupervisors();
  late final _teams = _repo.watchTeams();
  late Day _date = Day.today() < widget.machine.purchaseDate
      ? widget.machine.purchaseDate
      : Day.today();
  AppUser? _supervisor;

  /// The team or site noted; null for none.
  Team? _team;
  bool _triedSave = false;
  bool _busy = false;

  @override
  void dispose() {
    _quantity.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _triedSave = true);
    final supervisor = _supervisor;
    final team = _team;
    if (!_form.currentState!.validate() || supervisor == null) return;
    final m = widget.machine;
    final quantity = int.parse(_quantity.text.trim());
    setState(() => _busy = true);
    try {
      // Someone else may have issued some meanwhile.
      final issues = await _repo.watchMachineIssues().first;
      final inStore = MachineStock.of(m, issues).inStore;
      if (!mounted) return;
      setState(() => _busy = false);
      if (quantity > inStore) {
        showMessage(
          context,
          'Only $inStore ${inStore == 1 ? 'is' : 'are'} in the store now.',
        );
        return;
      }
      final sure = await _confirmSave(
        context,
        title: 'Issue $quantity × ${m.name}?',
        lines: [
          '${m.id}, to ${supervisor.name}'
              '${team == null ? '' : ' for ${team.name}'}, on '
              '${_date.longLabel}.',
          '${inStore - quantity} will be left in the store.',
        ],
      );
      if (!sure || !mounted) return;
      setState(() => _busy = true);
      await _repo.issueMachine(
        machine: m,
        quantity: quantity,
        date: _date,
        supervisor: supervisor,
        team: team,
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = namesOf(context);
    final m = widget.machine;
    return Scaffold(
      appBar: BrandAppBar(title: 'Issue to ${names.supervisor.aWord}'),
      body: StreamBuilder<List<AppUser>>(
        stream: _supervisors,
        builder: (context, supSnap) => StreamBuilder<List<Team>>(
          stream: _teams,
          builder: (context, teamSnap) {
            final loading = loadStateFor([supSnap, teamSnap]);
            if (loading != null) return loading;
            final supervisors = [
              for (final s in supSnap.data!)
                if (s.active) s,
            ];
            final teams = teamSnap.data!;
            final theirTeams = [
              for (final t in teams)
                if (_supervisor?.teamIds.contains(t.id) ?? false) t,
            ];
            return Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    '${m.name} · ${m.id}',
                    style: theme.textTheme.titleMedium,
                  ),
                  Text('${widget.inStore} in the store'),
                  const SizedBox(height: 16),
                  TextFormField(
                    controller: _quantity,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Quantity'),
                    validator: (v) {
                      final n = int.tryParse((v ?? '').trim());
                      if (n == null || n < 1) return 'How many: 1 or more';
                      if (n > widget.inStore) {
                        return 'Only ${widget.inStore} in the store';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 8),
                  _DateTile(
                    label: 'Date issued',
                    day: _date,
                    first: m.purchaseDate,
                    enabled: !_busy,
                    onChanged: (d) => setState(() => _date = d),
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<AppUser>(
                    initialValue: _supervisor,
                    decoration: InputDecoration(
                      labelText: names.supervisor.title,
                      errorText: _triedSave && _supervisor == null
                          ? 'Pick who it is issued to'
                          : null,
                    ),
                    items: [
                      for (final s in supervisors)
                        DropdownMenuItem(
                          value: s,
                          child: Text(s.name.isEmpty ? s.phone : s.name),
                        ),
                    ],
                    onChanged: _busy
                        ? null
                        : (s) => setState(() {
                            _supervisor = s;
                            final ids = s?.teamIds ?? const [];
                            _team = ids.length == 1
                                ? teams
                                      .where((t) => t.id == ids.single)
                                      .firstOrNull
                                : null;
                          }),
                  ),
                  if (supervisors.isEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Text(
                        'There are no ${names.supervisor.words} yet. Add '
                        'them on the People tab.',
                      ),
                    ),
                  const SizedBox(height: 16),
                  if (_supervisor != null && theirTeams.isEmpty)
                    Text(
                      '${_supervisor!.name} has no teams. The machines are '
                      'issued to them.',
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    )
                  else
                    DropdownButtonFormField<String>(
                      key: ValueKey(_supervisor?.phone),
                      initialValue: _team?.id ?? '',
                      decoration: const InputDecoration(
                        labelText: 'Team or site it is for (optional)',
                        helperText:
                            'Only noted: the machines are with the '
                            'person they are issued to.',
                      ),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('None')),
                        for (final t in theirTeams)
                          DropdownMenuItem(value: t.id, child: Text(t.name)),
                      ],
                      onChanged: _busy || _supervisor == null
                          ? null
                          : (id) => setState(
                              () => _team = theirTeams
                                  .where((t) => t.id == id)
                                  .firstOrNull,
                            ),
                    ),
                  const SizedBox(height: 24),
                  FilledButton.icon(
                    onPressed: _busy ? null : _save,
                    icon: _busyIcon(_busy, Icons.check),
                    label: const Text('Issue'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// Records some of an issue entry's machines returned to the store, lost or
/// broken. Pops with true once saved.
class IssueEventDialog extends StatefulWidget {
  const IssueEventDialog({
    super.key,
    required this.repository,
    required this.issue,
    required this.kind,
  });

  final EmployeeRepository repository;
  final MachineIssue issue;
  final IssueEventKind kind;

  @override
  State<IssueEventDialog> createState() => _IssueEventDialogState();
}

class _IssueEventDialogState extends State<IssueEventDialog> {
  final _form = GlobalKey<FormState>();
  late final _quantity = TextEditingController(
    text: widget.kind == IssueEventKind.returned || widget.issue.out == 1
        ? '${widget.issue.out}'
        : '',
  );
  final _note = TextEditingController();
  Day _date = Day.today();
  bool _busy = false;

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    setState(() => _busy = true);
    try {
      await widget.repository.addIssueEvent(
        widget.issue.id,
        kind: widget.kind,
        quantity: int.parse(_quantity.text.trim()),
        date: _date,
        note: _note.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.issue;
    final kind = widget.kind;
    final title = switch (kind) {
      IssueEventKind.returned => 'Returned to store',
      IssueEventKind.lost => 'Lost',
      IssueEventKind.broken => 'Broken',
    };
    return AlertDialog(
      title: Text(title),
      content: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                '${i.machineName} (${i.machineId}), with '
                '${i.supervisorName.isEmpty ? 'the supervisor' : i.supervisorName}'
                '${i.hasTeam ? ' (${i.teamName})' : ''}: '
                '${i.out} still out. This can\'t be changed afterwards.',
              ),
              TextFormField(
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'How many'),
                validator: (v) {
                  final n = int.tryParse((v ?? '').trim());
                  if (n == null || n < 1) return '1 or more';
                  if (n > i.out) return 'Only ${i.out} out';
                  return null;
                },
              ),
              _DateTile(
                label: 'Date',
                day: _date,
                first: i.date,
                enabled: !_busy,
                onChanged: (d) => setState(() => _date = d),
              ),
              TextFormField(
                controller: _note,
                maxLength: AddedNote.maxLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: InputDecoration(
                  labelText: kind == IssueEventKind.returned
                      ? 'Note (optional)'
                      : 'What happened (optional)',
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy ? null : _save,
          child: const Text('Save'),
        ),
      ],
    );
  }
}

/// Asks for a note; pops with the text. [about] says what it's on.
class NoteDialog extends StatefulWidget {
  const NoteDialog({super.key, required this.about});

  final String about;

  @override
  State<NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<NoteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Add a note'),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${widget.about} Notes can\'t be changed or removed later.'),
        const SizedBox(height: 12),
        TextField(
          controller: _text,
          autofocus: true,
          maxLength: AddedNote.maxLength,
          maxLines: 3,
          minLines: 1,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Note',
            hintText: 'e.g. Price should be ₹42,000',
          ),
          onChanged: (_) => setState(() {}),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _text.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _text.text.trim()),
        child: const Text('Add note'),
      ),
    ],
  );
}
