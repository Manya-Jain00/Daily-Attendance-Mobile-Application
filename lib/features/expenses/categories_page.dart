import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/expense_repository.dart';
import '../../core/models/expense.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/streams_builder.dart';
import '../machinery/machinery_page.dart' show confirmDelete;
import 'expense_forms.dart';

/// The firm's expense categories: the accountant and the director rename
/// and hide them; only the director deletes one.
class CategoriesPage extends StatefulWidget {
  const CategoriesPage({super.key, required this.repository});

  final ExpenseRepository repository;

  @override
  State<CategoriesPage> createState() => _CategoriesPageState();
}

class _CategoriesPageState extends State<CategoriesPage> {
  ExpenseRepository get _repo => widget.repository;
  late final _streams = <Stream<Object?>>[_repo.watchCategories()];

  Future<void> _try(Future<String?> Function() action) async {
    try {
      final message = await action();
      if (message != null && mounted) showMessage(context, message);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<String?> _askName(String title, [String initial = '']) =>
      showDialog<String>(
        context: context,
        builder: (_) => CategoryNameDialog(title: title, initial: initial),
      );

  Future<void> _add() async {
    final name = await _askName('New category');
    if (name == null) return;
    await _try(() async {
      final c = await _repo.addCategory(name);
      return '"${c.name}" is on the list${c.hidden ? ', hidden' : ''}.';
    });
  }

  Future<void> _rename(ExpenseCategory c) async {
    final name = await _askName('Rename "${c.name}"', c.name);
    if (name == null || name == c.name) return;
    await _try(() async {
      await _repo.renameCategory(c.id, name);
      return 'Renamed, on past expenses too.';
    });
  }

  Future<void> _delete(ExpenseCategory c) => _try(() async {
    final count = await _repo.countExpensesIn(c.id);
    if (!mounted) return null;
    final sure = await confirmDelete(
      context,
      title: 'Delete "${c.name}"?',
      message: [
        count == 0
            ? 'No expenses use it.'
            : '$count ${count == 1 ? 'expense uses' : 'expenses use'} it. '
                  'They keep its name in lists, totals and Excel.',
        'It goes from the list for good. To only stop it being picked, hide '
            'it instead.',
      ].join(' '),
    );
    if (!sure) return null;
    await _repo.deleteCategory(c.id);
    return '"${c.name}" deleted.';
  });

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: const BrandAppBar(title: 'Expense categories'),
    floatingActionButton: FloatingActionButton.extended(
      onPressed: _add,
      icon: const Icon(Icons.add),
      label: const Text('New category'),
    ),
    body: StreamsBuilder(
      streams: _streams,
      builder: (context, values) {
        final categories = [
          for (final c in values[0]! as List<ExpenseCategory>)
            if (!c.deleted) c,
        ];
        if (categories.isEmpty) {
          return const EmptyState(
            icon: Icons.sell_outlined,
            title: 'No categories yet',
            message:
                'Make the ones the firm needs, e.g. Material or Food. One '
                'list for every team.',
          );
        }
        return ListView(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 96),
          children: [
            for (final c in categories)
              ListTile(
                leading: Icon(
                  c.hidden
                      ? Icons.visibility_off_outlined
                      : Icons.sell_outlined,
                ),
                title: Text(c.name),
                subtitle: c.hidden
                    ? const Text("Hidden: can't be picked for new expenses")
                    : null,
                trailing: PopupMenuButton<String>(
                  tooltip: 'More for ${c.name}',
                  onSelected: (v) => switch (v) {
                    'rename' => _rename(c),
                    'delete' => _delete(c),
                    _ => _try(() async {
                      await _repo.setCategoryHidden(c.id, !c.hidden);
                      return null;
                    }),
                  },
                  itemBuilder: (_) => [
                    const PopupMenuItem(value: 'rename', child: Text('Rename')),
                    PopupMenuItem(
                      value: 'hide',
                      child: Text(c.hidden ? 'Bring back' : 'Hide'),
                    ),
                    if (_repo.isDirector)
                      const PopupMenuItem(
                        value: 'delete',
                        child: Text('Delete'),
                      ),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );
}
