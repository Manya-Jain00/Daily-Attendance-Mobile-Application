import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/models/company.dart';
import '../../core/models/day.dart';
import '../../core/models/expense.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/streams_builder.dart';
import '../director/reports_page.dart' show moneyText;
import '../machinery/machinery_page.dart'
    show NotesList, confirmDelete, enteredText, whoText;
import 'expense_forms.dart';
import 'expenses_page.dart';

/// "today", "1 day ago", "5 days ago".
String waitingText(PendingExpense p, Day today) =>
    switch (p.daysWaiting(today)) {
      <= 0 => 'today',
      1 => '1 day ago',
      final n => '$n days ago',
    };

/// Opens the pending payments of [teamId] (null for every team), with how
/// many there are and what is to pay.
class PendingCard extends StatefulWidget {
  const PendingCard({super.key, required this.repository, this.teamId});

  final ExpenseRepository repository;
  final String? teamId;

  @override
  State<PendingCard> createState() => _PendingCardState();
}

class _PendingCardState extends State<PendingCard> {
  late final _stream = widget.repository.watchPending(teamId: widget.teamId);

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: [_stream],
    builder: (context, loading, values) {
      final pending = (values[0] as List<PendingExpense>?) ?? const [];
      final count = pending.length;
      final String text = loading != null
          ? ' '
          : count == 0
          ? 'Nothing to pay'
          : '$count to pay · ${moneyText(PendingExpense.total(pending))}';
      return Card(
        margin: const EdgeInsets.only(top: 8),
        child: ListTile(
          leading: const Icon(Icons.schedule),
          title: const Text('Pending payments'),
          subtitle: Text(
            text,
            style: count == 0
                ? null
                : const TextStyle(color: AppColors.pending),
          ),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => PendingPage(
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

/// Goods got and not paid for yet, the longest waiting first. None of it is
/// in the team's expenses until it is marked as paid.
class PendingPage extends StatefulWidget {
  const PendingPage({super.key, required this.repository, this.teamId});

  final ExpenseRepository repository;
  final String? teamId;

  @override
  State<PendingPage> createState() => _PendingPageState();
}

class _PendingPageState extends State<PendingPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchPending(teamId: widget.teamId),
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final pending = (values[0] as List<PendingExpense>?) ?? const [];
      final teams = {
        for (final t in (values[1] as List<Team>?) ?? const <Team>[])
          t.id: t.name,
      };
      final categories = {
        for (final c
            in (values[2] as List<ExpenseCategory>?) ??
                const <ExpenseCategory>[])
          c.id: c.name,
      };
      final id = widget.teamId;
      return Scaffold(
        appBar: BrandAppBar(
          title: id == null
              ? 'Pending payments'
              : 'Pending, ${teams[id] ?? 'team'}',
        ),
        floatingActionButton: canAddFor(_repo, id)
            ? FloatingActionButton.extended(
                onPressed: () => openForm(
                  context,
                  AddExpensePage(repository: _repo, teamId: id, later: true),
                  savedPending,
                ),
                icon: const Icon(Icons.add),
                label: const Text('Pay later'),
              )
            : null,
        body:
            loading ??
            _list(
              context,
              pending,
              (p) => teams[p.teamId] ?? p.teamName,
              (p) => categories[p.categoryId] ?? p.categoryName,
            ),
      );
    },
  );

  Widget _list(
    BuildContext context,
    List<PendingExpense> pending,
    String Function(PendingExpense) team,
    String Function(PendingExpense) category,
  ) {
    final theme = Theme.of(context);
    final today = Day.today();
    final count = pending.length;
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Card(
          margin: const EdgeInsets.only(top: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  moneyText(PendingExpense.total(pending)),
                  style: theme.textTheme.headlineSmall?.copyWith(
                    color: count == 0
                        ? theme.colorScheme.primary
                        : AppColors.pending,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                Text(
                  count == 0
                      ? 'Nothing to pay'
                      : '$count to pay, not in the expenses until paid',
                ),
              ],
            ),
          ),
        ),
        if (count == 0)
          const Padding(
            padding: EdgeInsets.only(top: 24),
            child: Text(
              'Goods got and paid for later show here. Add them with Pay '
              'later on Add expense.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final p in pending)
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              title: Text(p.item),
              subtitle: Text(
                [
                  if (widget.teamId == null) team(p),
                  category(p),
                  if (p.supplier.isNotEmpty) p.supplier,
                  'came ${waitingText(p, today)}',
                  if (p.notes.isNotEmpty) 'has a note',
                ].join(' · '),
              ),
              trailing: Text(
                moneyText(p.amount),
                style: theme.textTheme.titleMedium,
              ),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) =>
                      PendingDetailPage(repository: _repo, pendingId: p.id),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// One pending payment: its details, who entered it, its notes, and Mark as
/// paid.
class PendingDetailPage extends StatefulWidget {
  const PendingDetailPage({
    super.key,
    required this.repository,
    required this.pendingId,
  });

  final ExpenseRepository repository;
  final String pendingId;

  @override
  State<PendingDetailPage> createState() => _PendingDetailPageState();
}

class _PendingDetailPageState extends State<PendingDetailPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[
    _repo.watchPendingOne(widget.pendingId),
    _repo.watchTeams(),
    _repo.watchCategories(),
  ];

  /// Once paid it is gone from here: back to the list.
  bool _paid = false;

  Future<void> _pay(PendingExpense p) async {
    final done = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => PayPendingPage(repository: _repo, pending: p),
      ),
    );
    if (done != true || !mounted) return;
    _paid = true;
    showMessage(context, 'Marked as paid. It is in the expenses now.');
    Navigator.pop(context);
  }

  Future<void> _delete(PendingExpense p) async {
    final sure = await confirmDelete(
      context,
      title: 'Delete this pending payment?',
      message:
          '${p.item}, ${moneyText(p.amount)}, came on ${p.date.longLabel}, '
          'with its notes. For one entered by mistake: once it is paid, use '
          'Mark as paid instead.',
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deletePending(p.id);
      if (!mounted) return;
      showMessage(context, 'Pending payment deleted.');
      Navigator.pop(context);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final p = values[0] as PendingExpense?;
      return Scaffold(
        appBar: BrandAppBar(
          title: 'Pending payment',
          actions: [
            if (p != null && _repo.isDirector)
              IconButton(
                tooltip: 'Delete this pending payment',
                icon: const Icon(Icons.delete_outline),
                onPressed: () => _delete(p),
              ),
          ],
        ),
        body:
            loading ??
            (p == null
                ? EmptyState(
                    icon: Icons.schedule,
                    title: _paid ? 'Paid' : 'Not pending',
                    message:
                        'It was marked as paid (it is in the expenses), or '
                        'deleted.',
                  )
                : _body(
                    context,
                    p,
                    {for (final t in values[1]! as List<Team>) t.id: t.name},
                    {
                      for (final c in values[2]! as List<ExpenseCategory>)
                        c.id: c.name,
                    },
                  )),
      );
    },
  );

  Widget _body(
    BuildContext context,
    PendingExpense p,
    Map<String, String> teams,
    Map<String, String> categories,
  ) {
    final theme = Theme.of(context);
    final canAdd = canAddFor(_repo, p.teamId);
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(p.item, style: theme.textTheme.titleLarge),
        Text(
          moneyText(p.amount),
          style: theme.textTheme.headlineSmall?.copyWith(
            color: AppColors.pending,
            fontWeight: FontWeight.w700,
          ),
        ),
        const Text('To pay. Not in the expenses until it is marked as paid.'),
        const SizedBox(height: 12),
        Fact('Team', teams[p.teamId] ?? p.teamName),
        Fact(
          'Goods came',
          '${p.date.longLabel} (${waitingText(p, Day.today())})',
        ),
        Fact('Category', categories[p.categoryId] ?? p.categoryName),
        if (p.quantityText.isNotEmpty) Fact('Quantity', p.quantityText),
        if (p.supplier.isNotEmpty) Fact('Shop or supplier', p.supplier),
        if (p.billNo.isNotEmpty) Fact('Bill number', p.billNo),
        if (p.note.isNotEmpty) Fact('Note', p.note),
        if (canAdd) ...[
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: () => _pay(p),
            icon: const Icon(Icons.payments_outlined),
            label: const Text('Mark as paid'),
          ),
        ],
        const Divider(height: 32),
        Text(
          enteredText(p.byPhone, p.byName, p.at, _repo.myPhone),
          style: theme.textTheme.bodySmall,
        ),
        NotesList(notes: p.notes, myPhone: _repo.myPhone),
        if (canAdd)
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: () => addNoteTo(
                context,
                '${p.item}, ${moneyText(p.amount)}.',
                (text) => _repo.addPendingNote(p.id, text),
              ),
              icon: const Icon(Icons.sticky_note_2_outlined),
              label: const Text('Add a note'),
            ),
          ),
      ],
    );
  }
}

/// Who entered goods that were paid later, for an expense's page.
String receivedText(Expense e, String myPhone) =>
    '${e.received!.longLabel}, entered by '
    '${whoText(e.receivedByPhone, e.receivedByName, myPhone)}';
