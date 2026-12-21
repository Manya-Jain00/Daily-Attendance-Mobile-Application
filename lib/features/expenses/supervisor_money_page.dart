import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/export/expenses_workbook.dart';
import '../../core/models/access.dart';
import '../../core/models/added_note.dart';
import '../../core/models/app_user.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/expense.dart';
import '../../core/phone_number.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../../shared/widgets/streams_builder.dart';
import '../director/reports_page.dart' show ShareFile, moneyText;
import '../machinery/machinery_forms.dart';
import '../machinery/machinery_page.dart'
    show NotesList, confirmDelete, enteredText;
import 'expense_forms.dart';
import 'expenses_page.dart';

/// "₹1,200 with you", "₹800 to be paid to you" or "₹0, settled"; "them"
/// unless it is [mine].
String balanceText(double balance, {required bool mine}) {
  final who = mine ? 'you' : 'them';
  return balance > 0
      ? '${moneyText(balance)} with $who'
      : balance < 0
      ? '${moneyText(-balance)} to be paid to $who'
      : '₹0, settled';
}

Color _balanceColor(double balance) => balance < 0
    ? AppColors.pending
    : balance > 0
    ? AppColors.blue
    : AppColors.present;

/// Every balance this person sees: a supervisor's own, or each
/// supervisor's (active, or with entries), by name.
List<SupervisorBalance> balancesOf(
  ExpenseRepository repository,
  List<MoneyEntry> money,
  List<Expense> expenses,
  List<AppUser> supervisors,
) {
  if (!repository.seesAllTeams) {
    return [
      SupervisorBalance.of(
        repository.myPhone,
        repository.myName,
        money,
        expenses,
      ),
    ];
  }
  final names = <String, String>{
    for (final e in expenses)
      if (!e.paidByFirm) e.paidByPhone: e.paidByName,
    for (final m in money) m.supervisorPhone: m.supervisorName,
  };
  for (final s in supervisors) {
    if (s.active || names.containsKey(s.phone)) {
      names[s.phone] = s.name.isEmpty ? PhoneNumber.format(s.phone) : s.name;
    }
  }
  return [
    for (final MapEntry(:key, :value) in names.entries)
      SupervisorBalance.of(key, value, money, expenses),
  ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
}

/// What the money pages read, in this order.
List<Stream<Object?>> _moneyStreams(ExpenseRepository repository) => [
  repository.watchMoney(),
  repository.watchPaidBySupervisors(),
  repository.seesAllTeams
      ? repository.watchSupervisors()
      : Stream.value(const <AppUser>[]),
  repository.watchTeams(),
  repository.watchCategories(),
];

List<SupervisorBalance> _balances(ExpenseRepository r, List<Object?> values) =>
    balancesOf(
      r,
      values[0]! as List<MoneyEntry>,
      values[1]! as List<Expense>,
      values[2]! as List<AppUser>,
    );

ExpenseNames _names(List<Object?> values) => ExpenseNames(
  categories: values[4]! as List<ExpenseCategory>,
  teams: {for (final t in values[3]! as List<Team>) t.id: t.name},
);

/// The way in to the money pages: a supervisor's own balance, or every
/// supervisor's.
class MoneyCard extends StatefulWidget {
  const MoneyCard({super.key, required this.repository, required this.share});

  final ExpenseRepository repository;
  final ShareFile share;

  @override
  State<MoneyCard> createState() => _MoneyCardState();
}

class _MoneyCardState extends State<MoneyCard> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = _repo.seesAllTeams
      ? const <Stream<Object?>>[]
      : _moneyStreams(_repo);

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final mine = !_repo.seesAllTeams;
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const Icon(Icons.account_balance_wallet_outlined),
          title: Text(
            mine ? 'My money' : '${namesOf(context).supervisor.title} balance',
          ),
          subtitle: Text(
            loading != null
                ? ' '
                : mine
                ? balanceText(
                    _balances(_repo, values).single.balance,
                    mine: true,
                  )
                : 'Given, spent and returned',
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => mine
                  ? SupervisorBalancePage(
                      repository: _repo,
                      phone: _repo.myPhone,
                      share: widget.share,
                    )
                  : SupervisorsMoneyPage(
                      repository: _repo,
                      share: widget.share,
                    ),
            ),
          ),
        ),
      );
    },
  );
}

/// Every supervisor's balance.
class SupervisorsMoneyPage extends StatefulWidget {
  const SupervisorsMoneyPage({
    super.key,
    required this.repository,
    required this.share,
  });

  final ExpenseRepository repository;
  final ShareFile share;

  @override
  State<SupervisorsMoneyPage> createState() => _SupervisorsMoneyPageState();
}

class _SupervisorsMoneyPageState extends State<SupervisorsMoneyPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = _moneyStreams(_repo);

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final title = '${namesOf(context).supervisor.title} balance';
      final balances = loading == null
          ? _balances(_repo, values)
          : const <SupervisorBalance>[];
      return Scaffold(
        appBar: BrandAppBar(
          title: title,
          actions: [
            if (balances.isNotEmpty)
              Builder(
                builder: (context) => IconButton(
                  tooltip: 'Share as Excel',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => shareExcel(
                    context,
                    widget.share,
                    name: title,
                    make: () async =>
                        supervisorMoneyWorkbook(balances, _names(values)),
                  ),
                ),
              ),
          ],
        ),
        body:
            loading ??
            (balances.isEmpty
                ? EmptyState(
                    icon: Icons.account_balance_wallet_outlined,
                    title: 'Nobody yet',
                    message:
                        'Money given to ${namesOf(context).supervisor.words} '
                        'and what they spend shows here.',
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    children: [
                      for (final b in balances)
                        Card(
                          margin: const EdgeInsets.only(top: 8),
                          child: ListTile(
                            title: Text(b.name),
                            subtitle: Text(
                              balanceText(b.balance, mine: false),
                              style: TextStyle(color: _balanceColor(b.balance)),
                            ),
                            trailing: const Icon(Icons.chevron_right),
                            onTap: () => Navigator.of(context).push(
                              MaterialPageRoute<void>(
                                builder: (_) => SupervisorBalancePage(
                                  repository: _repo,
                                  phone: b.phone,
                                  share: widget.share,
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  )),
      );
    },
  );
}

/// One supervisor's cash book: the balance now, and every entry behind it
/// with the balance after it, newest first.
class SupervisorBalancePage extends StatefulWidget {
  const SupervisorBalancePage({
    super.key,
    required this.repository,
    required this.phone,
    required this.share,
  });

  final ExpenseRepository repository;
  final String phone;
  final ShareFile share;

  @override
  State<SupervisorBalancePage> createState() => _SupervisorBalancePageState();
}

class _SupervisorBalancePageState extends State<SupervisorBalancePage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = _moneyStreams(_repo);

  Future<void> _delete(MoneyEntry m) async {
    final sure = await confirmDelete(
      context,
      title: 'Delete this entry?',
      message:
          '${m.kind.label}, ${moneyText(m.amount)} on ${m.date.longLabel}. '
          'The balance is worked out again without it.',
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deleteMoney(m.id);
      if (mounted) showMessage(context, 'Entry deleted.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final mine = widget.phone == _repo.myPhone;
      final b = loading != null
          ? null
          : _balances(
                  _repo,
                  values,
                ).where((b) => b.phone == widget.phone).firstOrNull ??
                SupervisorBalance.of(widget.phone, widget.phone, [], []);
      final title = mine ? 'My money' : b?.name ?? '';
      return Scaffold(
        appBar: BrandAppBar(
          title: title,
          actions: [
            if (b != null)
              Builder(
                builder: (context) => IconButton(
                  tooltip: 'Share as Excel',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => shareExcel(
                    context,
                    widget.share,
                    name: 'Money with ${b.name}',
                    make: () async =>
                        supervisorMoneyWorkbook([b], _names(values)),
                  ),
                ),
              ),
          ],
        ),
        body: loading ?? _body(context, b!, _names(values), mine),
      );
    },
  );

  Widget _body(
    BuildContext context,
    SupervisorBalance b,
    ExpenseNames names,
    bool mine,
  ) {
    final theme = Theme.of(context);
    void open(MoneyKind kind) => openForm(
      context,
      AddMoneyPage(repository: _repo, balance: b, kind: kind),
      '${kind.label}: saved.',
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          balanceText(b.balance, mine: mine),
          style: theme.textTheme.headlineSmall?.copyWith(
            color: _balanceColor(b.balance),
            fontWeight: FontWeight.w700,
          ),
        ),
        const Text('Money given, less what was spent and returned.'),
        if (_repo.can(Perm.expensesMoney)) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: () => open(MoneyKind.given),
                icon: const Icon(Icons.add),
                label: const Text('Give money'),
              ),
              OutlinedButton(
                onPressed: () => open(MoneyKind.returned),
                child: const Text('Money returned'),
              ),
              if (!b.hasOpening)
                OutlinedButton(
                  onPressed: () => open(MoneyKind.opening),
                  child: const Text('Opening balance'),
                ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        if (b.lines.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Text('Nothing yet.', textAlign: TextAlign.center),
          ),
        for (final l in b.lines.reversed) _line(context, l, names, mine),
      ],
    );
  }

  Widget _line(
    BuildContext context,
    BalanceLine l,
    ExpenseNames names,
    bool mine,
  ) {
    final theme = Theme.of(context);
    final m = l.money;
    final e = l.expense;
    final canNote = m != null && _repo.can(Perm.expensesMoney);
    final canDelete = m != null && _repo.isDirector;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: Text(
          '${e?.item ?? m!.kind.label}  '
          '${l.change < 0 ? '−' : '+'}${moneyText(l.change.abs())}',
        ),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                l.date.longLabel,
                if (e != null) names.team(e),
                if (m != null && m.note.isNotEmpty) m.note,
              ].join(' · '),
            ),
            Text(
              'After it: ${balanceText(l.balance, mine: mine)}',
              style: TextStyle(color: _balanceColor(l.balance)),
            ),
            if (m != null) ...[
              Text(
                enteredText(m.byPhone, m.byName, m.at, _repo.myPhone),
                style: theme.textTheme.bodySmall,
              ),
              NotesList(notes: m.notes, myPhone: _repo.myPhone),
            ],
          ],
        ),
        trailing: e != null
            ? const Icon(Icons.chevron_right)
            : canNote || canDelete
            ? PopupMenuButton<String>(
                tooltip: 'More for this entry',
                onSelected: (v) => v == 'delete'
                    ? _delete(m)
                    : addNoteTo(
                        context,
                        '${m.kind.label}, ${moneyText(m.amount)}.',
                        (text) => _repo.addMoneyNote(m.id, text),
                      ),
                itemBuilder: (_) => [
                  if (canNote)
                    const PopupMenuItem(
                      value: 'note',
                      child: Text('Add a note'),
                    ),
                  if (canDelete)
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              )
            : null,
        onTap: e == null
            ? null
            : () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      ExpenseDetailPage(repository: _repo, expenseId: e.id),
                ),
              ),
      ),
    );
  }
}

/// Records money given to a supervisor (or paying them back), money they
/// returned, or their opening balance. Pops with true once saved.
class AddMoneyPage extends StatefulWidget {
  const AddMoneyPage({
    super.key,
    required this.repository,
    required this.balance,
    required this.kind,
  });

  final ExpenseRepository repository;
  final SupervisorBalance balance;
  final MoneyKind kind;

  @override
  State<AddMoneyPage> createState() => _AddMoneyPageState();
}

class _AddMoneyPageState extends State<AddMoneyPage> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  Day _date = Day.today();

  /// For an opening balance: the money is with them (true), or is to be
  /// paid to them (false).
  bool? _withThem;
  bool _triedSave = false;
  bool _busy = false;

  bool get _isOpening => widget.kind == MoneyKind.opening;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _triedSave = true);
    if (!_form.currentState!.validate() || (_isOpening && _withThem == null)) {
      return;
    }
    final b = widget.balance;
    final typed = double.parse(_amount.text.trim());
    final amount = _isOpening && _withThem == false ? -typed : typed;
    final after =
        b.balance + (widget.kind == MoneyKind.returned ? -amount : amount);
    final sure = await confirmSave(
      context,
      title: '${widget.kind.label}: ${moneyText(typed)}?',
      lines: [
        '${b.name}, ${_date.longLabel}.',
        'Then: ${balanceText(after, mine: false)}.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.addMoney(
        supervisorPhone: b.phone,
        supervisorName: b.name,
        kind: widget.kind,
        date: _date,
        amount: amount,
        note: _note.text,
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
    final b = widget.balance;
    final theme = Theme.of(context);
    return Scaffold(
      appBar: BrandAppBar(title: widget.kind.label),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(b.name, style: theme.textTheme.titleMedium),
            Text('Now: ${balanceText(b.balance, mine: false)}'),
            const SizedBox(height: 4),
            Text(switch (widget.kind) {
              MoneyKind.given =>
                'To spend, or to pay them back for what they spent.',
              MoneyKind.returned => 'Unused money they handed back.',
              MoneyKind.opening =>
                'What they already had, or were owed, before the firm started '
                    'using this. Once for each person.',
            }, style: theme.textTheme.bodySmall),
            if (_isOpening) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                children: [
                  ChoiceChip(
                    label: const Text('Money with them'),
                    selected: _withThem == true,
                    onSelected: (_) => setState(() => _withThem = true),
                  ),
                  ChoiceChip(
                    label: const Text('To be paid to them'),
                    selected: _withThem == false,
                    onSelected: (_) => setState(() => _withThem = false),
                  ),
                ],
              ),
              if (_triedSave && _withThem == null)
                Text(
                  'Pick one',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
            ],
            const SizedBox(height: 12),
            AmountField(controller: _amount, label: 'Amount'),
            const SizedBox(height: 8),
            DateTile(
              label: 'Date',
              day: _date,
              first: Day(2000, 1, 1),
              enabled: !_busy,
              onChanged: (d) => setState(() => _date = d),
            ),
            TextFormField(
              controller: _note,
              maxLength: AddedNote.maxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: busyIcon(_busy, Icons.check),
              label: const Text('Save'),
            ),
          ],
        ),
      ),
    );
  }
}
