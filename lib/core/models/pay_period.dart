import 'dart:math' as math;

import 'added_note.dart';
import 'advance.dart';
import 'attendance_report.dart';
import 'day.dart';

/// Pay periods (Phase 25): locking one, and what was paid for it.
///
/// Workers are paid for the 1st to the 15th and the 16th to the month's end
/// (see [payPeriodOf]). Once a period is over its workers are paid and marked
/// paid ([WagePayment]), and director access locks it ([PayPeriod]), which
/// keeps the rates it was paid at.

/// The first period that is reminded about: periods before Phase 25 can
/// simply be left open. The Cloud Function has the same one
/// (`functions/periods.js`).
final firstTrackedPeriod = payPeriodOf(Day(2026, 12, 16));

/// `2026-12-1` (1st–15th) or `2026-12-2` (16th–end), for the period [day]
/// falls in. Sorts correctly as text.
String payPeriodKey(Day day) => '${day.monthOf.key}-${day.day <= 15 ? 1 : 2}';

/// Reads a key like `2026-12-1`; null if it isn't one.
ReportPeriod? payPeriodFromKey(String key) {
  final match = RegExp(r'^(\d{4}-\d{2})-([12])$').firstMatch(key);
  final first = match == null ? null : Day.tryParse('${match[1]}-01');
  if (first == null) return null;
  return payPeriodOf(match![2] == '1' ? first : first.addDays(15));
}

/// "1–15 December", or with [withYear] "1–15 December 2026".
String payPeriodName(ReportPeriod period, {bool withYear = false}) =>
    '${period.from.day}–${period.to.day} '
    '${withYear ? period.from.monthOf.label : period.from.monthOf.name}';

/// Whether [period] is over, so its workers can be paid and it can be locked.
bool payPeriodEnded(ReportPeriod period, [Day? today]) =>
    (today ?? Day.today()) > period.to;

/// The latest pay period that is over.
ReportPeriod lastEndedPeriod([Day? today]) =>
    previousPayPeriod(payPeriodOf(today ?? Day.today()));

/// The periods that are over but not locked, newest first, from
/// [firstTrackedPeriod] on: what the Dashboard and the 1st and 16th reminder
/// name. None from before the company was set up on [companySince].
List<ReportPeriod> periodsToLock(
  Map<String, PayPeriod> saved, {
  Day? today,
  Day? companySince,
}) => [
  for (
    var p = lastEndedPeriod(today);
    !(p.from < firstTrackedPeriod.from) &&
        !(companySince != null && p.to < companySince);
    p = previousPayPeriod(p)
  )
    if (!(saved[payPeriodKey(p.from)]?.finished ?? false)) p,
];

/// One worker's figures for a pay period, for all their teams together.
class PeriodWorker {
  const PeriodWorker({
    required this.empId,
    required this.name,
    this.rate,
    this.dihadi = 0,
    this._earned,
    this.advance = 0,
    this.timesMissing = 0,
  });

  /// From their row in a report of every team over the period.
  factory PeriodWorker.ofRow(ReportRow row) => PeriodWorker(
    empId: row.employee.empId,
    name: row.employee.shownName,
    rate: row.rate,
    dihadi: row.dihadi,
    earned: row.pay,
    advance: row.advance,
    timesMissing: row.timesMissing,
  );

  final String empId;
  final String name;

  /// ₹ for 1 Dihadi; null when none was set.
  final double? rate;
  final double dihadi;
  final double? _earned;
  final double advance;

  /// Days with an in or out time missing (not saved with a lock).
  final int timesMissing;

  /// Dihadi × rate. Someone without a rate who didn't work earned nothing;
  /// null when they did, as it can't be worked out.
  double? get earned => _earned ?? (dihadi == 0 ? 0 : null);

  /// Earned less advances.
  double? get balance => earned == null ? null : roundMoney(earned! - advance);

  static PeriodWorker? fromMap(String empId, Object? raw) {
    if (raw is! Map) return null;
    double? number(String key) =>
        (raw[key] as Object?) is num ? (raw[key] as num).toDouble() : null;
    return PeriodWorker(
      empId: empId,
      name: raw['name'] is String ? raw['name'] as String : empId,
      rate: number('rate'),
      dihadi: number('dihadi') ?? 0,
      earned: number('earned'),
      advance: number('advance') ?? 0,
    );
  }

  Map<String, Object> toMap() => {
    'name': name,
    'rate': ?rate,
    'dihadi': dihadi,
    'earned': ?earned,
    'advance': advance,
    'balance': ?balance,
  };
}

enum PeriodEventKind {
  locked,
  unlocked;

  static PeriodEventKind? tryParse(Object? value) =>
      values.where((k) => k.name == value).firstOrNull;
}

/// A lock or unlock, kept for good in the period's history.
class PeriodEvent {
  const PeriodEvent({
    required this.id,
    required this.kind,
    required this.byPhone,
    required this.byName,
    this.at,
    this.reason = '',
  });

  final String id;
  final PeriodEventKind kind;
  final String byPhone;
  final String byName;

  /// Null for a moment after saving, until the server time arrives.
  final DateTime? at;

  /// Why it was unlocked.
  final String reason;

  static PeriodEvent? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final kind = PeriodEventKind.tryParse(raw['kind']);
    final byPhone = raw['byPhone'];
    if (kind == null || byPhone is! String) return null;
    final at = raw['at'];
    return PeriodEvent(
      id: id,
      kind: kind,
      byPhone: byPhone,
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: at is DateTime ? at : null,
      reason: raw['reason'] is String ? raw['reason'] as String : '',
    );
  }
}

/// A pay period that was locked at least once, kept in
/// `companies/{id}/payPeriods/{key}`. One that never was has no record.
///
/// Locking first closes it ([saving]: from then on the server refuses
/// changes), then reads the attendance again and saves [workers]. Their
/// saved rates stay in use while it is unlocked again.
class PayPeriod {
  const PayPeriod({
    required this.key,
    this.locked = false,
    this.saving = false,
    this.workers = const {},
    this.history = const [],
  });

  final String key;

  /// Its attendance and advances can't change.
  final bool locked;

  /// Closed, but the figures aren't saved yet: the lock has to be finished.
  final bool saving;

  /// Locked, with its figures saved.
  bool get finished => locked && !saving;

  /// The figures saved when it was last locked, by Emp ID.
  final Map<String, PeriodWorker> workers;

  /// Oldest first.
  final List<PeriodEvent> history;

  /// Longest reason for unlocking.
  static const maxReason = AddedNote.maxLength;

  static PayPeriod? fromMap(String key, Map<String, dynamic> data) {
    if (payPeriodFromKey(key) == null) return null;
    final workers = data['workers'];
    final history = data['history'];
    return PayPeriod(
      key: key,
      locked: data['locked'] == true,
      saving: data['saving'] == true,
      workers: {
        if (workers is Map)
          for (final e in workers.entries)
            '${e.key}': ?PeriodWorker.fromMap('${e.key}', e.value),
      },
      history: [
        if (history is Map)
          for (final e in history.entries)
            ?PeriodEvent.fromMap('${e.key}', e.value),
      ]..sort((a, b) => oldestFirst(a.at, b.at)),
    );
  }

  /// The daily rate [empId] is paid at in this period: the saved one, or
  /// their [current] one when none was saved. A locked period keeps "no
  /// rate" too.
  double? rateFor(String empId, double? current) {
    final saved = workers[empId];
    if (saved == null) return current;
    return finished ? saved.rate : saved.rate ?? current;
  }

  /// "Locked by Meena on 18 Dec".
  String get lockedText {
    final last = history
        .where((e) => e.kind == PeriodEventKind.locked)
        .lastOrNull;
    final at = last?.at;
    return [
      'Locked',
      if (last != null && last.byName.isNotEmpty) 'by ${last.byName}',
      if (at != null) 'on ${at.day} ${Day.of(at).monthOf.name.substring(0, 3)}',
    ].join(' ');
  }
}

/// The locked period [day] is in, or null when it can still change.
PayPeriod? lockedPeriodOf(Map<String, PayPeriod> periods, Day day) {
  final period = periods[payPeriodKey(day)];
  return period != null && period.locked ? period : null;
}

/// What [empId] is paid at on [day], from the saved [periods] or else their
/// [current] rate.
double? rateOnDay(
  Map<String, PayPeriod> periods,
  String empId,
  Day day,
  double? current,
) {
  final period = periods[payPeriodKey(day)];
  return period == null ? current : period.rateFor(empId, current);
}

/// How wages were paid.
enum WageMethod {
  cash('Cash'),
  upi('UPI');

  const WageMethod(this.label);

  final String label;

  static WageMethod? tryParse(Object? value) =>
      values.where((m) => m.name == value).firstOrNull;
}

/// Wages paid to a worker for a pay period, kept in
/// `companies/{id}/wagePayments`. Never changed once saved: a mistake gets a
/// note, and director access deletes a wrong one.
class WagePayment {
  const WagePayment({
    required this.id,
    required this.period,
    required this.empId,
    required this.empName,
    required this.date,
    required this.amount,
    required this.method,
    this.note = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;

  /// The period it is for ([payPeriodKey]).
  final String period;
  final String empId;

  /// The worker's name when it was paid.
  final String empName;

  /// The day it was paid.
  final Day date;

  /// ₹.
  final double amount;
  final WageMethod method;

  /// Typed with it, e.g. the UPI reference. May be empty.
  final String note;
  final String byPhone;
  final String byName;

  /// When it was entered; null for a moment after saving.
  final DateTime? at;

  /// Added later, oldest first.
  final List<AddedNote> notes;

  /// Largest single payment (₹).
  static const maxAmount = 10000000.0;

  static WagePayment? fromMap(String id, Map<String, dynamic> data) {
    final period = data['period'];
    final empId = data['empId'];
    final date = data['date'] is String
        ? Day.tryParse(data['date'] as String)
        : null;
    final amount = data['amount'];
    final byPhone = data['byPhone'];
    if (period is! String ||
        empId is! String ||
        date == null ||
        amount is! num ||
        byPhone is! String) {
      return null;
    }
    final at = data['at'];
    return WagePayment(
      id: id,
      period: period,
      empId: empId,
      empName: data['empName'] is String ? data['empName'] as String : empId,
      date: date,
      amount: amount.toDouble(),
      method: WageMethod.tryParse(data['method']) ?? WageMethod.cash,
      note: data['note'] is String ? data['note'] as String : '',
      byPhone: byPhone,
      byName: data['byName'] is String ? data['byName'] as String : '',
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  /// By date paid, then as entered.
  static int byDate(WagePayment a, WagePayment b) {
    final byDate = a.date.compareTo(b.date);
    return byDate != 0 ? byDate : oldestFirst(a.at, b.at);
  }

  static double totalOf(Iterable<WagePayment> payments) =>
      roundMoney(payments.fold(0, (sum, p) => sum + p.amount));
}

enum PayState { noRate, nothing, unpaid, part, paid, extra }

/// How far a worker has been paid for a period: worked out from their
/// [balance] (null without a daily rate) and what was [paid], never stored.
class PayStatus {
  const PayStatus({required this.balance, required this.paid});

  final double? balance;
  final double paid;

  /// What they should get: the balance, but never below ₹0.
  double get due => math.max(balance ?? 0, 0);

  double get left => balance == null ? 0 : math.max(roundMoney(due - paid), 0);

  /// Paid more than they should get.
  double get extra => balance == null ? 0 : math.max(roundMoney(paid - due), 0);

  PayState get state {
    if (balance == null) return PayState.noRate;
    if (extra > 0) return PayState.extra;
    if (due == 0) return PayState.nothing;
    if (paid == 0) return PayState.unpaid;
    return left > 0 ? PayState.part : PayState.paid;
  }
}

/// Shares [paid] between the lines of one worker's teams, whose balances are
/// [balances]: each up to its own balance, in order, and anything over on
/// the first, so the lines always add up to [paid].
List<double> splitPaid(double paid, List<double> balances) {
  var rest = paid;
  final parts = <double>[];
  for (final balance in balances) {
    final part = math.min(rest, math.max(balance, 0.0));
    parts.add(roundMoney(part));
    rest = roundMoney(rest - part);
  }
  if (parts.isNotEmpty) parts[0] = roundMoney(parts[0] + rest);
  return parts;
}

/// Everyone's figures for a pay period, with what they were paid.
class PeriodSummary {
  PeriodSummary(Iterable<PeriodWorker> workers, Iterable<WagePayment> payments)
    : payments = {} {
    for (final p in payments) {
      (this.payments[p.empId] ??= []).add(p);
    }
    for (final list in this.payments.values) {
      list.sort(WagePayment.byDate);
    }
    final listed = {for (final w in workers) w.empId};
    this.workers = [
      ...workers,
      // Paid, but no longer in the period (their attendance was corrected).
      for (final e in this.payments.entries)
        if (!listed.contains(e.key))
          PeriodWorker(empId: e.key, name: e.value.first.empName),
    ];
  }

  /// From a report of every team over exactly the period.
  factory PeriodSummary.ofReport(
    AttendanceReport report,
    Iterable<WagePayment> payments,
  ) => PeriodSummary(workersOf(report), payments);

  /// Everyone a team marked, or who was given an advance.
  static List<PeriodWorker> workersOf(AttendanceReport report) => [
    for (final row in [...report.rows, ...report.noTeamRows])
      if (row.days.isNotEmpty || row.advances.isNotEmpty)
        PeriodWorker.ofRow(row),
  ];

  late final List<PeriodWorker> workers;

  /// By Emp ID, by date.
  final Map<String, List<WagePayment>> payments;

  PayStatus statusOf(PeriodWorker worker) => PayStatus(
    balance: worker.balance,
    paid: WagePayment.totalOf(payments[worker.empId] ?? const []),
  );

  double _sum(double Function(PayStatus) of) =>
      roundMoney(workers.fold(0, (sum, w) => sum + of(statusOf(w))));

  double get due => _sum((s) => s.due);
  double get paid => _sum((s) => s.paid);
  double get left => _sum((s) => s.left);

  List<PeriodWorker> inState(PayState state) => [
    for (final w in workers)
      if (statusOf(w).state == state) w,
  ];

  /// Those with something left to pay: unpaid or part paid.
  List<PeriodWorker> get unpaid => [
    for (final w in workers)
      if (statusOf(w).left > 0) w,
  ];
}
