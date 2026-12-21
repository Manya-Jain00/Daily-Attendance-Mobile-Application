import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/access.dart';
import '../../core/models/advance.dart';
import '../../core/models/attendance.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/day.dart';
import '../../core/models/employee.dart';
import '../../core/models/pay_period.dart';
import '../../core/phone_number.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../../shared/widgets/streams_builder.dart';
import '../supervisor/attendance_page.dart' show markedTimeText;
import '../supervisor/employee_form_page.dart' show rateText, validateRate;
import 'record_wages_page.dart';
import 'reports_page.dart' show dihadiText, moneyText;

/// "Paid", "Part paid (₹2,000 of ₹5,000)", "₹300 paid extra", …
String payStatusText(PayStatus s) => switch (s.state) {
  PayState.noRate => 'No daily rate',
  PayState.nothing => 'Nothing to pay',
  PayState.unpaid => 'Unpaid',
  PayState.part => 'Part paid (${moneyText(s.paid)} of ${moneyText(s.due)})',
  PayState.paid => 'Paid',
  PayState.extra => '${moneyText(s.extra)} paid extra',
};

Color payStatusColor(BuildContext context, PayStatus s) => switch (s.state) {
  PayState.paid => AppColors.present,
  PayState.extra => Theme.of(context).colorScheme.error,
  PayState.nothing => Theme.of(context).colorScheme.onSurfaceVariant,
  _ => AppColors.pending,
};

/// "Asha, Bala and 3 more".
String namesText(List<String> names, {int most = 10}) {
  if (names.length <= most) return names.join(', ');
  return '${names.take(most).join(', ')} and ${names.length - most} more';
}

/// What the pay period pages are worked out from, from one period to
/// another.
class _PeriodData {
  _PeriodData(List<Object?> values)
    : employees = values[0]! as List<Employee>,
      rates = values[1]! as Map<String, double>,
      sheets = values[2]! as List<AttendanceSheet>,
      advances = values[3]! as List<Advance>,
      periods = values[4]! as Map<String, PayPeriod>,
      payments = values[5]! as List<WagePayment>;

  static List<Stream<Object?>> watch(
    EmployeeRepository repo,
    Day from,
    Day to,
  ) => [
    repo.watchEmployees(),
    repo.watchRates(),
    repo.watchAttendance(from, to),
    repo.watchAdvances(from, to),
    repo.watchPayPeriods(from, to),
    repo.watchWagePayments(from, to),
  ];

  final List<Employee> employees;
  final Map<String, double> rates;
  final List<AttendanceSheet> sheets;
  final List<Advance> advances;
  final Map<String, PayPeriod> periods;
  final List<WagePayment> payments;

  /// The period's record, when it was ever locked.
  PayPeriod? savedOf(ReportPeriod period) => periods[payPeriodKey(period.from)];

  /// Everyone's figures: those saved with the lock, or for an open period
  /// worked out now.
  PeriodSummary summaryOf(ReportPeriod period) {
    final key = payPeriodKey(period.from);
    final paid = payments.where((p) => p.period == key);
    final saved = periods[key];
    if (saved != null && saved.finished) {
      Employee asEmployee(PeriodWorker w) =>
          Employee(empId: w.empId, name: w.name);
      return PeriodSummary(
        saved.workers.values.toList()..sort(
          (a, b) => Employee.compareByEmpId(asEmployee(a), asEmployee(b)),
        ),
        paid,
      );
    }
    return PeriodSummary.ofReport(
      AttendanceReport(
        period: period,
        employees: employees,
        // Only those a team marked, or given an advance: nobody else has
        // anything to be paid.
        rosters: const [],
        teamIds: const [],
        sheets: sheets,
        rates: rates,
        advances: advances,
        payPeriods: periods,
      ),
      paid,
    );
  }
}

/// Reports → Pay periods (Phase 25): every pay period that is over, newest
/// first, with what is paid and left to pay, and whether it is locked.
class PayPeriodsPage extends StatefulWidget {
  const PayPeriodsPage({
    super.key,
    required this.repository,
    this.asTab = false,
  });

  final EmployeeRepository repository;

  /// Shown as a tab, without its own app bar (Custom access that records
  /// wage payments without seeing Reports).
  final bool asTab;

  /// How many are loaded at a time.
  static const pageSize = 6;

  @override
  State<PayPeriodsPage> createState() => _PayPeriodsPageState();
}

class _PayPeriodsPageState extends State<PayPeriodsPage> {
  /// Newest first.
  final _periods = <ReportPeriod>[];
  late List<Stream<Object?>> _streams;

  @override
  void initState() {
    super.initState();
    _addEarlier();
  }

  void _addEarlier() {
    for (var i = 0; i < PayPeriodsPage.pageSize; i++) {
      _periods.add(
        _periods.isEmpty ? lastEndedPeriod() : previousPayPeriod(_periods.last),
      );
    }
    _streams = _PeriodData.watch(
      widget.repository,
      _periods.last.from,
      _periods.first.to,
    );
  }

  @override
  Widget build(BuildContext context) {
    final body = StreamsBuilder(
      key: ObjectKey(_streams),
      streams: _streams,
      builder: (context, values) => _buildList(_PeriodData(values)),
    );
    if (widget.asTab) return body;
    return Scaffold(
      appBar: const BrandAppBar(title: 'Pay periods'),
      body: body,
    );
  }

  Widget _buildList(_PeriodData data) {
    final muted = Theme.of(context).colorScheme.onSurfaceVariant;
    final names = namesOf(context);
    final cards = <Widget>[];
    for (final period in _periods) {
      final saved = data.savedOf(period);
      final summary = data.summaryOf(period);
      // Before the firm used the app: nothing to show.
      if (saved == null && summary.workers.isEmpty) continue;
      cards.add(
        _PeriodCard(
          period: period,
          saved: saved,
          summary: summary,
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) =>
                  PayPeriodPage(repository: widget.repository, period: period),
            ),
          ),
        ),
      );
    }
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Text(
          'A pay period shows here once it is over. Pay the '
          '${names.employee.words} and mark them paid, then the '
          '${names.director.word} locks it.',
          style: TextStyle(color: muted),
        ),
        const SizedBox(height: 8),
        if (cards.isEmpty)
          const SizedBox(
            height: 280,
            child: EmptyState(
              icon: Icons.event_available_outlined,
              title: 'No pay periods yet',
              message: 'No attendance or advances in these months.',
            ),
          ),
        ...cards,
        const SizedBox(height: 8),
        TextButton(
          onPressed: () => setState(_addEarlier),
          child: const Text('Show earlier periods'),
        ),
      ],
    );
  }
}

/// "Open" or "Locked", with an icon.
class _LockTag extends StatelessWidget {
  const _LockTag({required this.saved});

  final PayPeriod? saved;

  @override
  Widget build(BuildContext context) {
    final locked = saved?.locked ?? false;
    final color = locked ? AppColors.present : AppColors.pending;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(
          locked ? Icons.lock_outline : Icons.lock_open_outlined,
          size: 18,
          color: color,
        ),
        const SizedBox(width: 4),
        Text(
          locked
              ? saved!.saving
                    ? 'Lock not finished'
                    : 'Locked'
              : 'Open',
          style: TextStyle(color: color, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}

/// To pay, paid and left to pay, side by side.
class _Figures extends StatelessWidget {
  const _Figures({required this.summary});

  final PeriodSummary summary;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    Widget figure(String label, double value) => Expanded(
      child: Column(
        children: [
          FittedBox(
            child: Text(
              moneyText(value),
              style: theme.textTheme.titleLarge?.copyWith(
                color: theme.colorScheme.primary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          Text(
            label,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
    return Row(
      children: [
        figure('Total to pay', summary.due),
        figure('Paid', summary.paid),
        figure('Left to pay', summary.left),
      ],
    );
  }
}

class _PeriodCard extends StatelessWidget {
  const _PeriodCard({
    required this.period,
    required this.saved,
    required this.summary,
    required this.onTap,
  });

  final ReportPeriod period;
  final PayPeriod? saved;
  final PeriodSummary summary;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final names = namesOf(context);
    final unpaid = summary.unpaid.length;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(12),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      payPeriodName(period, withYear: true),
                      style: theme.textTheme.titleMedium,
                    ),
                  ),
                  _LockTag(saved: saved),
                ],
              ),
              const SizedBox(height: 12),
              _Figures(summary: summary),
              const SizedBox(height: 8),
              Text(
                unpaid == 0
                    ? 'Nobody left to pay'
                    : '$unpaid ${unpaid == 1 ? names.employee.word : names.employee.words} '
                          'still to be paid',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One pay period: everyone's earnings, advances, what they were paid and
/// what is left; recording payments ([Perm.wagesRecord]); and for director
/// access, locking and unlocking it.
class PayPeriodPage extends StatefulWidget {
  const PayPeriodPage({
    super.key,
    required this.repository,
    required this.period,
  });

  final EmployeeRepository repository;

  /// Exactly one pay period that is over.
  final ReportPeriod period;

  @override
  State<PayPeriodPage> createState() => _PayPeriodPageState();
}

class _PayPeriodPageState extends State<PayPeriodPage> {
  EmployeeRepository get _repo => widget.repository;
  ReportPeriod get _period => widget.period;

  late final _streams = _PeriodData.watch(_repo, _period.from, _period.to);

  bool _onlyUnpaid = false;

  /// Emp IDs ticked to be paid together; null when not choosing.
  Set<String>? _ticked;
  bool _busy = false;

  bool get _canRecord => _repo.can(Perm.wagesRecord);

  /// Runs [action], showing [done] or what went wrong.
  Future<void> _run(Future<void> Function() action, String done) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) showMessage(context, done);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  // ---- Paying -------------------------------------------------------------

  Future<void> _record(PeriodSummary summary, List<PeriodWorker> who) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => RecordWagesPage(
          repository: _repo,
          period: _period,
          workers: [for (final w in who) (w, summary.statusOf(w))],
        ),
      ),
    );
    if (saved != true || !mounted) return;
    setState(() => _ticked = null);
    showMessage(
      context,
      who.length == 1 ? 'Payment saved.' : '${who.length} payments saved.',
    );
  }

  Future<void> _addNote(WagePayment p) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: 'Add a note',
        message:
            '${moneyText(p.amount)} to ${p.empName}, ${p.date.label}. '
            'Notes can\'t be changed or removed later.',
        label: 'Note',
        action: 'Add note',
      ),
    );
    if (text == null || !mounted) return;
    await _run(() => _repo.addWagePaymentNote(p.id, text), 'Note added.');
  }

  Future<void> _delete(WagePayment p) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Delete this ${moneyText(p.amount)} payment?'),
        content: Text(
          'To ${p.empName} (${p.empId}), paid on ${p.date.longLabel}. It '
          'shows as not paid again. If something was wrong, record it again '
          'correctly afterwards.',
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
    await _run(() => _repo.deleteWagePayment(p.id), 'Payment deleted.');
  }

  // ---- Locking ------------------------------------------------------------

  Future<void> _lock(PeriodSummary summary, PayPeriod? saved) async {
    final names = namesOf(context);
    List<String> namesIn(PayState state) => [
      for (final w in summary.inState(state)) w.name,
    ];
    final warnings = [
      if (summary.unpaid case final list when list.isNotEmpty)
        'Not fully paid (${moneyText(summary.left)} left): '
            '${namesText([for (final w in list) w.name])}. They can still be '
            'paid and marked paid afterwards.',
      if (namesIn(PayState.extra) case final list when list.isNotEmpty)
        'Paid extra: ${namesText(list)}.',
      if (namesIn(PayState.noRate) case final list when list.isNotEmpty)
        'No daily rate, so no pay: ${namesText(list)}.',
      if ([
            for (final w in summary.workers)
              if (w.timesMissing > 0) w.name,
          ]
          case final list when list.isNotEmpty)
        'An in or out time is missing, counted as 0: ${namesText(list)}.',
    ];
    // From before Phase 25, and never locked: only today's rates are known.
    final old =
        _period.from < firstTrackedPeriod.from &&
        (saved?.workers.isEmpty ?? true);
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Lock ${payPeriodName(_period)}?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Total to pay ${moneyText(summary.due)}, paid '
              '${moneyText(summary.paid)}, left ${moneyText(summary.left)}.',
            ),
            const SizedBox(height: 8),
            Text(
              "The ${names.employee.words}' attendance and advances on these "
              'days can no longer be changed by anyone, and the rates used '
              'are kept.',
            ),
            if (old) ...[
              const SizedBox(height: 8),
              _Warning(
                'This saves today\'s rates. Are they the ones that were '
                'paid? If not, leave this period open.',
              ),
            ],
            for (final w in warnings) ...[
              const SizedBox(height: 8),
              _Warning(w),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Go back'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(
              old
                  ? 'Yes, lock'
                  : warnings.isEmpty
                  ? 'Lock'
                  : 'Lock anyway',
            ),
          ),
        ],
      ),
    );
    if (sure == true && mounted) await _finishLock();
  }

  Future<void> _finishLock() => _run(
    () => _repo.lockPayPeriod(_period),
    '${payPeriodName(_period)} is locked.',
  );

  Future<void> _unlock() async {
    final reason = await showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: 'Unlock ${payPeriodName(_period)}?',
        message:
            'Its attendance and advances can then be changed. The saved '
            'rates stay in use. Lock it again when you are done.',
        label: 'Reason',
        action: 'Unlock',
      ),
    );
    if (reason == null || !mounted) return;
    await _run(
      () => _repo.unlockPayPeriod(_period, reason),
      '${payPeriodName(_period)} is unlocked.',
    );
  }

  Future<void> _changeRate(PeriodWorker w) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => _TextDialog(
        title: "${w.name}'s rate",
        message:
            'For ${payPeriodName(_period)} only. Their daily rate now stays '
            'as it is.',
        label: 'Daily rate (₹)',
        action: 'Save',
        initial: w.rate == null ? '' : rateText(w.rate!),
        validate: validateRate,
        number: true,
      ),
    );
    if (text == null || !mounted) return;
    await _run(
      () => _repo.setPeriodRate(
        _period,
        empId: w.empId,
        empName: w.name,
        rate: double.parse(text),
      ),
      'Rate changed for this period.',
    );
  }

  // ---- Layout -------------------------------------------------------------

  @override
  Widget build(BuildContext context) => StreamsBuilder2(
    streams: _streams,
    builder: (context, loading, values) {
      final data = loading == null ? _PeriodData(values) : null;
      final summary = data?.summaryOf(_period);
      return PopScope(
        // Back first stops choosing people.
        canPop: _ticked == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) setState(() => _ticked = null);
        },
        child: Scaffold(
          appBar: BrandAppBar(title: payPeriodName(_period, withYear: true)),
          body: summary == null
              ? loading!
              : _buildPeriod(summary, data!.savedOf(_period)),
          bottomNavigationBar: summary == null || _ticked == null
              ? null
              : _payBar(summary),
        ),
      );
    },
  );

  Widget _payBar(PeriodSummary summary) {
    final all = summary.unpaid;
    final chosen = [
      for (final w in all)
        if (_ticked!.contains(w.empId)) w,
    ];
    final total = roundMoney(
      chosen.fold(0, (sum, w) => sum + summary.statusOf(w).left),
    );
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 8),
        child: Row(
          children: [
            TextButton(
              onPressed: () => setState(() => _ticked = null),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton(
                onPressed: chosen.isEmpty
                    ? null
                    : () => _record(summary, chosen),
                child: Text(
                  chosen.isEmpty
                      ? 'Tick who was paid'
                      : 'Record ${chosen.length} · ${moneyText(total)}',
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPeriod(PeriodSummary summary, PayPeriod? saved) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final names = namesOf(context);
    final locked = saved?.locked ?? false;
    final unpaid = summary.unpaid;
    final choosing = _ticked != null;
    final shown = _onlyUnpaid || choosing ? unpaid : summary.workers;
    // Unlocked again: its own rates can be corrected here.
    final ownRates =
        _repo.isDirector &&
        saved != null &&
        !locked &&
        saved.workers.isNotEmpty;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 16, 16, 24),
      children: [
        Card(
          margin: EdgeInsets.zero,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${summary.workers.length} '
                        '${summary.workers.length == 1 ? names.employee.word : names.employee.words}'
                        ' · ${unpaid.length} still to be paid',
                        style: theme.textTheme.titleSmall,
                      ),
                    ),
                    _LockTag(saved: saved),
                  ],
                ),
                const SizedBox(height: 12),
                _Figures(summary: summary),
                if (locked) ...[
                  const SizedBox(height: 12),
                  Text(saved!.lockedText),
                ],
                if (locked && saved!.saving) ...[
                  const SizedBox(height: 8),
                  _Warning(
                    _repo.isDirector
                        ? 'The lock didn\'t finish, so the rates aren\'t '
                              'saved yet. Finish it now.'
                        : 'The lock didn\'t finish. The '
                              '${names.director.word} can finish it here.',
                  ),
                ],
                if (_repo.isDirector) ...[
                  const SizedBox(height: 12),
                  if (locked && saved!.saving)
                    FilledButton.icon(
                      onPressed: _busy ? null : _finishLock,
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('Finish the lock'),
                    )
                  else if (locked)
                    OutlinedButton.icon(
                      onPressed: _busy ? null : _unlock,
                      icon: const Icon(Icons.lock_open_outlined),
                      label: const Text('Unlock'),
                    )
                  else
                    FilledButton.icon(
                      onPressed: _busy ? null : () => _lock(summary, saved),
                      icon: const Icon(Icons.lock_outline),
                      label: const Text('Lock period'),
                    ),
                ],
              ],
            ),
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (!choosing)
              FilterChip(
                label: Text('Still to be paid (${unpaid.length})'),
                selected: _onlyUnpaid,
                onSelected: (v) => setState(() => _onlyUnpaid = v),
              ),
            if (_canRecord && !choosing && unpaid.isNotEmpty)
              ActionChip(
                avatar: const Icon(Icons.checklist, size: 18),
                label: const Text('Pay several'),
                onPressed: () => setState(() => _ticked = {}),
              ),
            if (choosing)
              ActionChip(
                avatar: const Icon(Icons.done_all, size: 18),
                label: const Text('Tick everyone unpaid'),
                onPressed: () =>
                    setState(() => _ticked = {for (final w in unpaid) w.empId}),
              ),
          ],
        ),
        Text(
          'Earned, less advances, for all their teams together. The app only '
          'records payments; it doesn\'t send money.',
          style: theme.textTheme.bodySmall?.copyWith(color: muted),
        ),
        if (shown.isEmpty)
          SizedBox(
            height: 200,
            child: EmptyState(
              icon: Icons.task_alt,
              title: summary.workers.isEmpty
                  ? 'Nobody worked in this period'
                  : 'Nobody left to pay',
              message: summary.workers.isEmpty
                  ? 'No attendance or advances on these days.'
                  : 'Everyone with something to be paid is marked paid.',
            ),
          ),
        for (final w in shown)
          if (choosing)
            Card(
              margin: const EdgeInsets.only(top: 8),
              child: CheckboxListTile(
                value: _ticked!.contains(w.empId),
                onChanged: (on) => setState(
                  () => on! ? _ticked!.add(w.empId) : _ticked!.remove(w.empId),
                ),
                title: Text('${w.name} (${w.empId})'),
                subtitle: Text(
                  'Left to pay ${moneyText(summary.statusOf(w).left)}',
                ),
              ),
            )
          else
            _WorkerCard(
              worker: w,
              status: summary.statusOf(w),
              payments: summary.payments[w.empId] ?? const [],
              myPhone: _repo.myPhone,
              onRecord: _canRecord && !_busy
                  ? () => _record(summary, [w])
                  : null,
              onRate: ownRates && !_busy ? () => _changeRate(w) : null,
              onNote: _canRecord ? _addNote : null,
              onDelete: _repo.isDirector ? _delete : null,
            ),
        if (saved != null && saved.history.isNotEmpty) ...[
          const SizedBox(height: 16),
          Text('History', style: theme.textTheme.titleMedium),
          for (final e in saved.history.reversed)
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                e.kind == PeriodEventKind.locked
                    ? Icons.lock_outline
                    : Icons.lock_open_outlined,
              ),
              title: Text(
                '${e.kind == PeriodEventKind.locked ? 'Locked' : 'Unlocked'} '
                'by ${_who(e.byPhone, e.byName, _repo.myPhone)}',
              ),
              subtitle: Text(
                [
                  if (e.at case final at?) markedTimeText(at),
                  if (e.reason.isNotEmpty) e.reason,
                ].join(' · '),
              ),
            ),
        ],
      ],
    );
  }
}

String _who(String phone, String name, String myPhone) => phone == myPhone
    ? 'you'
    : name.isEmpty
    ? PhoneNumber.format(phone)
    : name;

/// An amber sign and what needs a look.
class _Warning extends StatelessWidget {
  const _Warning(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const Icon(
        Icons.warning_amber_rounded,
        size: 18,
        color: AppColors.pending,
      ),
      const SizedBox(width: 6),
      Expanded(child: Text(text, style: Theme.of(context).textTheme.bodySmall)),
    ],
  );
}

/// One worker's figures for the period and the payments recorded for them.
class _WorkerCard extends StatelessWidget {
  const _WorkerCard({
    required this.worker,
    required this.status,
    required this.payments,
    required this.myPhone,
    required this.onRecord,
    required this.onRate,
    required this.onNote,
    required this.onDelete,
  });

  final PeriodWorker worker;
  final PayStatus status;
  final List<WagePayment> payments;
  final String myPhone;
  final VoidCallback? onRecord;
  final VoidCallback? onRate;
  final ValueChanged<WagePayment>? onNote;
  final ValueChanged<WagePayment>? onDelete;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    final w = worker;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('${w.name} (${w.empId})', style: theme.textTheme.titleMedium),
            Text(
              payStatusText(status),
              style: theme.textTheme.titleSmall?.copyWith(
                color: payStatusColor(context, status),
              ),
            ),
            Text(
              [
                if (w.earned case final earned?)
                  'Earned ${moneyText(earned)}'
                else
                  'Dihadi ${dihadiText(w.dihadi)}',
                if (w.advance > 0) 'Advance ${moneyText(w.advance)}',
                if (w.balance case final balance?)
                  'Balance to pay ${moneyText(balance)}',
              ].join(' · '),
            ),
            if (status.paid > 0 || status.left > 0)
              Text(
                [
                  'Paid ${moneyText(status.paid)}',
                  if (w.balance != null)
                    'Left to pay ${moneyText(status.left)}',
                ].join(' · '),
              ),
            if (w.rate != null || w.timesMissing > 0)
              Text(
                [
                  if (w.rate case final rate?)
                    '${dihadiText(w.dihadi)} Dihadi at ${moneyText(rate)} a day',
                  if (w.timesMissing > 0)
                    '${w.timesMissing} with a time missing',
                ].join(' · '),
                style: small,
              ),
            for (final p in payments)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${moneyText(p.amount)} paid on ${p.date.label}, '
                            '${p.method.label}',
                            style: theme.textTheme.titleSmall,
                          ),
                          if (p.note.isNotEmpty) Text(p.note),
                          Text(
                            [
                              'Entered by ${_who(p.byPhone, p.byName, myPhone)}',
                              if (p.at case final at?) markedTimeText(at),
                            ].join(' · '),
                            style: small,
                          ),
                          for (final n in p.notes) Text(n.shownText),
                        ],
                      ),
                    ),
                  ),
                  if (onNote != null || onDelete != null)
                    PopupMenuButton<String>(
                      tooltip: 'More for this payment',
                      onSelected: (v) =>
                          v == 'note' ? onNote!(p) : onDelete!(p),
                      itemBuilder: (_) => [
                        if (onNote != null)
                          const PopupMenuItem(
                            value: 'note',
                            child: Text('Add a note'),
                          ),
                        if (onDelete != null)
                          const PopupMenuItem(
                            value: 'delete',
                            child: Text('Delete'),
                          ),
                      ],
                    ),
                ],
              ),
            if ((onRecord != null && status.state != PayState.nothing) ||
                onRate != null)
              Wrap(
                spacing: 8,
                children: [
                  if (onRecord != null && status.state != PayState.nothing)
                    TextButton.icon(
                      onPressed: onRecord,
                      icon: const Icon(Icons.payments_outlined),
                      label: const Text('Record payment'),
                    ),
                  if (onRate != null)
                    TextButton.icon(
                      onPressed: onRate,
                      icon: const Icon(Icons.currency_rupee),
                      label: const Text('Rate for this period'),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks for a short text; pops with it, trimmed.
class _TextDialog extends StatefulWidget {
  const _TextDialog({
    required this.title,
    required this.message,
    required this.label,
    required this.action,
    this.initial = '',
    this.validate,
    this.number = false,
  });

  final String title;
  final String message;
  final String label;
  final String action;
  final String initial;
  final String? Function(String?)? validate;
  final bool number;

  @override
  State<_TextDialog> createState() => _TextDialogState();
}

class _TextDialogState extends State<_TextDialog> {
  late final _text = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final text = _text.text.trim();
    final problem = text.isEmpty ? null : widget.validate?.call(text);
    return AlertDialog(
      title: Text(widget.title),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(widget.message),
          const SizedBox(height: 12),
          TextField(
            controller: _text,
            autofocus: true,
            maxLength: widget.number ? null : PayPeriod.maxReason,
            maxLines: widget.number ? 1 : 3,
            minLines: 1,
            keyboardType: widget.number
                ? const TextInputType.numberWithOptions(decimal: true)
                : null,
            textCapitalization: TextCapitalization.sentences,
            decoration: InputDecoration(
              labelText: widget.label,
              errorText: problem,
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
          onPressed: text.isEmpty || problem != null
              ? null
              : () => Navigator.pop(context, text),
          child: Text(widget.action),
        ),
      ],
    );
  }
}
