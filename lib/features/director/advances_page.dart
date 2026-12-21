import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/advance.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/overview.dart';
import '../../core/models/pay_period.dart';
import '../../core/phone_number.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../supervisor/attendance_page.dart' show markedTimeText;
import 'reports_page.dart' show moneyText;

/// Advance payments (Phase 12): every advance given in a pay period (or any
/// dates), per worker and in total. Those with [Perm.advancesAdd] record
/// new ones and add notes; only director access deletes a wrong one.
///
/// Opened from Reports, or as a tab of its own for Custom access that adds
/// advances without seeing Reports ([asTab]).
class AdvancesPage extends StatefulWidget {
  const AdvancesPage({
    super.key,
    required this.repository,
    this.period,
    this.asTab = false,
  });

  final EmployeeRepository repository;

  /// The dates shown first; this pay period when null.
  final ReportPeriod? period;

  /// Shown as a tab, without its own app bar.
  final bool asTab;

  @override
  State<AdvancesPage> createState() => _AdvancesPageState();
}

class _AdvancesPageState extends State<AdvancesPage> {
  EmployeeRepository get _repo => widget.repository;

  late ReportPeriod _period = widget.period ?? payPeriodOf(Day.today());
  late Stream<List<Advance>> _advances = _watch();
  late Stream<Map<String, PayPeriod>> _periods = _watchPeriods();
  late final _employees = _repo.watchEmployees();

  /// Locked pay periods (Phase 25), whose advances can't be deleted. If they
  /// can't be read, the server still refuses it.
  Stream<Map<String, PayPeriod>> _watchPeriods() => _repo
      .watchPayPeriods(_period.from, _period.to)
      .handleError((Object _) {});

  Stream<List<Advance>> _watch() =>
      _repo.watchAdvances(_period.from, _period.to);

  void _show(ReportPeriod period) => setState(() {
    _period = period;
    _advances = _watch();
    _periods = _watchPeriods();
  });

  bool get _canAdd => _repo.can(Perm.advancesAdd);

  /// The director and "Same as director" (director, 2026-12-05).
  bool get _canDelete => _repo.isDirector;

  Future<void> _add() async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AddAdvancePage(repository: _repo)),
    );
    if (saved == true && mounted) showMessage(context, 'Advance saved.');
  }

  Future<void> _addNote(Advance a) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _NoteDialog(advance: a),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await _repo.addAdvanceNote(a.id, text);
      if (mounted) showMessage(context, 'Note added.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _delete(Advance a) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete this ${moneyText(a.amount)} advance?'),
        content: Text(
          '${a.empName} (${a.empId}), ${a.date.longLabel}. It comes off '
          'the list, the reports and the Excel file. If the amount or date '
          'was wrong, add it again correctly afterwards.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _repo.deleteAdvance(a.id);
      if (mounted) showMessage(context, 'Advance deleted.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _pickDates() async {
    DateTime asDate(Day d) => DateTime(d.year, d.month, d.day);
    final today = Day.today();
    final end = _period.to > today ? today : _period.to;
    final start = _period.from > end ? end : _period.from;
    final picked = await showDateRangePicker(
      context: context,
      initialDateRange: DateTimeRange(start: asDate(start), end: asDate(end)),
      firstDate: DateTime(2020),
      lastDate: DateTime.now(),
      helpText: 'Advances from … to',
    );
    if (picked == null || !mounted) return;
    _show(ReportPeriod(Day.of(picked.start), Day.of(picked.end)));
  }

  @override
  Widget build(BuildContext context) {
    final body = StreamBuilder<List<Employee>>(
      stream: _employees,
      builder: (context, employeesSnap) => StreamBuilder<List<Advance>>(
        stream: _advances,
        builder: (context, snap) {
          final header = _PeriodHeader(
            period: _period,
            onChanged: _show,
            onPickDates: _pickDates,
          );
          final loading = loadStateFor([snap, employeesSnap]);
          if (loading != null) {
            return Column(
              children: [
                header,
                Expanded(child: loading),
              ],
            );
          }
          return StreamBuilder<Map<String, PayPeriod>>(
            stream: _periods,
            builder: (context, periodsSnap) => _buildList(
              header,
              snap.data!,
              employeesSnap.data!,
              periodsSnap.data ?? const {},
            ),
          );
        },
      ),
    );
    final fab = _canAdd
        ? FloatingActionButton.extended(
            onPressed: _add,
            icon: const Icon(Icons.add),
            label: const Text('Add advance'),
          )
        : null;
    if (widget.asTab) {
      return Scaffold(body: body, floatingActionButton: fab);
    }
    return Scaffold(
      appBar: const BrandAppBar(title: 'Advance payments'),
      body: body,
      floatingActionButton: fab,
    );
  }

  Widget _buildList(
    Widget header,
    List<Advance> advances,
    List<Employee> employees,
    Map<String, PayPeriod> periods,
  ) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final names = namesOf(context);
    final byId = {for (final e in employees) e.empId: e};
    // Per worker, in Emp ID order.
    final groups = <String, List<Advance>>{};
    for (final a in advances) {
      (groups[a.empId] ??= []).add(a);
    }
    final order = groups.keys.toList()
      ..sort(
        (a, b) => Employee.compareByEmpId(
          byId[a] ?? Employee(empId: a, name: a),
          byId[b] ?? Employee(empId: b, name: b),
        ),
      );
    final total = roundMoney(advances.fold(0.0, (s, a) => s + a.amount));
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 96),
      children: [
        header,
        for (final p in periods.values)
          if (p.locked)
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                children: [
                  const Icon(Icons.lock_outline, size: 18),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      '${payPeriodName(payPeriodFromKey(p.key)!)}: '
                      "${p.lockedText}. Its advances can't be added or "
                      'deleted.',
                    ),
                  ),
                ],
              ),
            ),
        if (advances.isEmpty)
          SizedBox(
            height: 320,
            child: EmptyState(
              icon: Icons.payments_outlined,
              title: 'No advances on these dates',
              message: _canAdd
                  ? 'When ${names.employee.aWord} is paid part of their '
                        'wages early, tap Add advance. It comes off the pay '
                        'of the period its date falls in.'
                  : 'Advances given to ${names.employee.words} show here, '
                        'and come off their pay in Reports.',
            ),
          )
        else ...[
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${advances.length} '
                      '${advances.length == 1 ? 'advance' : 'advances'} to '
                      '${groups.length} '
                      '${groups.length == 1 ? names.employee.word : names.employee.words}',
                      style: theme.textTheme.titleSmall,
                    ),
                  ),
                  Text(
                    moneyText(total),
                    style: theme.textTheme.headlineSmall?.copyWith(
                      color: theme.colorScheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 4),
          Text(
            'Saved advances can\'t be changed. Add a note to point out a '
            'mistake${_canDelete ? ', or delete a wrong one and add it again' : ''}.',
            style: theme.textTheme.bodySmall?.copyWith(color: muted),
          ),
          for (final empId in order)
            _WorkerAdvances(
              employee: byId[empId],
              advances: groups[empId]!,
              myPhone: _repo.myPhone,
              onAddNote: _canAdd ? _addNote : null,
              onDelete: _canDelete ? _delete : null,
              isLocked: (a) => lockedPeriodOf(periods, a.date) != null,
            ),
        ],
      ],
    );
  }
}

/// The dates shown: arrows step through pay periods (1–15, 16–end), and
/// any dates can be picked.
class _PeriodHeader extends StatelessWidget {
  const _PeriodHeader({
    required this.period,
    required this.onChanged,
    required this.onPickDates,
  });

  final ReportPeriod period;
  final ValueChanged<ReportPeriod> onChanged;
  final VoidCallback onPickDates;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final latest = payPeriodOf(Day.today());
    final next = nextPayPeriod(period);
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Previous pay period',
              icon: const Icon(Icons.chevron_left),
              onPressed: () => onChanged(previousPayPeriod(period)),
            ),
            Expanded(
              child: Text(
                period.label,
                textAlign: TextAlign.center,
                style: theme.textTheme.titleMedium,
              ),
            ),
            IconButton(
              tooltip: 'Next pay period',
              icon: const Icon(Icons.chevron_right),
              onPressed: next.from > latest.to ? null : () => onChanged(next),
            ),
          ],
        ),
        ActionChip(
          avatar: const Icon(Icons.date_range_outlined, size: 18),
          label: const Text('Custom dates'),
          onPressed: onPickDates,
        ),
        const SizedBox(height: 8),
      ],
    );
  }
}

/// One worker's advances in the period, with their total.
class _WorkerAdvances extends StatelessWidget {
  const _WorkerAdvances({
    required this.employee,
    required this.advances,
    required this.myPhone,
    required this.onAddNote,
    required this.onDelete,
    required this.isLocked,
  });

  /// In a locked pay period, so it can't be deleted.
  final bool Function(Advance) isLocked;

  /// Null if the record is missing.
  final Employee? employee;
  final List<Advance> advances;
  final String myPhone;
  final ValueChanged<Advance>? onAddNote;
  final ValueChanged<Advance>? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final first = advances.first;
    final name = employee?.shownName ?? first.empName;
    final total = roundMoney(advances.fold(0.0, (s, a) => s + a.amount));
    String who(String phone, String name) => phone == myPhone
        ? 'you'
        : name.isEmpty
        ? PhoneNumber.format(phone)
        : name;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$name (${first.empId})',
                    style: employee?.deleted ?? false
                        ? theme.textTheme.titleMedium?.copyWith(
                            color: theme.colorScheme.error,
                          )
                        : theme.textTheme.titleMedium,
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Text(
                    moneyText(total),
                    style: theme.textTheme.titleMedium,
                  ),
                ),
              ],
            ),
            for (final a in advances) ...[
              const Divider(height: 16),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          '${moneyText(a.amount)} · ${a.date.label}',
                          style: theme.textTheme.titleSmall,
                        ),
                        if (a.note.isNotEmpty) Text(a.note),
                        Text(
                          [
                            'Entered by ${who(a.byPhone, a.byName)}',
                            if (a.at case final at?) markedTimeText(at),
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                        for (final n in a.notes)
                          Padding(
                            padding: const EdgeInsets.only(top: 6),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Icon(
                                  Icons.sticky_note_2_outlined,
                                  size: 16,
                                  color: AppColors.pending,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text.rich(
                                    TextSpan(
                                      children: [
                                        TextSpan(text: n.text),
                                        TextSpan(
                                          text: [
                                            '  ${who(n.byPhone, n.byName)}',
                                            if (n.at case final at?)
                                              markedTimeText(at),
                                          ].join(' · '),
                                          style: theme.textTheme.bodySmall
                                              ?.copyWith(color: muted),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (onAddNote != null || (onDelete != null && !isLocked(a)))
                    PopupMenuButton<String>(
                      tooltip: 'More for this advance',
                      onSelected: (v) =>
                          v == 'note' ? onAddNote!(a) : onDelete!(a),
                      itemBuilder: (_) => [
                        if (onAddNote != null)
                          const PopupMenuItem(
                            value: 'note',
                            child: Text('Add a note'),
                          ),
                        if (onDelete != null && !isLocked(a))
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete'),
                          ),
                      ],
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}

/// Asks for a note on [advance]; pops with the text.
class _NoteDialog extends StatefulWidget {
  const _NoteDialog({required this.advance});

  final Advance advance;

  @override
  State<_NoteDialog> createState() => _NoteDialogState();
}

class _NoteDialogState extends State<_NoteDialog> {
  final _text = TextEditingController();

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.advance;
    return AlertDialog(
      title: const Text('Add a note'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${moneyText(a.amount)} to ${a.empName}, ${a.date.label}. '
            'Notes can\'t be changed or removed later.',
          ),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: Advance.maxNote,
            maxLines: 3,
            minLines: 1,
            textCapitalization: TextCapitalization.sentences,
            decoration: const InputDecoration(
              labelText: 'Note',
              hintText: 'e.g. Should be ₹500',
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
}

/// Records an advance: the worker, the date it was given, the amount and a
/// short note. Before saving it shows what will be saved (it can't be
/// changed afterwards) and warns when it is more than the worker has earned
/// so far in that pay period. Pops with true once saved.
class AddAdvancePage extends StatefulWidget {
  const AddAdvancePage({super.key, required this.repository});

  final EmployeeRepository repository;

  /// How far back an advance's date may be.
  static const maxDaysBack = 62;

  @override
  State<AddAdvancePage> createState() => _AddAdvancePageState();
}

class _AddAdvancePageState extends State<AddAdvancePage> {
  EmployeeRepository get _repo => widget.repository;

  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _note = TextEditingController();
  final _worker = TextEditingController();
  late final _employees = _repo.watchEmployees();

  /// Locked pay periods (Phase 25): no advance can be added in one.
  late final _periods = _repo
      .watchPayPeriods(
        Day.today().addDays(-AddAdvancePage.maxDaysBack),
        Day.today(),
      )
      .handleError((Object _) {});
  Employee? _employee;
  Day _date = Day.today();
  bool _busy = false;
  bool _triedSave = false;

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    _worker.dispose();
    super.dispose();
  }

  double? get _typedAmount => double.tryParse(_amount.text.trim());

  Future<void> _pickDate() async {
    final today = DateTime.now();
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: today.subtract(
        const Duration(days: AddAdvancePage.maxDaysBack),
      ),
      lastDate: today,
      helpText: 'Date the advance was given',
    );
    if (picked != null) setState(() => _date = Day.of(picked));
  }

  /// What [employee] earned so far in [period], and the advances already
  /// given in it; earned is null without a daily rate.
  Future<(double?, double)> _earnedAndAdvanced(
    Employee employee,
    ReportPeriod period,
  ) async {
    final sheets = await _repo.watchAttendance(period.from, period.to).first;
    final rates = await _repo.watchRates().first;
    final advances = await _repo.watchAdvances(period.from, period.to).first;
    final periods = await _repo.watchPayPeriods(period.from, period.to).first;
    final row = ReportRow(
      employee: employee,
      teamIds: const [],
      days: historyOf(employee.empId, sheets),
      rate: rateOnDay(
        periods,
        employee.empId,
        period.from,
        rates[employee.empId],
      ),
    );
    final given = advances
        .where((a) => a.empId == employee.empId)
        .fold(0.0, (s, a) => s + a.amount);
    return (row.pay, roundMoney(given));
  }

  Future<void> _save() async {
    setState(() => _triedSave = true);
    final employee = _employee;
    if (!_form.currentState!.validate() || employee == null) return;
    final amount = roundMoney(_typedAmount!);
    final note = _note.text.trim();
    setState(() => _busy = true);
    try {
      final period = payPeriodOf(_date);
      final (earned, given) = await _earnedAndAdvanced(employee, period);
      if (!mounted) return;
      setState(() => _busy = false);
      final sure = await _confirm(
        employee,
        amount,
        note,
        period,
        earned,
        given,
      );
      if (sure != true || !mounted) return;
      setState(() => _busy = true);
      await _repo.addAdvance(
        empId: employee.empId,
        empName: employee.name,
        date: _date,
        amount: amount,
        note: note,
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirm(
    Employee employee,
    double amount,
    String note,
    ReportPeriod period,
    double? earned,
    double given,
  ) {
    final theme = Theme.of(context);
    final names = namesOf(context);
    final over = earned == null ? null : roundMoney(given + amount - earned);
    final soFar = period.contains(Day.today()) ? ' so far' : '';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Save a ${moneyText(amount)} advance?'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                'To ${employee.name} (${employee.empId}), given on '
                    '${_date.longLabel}.',
                if (note.isNotEmpty) 'Note: $note.',
                'It comes off their pay for ${period.label}. Once saved it '
                    'can\'t be changed.',
              ].join(' '),
            ),
            const SizedBox(height: 12),
            if (earned == null)
              Text(
                'They have no daily rate, so the app can\'t check this '
                'against what they earned.',
                style: theme.textTheme.bodySmall,
              )
            else if (over != null && over > 0)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(
                    Icons.warning_amber_rounded,
                    color: AppColors.pending,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      [
                        'This is more than they earned: '
                            '${moneyText(earned)}$soFar in ${period.label}',
                        if (given > 0)
                          ', with ${moneyText(given)} already '
                              'given as advances',
                        '. It is ${moneyText(over)} over. ',
                        'An advance should not be more than the '
                            '${names.employee.word} earns in the period.',
                      ].join(),
                    ),
                  ),
                ],
              )
            else
              Text(
                'Earned$soFar in ${period.label}: ${moneyText(earned)}'
                '${given > 0 ? ', advances before this: ${moneyText(given)}' : ''}.',
                style: theme.textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(over != null && over > 0 ? 'Save anyway' : 'Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = namesOf(context);
    return Scaffold(
      appBar: const BrandAppBar(title: 'Add advance'),
      body: StreamBuilder<List<Employee>>(
        stream: _employees,
        builder: (context, snap) {
          final loading = loadStateFor([snap]);
          if (loading != null) return loading;
          final active = [
            for (final e in snap.data!)
              if (e.active && !e.deleted) e,
          ];
          return Form(
            key: _form,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                DropdownMenu<Employee>(
                  controller: _worker,
                  expandedInsets: EdgeInsets.zero,
                  enableFilter: true,
                  requestFocusOnTap: true,
                  label: Text(names.employee.title),
                  hintText: 'Type a name or Emp ID',
                  errorText: _triedSave && _employee == null
                      ? 'Pick ${names.employee.aWord}'
                      : null,
                  menuHeight: 320,
                  onSelected: (e) => setState(() => _employee = e),
                  dropdownMenuEntries: [
                    for (final e in active)
                      DropdownMenuEntry(
                        value: e,
                        label: '${e.name} (${e.empId})',
                      ),
                  ],
                ),
                const SizedBox(height: 16),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.event_outlined),
                  title: const Text('Date given'),
                  subtitle: Text(_date.longLabel),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: _busy ? null : _pickDate,
                ),
                Text(
                  'Comes off the pay for ${payPeriodOf(_date).label}.',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _amount,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'Amount',
                    prefixText: '₹ ',
                  ),
                  validator: (v) {
                    final amount = double.tryParse((v ?? '').trim());
                    if (amount == null) return 'Type the amount in rupees';
                    if (amount <= 0) return 'More than ₹0';
                    if (amount > Advance.maxAmount) {
                      return 'At most ${moneyText(Advance.maxAmount)}';
                    }
                    return null;
                  },
                ),
                const SizedBox(height: 16),
                TextFormField(
                  controller: _note,
                  maxLength: Advance.maxNote,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    labelText: 'Note (optional)',
                    hintText: 'e.g. For a family wedding',
                  ),
                ),
                const SizedBox(height: 16),
                StreamBuilder<Map<String, PayPeriod>>(
                  stream: _periods,
                  builder: (context, periodsSnap) {
                    final locked = lockedPeriodOf(
                      periodsSnap.data ?? const {},
                      _date,
                    );
                    if (locked != null) {
                      return Text(
                        '${payPeriodName(payPeriodOf(_date))}: '
                        '${locked.lockedText}. No advance can be added on '
                        'these days. Pick another date.',
                        style: TextStyle(color: theme.colorScheme.error),
                      );
                    }
                    return FilledButton.icon(
                      onPressed: _busy ? null : _save,
                      icon: _busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.check),
                      label: const Text('Save advance'),
                    );
                  },
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
