import 'package:material_ui/material_ui.dart';

import '../../core/data/employee_repository.dart';
import '../../core/models/attendance_report.dart';
import '../../core/models/day.dart';
import '../../core/models/pay_period.dart';
import '../../core/notifications/pay_period_opener.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/role_names_scope.dart';
import 'pay_periods_page.dart';

/// On the Dashboard, for director access: "1–15 December isn't locked", from
/// the day after a pay period ends until it is locked (Phase 25). Nothing
/// when they are all locked, or if it can't be read. Also opens the period
/// of a tapped phone reminder.
class LockReminder extends StatefulWidget {
  const LockReminder({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<LockReminder> createState() => _LockReminderState();
}

class _LockReminderState extends State<LockReminder> {
  EmployeeRepository get _repo => widget.repository;

  /// Far enough ahead that it never has to be watched again.
  late final _periods = _repo
      .watchPayPeriods(firstTrackedPeriod.from, Day.today().addDays(400))
      .handleError((Object _) {});
  late final _since = _repo.watchCompanySince().handleError((Object _) {});

  @override
  void initState() {
    super.initState();
    PayPeriodOpener.taps.addListener(_tapped);
    WidgetsBinding.instance.addPostFrameCallback((_) => _tapped());
  }

  @override
  void dispose() {
    PayPeriodOpener.taps.removeListener(_tapped);
    super.dispose();
  }

  void _tapped() {
    if (!mounted) return;
    final period = payPeriodFromKey(PayPeriodOpener.take() ?? '');
    if (period != null && payPeriodEnded(period)) _open([period]);
  }

  void _open(List<ReportPeriod> periods) => Navigator.of(context).push(
    MaterialPageRoute<void>(
      builder: (_) => periods.length == 1
          ? PayPeriodPage(repository: _repo, period: periods.single)
          : PayPeriodsPage(repository: _repo),
    ),
  );

  @override
  Widget build(BuildContext context) => StreamBuilder<Map<String, PayPeriod>>(
    stream: _periods,
    builder: (context, periods) => StreamBuilder<Day?>(
      stream: _since,
      builder: (context, since) {
        if (!periods.hasData ||
            since.connectionState == ConnectionState.waiting) {
          return const SizedBox.shrink();
        }
        final open = periodsToLock(periods.data!, companySince: since.data);
        if (open.isEmpty) return const SizedBox.shrink();
        return Card(
          child: ListTile(
            onTap: () => _open(open),
            leading: const Icon(
              Icons.lock_open_outlined,
              color: AppColors.pending,
            ),
            title: Text(
              '${open.map(payPeriodName).join(', ')} '
              '${open.length == 1 ? "isn't" : "aren't"} locked',
            ),
            subtitle: Text(
              'Check it, pay the ${namesOf(context).employee.words}, then '
              'lock it',
            ),
            trailing: const Icon(Icons.chevron_right),
          ),
        );
      },
    ),
  );
}
