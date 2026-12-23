import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/models/added_note.dart';
import '../../core/models/attendance_report.dart' show roundMoney;
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/expense.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/streams_builder.dart';
import '../director/reports_page.dart' show moneyText;
import '../machinery/machinery_forms.dart';

/// Shown in place of a bill for an expense without one.
const noBill = 'No bill';

/// The teams [repository]'s person can add for.
List<Team> teamsFor(ExpenseRepository repository, List<Team> all) => [
  for (final t in all)
    if (repository.seesAllTeams || repository.myTeamIds.contains(t.id)) t,
];

/// ₹, above 0.
class AmountField extends StatelessWidget {
  const AmountField({
    super.key,
    required this.controller,
    required this.label,
    this.required = true,
    this.enabled = true,
  });

  final TextEditingController controller;
  final String label;
  final bool required;
  final bool enabled;

  @override
  Widget build(BuildContext context) => TextFormField(
    controller: controller,
    enabled: enabled,
    keyboardType: const TextInputType.numberWithOptions(decimal: true),
    decoration: InputDecoration(labelText: label, prefixText: '₹ '),
    validator: (v) {
      final text = (v ?? '').trim();
      if (text.isEmpty && !required) return null;
      final amount = double.tryParse(text);
      if (amount == null || !amount.isFinite || amount < 0.01) {
        return 'Type the amount in rupees';
      }
      if (amount > Expense.maxAmount) {
        return 'At most ${moneyText(Expense.maxAmount)}';
      }
      return null;
    },
  );
}

/// Who an expense counts as paid by. It is never asked: see [Payer.of].
class Payer {
  const Payer(this.phone, this.name);

  static const firm = Payer('', '');

  /// Whoever enters it: a supervisor's entry comes off their balance, and
  /// one by the accountant or the director is paid by the firm.
  factory Payer.of(ExpenseRepository repository) => repository.seesAllTeams
      ? firm
      : Payer(repository.myPhone, repository.myName);

  /// Empty for the firm.
  final String phone;
  final String name;

  /// "the firm", "you" or "Ravi".
  String text(String myPhone) => phone.isEmpty
      ? 'the firm'
      : phone == myPhone
      ? 'you'
      : name;
}

/// Cash, UPI, bank transfer, card or cheque, or left out.
class MethodField extends StatelessWidget {
  const MethodField({super.key, required this.method, required this.onChanged});

  final PaymentMethod? method;
  final ValueChanged<PaymentMethod?> onChanged;

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: 8,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      const Text('Payment method (optional)'),
      for (final m in PaymentMethod.values)
        ChoiceChip(
          label: Text(m.label),
          selected: method == m,
          onSelected: (on) => onChanged(on ? m : null),
        ),
    ],
  );
}

/// The bill's photo while filling in a form.
class BillPhotoField extends StatelessWidget {
  const BillPhotoField({
    super.key,
    required this.bill,
    required this.onChanged,
    this.enabled = true,
  });

  final Uint8List? bill;
  final ValueChanged<Uint8List?> onChanged;
  final bool enabled;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        "Bill's photo (optional)",
        style: Theme.of(context).textTheme.titleSmall,
      ),
      const SizedBox(height: 8),
      if (bill case final bill?)
        ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(bill, height: 180, fit: BoxFit.contain),
        ),
      Wrap(
        spacing: 8,
        children: [
          TextButton.icon(
            onPressed: !enabled
                ? null
                : () async {
                    final picked = await pickBillPhoto(context);
                    if (picked != null && context.mounted) onChanged(picked);
                  },
            icon: const Icon(Icons.add_a_photo_outlined),
            label: Text(bill == null ? 'Add photo' : 'Another photo'),
          ),
          if (bill != null)
            TextButton.icon(
              onPressed: enabled ? () => onChanged(null) : null,
              icon: const Icon(Icons.delete_outline),
              label: const Text('Remove'),
            ),
        ],
      ),
    ],
  );
}

/// Picks a category from the firm's list, or creates one.
class CategoryField extends StatelessWidget {
  const CategoryField({
    super.key,
    required this.repository,
    required this.categories,
    required this.category,
    required this.onChanged,
    this.enabled = true,
  });

  final ExpenseRepository repository;
  final List<ExpenseCategory> categories;
  final ExpenseCategory? category;
  final ValueChanged<ExpenseCategory> onChanged;
  final bool enabled;

  Future<void> _create(BuildContext context) async {
    final name = await showDialog<String>(
      context: context,
      builder: (_) => const CategoryNameDialog(title: 'New category'),
    );
    if (name == null || !context.mounted) return;
    try {
      final added = await repository.addCategory(name);
      if (!context.mounted) return;
      if (added.hidden) {
        showMessage(
          context,
          '"${added.name}" is on the list but hidden. The accountant or '
          'director can bring it back.',
        );
        return;
      }
      onChanged(added);
    } on DataFailure catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final picked = category;
    final choices = [
      for (final c in categories)
        if (!c.hidden && !c.deleted) c,
    ];
    // Just created: it may reach the list a moment later.
    if (picked != null && !choices.any((c) => c.id == picked.id)) {
      choices.add(picked);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        DropdownButtonFormField<String>(
          key: ValueKey(picked?.id),
          initialValue: picked?.id,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: 'Category',
            helperText: choices.isEmpty
                ? 'None yet: tap New category to make the first one.'
                : null,
          ),
          items: [
            for (final c in choices)
              DropdownMenuItem(value: c.id, child: Text(c.name)),
          ],
          validator: (v) => v == null ? 'Pick or create a category' : null,
          onChanged: enabled
              ? (id) => onChanged(choices.firstWhere((c) => c.id == id))
              : null,
        ),
        TextButton.icon(
          onPressed: enabled ? () => _create(context) : null,
          icon: const Icon(Icons.add),
          label: const Text('New category'),
        ),
      ],
    );
  }
}

/// Asks for a category's name; pops with it.
class CategoryNameDialog extends StatefulWidget {
  const CategoryNameDialog({super.key, required this.title, this.initial = ''});

  final String title;
  final String initial;

  @override
  State<CategoryNameDialog> createState() => _CategoryNameDialogState();
}

class _CategoryNameDialogState extends State<CategoryNameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _name,
      autofocus: true,
      maxLength: ExpenseCategory.maxName,
      textCapitalization: TextCapitalization.sentences,
      decoration: const InputDecoration(
        labelText: 'Category name',
        helperText: 'Everyone in the firm can use it, for any team.',
      ),
      onChanged: (_) => setState(() {}),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: _name.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, _name.text.trim()),
        child: const Text('Save'),
      ),
    ],
  );
}

/// Picks the team, or only names it when [fixed].
class TeamField extends StatelessWidget {
  const TeamField({
    super.key,
    required this.teams,
    required this.teamId,
    required this.fixed,
    required this.onChanged,
  });

  final List<Team> teams;
  final String? teamId;
  final bool fixed;
  final ValueChanged<String?> onChanged;

  @override
  Widget build(BuildContext context) {
    if (fixed) {
      return ListTile(
        contentPadding: EdgeInsets.zero,
        leading: const Icon(Icons.groups_outlined),
        title: const Text('Team'),
        subtitle: Text(
          teams.where((t) => t.id == teamId).firstOrNull?.name ?? '',
        ),
      );
    }
    return DropdownButtonFormField<String>(
      initialValue: teamId,
      isExpanded: true,
      decoration: const InputDecoration(labelText: 'Team'),
      items: [
        for (final t in teams)
          DropdownMenuItem(value: t.id, child: Text(t.name)),
      ],
      validator: (v) => v == null ? 'Pick the team' : null,
      onChanged: onChanged,
    );
  }
}

/// Says what was saved as pending, popped by [AddExpensePage].
const savedPending =
    'Saved as pending. It counts as an expense once marked as paid.';

/// Adds an expense, one per bill, or with **Pay later** goods got and not
/// paid for yet ([PendingExpense]). With [teamId] (opened from a team's page)
/// the team is filled in. Pops with true once an expense is saved, or with
/// [savedPending].
class AddExpensePage extends StatefulWidget {
  const AddExpensePage({
    super.key,
    required this.repository,
    this.teamId,
    this.later = false,
  });

  final ExpenseRepository repository;
  final String? teamId;

  /// Pay later is picked to begin with.
  final bool later;

  @override
  State<AddExpensePage> createState() => _AddExpensePageState();
}

class _AddExpensePageState extends State<AddExpensePage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];
  final _form = GlobalKey<FormState>();
  final _item = TextEditingController();
  final _amount = TextEditingController();
  final _quantity = TextEditingController();
  final _unit = TextEditingController();
  final _supplier = TextEditingController();
  final _billNo = TextEditingController();
  final _note = TextEditingController();
  late String? _teamId = widget.teamId;
  Day _date = Day.today();
  ExpenseCategory? _category;
  PaymentMethod? _method;
  Uint8List? _bill;
  late bool _later = widget.later;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [
      _item,
      _amount,
      _quantity,
      _unit,
      _supplier,
      _billNo,
      _note,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _save(List<Team> teams) async {
    if (!_form.currentState!.validate()) return;
    final team = teams.where((t) => t.id == _teamId).firstOrNull;
    if (team == null) return;
    final later = _later;
    final payer = later ? Payer.firm : Payer.of(_repo);
    final category = _category!;
    final quantity = double.tryParse(_quantity.text.trim());
    final method = later ? null : _method;
    final bill = later ? null : _bill;
    final draft = ExpenseDraft(
      teamId: team.id,
      teamName: team.name,
      date: _date,
      item: _item.text,
      categoryId: category.id,
      categoryName: category.name,
      amount: double.parse(_amount.text.trim()),
      paidByPhone: payer.phone,
      paidByName: payer.name,
      quantity: quantity,
      unit: _unit.text,
      supplier: _supplier.text,
      billNo: _billNo.text,
      method: method,
      note: _note.text,
    );
    final what = [
      draft.item.trim(),
      if (quantity != null)
        [numberText(quantity), _unit.text.trim()].join(' ').trim(),
      category.name,
    ].join(' · ');
    final sure = await confirmSave(
      context,
      title: later
          ? 'Save ${moneyText(draft.amount)} to pay later, for ${team.name}?'
          : 'Save ${moneyText(draft.amount)} for ${team.name}?',
      lines: later
          ? [
              what,
              'The goods came on ${_date.longLabel}${draft.supplier.trim().isEmpty ? '' : ', from ${draft.supplier.trim()}'}.',
              "Pending: it isn't in the team's expenses or anyone's money "
                  'until it is marked as paid.',
            ]
          : [
              what,
              '${_date.longLabel}, paid by ${payer.text(_repo.myPhone)}'
                  '${method == null ? '' : ' (${method.label})'}.',
              bill == null
                  ? '$noBill photo (it can be added later).'
                  : "With the bill's photo.",
            ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      if (later) {
        await _repo.addPending(draft);
        if (mounted) Navigator.pop(context, savedPending);
        return;
      }
      await _repo.addExpense(draft, bill: bill);
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Add expense'),
    body: StreamsBuilder(
      streams: _streams,
      builder: (context, values) {
        final teams = teamsFor(_repo, values[0]! as List<Team>);
        final categories = values[1]! as List<ExpenseCategory>;
        return Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              SegmentedButton<bool>(
                segments: const [
                  ButtonSegment(
                    value: false,
                    label: Text('Paid now'),
                    icon: Icon(Icons.payments_outlined),
                  ),
                  ButtonSegment(
                    value: true,
                    label: Text('Pay later'),
                    icon: Icon(Icons.schedule),
                  ),
                ],
                selected: {_later},
                onSelectionChanged: _busy
                    ? null
                    : (s) => setState(() => _later = s.first),
              ),
              const SizedBox(height: 12),
              Text(
                _later
                    ? 'Goods got now and paid for later. It is kept as '
                          "pending, in no total and no one's money, until it "
                          'is marked as paid.'
                    : 'One entry for each bill. A bill shared by two teams is '
                          "entered once for each, with that team's share and "
                          'a note.',
              ),
              const SizedBox(height: 12),
              TeamField(
                teams: teams,
                teamId: _teamId,
                fixed: widget.teamId != null,
                onChanged: (id) => setState(() => _teamId = id),
              ),
              DateTile(
                label: _later ? 'Date the goods came' : 'Date',
                day: _date,
                first: Day(2000, 1, 1),
                enabled: !_busy,
                onChanged: (d) => setState(() => _date = d),
              ),
              TextFormField(
                controller: _item,
                maxLength: Expense.maxItem,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What was bought',
                  hintText: 'e.g. Cement',
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Type what was bought' : null,
              ),
              const SizedBox(height: 8),
              CategoryField(
                repository: _repo,
                categories: categories,
                category: _category,
                enabled: !_busy,
                onChanged: (c) => setState(() => _category = c),
              ),
              const SizedBox(height: 8),
              AmountField(
                controller: _amount,
                label: _later ? 'Amount to pay' : 'Total amount',
              ),
              const Divider(height: 40),
              if (!_later) ...[
                MethodField(
                  method: _method,
                  onChanged: (m) => setState(() => _method = m),
                ),
                const SizedBox(height: 16),
              ],
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextFormField(
                      controller: _quantity,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: const InputDecoration(
                        labelText: 'Quantity (optional)',
                      ),
                      validator: (v) {
                        final text = (v ?? '').trim();
                        if (text.isEmpty) {
                          return _unit.text.trim().isEmpty ? null : 'How many?';
                        }
                        final n = double.tryParse(text);
                        return n == null || !(n > 0) || n > Expense.maxQuantity
                            ? 'A number above 0'
                            : null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: TextFormField(
                      controller: _unit,
                      maxLength: Expense.maxUnit,
                      decoration: const InputDecoration(
                        labelText: 'Unit (optional)',
                        hintText: 'e.g. bags',
                      ),
                    ),
                  ),
                ],
              ),
              TextFormField(
                controller: _supplier,
                maxLength: Expense.maxSupplier,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Shop or supplier (optional)',
                ),
              ),
              TextFormField(
                controller: _billNo,
                maxLength: Expense.maxBillNo,
                decoration: const InputDecoration(
                  labelText: 'Bill number (optional)',
                ),
              ),
              TextFormField(
                controller: _note,
                maxLength: AddedNote.maxLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              if (!_later) ...[
                const SizedBox(height: 8),
                BillPhotoField(
                  bill: _bill,
                  enabled: !_busy,
                  onChanged: (b) => setState(() => _bill = b),
                ),
              ],
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : () => _save(teams),
                icon: busyIcon(_busy, Icons.check),
                label: Text(_later ? 'Save to pay later' : 'Save expense'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Marks goods got earlier as paid: saves an expense dated the day it was
/// paid, paid by whoever marks it ([Payer.of]). Pops with true once saved.
class PayPendingPage extends StatefulWidget {
  const PayPendingPage({
    super.key,
    required this.repository,
    required this.pending,
  });

  final ExpenseRepository repository;
  final PendingExpense pending;

  @override
  State<PayPendingPage> createState() => _PayPendingPageState();
}

class _PayPendingPageState extends State<PayPendingPage> {
  ExpenseRepository get _repo => widget.repository;
  PendingExpense get _p => widget.pending;
  final _form = GlobalKey<FormState>();
  late final _amount = TextEditingController(text: numberText(_p.amount));
  late final _billNo = TextEditingController(text: _p.billNo);
  Day _date = Day.today();
  PaymentMethod? _method;
  Uint8List? _bill;
  bool _busy = false;

  @override
  void dispose() {
    _amount.dispose();
    _billNo.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final payer = Payer.of(_repo);
    final paid = _p.paid(
      date: _date,
      amount: double.parse(_amount.text.trim()),
      paidByPhone: payer.phone,
      paidByName: payer.name,
      method: _method,
      billNo: _billNo.text,
    );
    final sure = await confirmSave(
      context,
      title: 'Mark ${moneyText(paid.amount)} as paid?',
      lines: [
        [_p.item, if (_p.supplier.isNotEmpty) _p.supplier].join(' · '),
        'Paid on ${_date.longLabel} by ${payer.text(_repo.myPhone)}'
            '${_method == null ? '' : ' (${_method!.label})'}. The goods came '
            'on ${_p.date.longLabel}.',
        if (paid.amount != roundMoney(_p.amount))
          'It was ${moneyText(_p.amount)} when the goods came.',
        'It counts as an expense on the day it was paid.',
        _bill == null
            ? '$noBill photo (it can be added later).'
            : "With the bill's photo.",
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.payPending(_p, paid, bill: _bill);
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
    final payer = Payer.of(_repo);
    return Scaffold(
      appBar: const BrandAppBar(title: 'Mark as paid'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_p.item, style: theme.textTheme.titleLarge),
            Text(
              [
                if (_p.quantityText.isNotEmpty) _p.quantityText,
                if (_p.supplier.isNotEmpty) _p.supplier,
                'came on ${_p.date.longLabel}',
              ].join(' · '),
            ),
            const SizedBox(height: 8),
            Text(
              payer.phone.isEmpty
                  ? 'Paid by the firm.'
                  : 'Paid by you: it comes off the money with you.',
            ),
            const SizedBox(height: 8),
            DateTile(
              label: 'Date paid',
              day: _date,
              first: _p.date,
              enabled: !_busy,
              onChanged: (d) => setState(() => _date = d),
            ),
            AmountField(
              controller: _amount,
              label: 'Amount paid',
              enabled: !_busy,
            ),
            const SizedBox(height: 16),
            MethodField(
              method: _method,
              onChanged: (m) => setState(() => _method = m),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _billNo,
              maxLength: Expense.maxBillNo,
              decoration: const InputDecoration(
                labelText: 'Bill number (optional)',
              ),
            ),
            BillPhotoField(
              bill: _bill,
              enabled: !_busy,
              onChanged: (b) => setState(() => _bill = b),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: busyIcon(_busy, Icons.check),
              label: const Text('Mark as paid'),
            ),
          ],
        ),
      ),
    );
  }
}
