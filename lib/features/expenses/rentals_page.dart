import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/added_note.dart';
import '../../core/models/app_user.dart';
import '../../core/models/attendance_report.dart' show shortDate;
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/expense.dart';
import '../../core/models/rental.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/streams_builder.dart';
import '../director/reports_page.dart' show moneyText;
import '../machinery/machinery_forms.dart';
import '../machinery/machinery_page.dart'
    show NotesList, confirmDelete, enteredText;
import 'expense_forms.dart';
import 'expenses_page.dart';

/// "₹8,000 a month".
String rentText(double rent, RentPer per) => '${moneyText(rent)} a ${per.name}';

/// "10 Dec 2026 – 31 Dec 2026, 22 days: ₹5,677 of ₹8,000".
String periodRentText(RentPeriod p) => [
  p.label,
  if (p.isPart) ', ${p.days} ${p.days == 1 ? 'day' : 'days'}',
  ': ${moneyText(p.rent)}',
  if (p.rent != p.fullRent) ' of ${moneyText(p.fullRent)}',
].join();

/// "Paid", "Part paid (₹2,000 of ₹5,000)" or "Unpaid".
String paidText(PeriodDue d) => switch (d.state) {
  PaidState.paid => 'Paid',
  PaidState.partPaid =>
    'Part paid (${moneyText(d.paid)} of ${moneyText(d.period.rent)})',
  PaidState.unpaid => 'Unpaid',
};

String _unpaidText(RentalAccount a) =>
    a.unpaid > 0 ? '${moneyText(a.unpaid)} unpaid' : 'All paid';

Color _unpaidColor(double unpaid) =>
    unpaid > 0 ? AppColors.pending : AppColors.present;

/// What is rented for [teamId], or for every team this person sees: those
/// running now first, then the ended ones.
class RentalsPage extends StatefulWidget {
  const RentalsPage({super.key, required this.repository, this.teamId});

  final ExpenseRepository repository;
  final String? teamId;

  @override
  State<RentalsPage> createState() => _RentalsPageState();
}

class _RentalsPageState extends State<RentalsPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchRentals(teamId: widget.teamId),
    _repo.watchRentalPayments(teamId: widget.teamId),
    _repo.watchTeams(),
  ];

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Rentals'),
    floatingActionButton: canAddFor(_repo, widget.teamId)
        ? FloatingActionButton.extended(
            onPressed: () => openForm(
              context,
              AddRentalPage(repository: _repo, teamId: widget.teamId),
              'Rental saved.',
            ),
            icon: const Icon(Icons.add),
            label: const Text('Add rental'),
          )
        : null,
    body: StreamsBuilder(
      streams: _streams,
      builder: (context, values) {
        final rentals = values[0]! as List<Rental>;
        final payments = values[1]! as List<Expense>;
        final names = ExpenseNames(
          teams: {for (final t in values[2]! as List<Team>) t.id: t.name},
        );
        if (rentals.isEmpty) {
          return const EmptyState(
            icon: Icons.car_rental_outlined,
            title: 'Nothing rented',
            message:
                'Things hired for a team, such as a mixer or scaffolding, show '
                'here with their rent and what is unpaid.',
          );
        }
        final running = rentals.where((r) => r.isRunning).length;
        Widget heading(String text) => Padding(
          padding: const EdgeInsets.only(top: 16),
          child: Text(text, style: Theme.of(context).textTheme.titleSmall),
        );
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
          children: [
            for (final (i, r) in rentals.indexed) ...[
              if (i == 0 && running > 0) heading('Running now'),
              if (i == running) heading('Ended'),
              _card(
                context,
                RentalAccount(r, payments, Day.today()),
                names.teamOf(r.teamId, r.teamName),
              ),
            ],
          ],
        );
      },
    ),
  );

  Widget _card(BuildContext context, RentalAccount a, String team) {
    final r = a.rental;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: Text(r.quantity == 1 ? r.item : '${r.quantity} × ${r.item}'),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                if (widget.teamId == null) team,
                rentText(r.rentOn(r.end ?? a.today), r.terms.per),
                r.end == null
                    ? 'from ${shortDate(r.start)}'
                    : '${shortDate(r.start)} – ${shortDate(r.end!)}',
              ].join(' · '),
            ),
            Text(
              _unpaidText(a),
              style: TextStyle(color: _unpaidColor(a.unpaid)),
            ),
          ],
        ),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                RentalPage(repository: _repo, rentalId: r.id, teamId: r.teamId),
          ),
        ),
      ),
    );
  }
}

/// One rental: its terms, each month or week with what was paid for it, its
/// payments and its notes.
class RentalPage extends StatefulWidget {
  const RentalPage({
    super.key,
    required this.repository,
    required this.rentalId,
    required this.teamId,
  });

  final ExpenseRepository repository;
  final String rentalId;
  final String teamId;

  @override
  State<RentalPage> createState() => _RentalPageState();
}

class _RentalPageState extends State<RentalPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchRentals(teamId: widget.teamId),
    _repo.watchRentalPayments(teamId: widget.teamId),
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];

  Future<void> _delete(RentalAccount a) async {
    if (a.payments.isNotEmpty) {
      showMessage(
        context,
        'It has payments. Delete those first, so no expense is left without '
        'its rental.',
      );
      return;
    }
    final sure = await confirmDelete(
      context,
      title: 'Delete this rental?',
      message:
          '${a.rental.item}, with its notes. If it went back, end it instead: '
          'deleting is only for a wrong entry.',
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deleteRental(a.rental.id);
      if (!mounted) return;
      showMessage(context, 'Rental deleted.');
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  void _pay(RentalAccount a, [PeriodDue? due]) => openForm(
    context,
    RecordPaymentPage(repository: _repo, account: a, initial: due),
    'Payment saved.',
  );

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final r = (values[0] as List<Rental>?)
          ?.where((r) => r.id == widget.rentalId)
          .firstOrNull;
      final a = r == null || loading != null
          ? null
          : RentalAccount(r, values[1]! as List<Expense>, Day.today());
      return Scaffold(
        appBar: BrandAppBar(
          title: r?.item ?? 'Rental',
          actions: [
            if (a != null && _repo.isDirector)
              IconButton(
                tooltip: 'Delete this rental',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(a),
              ),
          ],
        ),
        body:
            loading ??
            (a == null
                ? const EmptyState(
                    icon: Icons.car_rental_outlined,
                    title: 'Not found',
                    message: 'This rental was deleted.',
                  )
                : _body(
                    context,
                    a,
                    ExpenseNames(
                      categories: values[3]! as List<ExpenseCategory>,
                      teams: {
                        for (final t in values[2]! as List<Team>) t.id: t.name,
                      },
                    ),
                  )),
      );
    },
  );

  Widget _body(BuildContext context, RentalAccount a, ExpenseNames names) {
    final theme = Theme.of(context);
    final r = a.rental;
    final canPay = canAddFor(_repo, r.teamId);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 20, bottom: 4),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    Widget period(PeriodDue d, {bool next = false}) => ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(periodRentText(d.period)),
      subtitle: Text(
        next && d.state == PaidState.unpaid ? 'Not due yet' : paidText(d),
        style: TextStyle(
          color: next && d.state == PaidState.unpaid
              ? null
              : _unpaidColor(d.left),
        ),
      ),
      trailing: canPay && d.left > 0
          ? TextButton(
              onPressed: () => _pay(a, d),
              child: Text(next ? 'Pay early' : 'Pay'),
            )
          : null,
    );
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(
          r.quantity == 1 ? r.item : '${r.quantity} × ${r.item}',
          style: theme.textTheme.titleLarge,
        ),
        Text(
          _unpaidText(a),
          style: theme.textTheme.titleMedium?.copyWith(
            color: _unpaidColor(a.unpaid),
          ),
        ),
        const SizedBox(height: 12),
        Fact('Team', names.teamOf(r.teamId, r.teamName)),
        Fact('Rent', rentText(r.rentOn(r.end ?? a.today), r.terms.per)),
        Fact('Terms', r.terms.describe(r.start)),
        Fact('Started', r.start.longLabel),
        if (r.end case final end?)
          Fact(
            'Went back',
            [
              end.longLabel,
              if (r.endedByName.isNotEmpty) 'entered by ${r.endedByName}',
            ].join(', '),
          ),
        Fact('Rent so far', moneyText(a.due)),
        Fact('Paid', moneyText(a.paid)),
        if (r.supplier.isNotEmpty) Fact('Rented from', r.supplier),
        if (r.supplierPhone.isNotEmpty) Fact('Phone', r.supplierPhone),
        if (r.deposit case final deposit?)
          Fact('Deposit', '${moneyText(deposit)} (not an expense)'),
        if (r.note.isNotEmpty) Fact('Note', r.note),
        for (final c in r.changes)
          Fact(
            'Rent changed',
            '${rentText(c.rent, r.terms.per)} from ${shortDate(c.from)}'
                '${c.byName.isEmpty ? '' : ', by ${c.byName}'}',
          ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            if (canPay)
              FilledButton.icon(
                onPressed: () => _pay(a),
                icon: const Icon(Icons.payments_outlined),
                label: const Text('Record payment'),
              ),
            if (r.isRunning && _repo.can(Perm.expensesRentals)) ...[
              OutlinedButton(
                onPressed: () => openForm(
                  context,
                  ChangeRentPage(repository: _repo, rental: r),
                  'Rent changed.',
                ),
                child: const Text('Change rent'),
              ),
              OutlinedButton(
                onPressed: () => openForm(
                  context,
                  EndRentalPage(repository: _repo, account: a),
                  'Rental ended.',
                ),
                child: const Text('End rental'),
              ),
            ],
          ],
        ),
        if (!a.isDaily) ...[
          heading(r.terms.per == RentPer.month ? 'Months' : 'Weeks'),
          if (a.next case final next?) period(next, next: true),
          for (final d in a.periods.reversed) period(d),
        ],
        heading('Payments'),
        if (a.payments.isEmpty) const Text('None yet.'),
        for (final p in a.payments)
          ExpenseCard(
            expense: p,
            repository: _repo,
            names: names,
            showTeam: false,
          ),
        const Divider(height: 32),
        Text(
          enteredText(r.byPhone, r.byName, r.at, _repo.myPhone),
          style: theme.textTheme.bodySmall,
        ),
        NotesList(notes: r.notes, myPhone: _repo.myPhone),
        if (canPay)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => addNoteTo(
                context,
                '${r.item}, rented from ${shortDate(r.start)}.',
                (text) => _repo.addRentalNote(r.id, text),
              ),
              icon: const Icon(Icons.sticky_note_2_outlined),
              label: const Text('Add a note'),
            ),
          ),
      ],
    );
  }
}

/// Adds a rental, asking for its terms: nothing is picked beforehand. Pops
/// with true once saved.
class AddRentalPage extends StatefulWidget {
  const AddRentalPage({super.key, required this.repository, this.teamId});

  final ExpenseRepository repository;
  final String? teamId;

  @override
  State<AddRentalPage> createState() => _AddRentalPageState();
}

class _AddRentalPageState extends State<AddRentalPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];
  final _form = GlobalKey<FormState>();
  final _item = TextEditingController();
  final _quantity = TextEditingController(text: '1');
  final _rent = TextEditingController();
  final _supplier = TextEditingController();
  final _phone = TextEditingController();
  final _deposit = TextEditingController();
  final _note = TextEditingController();
  late String? _teamId = widget.teamId;
  Day _start = Day.today();
  ExpenseCategory? _category;
  RentPer? _per;

  /// Due on a fixed day, or counted from the start date.
  bool? _fixedDay;
  int? _dueDay;
  PartRent? _part;
  bool _triedSave = false;
  bool _busy = false;

  @override
  void dispose() {
    for (final c in [
      _item,
      _quantity,
      _rent,
      _supplier,
      _phone,
      _deposit,
      _note,
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  /// The terms as picked, or null while something is missing.
  RentTerms? get _terms {
    final part = _part;
    if (_per == RentPer.day) return const RentTerms.daily();
    if (_per == null || part == null || _fixedDay == null) return null;
    if (_fixedDay! && _dueDay == null) return null;
    final due = _fixedDay! ? _dueDay : null;
    return _per == RentPer.month
        ? RentTerms.monthly(dueDay: due, part: part)
        : RentTerms.weekly(dueDay: due, part: part);
  }

  Future<void> _save(List<Team> teams) async {
    setState(() => _triedSave = true);
    final terms = _terms;
    if (!_form.currentState!.validate() || terms == null) return;
    final team = teams.where((t) => t.id == _teamId).firstOrNull;
    if (team == null) return;
    final rental = Rental(
      id: '',
      teamId: team.id,
      teamName: team.name,
      item: _item.text.trim(),
      quantity: int.parse(_quantity.text.trim()),
      firstRent: double.parse(_rent.text.trim()),
      terms: terms,
      start: _start,
      categoryId: _category!.id,
      categoryName: _category!.name,
      supplier: _supplier.text,
      supplierPhone: _phone.text,
      deposit: double.tryParse(_deposit.text.trim()),
      note: _note.text,
      byPhone: _repo.myPhone,
      byName: _repo.myName,
    );
    final sure = await confirmSave(
      context,
      title: 'Save this rental?',
      lines: [
        '${rental.quantity} × ${rental.item} for ${team.name}, from '
            '${_start.longLabel}.',
        '${rentText(rental.firstRent, terms.per)}'
            '${rental.quantity > 1 ? ' for all of them' : ''}. '
            '${terms.describe(_start)}',
        terms.per == RentPer.day
            ? 'Rent up to today: '
                  '${moneyText(rental.dailyRentUntil(Day.today()))}.'
            : 'First rent: ${periodRentText(rental.periodAt(_start))}.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.addRental(rental);
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Widget _question<T>(
    String title,
    List<(T, String)> choices,
    T? picked,
    ValueChanged<T> onPicked,
  ) => Padding(
    padding: const EdgeInsets.only(top: 12),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final (value, label) in choices)
              ChoiceChip(
                label: Text(label),
                selected: picked == value,
                onSelected: (_) => setState(() => onPicked(value)),
              ),
          ],
        ),
        if (_triedSave && picked == null)
          Text(
            'Pick one',
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Add rental'),
    body: StreamsBuilder(
      streams: _streams,
      builder: (context, values) {
        final teams = teamsFor(_repo, values[0]! as List<Team>);
        final month = _per == RentPer.month;
        return Form(
          key: _form,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              TeamField(
                teams: teams,
                teamId: _teamId,
                fixed: widget.teamId != null,
                onChanged: (id) => setState(() => _teamId = id),
              ),
              const SizedBox(height: 8),
              TextFormField(
                controller: _item,
                maxLength: Rental.maxItem,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'What is rented',
                  hintText: 'e.g. Mixer',
                ),
                validator: (v) =>
                    (v ?? '').trim().isEmpty ? 'Type what is rented' : null,
              ),
              TextFormField(
                controller: _quantity,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(labelText: 'Quantity'),
                validator: (v) {
                  final n = int.tryParse((v ?? '').trim());
                  if (n == null || n < 1) return 'How many: 1 or more';
                  return n > Rental.maxQuantity
                      ? 'At most ${Rental.maxQuantity}'
                      : null;
                },
              ),
              const SizedBox(height: 16),
              AmountField(
                controller: _rent,
                label: 'Rent (for all of them together)',
              ),
              _question(
                'Rent is charged',
                const [
                  (RentPer.day, 'By the day'),
                  (RentPer.week, 'By the week'),
                  (RentPer.month, 'By the month'),
                ],
                _per,
                (per) {
                  // The 15th isn't a weekday.
                  if (per != _per) _dueDay = null;
                  _per = per;
                },
              ),
              if (_per != null && _per != RentPer.day) ...[
                _question(
                  'When is it due?',
                  const [
                    (true, 'On a fixed day'),
                    (false, 'Counted from the start date'),
                  ],
                  _fixedDay,
                  (fixed) => _fixedDay = fixed,
                ),
                if (_fixedDay == true)
                  DropdownButtonFormField<int>(
                    key: ValueKey(_per),
                    initialValue: _dueDay,
                    decoration: InputDecoration(
                      labelText: month ? 'Day of the month' : 'Day of the week',
                      helperText: month
                          ? 'In a month without that date, its last day.'
                          : null,
                    ),
                    items: [
                      for (var d = 1; d <= (month ? 31 : 7); d++)
                        DropdownMenuItem(
                          value: d,
                          child: Text(month ? ordinal(d) : weekdayName(d)),
                        ),
                    ],
                    validator: (v) => v == null ? 'Pick the day' : null,
                    onChanged: (d) => setState(() => _dueDay = d),
                  ),
                _question(
                  month ? 'Part month' : 'Part week',
                  const [
                    (PartRent.full, 'Full rent'),
                    (PartRent.days, 'Only the days used'),
                  ],
                  _part,
                  (part) => _part = part,
                ),
              ],
              const SizedBox(height: 8),
              DateTile(
                label: 'Start date',
                day: _start,
                first: Day(2000, 1, 1),
                enabled: !_busy,
                onChanged: (d) => setState(() => _start = d),
              ),
              CategoryField(
                repository: _repo,
                categories: values[1]! as List<ExpenseCategory>,
                category: _category,
                enabled: !_busy,
                onChanged: (c) => setState(() => _category = c),
              ),
              const Divider(height: 32),
              TextFormField(
                controller: _supplier,
                maxLength: Expense.maxSupplier,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Rented from (optional)',
                ),
              ),
              TextFormField(
                controller: _phone,
                maxLength: 20,
                keyboardType: TextInputType.phone,
                decoration: const InputDecoration(
                  labelText: 'Their phone number (optional)',
                ),
              ),
              AmountField(
                controller: _deposit,
                label: 'Deposit (optional, not an expense)',
                required: false,
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _note,
                maxLength: AddedNote.maxLength,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(labelText: 'Note (optional)'),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _busy ? null : () => _save(teams),
                icon: busyIcon(_busy, Icons.check),
                label: const Text('Save rental'),
              ),
            ],
          ),
        );
      },
    ),
  );
}

/// Records rent paid: saved as an ordinary expense of the team, marked with
/// the rental and the month or week it is for. Pops with true once saved.
class RecordPaymentPage extends StatefulWidget {
  const RecordPaymentPage({
    super.key,
    required this.repository,
    required this.account,
    this.initial,
  });

  final ExpenseRepository repository;
  final RentalAccount account;

  /// The month or week picked beforehand; else the oldest not fully paid.
  final PeriodDue? initial;

  @override
  State<RecordPaymentPage> createState() => _RecordPaymentPageState();
}

class _RecordPaymentPageState extends State<RecordPaymentPage> {
  ExpenseRepository get _repo => widget.repository;
  RentalAccount get _account => widget.account;
  Rental get _rental => _account.rental;
  late final _supervisors = <Stream<Object?>>[
    _repo.seesAllTeams
        ? _repo.watchSupervisors()
        : Stream.value(const <AppUser>[]),
  ];
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();

  /// Newest first, with the next one to pay early.
  late final _choices = [?_account.next, ..._account.periods.reversed];
  late PeriodDue? _due =
      widget.initial ??
      _account.periods.where((d) => d.left > 0).firstOrNull ??
      _choices.firstOrNull;
  late Payer? _payer = PaidByField.initialFor(_repo);
  Day _date = Day.today();
  PaymentMethod? _method;
  Uint8List? _bill;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _fillAmount();
  }

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  double get _left => _account.isDaily ? _account.unpaid : _due?.left ?? 0;

  void _fillAmount() => _amount.text = _left > 0 ? numberText(_left) : '';

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final amount = double.parse(_amount.text.trim());
    final payer = _payer!;
    if (amount > _left) {
      final sure = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('More than is due'),
          content: Text(
            '${_left > 0 ? 'Only ${moneyText(_left)} is left to pay' : 'Nothing is left to pay'}'
            '${_due == null ? '' : ' for ${_due!.period.label}'}. '
            'Save ${moneyText(amount)} anyway?',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Go back'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Pay more'),
            ),
          ],
        ),
      );
      if (sure != true || !mounted) return;
    }
    final sure = await confirmSave(
      context,
      title: 'Save ${moneyText(amount)} rent?',
      lines: [
        '${_rental.item}, ${_rental.teamName}'
            '${_due == null ? '' : ', for ${_due!.period.label}'}.',
        '${_date.longLabel}, paid by ${payer.text(_repo.myPhone)}.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await _repo.addExpense(
        ExpenseDraft(
          teamId: _rental.teamId,
          teamName: _rental.teamName,
          date: _date,
          item: 'Rent: ${_rental.item}',
          categoryId: _rental.categoryId,
          categoryName: _rental.categoryName,
          amount: amount,
          paidByPhone: payer.phone,
          paidByName: payer.name,
          supplier: _rental.supplier,
          method: _method,
          note: _note.text,
          rentalId: _rental.id,
          rentalPeriod: _due?.period.from,
        ),
        bill: _bill,
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Record payment'),
    body: StreamsBuilder(
      streams: _supervisors,
      builder: (context, values) => Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(_rental.item, style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 12),
            if (_account.isDaily)
              Text(
                'Rent so far ${moneyText(_account.due)}, paid '
                '${moneyText(_account.paid)}, ${_unpaidText(_account)}.',
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _due?.period.from.key,
                isExpanded: true,
                decoration: InputDecoration(
                  labelText: 'Which ${_rental.terms.per.name} is it for?',
                ),
                items: [
                  for (final d in _choices)
                    DropdownMenuItem(
                      value: d.period.from.key,
                      child: Text(
                        '${d.period.label} · ${paidText(d)}',
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: (key) => setState(() {
                  _due = _choices.firstWhere((d) => d.period.from.key == key);
                  _fillAmount();
                }),
              ),
            const SizedBox(height: 16),
            AmountField(controller: _amount, label: 'Amount'),
            const SizedBox(height: 8),
            DateTile(
              label: 'Date paid',
              day: _date,
              first: Day(2000, 1, 1),
              enabled: !_busy,
              onChanged: (d) => setState(() => _date = d),
            ),
            PaidByField(
              repository: _repo,
              supervisors: values[0]! as List<AppUser>,
              payer: _payer,
              onChanged: (p) => setState(() => _payer = p),
            ),
            const SizedBox(height: 16),
            MethodField(
              method: _method,
              onChanged: (m) => setState(() => _method = m),
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _note,
              maxLength: AddedNote.maxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Note (optional)'),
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
              label: const Text('Save payment'),
            ),
          ],
        ),
      ),
    ),
  );
}

/// A new rent from a month, week or day onwards. Pops with true once saved.
class ChangeRentPage extends StatefulWidget {
  const ChangeRentPage({
    super.key,
    required this.repository,
    required this.rental,
  });

  final ExpenseRepository repository;
  final Rental rental;

  @override
  State<ChangeRentPage> createState() => _ChangeRentPageState();
}

class _ChangeRentPageState extends State<ChangeRentPage> {
  Rental get _rental => widget.rental;
  final _form = GlobalKey<FormState>();
  final _rent = TextEditingController();
  Day? _from;
  bool _busy = false;

  /// The months or weeks it can start from: the next one, the one after,
  /// and those begun, newest first.
  late final List<RentPeriod> _periods = () {
    final next = _rental.nextPeriod(Day.today());
    return [
      if (next != null) ...[
        _rental.periodAt(next.to.next),
        next,
        ..._rental.periodsUntil(Day.today()).reversed,
      ],
    ];
  }();

  @override
  void initState() {
    super.initState();
    if (_rental.terms.per == RentPer.day) _from = Day.today();
  }

  @override
  void dispose() {
    _rent.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final rent = double.parse(_rent.text.trim());
    final sure = await confirmSave(
      context,
      title: 'Change the rent?',
      lines: [
        '${rentText(rent, _rental.terms.per)} from ${_from!.longLabel}.',
        'Rent before that date stays as it was.',
      ],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.changeRent(_rental.id, from: _from!, rent: rent);
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Change rent'),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(
            '${_rental.item}, now '
            '${rentText(_rental.rentOn(Day.today()), _rental.terms.per)}',
          ),
          const SizedBox(height: 16),
          AmountField(
            controller: _rent,
            label: 'New rent a ${_rental.terms.per.name}',
          ),
          const SizedBox(height: 16),
          if (_rental.terms.per == RentPer.day)
            DateTile(
              label: 'From',
              day: _from!,
              first: _rental.start,
              onChanged: (d) => setState(() => _from = d),
            )
          else
            DropdownButtonFormField<String>(
              isExpanded: true,
              decoration: InputDecoration(
                labelText: 'From which ${_rental.terms.per.name}?',
              ),
              items: [
                for (final p in _periods)
                  DropdownMenuItem(value: p.from.key, child: Text(p.label)),
              ],
              validator: (v) => v == null ? 'Pick one' : null,
              onChanged: (key) => setState(() => _from = Day.tryParse(key!)),
            ),
          const SizedBox(height: 24),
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

/// The date a rental went back. Pops with true once saved.
class EndRentalPage extends StatefulWidget {
  const EndRentalPage({
    super.key,
    required this.repository,
    required this.account,
  });

  final ExpenseRepository repository;
  final RentalAccount account;

  @override
  State<EndRentalPage> createState() => _EndRentalPageState();
}

class _EndRentalPageState extends State<EndRentalPage> {
  Rental get _rental => widget.account.rental;
  Day _end = Day.today();
  bool _busy = false;

  Future<void> _save(String last, String unpaid) async {
    final sure = await confirmSave(
      context,
      title: 'End this rental?',
      lines: ['${_rental.item} went back on ${_end.longLabel}.', last, unpaid],
    );
    if (!sure || !mounted) return;
    setState(() => _busy = true);
    try {
      await widget.repository.endRental(_rental.id, _end);
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ended = _rental.copyWith(end: _end);
    final after = RentalAccount(ended, widget.account.payments, Day.today());
    final last = after.isDaily
        ? 'Rent in all: ${moneyText(after.due)}.'
        : 'Last rent: ${periodRentText(ended.periodAt(_end))}.';
    final unpaid = after.unpaid > 0
        ? '${moneyText(after.unpaid)} will still be unpaid.'
        : 'Nothing will be unpaid.';
    return Scaffold(
      appBar: const BrandAppBar(title: 'End rental'),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(_rental.item, style: Theme.of(context).textTheme.titleMedium),
          DateTile(
            label: 'The day it went back',
            day: _end,
            first: _rental.start,
            enabled: !_busy,
            onChanged: (d) => setState(() => _end = d),
          ),
          const Text('That day is counted. No rent is charged after it.'),
          const SizedBox(height: 12),
          Text(last),
          Text(unpaid),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: _busy ? null : () => _save(last, unpaid),
            icon: busyIcon(_busy, Icons.check),
            label: const Text('End rental'),
          ),
        ],
      ),
    );
  }
}
