import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/added_note.dart';
import '../../core/models/app_user.dart';
import '../../core/models/chat.dart';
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
class DateTile extends StatelessWidget {
  const DateTile({
    super.key,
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

Widget busyIcon(bool busy, IconData icon) => busy
    ? const SizedBox.square(
        dimension: 18,
        child: CircularProgressIndicator(strokeWidth: 2),
      )
    : Icon(icon);

/// Before saving: what will be saved, and that it can't be changed.
Future<bool> confirmSave(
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
/// supplier and a photo of the bill. Pops with what to tell once saved
/// ("Saved as M-0001.").
///
/// As the name is typed it lists the [kinds] already in the register with
/// a name like it, so "Sticks" isn't added again next to "Stick": Buy more
/// adds a purchase to one of them instead (Phase 19).
///
/// With [buyMoreOf] it is the Buy more form: no name, and the purchase is
/// added to that machine.
class AddMachinePage extends StatefulWidget {
  const AddMachinePage({
    super.key,
    required this.repository,
    this.kinds = const [],
    this.buyMoreOf,
  });

  final EmployeeRepository repository;
  final List<MachineKind> kinds;
  final MachineKind? buyMoreOf;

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

  MachineKind? get _buyMoreOf => widget.buyMoreOf;

  @override
  void initState() {
    super.initState();
    _name.addListener(() => setState(() {}));
  }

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

  /// Opens Buy more for [kind]; once saved, this page closes too.
  Future<void> _buyMore(MachineKind kind) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) =>
            AddMachinePage(repository: widget.repository, buyMoreOf: kind),
      ),
    );
    if (message != null && mounted) Navigator.pop(context, message);
  }

  /// When [name] is already in the register: Buy more of it, or add a new
  /// machine anyway. False to go back.
  Future<bool> _checkNotThere(String name) async {
    final key = MachineKind.nameKey(name);
    final same = [
      for (final k in widget.kinds)
        if (MachineKind.nameKey(k.name) == key) k,
    ];
    if (same.isEmpty) return true;
    final k = same.first;
    final choice = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${k.name} is already in the register'),
        content: Text(
          '${k.id}, ${k.bought} bought. To count these with them, buy more '
          'of ${k.id} instead of adding a new machine.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, 'new'),
            child: const Text('Add as a new machine'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, 'more'),
            child: Text('Buy more of ${k.id}'),
          ),
        ],
      ),
    );
    if (choice == 'more' && mounted) await _buyMore(k);
    return choice == 'new';
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final kind = _buyMoreOf;
    final name = kind?.name ?? _name.text.trim();
    final quantity = int.parse(_quantity.text.trim());
    final price = double.parse(_price.text.trim());
    final supplier = _supplier.text.trim();
    if (kind == null && !await _checkNotThere(name)) return;
    if (!mounted) return;
    final sure = await confirmSave(
      context,
      title: kind == null
          ? 'Save $quantity × $name?'
          : 'Add $quantity × $name to ${kind.id}?',
      lines: [
        'Bought on ${_date.longLabel} for ${moneyText(price)}'
            '${quantity > 1 ? ' (${moneyText(price / quantity)} each)' : ''}'
            '${supplier.isEmpty ? '' : ' from $supplier'}.',
        if (kind != null)
          '${kind.id} will then have ${kind.bought + quantity} in all.',
        _bill == null
            ? 'No bill photo (it can be added later).'
            : 'With the bill\'s photo.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      final String message;
      if (kind == null) {
        final id = await widget.repository.addMachine(
          name: name,
          quantity: quantity,
          purchaseDate: _date,
          totalPrice: price,
          supplier: supplier,
          bill: _bill,
        );
        message = 'Saved as $id.';
      } else {
        await widget.repository.addMachinePurchase(
          kind.id,
          quantity: quantity,
          date: _date,
          totalPrice: price,
          supplier: supplier,
          bill: _bill,
        );
        message = 'Added $quantity to ${kind.id}.';
      }
      if (mounted) Navigator.pop(context, message);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final bill = _bill;
    final kind = _buyMoreOf;
    final like = kind == null
        ? MachineKind.like(widget.kinds, _name.text)
        : const <MachineKind>[];
    return Scaffold(
      appBar: BrandAppBar(title: kind == null ? 'Add machine' : 'Buy more'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (kind == null) ...[
              Text(
                'The app gives it the next ID (M-0001, M-0002, …). To buy '
                'more of a machine already in the register, open it and tap '
                'Buy more.',
                style: theme.textTheme.bodySmall?.copyWith(color: muted),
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
              if (like.isNotEmpty) ...[
                Text(
                  'Already in the register',
                  style: theme.textTheme.titleSmall,
                ),
                for (final k in like)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    leading: const Icon(Icons.construction_outlined),
                    title: Text('${k.name} · ${k.id}'),
                    subtitle: Text('${k.bought} bought'),
                    trailing: TextButton(
                      onPressed: _busy ? null : () => _buyMore(k),
                      child: const Text('Buy more'),
                    ),
                  ),
              ],
            ] else ...[
              Text(
                '${kind.name} · ${kind.id}',
                style: theme.textTheme.titleMedium,
              ),
              Text(
                '${kind.bought} bought so far. This purchase is added to '
                'them, with its own date, price, supplier and bill.',
                style: TextStyle(color: muted),
              ),
              const SizedBox(height: 12),
            ],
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
            DateTile(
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
              icon: busyIcon(_busy, Icons.check),
              label: Text(kind == null ? 'Save machine' : 'Save purchase'),
            ),
          ],
        ),
      ),
    );
  }
}

/// Director access joins [kind] into another kind of machine (Phase 19):
/// asks which, then what moves. Pops with the ID it was joined into.
class JoinMachineDialog extends StatefulWidget {
  const JoinMachineDialog({
    super.key,
    required this.repository,
    required this.kind,
    required this.others,
  });

  final EmployeeRepository repository;
  final MachineKind kind;

  /// The kinds it can be joined into.
  final List<MachineKind> others;

  @override
  State<JoinMachineDialog> createState() => _JoinMachineDialogState();
}

class _JoinMachineDialogState extends State<JoinMachineDialog> {
  MachineKind? _into;
  bool _busy = false;

  Future<void> _join() async {
    final into = _into;
    if (into == null) return;
    setState(() => _busy = true);
    try {
      await widget.repository.joinMachine(widget.kind.id, intoId: into.id);
      if (mounted) Navigator.pop(context, into.id);
    } on DataFailure catch (e) {
      if (mounted) {
        setState(() => _busy = false);
        showMessage(context, e.message);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final k = widget.kind;
    final into = _into;
    return AlertDialog(
      title: Text('Join ${k.id} into another machine'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'For the same machine entered twice (like "Stick" and '
              '"Sticks"). ${k.name} (${k.id}): ${k.bought} bought.',
            ),
            const SizedBox(height: 8),
            if (widget.others.isEmpty)
              const Text('There is no other machine to join it into.')
            else
              DropdownButtonFormField<String>(
                initialValue: into?.id,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Join it into'),
                items: [
                  for (final o in widget.others)
                    DropdownMenuItem(
                      value: o.id,
                      child: Text(
                        '${o.name} · ${o.id} (${o.bought})',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: _busy
                    ? null
                    : (id) => setState(
                        () => _into = widget.others
                            .where((o) => o.id == id)
                            .firstOrNull,
                      ),
              ),
            if (into != null) ...[
              const SizedBox(height: 12),
              Text(
                '${k.id}\'s purchases, issue entries, returns, losses and '
                'notes are counted under ${into.id} (${into.name}), which '
                'then has ${into.bought + k.bought} in all and shows "(was '
                '${k.id})". ${k.id} is not used again. This can\'t be '
                'undone.',
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: _busy || into == null ? null : _join,
          child: const Text('Join'),
        ),
      ],
    );
  }
}

/// Issues some of [machine] (every purchase of it, Phase 19) to a supervisor, who is responsible for them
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
  final MachineKind machine;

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

  /// Requests waiting in the machinery chat (Phase 21). Left empty if they
  /// can't be read: issuing works as before.
  late final _requests = _repo.watchOpenRequests().handleError((Object _) {});
  List<ChatMessage> _open = const [];

  /// The request picked from the list, if any.
  ChatMessage? _picked;
  late Day _date = Day.today() < widget.machine.firstIssueDate
      ? widget.machine.firstIssueDate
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
      // An issue to someone who asked answers their request: the one
      // picked, or their oldest for this machine.
      final request = _picked?.byPhone == supervisor.phone
          ? _picked
          : ChatMessage.answeredBy(_open, supervisor.phone, m.ids);
      final sure = await confirmSave(
        context,
        title: 'Issue $quantity × ${m.name}?',
        lines: [
          '${m.id}, to ${supervisor.name}'
              '${team == null ? '' : ' for ${team.name}'}, on '
              '${_date.longLabel}.',
          '${inStore - quantity} will be left in the store.',
          if (request != null)
            "It answers ${request.byName}'s request for "
                '${request.quantity} in the chat'
                '${quantity < request.stillNeeded ? ' (${request.stillNeeded - quantity} more will still be needed)' : ''}.',
        ],
      );
      if (!sure || !mounted) return;
      setState(() => _busy = true);
      await _repo.issueMachine(
        machine: m.main,
        quantity: quantity,
        date: _date,
        supervisor: supervisor,
        team: team,
        request: request,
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
          builder: (context, teamSnap) => StreamBuilder<List<ChatMessage>>(
            stream: _requests,
            builder: (context, requestSnap) {
              final loading = loadStateFor([supSnap, teamSnap]);
              if (loading != null) return loading;
              final supervisors = [
                for (final s in supSnap.data!)
                  if (s.active) s,
              ];
              final teams = teamSnap.data!;
              _open = requestSnap.data ?? const [];
              final asked = [
                for (final r in _open)
                  if (m.ids.contains(r.machineId) &&
                      supervisors.any((s) => s.phone == r.byPhone))
                    r,
              ];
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
                    if (asked.isNotEmpty) ...[
                      const SizedBox(height: 16),
                      Text(
                        'Asked for in the chat',
                        style: theme.textTheme.titleSmall,
                      ),
                      for (final r in asked)
                        RadioListTile<String>(
                          value: r.id,
                          // ignore: deprecated_member_use
                          groupValue: _picked?.id,
                          contentPadding: EdgeInsets.zero,
                          title: Text(
                            '${ChatMessage.whoText(r.byName, r.teamName)}: '
                            '${r.stillNeeded} needed',
                          ),
                          subtitle: Text(
                            [
                              r.statusText,
                              if (r.text.isNotEmpty) '"${r.text}"',
                            ].join(' · '),
                          ),
                          // ignore: deprecated_member_use
                          onChanged: _busy
                              ? null
                              : (_) => setState(() {
                                  _picked = r;
                                  _supervisor = supervisors.firstWhere(
                                    (s) => s.phone == r.byPhone,
                                  );
                                  _team = teams
                                      .where(
                                        (t) =>
                                            t.id == r.teamId &&
                                            _supervisor!.teamIds.contains(t.id),
                                      )
                                      .firstOrNull;
                                  final n = r.stillNeeded < widget.inStore
                                      ? r.stillNeeded
                                      : widget.inStore;
                                  _quantity.text = '$n';
                                }),
                        ),
                    ],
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
                    DateTile(
                      label: 'Date issued',
                      day: _date,
                      first: m.firstIssueDate,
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
                          const DropdownMenuItem(
                            value: '',
                            child: Text('None'),
                          ),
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
                      icon: busyIcon(_busy, Icons.check),
                      label: const Text('Issue'),
                    ),
                  ],
                ),
              );
            },
          ),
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
              // Room for the box's label, which sits on its top border.
              const SizedBox(height: 12),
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
              DateTile(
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
