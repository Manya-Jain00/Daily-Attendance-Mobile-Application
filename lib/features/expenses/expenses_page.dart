import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/export/expenses_workbook.dart';
import '../../core/export/xlsx.dart' show xlsxMimeType;
import '../../core/models/access.dart';
import '../../core/models/attendance_report.dart'
    show ReportPeriod, safeFileName, shortDate;
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/expense.dart';
import '../../core/models/rental.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/streams_builder.dart';
import '../director/reports_page.dart'
    show ShareFile, moneyText, shareWithPhone;
import '../machinery/machinery_forms.dart';
import '../machinery/machinery_page.dart'
    show BillRow, NotesList, confirmDelete, enteredText, whoText;
import 'categories_page.dart';
import 'expense_forms.dart';
import 'pending_page.dart';
import 'rentals_page.dart';
import 'supervisor_money_page.dart';

/// Opens [page] and says [saved] if it pops with true, or what it pops
/// with if that is a text.
Future<void> openForm(BuildContext context, Widget page, String saved) async {
  final done = await Navigator.of(context)
      .push<Object>(MaterialPageRoute(builder: (_) => page));
  if (!context.mounted) return;
  if (done is String) {
    showMessage(context, done);
  } else if (done == true) {
    showMessage(context, saved);
  }
}

/// Asks for a note and saves it with [save].
Future<void> addNoteTo(
  BuildContext context,
  String about,
  Future<void> Function(String text) save,
) async {
  final text = await showDialog<String>(
    context: context,
    builder: (_) => NoteDialog(about: about),
  );
  if (text == null || text.trim().isEmpty || !context.mounted) return;
  try {
    await save(text);
    if (context.mounted) showMessage(context, 'Note added.');
  } on DataFailure catch (e) {
    if (context.mounted) showMessage(context, e.message);
  }
}

/// Shares an Excel file made by [make], showing what went wrong if it fails.
Future<void> shareExcel(
  BuildContext context,
  ShareFile share, {
  required String name,
  required Future<Uint8List> Function() make,
}) async {
  final box = context.findRenderObject() as RenderBox?;
  final origin = box == null ? null : box.localToGlobal(Offset.zero) & box.size;
  try {
    await share(
      fileName: '${safeFileName(name)}.xlsx',
      bytes: await make(),
      mimeType: xlsxMimeType,
      subject: name,
      origin: origin,
    );
  } on Exception catch (e) {
    if (context.mounted) {
      showMessage(
        context,
        e is DataFailure ? e.message : 'Could not share the file: $e',
      );
    }
  }
}

/// A label and its value, on the detail pages.
class Fact extends StatelessWidget {
  const Fact(this.label, this.value, {super.key});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 130,
          child: Text(
            label,
            style: TextStyle(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        Expanded(child: Text(value)),
      ],
    ),
  );
}

/// The top-bar button that opens the team expenses.
class ExpensesButton extends StatelessWidget {
  const ExpensesButton({super.key, required this.repository});

  final ExpenseRepository repository;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Team expenses',
    icon: const Icon(Icons.receipt_long_outlined),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ExpensesPage(repository: repository),
      ),
    ),
  );
}

/// Team expenses (Phase 24): what each team buys, with the bill, what is
/// rented for it, and the money supervisors hold. Separate from advances:
/// it never changes Dihadi or pay.
///
/// A card for each team, and All teams. A supervisor sees only their own
/// teams, and with one team goes straight to its page.
class ExpensesPage extends StatelessWidget {
  const ExpensesPage({
    super.key,
    required this.repository,
    this.share = shareWithPhone,
  });

  final ExpenseRepository repository;
  final ShareFile share;

  /// Supervisors, director access, and Custom access that sees expenses.
  static bool opensFor(ExpenseRepository repository) =>
      !repository.seesAllTeams ||
      const [
        Perm.expensesSee,
        Perm.expensesAdd,
        Perm.expensesRentals,
        Perm.expensesMoney,
      ].any(repository.can);

  @override
  Widget build(BuildContext context) =>
      !repository.seesAllTeams && repository.myTeamIds.length == 1
      ? TeamExpensesPage(
          repository: repository,
          share: share,
          teamId: repository.myTeamIds.single,
          isHome: true,
        )
      : _TeamCardsPage(repository: repository, share: share);
}

/// Whether [repository]'s person can add for [teamId] (null for any team).
bool canAddFor(ExpenseRepository repository, [String? teamId]) =>
    repository.can(Perm.expensesAdd) ||
    (!repository.seesAllTeams &&
        (teamId == null
            ? repository.myTeamIds.isNotEmpty
            : repository.myTeamIds.contains(teamId)));

class _TeamCardsPage extends StatefulWidget {
  const _TeamCardsPage({required this.repository, required this.share});

  final ExpenseRepository repository;
  final ShareFile share;

  @override
  State<_TeamCardsPage> createState() => _TeamCardsPageState();
}

class _TeamCardsPageState extends State<_TeamCardsPage> {
  ExpenseRepository get _repo => widget.repository;
  final _today = Day.today();
  late final _streams = <Stream<Object?>>[
    _repo.watchTeams(),
    _repo.watchExpenses(Day(_today.year, _today.month, 1), _today),
  ];

  void _open(Widget page) =>
      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => page));

  Widget _card(String name, IconData icon, List<Expense> month, String? id) {
    final today = [
      for (final e in month)
        if (e.date == _today) e,
    ];
    final bills = today.length;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        leading: Icon(icon),
        title: Text(name),
        subtitle: Text(
          'Today ${moneyText(Expense.total(today))} · '
          '$bills ${bills == 1 ? 'bill' : 'bills'}\n'
          'This month ${moneyText(Expense.total(month))}',
        ),
        isThreeLine: true,
        trailing: const Icon(Icons.chevron_right),
        onTap: () => _open(
          TeamExpensesPage(repository: _repo, teamId: id, share: widget.share),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: BrandAppBar(
      title: 'Team expenses',
      actions: [
        if (_repo.can(Perm.expensesAdd))
          IconButton(
            tooltip: 'Expense categories',
            icon: const Icon(Icons.sell_outlined),
            onPressed: () => _open(CategoriesPage(repository: _repo)),
          ),
      ],
    ),
    floatingActionButton: canAddFor(_repo)
        ? FloatingActionButton.extended(
            onPressed: () => openForm(
              context,
              AddExpensePage(repository: _repo),
              'Expense saved.',
            ),
            icon: const Icon(Icons.add),
            label: const Text('Add expense'),
          )
        : null,
    body: StreamsBuilder(
      streams: _streams,
      builder: (context, values) {
        final teams = teamsFor(_repo, values[0]! as List<Team>);
        final expenses = values[1]! as List<Expense>;
        return ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
          children: [
            MoneyCard(repository: _repo, share: widget.share),
            PendingCard(repository: _repo),
            if (teams.isEmpty)
              const Padding(
                padding: EdgeInsets.only(top: 24),
                child: Text('No teams yet.', textAlign: TextAlign.center),
              )
            else
              _card(
                _repo.seesAllTeams ? 'All teams' : 'All my teams',
                Icons.workspaces_outline,
                expenses,
                null,
              ),
            for (final t in teams)
              _card(t.name, Icons.groups_outlined, [
                for (final e in expenses)
                  if (e.teamId == t.id) e,
              ], t.id),
          ],
        );
      },
    ),
  );
}

enum _Span { day, month, dates }

/// A team's expenses day by day, or with [teamId] null every team's that
/// this person sees.
class TeamExpensesPage extends StatefulWidget {
  const TeamExpensesPage({
    super.key,
    required this.repository,
    required this.teamId,
    this.isHome = false,
    this.share = shareWithPhone,
  });

  final ExpenseRepository repository;
  final String? teamId;

  /// Opened straight away for a supervisor with one team: shows their
  /// money here, as there is no page of cards.
  final bool isHome;
  final ShareFile share;

  @override
  State<TeamExpensesPage> createState() => _TeamExpensesPageState();
}

class _TeamExpensesPageState extends State<TeamExpensesPage> {
  ExpenseRepository get _repo => widget.repository;
  _Span _span = _Span.month;
  ReportPeriod _period = ReportPeriod.month(Day.today().monthOf);

  /// Null for every category.
  String? _category;
  late List<Stream<Object?>> _streams = _open();

  List<Stream<Object?>> _open() => [
    _repo.watchTeams(),
    _repo.watchCategories(),
    _repo.watchExpenses(_period.from, _period.to, teamId: widget.teamId),
  ];

  void _show(_Span span, ReportPeriod period) => setState(() {
    _span = span;
    _period = period;
    _streams = _open();
  });

  Future<void> _pick(_Span span) async {
    final today = Day.today();
    switch (span) {
      case _Span.day:
        _show(span, ReportPeriod(today, today));
      case _Span.month:
        _show(span, ReportPeriod.month(today.monthOf));
      case _Span.dates:
        DateTime date(Day d) => DateTime(d.year, d.month, d.day);
        final to = _period.to > today ? today : _period.to;
        final range = await showDateRangePicker(
          context: context,
          firstDate: DateTime(2000),
          lastDate: date(today),
          initialDateRange: DateTimeRange(
            start: date(_period.from > to ? to : _period.from),
            end: date(to),
          ),
        );
        if (range != null && mounted) {
          _show(span, ReportPeriod(Day.of(range.start), Day.of(range.end)));
        }
    }
  }

  /// One day or month back (-1) or on (1).
  void _step(int by) => _show(
    _span,
    _span == _Span.day
        ? ReportPeriod(_period.from.addDays(by), _period.from.addDays(by))
        : ReportPeriod.month(
            by < 0 ? _period.from.monthOf.previous : _period.from.monthOf.next,
          ),
  );

  Future<void> _share(
    BuildContext context,
    String title,
    List<Expense> expenses,
    ExpenseNames names,
  ) => shareExcel(
    context,
    widget.share,
    name: '$title expenses ${_period.key}',
    make: () async => expensesWorkbook(
      period: _period,
      expenses: expenses,
      rentals: await _repo.watchRentals(teamId: widget.teamId).first,
      payments: await _repo.watchRentalPayments(teamId: widget.teamId).first,
      names: names,
      today: Day.today(),
      team: widget.teamId == null ? null : title,
      pending: await _repo.watchPending(teamId: widget.teamId).first,
    ),
  );

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    key: ObjectKey(_streams),
    streams: _streams,
    builder: (context, loading, values) {
      final teams = (values[0] as List<Team>?) ?? const [];
      final categories = (values[1] as List<ExpenseCategory>?) ?? const [];
      final expenses = (values[2] as List<Expense>?) ?? const [];
      final names = ExpenseNames(
        categories: categories,
        teams: {for (final t in teams) t.id: t.name},
      );
      final id = widget.teamId;
      final title = id == null
          ? (_repo.seesAllTeams ? 'All teams' : 'All my teams')
          : names.teamOf(id, 'Team');
      return Scaffold(
        appBar: BrandAppBar(
          title: title,
          actions: [
            if (loading == null)
              Builder(
                builder: (context) => IconButton(
                  tooltip: 'Share as Excel',
                  icon: const Icon(Icons.ios_share),
                  onPressed: () => _share(context, title, expenses, names),
                ),
              ),
          ],
        ),
        floatingActionButton: canAddFor(_repo, id)
            ? FloatingActionButton.extended(
                onPressed: () => openForm(
                  context,
                  AddExpensePage(repository: _repo, teamId: id),
                  'Expense saved.',
                ),
                icon: const Icon(Icons.add),
                label: const Text('Add expense'),
              )
            : null,
        body: Column(
          children: [
            _periodBar(context),
            Expanded(child: loading ?? _list(context, expenses, names)),
          ],
        ),
      );
    },
  );

  Widget _periodBar(BuildContext context) {
    final today = Day.today();
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
      child: Column(
        children: [
          SegmentedButton<_Span>(
            segments: const [
              ButtonSegment(value: _Span.day, label: Text('Day')),
              ButtonSegment(value: _Span.month, label: Text('Month')),
              ButtonSegment(value: _Span.dates, label: Text('Dates')),
            ],
            selected: {_span},
            // Dates can be tapped again, to pick others.
            emptySelectionAllowed: true,
            onSelectionChanged: (s) => _pick(s.isEmpty ? _span : s.first),
          ),
          Row(
            children: [
              if (_span != _Span.dates)
                IconButton(
                  tooltip: 'Earlier',
                  icon: const Icon(Icons.chevron_left),
                  onPressed: () => _step(-1),
                ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Text(
                    _span == _Span.day ? _period.from.longLabel : _period.label,
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
              ),
              if (_span != _Span.dates)
                IconButton(
                  tooltip: 'Later',
                  icon: const Icon(Icons.chevron_right),
                  onPressed: _period.to < today ? () => _step(1) : null,
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _list(BuildContext context, List<Expense> all, ExpenseNames names) {
    final theme = Theme.of(context);
    final byCategory = totalsBy(all, names.category);
    // One picked in another month may have nothing here.
    final category = byCategory.any((c) => c.name == _category)
        ? _category
        : null;
    final shown = [
      for (final e in all)
        if (category == null || names.category(e) == category) e,
    ];
    final days = <Day, List<Expense>>{};
    for (final e in shown) {
      (days[e.date] ??= []).add(e);
    }
    final count = shown.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      children: [
        if (widget.isHome) MoneyCard(repository: _repo, share: widget.share),
        RentalsCard(repository: _repo, teamId: widget.teamId),
        PendingCard(repository: _repo, teamId: widget.teamId),
        Card(
          margin: const EdgeInsets.only(top: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  moneyText(Expense.total(shown)),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: theme.colorScheme.primary,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text('$count ${count == 1 ? 'expense' : 'expenses'}'),
                if (byCategory.length > 1) ...[
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    children: [
                      for (final c in byCategory)
                        FilterChip(
                          label: Text('${c.name} ${moneyText(c.total)}'),
                          selected: c.name == category,
                          onSelected: (on) =>
                              setState(() => _category = on ? c.name : null),
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
        if (shown.isEmpty)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Text('No expenses here.', textAlign: TextAlign.center),
          ),
        for (final day in days.entries) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    day.key.longLabel,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Text(
                  moneyText(Expense.total(day.value)),
                  style: theme.textTheme.titleSmall,
                ),
              ],
            ),
          ),
          for (final e in day.value)
            ExpenseCard(
              expense: e,
              repository: _repo,
              names: names,
              showTeam: widget.teamId == null,
            ),
        ],
      ],
    );
  }
}

/// One expense in a list; opens its page.
class ExpenseCard extends StatelessWidget {
  const ExpenseCard({
    super.key,
    required this.expense,
    required this.repository,
    required this.names,
    required this.showTeam,
  });

  final Expense expense;
  final ExpenseRepository repository;
  final ExpenseNames names;
  final bool showTeam;

  @override
  Widget build(BuildContext context) {
    final e = expense;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: ListTile(
        title: Text(e.item),
        subtitle: Text(
          [
            if (showTeam) names.team(e),
            names.category(e),
            if (e.rentalPeriod case final p?) 'rent from ${shortDate(p)}',
            'paid by ${e.paidByFirm ? 'the firm' : whoText(e.paidByPhone, e.paidByName, repository.myPhone)}',
            if (e.received case final r?) 'goods came ${shortDate(r)}',
            if (!e.hasBill) noBill,
            if (e.notes.isNotEmpty) 'has a note',
          ].join(' · '),
        ),
        trailing: Text(
          moneyText(e.amount),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) =>
                ExpenseDetailPage(repository: repository, expenseId: e.id),
          ),
        ),
      ),
    );
  }
}

/// All of one expense: its details, its bill, who entered it and its notes.
class ExpenseDetailPage extends StatefulWidget {
  const ExpenseDetailPage({
    super.key,
    required this.repository,
    required this.expenseId,
  });

  final ExpenseRepository repository;
  final String expenseId;

  @override
  State<ExpenseDetailPage> createState() => _ExpenseDetailPageState();
}

class _ExpenseDetailPageState extends State<ExpenseDetailPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchExpense(widget.expenseId),
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];

  /// Read once there is one.
  Future<Uint8List?>? _bill;

  Future<void> _addBill() async {
    final bill = await pickBillPhoto(context);
    if (bill == null || !mounted) return;
    try {
      await _repo.addExpenseBill(widget.expenseId, bill);
      if (mounted) showMessage(context, 'Bill added.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _delete(Expense e) async {
    final sure = await confirmDelete(
      context,
      title: 'Delete this expense?',
      message:
          '${e.item}, ${moneyText(e.amount)} on ${e.date.longLabel}, with its '
          'bill and notes.'
          '${e.paidByFirm ? '' : ' It goes back on the money with ${e.paidByName}.'}'
          ' If something was wrong, enter it again correctly afterwards.',
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deleteExpense(e);
      if (!mounted) return;
      showMessage(context, 'Expense deleted.');
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final e = values[0] as Expense?;
      return Scaffold(
        appBar: BrandAppBar(
          title: 'Expense',
          actions: [
            if (e != null && _repo.isDirector)
              IconButton(
                tooltip: 'Delete this expense',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(e),
              ),
          ],
        ),
        body:
            loading ??
            (e == null
                ? const EmptyState(
                    icon: Icons.receipt_long_outlined,
                    title: 'Not found',
                    message: 'This expense was deleted.',
                  )
                : _body(
                    context,
                    e,
                    ExpenseNames(
                      categories: values[2]! as List<ExpenseCategory>,
                      teams: {
                        for (final t in values[1]! as List<Team>) t.id: t.name,
                      },
                    ),
                  )),
      );
    },
  );

  Widget _body(BuildContext context, Expense e, ExpenseNames names) {
    final theme = Theme.of(context);
    final canAdd = canAddFor(_repo, e.teamId);
    if (e.hasBill) _bill ??= _repo.readExpenseBill(e.id);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(e.item, style: theme.textTheme.titleLarge),
        Text(
          moneyText(e.amount),
          style: theme.textTheme.headlineSmall?.copyWith(
            color: theme.colorScheme.primary,
            fontWeight: FontWeight.w700,
          ),
        ),
        const SizedBox(height: 12),
        Fact('Team', names.team(e)),
        Fact(e.wasPending ? 'Date paid' : 'Date', e.date.longLabel),
        if (e.wasPending) Fact('Goods came', receivedText(e, _repo.myPhone)),
        Fact('Category', names.category(e)),
        if (e.isRent)
          Fact(
            'Rent',
            e.rentalPeriod == null
                ? 'By the day'
                : 'For the ${shortDate(e.rentalPeriod!)} rent',
          ),
        Fact(
          'Paid by',
          [
            e.paidByFirm
                ? 'The firm'
                : whoText(e.paidByPhone, e.paidByName, _repo.myPhone),
            if (e.method case final m?) m.label,
          ].join(' · '),
        ),
        if (e.quantityText.isNotEmpty) Fact('Quantity', e.quantityText),
        if (e.supplier.isNotEmpty) Fact('Shop or supplier', e.supplier),
        if (e.billNo.isNotEmpty) Fact('Bill number', e.billNo),
        if (e.note.isNotEmpty) Fact('Note', e.note),
        const SizedBox(height: 8),
        if (e.hasBill)
          BillRow(bill: _bill!, onAdd: null)
        else
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              const Text(noBill, style: TextStyle(color: AppColors.pending)),
              if (canAdd)
                TextButton.icon(
                  onPressed: _addBill,
                  icon: const Icon(Icons.add_a_photo_outlined),
                  label: const Text("Add the bill's photo"),
                ),
            ],
          ),
        const Divider(height: 32),
        Text(
          enteredText(e.byPhone, e.byName, e.at, _repo.myPhone),
          style: theme.textTheme.bodySmall,
        ),
        NotesList(notes: e.notes, myPhone: _repo.myPhone),
        if (canAdd)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => addNoteTo(
                context,
                '${e.item}, ${moneyText(e.amount)}.',
                (text) => _repo.addExpenseNote(e.id, text),
              ),
              icon: const Icon(Icons.sticky_note_2_outlined),
              label: const Text('Add a note'),
            ),
          ),
      ],
    );
  }
}

/// Opens the rentals of [teamId] (null for every team), with how many are
/// running and what is unpaid.
class RentalsCard extends StatefulWidget {
  const RentalsCard({super.key, required this.repository, this.teamId});

  final ExpenseRepository repository;
  final String? teamId;

  @override
  State<RentalsCard> createState() => _RentalsCardState();
}

class _RentalsCardState extends State<RentalsCard> {
  late final _streams = <Stream<Object?>>[
    widget.repository.watchRentals(teamId: widget.teamId),
    widget.repository.watchRentalPayments(teamId: widget.teamId),
  ];

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final String text;
      if (loading != null) {
        text = ' ';
      } else {
        final rentals = values[0]! as List<Rental>;
        final payments = values[1]! as List<Expense>;
        final running = rentals.where((r) => r.isRunning).length;
        final unpaid = rentals.fold(
          0.0,
          (s, r) => s + RentalAccount(r, payments, Day.today()).unpaid,
        );
        text = rentals.isEmpty
            ? 'Things hired for the team'
            : '$running running · '
                  '${unpaid > 0 ? '${moneyText(unpaid)} unpaid' : 'all paid'}';
      }
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const Icon(Icons.car_rental_outlined),
          title: const Text('Rentals'),
          subtitle: Text(text),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => RentalsPage(
                repository: widget.repository,
                teamId: widget.teamId,
              ),
            ),
          ),
        ),
      );
    },
  );
}
