import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/added_note.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/day.dart';
import '../../core/models/pay_period.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import 'reports_page.dart' show moneyText;

/// Records what one worker, or several at once, were paid for a pay period
/// (Phase 25). For one the amount can be changed; several each get what is
/// left to pay to them. Shown before saving, as it can't be changed after.
/// Pops with true once saved.
class RecordWagesPage extends StatefulWidget {
  const RecordWagesPage({
    super.key,
    required this.repository,
    required this.period,
    required this.workers,
  });

  final EmployeeRepository repository;
  final ReportPeriod period;

  /// Who is paid, and how far they've been paid so far.
  final List<(PeriodWorker, PayStatus)> workers;

  @override
  State<RecordWagesPage> createState() => _RecordWagesPageState();
}

class _RecordWagesPageState extends State<RecordWagesPage> {
  final _form = GlobalKey<FormState>();
  final _note = TextEditingController();
  late final _amount = TextEditingController(
    text: _one && _first.$2.left > 0 ? _plain(_first.$2.left) : '',
  );
  Day _date = Day.today();
  WageMethod _method = WageMethod.cash;
  bool _busy = false;

  bool get _one => widget.workers.length == 1;
  (PeriodWorker, PayStatus) get _first => widget.workers.first;

  static String _plain(double n) =>
      n == n.roundToDouble() ? '${n.round()}' : n.toStringAsFixed(2);

  @override
  void dispose() {
    _amount.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _pickDate() async {
    final first = widget.period.to.next;
    final picked = await showDatePicker(
      context: context,
      initialDate: DateTime(_date.year, _date.month, _date.day),
      firstDate: DateTime(first.year, first.month, first.day),
      lastDate: DateTime.now(),
      helpText: 'Date paid',
    );
    if (picked != null) setState(() => _date = Day.of(picked));
  }

  /// Whether nobody recorded or deleted a payment to these workers since
  /// this page opened, so nobody is paid twice.
  Future<bool> _stillSame() async {
    final now = PeriodSummary(
      const [],
      await widget.repository
          .watchWagePayments(widget.period.from, widget.period.to)
          .first,
    );
    return widget.workers.every(
      (w) =>
          WagePayment.totalOf(now.payments[w.$1.empId] ?? const []) ==
          w.$2.paid,
    );
  }

  Future<void> _save() async {
    if (_busy || !_form.currentState!.validate()) return;
    final amounts = [
      for (final (worker, status) in widget.workers)
        (
          empId: worker.empId,
          empName: worker.name,
          amount: _one
              ? roundMoney(double.parse(_amount.text.trim()))
              : status.left,
        ),
    ];
    if (await _confirm(amounts) != true || !mounted) return;
    setState(() => _busy = true);
    try {
      if (!await _stillSame()) {
        if (mounted) {
          showMessage(
            context,
            'Someone else just changed the payments. Go back and check what '
            'is left to pay. Nothing was saved.',
          );
        }
        return;
      }
      await widget.repository.addWagePayments(
        period: widget.period,
        workers: amounts,
        date: _date,
        method: _method,
        note: _note.text.trim(),
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<bool?> _confirm(
    List<({String empId, String empName, double amount})> amounts,
  ) {
    final total = roundMoney(amounts.fold(0, (sum, a) => sum + a.amount));
    final (worker, status) = _first;
    final over = _one && status.balance != null
        ? roundMoney(total - status.left)
        : 0.0;
    final who = _one
        ? '${worker.name} (${worker.empId})'
        : '${amounts.length} people, each what is left to pay to them';
    return showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Save ${moneyText(total)} as paid?'),
        scrollable: true,
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              [
                'To $who, for ${payPeriodName(widget.period)}. Paid on '
                    '${_date.longLabel}, ${_method.label}.',
                if (_note.text.trim() case final note when note.isNotEmpty)
                  'Note: $note.',
                "Once saved it can't be changed.",
              ].join(' '),
            ),
            if (over > 0) ...[
              const SizedBox(height: 12),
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
                      'This is ${moneyText(over)} more than is left to pay '
                      '(${moneyText(status.left)}'
                      '${status.paid > 0 ? ', with ${moneyText(status.paid)} already paid' : ''}). '
                      'Were they already paid?',
                    ),
                  ),
                ],
              ),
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
            child: Text(over > 0 ? 'Save anyway' : 'Save'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (worker, status) = _first;
    return Scaffold(
      appBar: const BrandAppBar(title: 'Record payment'),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text(
              payPeriodName(widget.period, withYear: true),
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (_one) ...[
              Text(
                '${worker.name} (${worker.empId})',
                style: theme.textTheme.titleMedium,
              ),
              Text(
                status.balance == null
                    ? 'No daily rate, so the app can\'t work out what is '
                          'left to pay.'
                    : 'Left to pay ${moneyText(status.left)}',
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _amount,
                enabled: !_busy,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText: 'Amount paid',
                  prefixText: '₹ ',
                ),
                validator: (v) {
                  final amount = double.tryParse((v ?? '').trim());
                  if (amount == null) return 'Type the amount in rupees';
                  if (roundMoney(amount) <= 0) return 'More than ₹0';
                  if (amount > WagePayment.maxAmount) {
                    return 'At most ${moneyText(WagePayment.maxAmount)}';
                  }
                  return null;
                },
              ),
            ] else ...[
              Card(
                margin: EdgeInsets.zero,
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    children: [
                      for (final (w, s) in widget.workers)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 4),
                          child: Row(
                            children: [
                              Expanded(child: Text('${w.name} (${w.empId})')),
                              Text(moneyText(s.left)),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Each is saved as a payment of its own. To pay someone '
                'another amount, record it on their card.',
                style: theme.textTheme.bodySmall,
              ),
            ],
            const SizedBox(height: 16),
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.event_outlined),
              title: const Text('Date paid'),
              subtitle: Text(_date.longLabel),
              trailing: const Icon(Icons.edit_outlined),
              onTap: _busy ? null : _pickDate,
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final m in WageMethod.values)
                  ChoiceChip(
                    label: Text(m.label),
                    selected: _method == m,
                    onSelected: _busy
                        ? null
                        : (_) => setState(() => _method = m),
                  ),
              ],
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _note,
              enabled: !_busy,
              maxLength: AddedNote.maxLength,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(
                labelText: 'Note (optional)',
                hintText: 'e.g. UPI reference',
              ),
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: _busy ? null : _save,
              icon: const Icon(Icons.check),
              label: const Text('Save payment'),
            ),
          ],
        ),
      ),
    );
  }
}
