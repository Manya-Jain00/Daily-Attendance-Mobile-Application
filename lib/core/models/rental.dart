import 'added_note.dart';
import 'attendance_report.dart' show roundMoney, shortDate;
import 'day.dart';
import 'expense.dart';
import 'month.dart';

/// How a rental's rent is charged.
enum RentPer {
  day,
  week,
  month;

  static RentPer? tryParse(Object? value) {
    for (final p in values) {
      if (p.name == value) return p;
    }
    return null;
  }
}

/// How the first or last month (or week) is charged when only part of it
/// was used.
enum PartRent {
  /// The whole month's (or week's) rent.
  full,

  /// Only the days used.
  days;

  static PartRent? tryParse(Object? value) {
    for (final p in values) {
      if (p.name == value) return p;
    }
    return null;
  }
}

const _weekdays = [
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
  'Sunday',
];

/// "Monday" for 1.
String weekdayName(int day) => _weekdays[day - 1];

/// "1st", "22nd", "31st".
String ordinal(int n) {
  if (n >= 11 && n <= 13) return '${n}th';
  return switch (n % 10) {
    1 => '${n}st',
    2 => '${n}nd',
    3 => '${n}rd',
    _ => '${n}th',
  };
}

int _weekdayOf(Day d) => DateTime.utc(d.year, d.month, d.day).weekday;

/// The rent's terms, asked for each rental.
class RentTerms {
  const RentTerms.daily() : per = RentPer.day, dueDay = null, part = null;

  const RentTerms.weekly({this.dueDay, required PartRent this.part})
    : per = RentPer.week;

  const RentTerms.monthly({this.dueDay, required PartRent this.part})
    : per = RentPer.month;

  final RentPer per;

  /// The fixed day it is due: 1–31 of the month, or 1 (Monday) to 7. Null
  /// when it is counted from the start date (and for rent by the day).
  final int? dueDay;

  /// Null for rent by the day.
  final PartRent? part;

  static RentTerms? fromMap(Map<String, dynamic> data) {
    final per = RentPer.tryParse(data['per']);
    if (per == null) return null;
    if (per == RentPer.day) return const RentTerms.daily();
    final part = PartRent.tryParse(data['part']);
    final due = data['dueDay'];
    if (part == null) return null;
    if (due != null &&
        (due is! int || due < 1 || due > (per == RentPer.month ? 31 : 7))) {
      return null;
    }
    return per == RentPer.month
        ? RentTerms.monthly(dueDay: due as int?, part: part)
        : RentTerms.weekly(dueDay: due as int?, part: part);
  }

  Map<String, Object> toMap() => {
    'per': per.name,
    'dueDay': ?dueDay,
    'part': ?part?.name,
  };

  /// The first day of the month or week [day] is in, for a rental that
  /// started on [start]. It can be before [start] with a fixed due day.
  Day periodStart(Day start, Day day) {
    if (per == RentPer.week) {
      final due = dueDay ?? _weekdayOf(start);
      return day.addDays(-((_weekdayOf(day) - due) % 7));
    }
    final due = dueDay ?? start.day;
    final here = _dayIn(day.monthOf, due);
    return here > day ? _dayIn(day.monthOf.previous, due) : here;
  }

  /// The first day after the month or week starting on [from].
  Day nextStart(Day start, Day from) => per == RentPer.week
      ? from.addDays(7)
      : _dayIn(from.monthOf.next, dueDay ?? start.day);

  /// In a month without that date, its last day.
  static Day _dayIn(Month m, int day) {
    final last = Day(m.next.year, m.next.month, 1).previous;
    return day > last.day ? last : Day(m.year, m.month, day);
  }

  /// "By the month, due on the 1st. Part month: only the days used."
  String describe(Day start) {
    if (per == RentPer.day) return 'By the day, paid at any time.';
    final due = switch ((per, dueDay)) {
      (RentPer.month, final d?) => 'due on the ${ordinal(d)}',
      (RentPer.month, null) =>
        'counted from the start date, due on the ${ordinal(start.day)}',
      (_, final d?) => 'due every ${weekdayName(d)}',
      _ =>
        'counted from the start date, due every '
            '${weekdayName(_weekdayOf(start))}',
    };
    return 'By the ${per.name}, $due. Part ${per.name}: '
        '${part == PartRent.full ? 'full rent' : 'only the days used'}.';
  }
}

/// A new rent from [from] onwards.
class RentChange {
  const RentChange({
    required this.id,
    required this.from,
    required this.rent,
    required this.byPhone,
    required this.byName,
    this.at,
  });

  final String id;
  final Day from;
  final double rent;
  final String byPhone;
  final String byName;
  final DateTime? at;

  static RentChange? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final from = raw['from'] is String
        ? Day.tryParse(raw['from'] as String)
        : null;
    final rent = raw['rent'];
    if (from == null || rent is! num) return null;
    return RentChange(
      id: id,
      from: from,
      rent: rent.toDouble(),
      byPhone: raw['byPhone'] is String ? raw['byPhone'] as String : '',
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: raw['at'] is DateTime ? raw['at'] as DateTime : null,
    );
  }
}

/// A month or week of a rental: the days it was rented in it and the rent.
class RentPeriod {
  const RentPeriod({
    required this.from,
    required this.to,
    required this.days,
    required this.fullDays,
    required this.fullRent,
    required this.rent,
  });

  /// The first and last day charged. [from] is what a payment is saved
  /// against.
  final Day from;
  final Day to;

  /// Days used, out of the whole month's or week's.
  final int days;
  final int fullDays;
  final double fullRent;

  /// What is due for it.
  final double rent;

  bool get isPart => days < fullDays;

  /// "10 Dec 2026 – 31 Dec 2026".
  String get label =>
      from == to ? shortDate(from) : '${shortDate(from)} – ${shortDate(to)}';
}

enum PaidState { paid, partPaid, unpaid }

/// A [period] with what was paid for it.
class PeriodDue {
  const PeriodDue(this.period, this.paid);

  final RentPeriod period;
  final double paid;

  /// Never below 0: paying too much for one month doesn't pay another.
  double get left {
    final left = roundMoney(period.rent - paid);
    return left < 0 ? 0 : left;
  }

  PaidState get state => left <= 0
      ? PaidState.paid
      : paid > 0
      ? PaidState.partPaid
      : PaidState.unpaid;
}

/// Something hired for a team (Phase 24), kept in `companies/{id}/rentals`.
/// Its payments are ordinary expenses naming it; what is paid and unpaid is
/// worked out from them, never stored. Not in the machinery register: it
/// isn't the firm's.
class Rental {
  const Rental({
    required this.id,
    required this.teamId,
    required this.teamName,
    required this.item,
    this.quantity = 1,
    required this.firstRent,
    required this.terms,
    required this.start,
    required this.categoryId,
    required this.categoryName,
    this.supplier = '',
    this.supplierPhone = '',
    this.deposit,
    this.note = '',
    this.end,
    this.endedByPhone = '',
    this.endedByName = '',
    this.changes = const [],
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;
  final String teamId;
  final String teamName;
  final String item;
  final int quantity;

  /// ₹ for all of them together, by [RentTerms.per], until a [changes] one.
  final double firstRent;
  final RentTerms terms;
  final Day start;
  final String categoryId;
  final String categoryName;
  final String supplier;
  final String supplierPhone;

  /// Only noted, not counted as an expense.
  final double? deposit;
  final String note;

  /// The day it went back (its last day), or null while it runs.
  final Day? end;
  final String endedByPhone;
  final String endedByName;

  /// In the order they were entered.
  final List<RentChange> changes;
  final String byPhone;
  final String byName;
  final DateTime? at;
  final List<AddedNote> notes;

  bool get isRunning => end == null;

  static const maxItem = 90;
  static const maxQuantity = 10000;

  static Rental? fromMap(String id, Map<String, dynamic> data) {
    String text(String key) => data[key] is String ? data[key] as String : '';
    Day? day(String key) =>
        data[key] is String ? Day.tryParse(data[key] as String) : null;
    final start = day('start');
    final rent = data['rent'];
    final terms = RentTerms.fromMap(data);
    if (start == null ||
        rent is! num ||
        terms == null ||
        text('teamId').isEmpty) {
      return null;
    }
    final deposit = data['deposit'];
    final at = data['at'];
    final raw = data['changes'];
    return Rental(
      id: id,
      teamId: text('teamId'),
      teamName: text('teamName'),
      item: text('item'),
      quantity: data['quantity'] is int ? data['quantity'] as int : 1,
      firstRent: rent.toDouble(),
      terms: terms,
      start: start,
      categoryId: text('categoryId'),
      categoryName: text('categoryName'),
      supplier: text('supplier'),
      supplierPhone: text('supplierPhone'),
      deposit: deposit is num ? deposit.toDouble() : null,
      note: text('note'),
      end: day('end'),
      endedByPhone: text('endedByPhone'),
      endedByName: text('endedByName'),
      changes: [
        if (raw is Map)
          for (final MapEntry(:key, :value) in raw.entries)
            ?RentChange.fromMap('$key', value),
      ]..sort((a, b) => oldestFirst(a.at, b.at)),
      byPhone: text('byPhone'),
      byName: text('byName'),
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  Rental copyWith({
    Day? end,
    String? endedByPhone,
    String? endedByName,
    List<RentChange>? changes,
    List<AddedNote>? notes,
  }) => Rental(
    id: id,
    teamId: teamId,
    teamName: teamName,
    item: item,
    quantity: quantity,
    firstRent: firstRent,
    terms: terms,
    start: start,
    categoryId: categoryId,
    categoryName: categoryName,
    supplier: supplier,
    supplierPhone: supplierPhone,
    deposit: deposit,
    note: note,
    end: end ?? this.end,
    endedByPhone: endedByPhone ?? this.endedByPhone,
    endedByName: endedByName ?? this.endedByName,
    changes: changes ?? this.changes,
    byPhone: byPhone,
    byName: byName,
    at: at,
    notes: notes ?? this.notes,
  );

  /// The rent (for a day, week or month) in force on [day]: the change with
  /// the latest date up to it, the last entered winning on the same date.
  double rentOn(Day day) {
    RentChange? best;
    for (final c in changes) {
      if (c.from > day) continue;
      if (best == null || !(c.from < best.from)) best = c;
    }
    return best?.rent ?? firstRent;
  }

  /// The month or week [day] is in. Its last day is the period's (what will
  /// be due if the rental runs on), or [end] once it has ended.
  RentPeriod periodAt(Day day) {
    assert(terms.per != RentPer.day);
    final whole = terms.periodStart(start, day);
    final next = terms.nextStart(start, whole);
    final from = whole < start ? start : whole;
    var to = next.previous;
    if (end case final end? when end < to) to = end;
    final full = next.daysSince(whole);
    final days = to.daysSince(from) + 1;
    final fullRent = rentOn(from);
    return RentPeriod(
      from: from,
      to: to,
      days: days,
      fullDays: full,
      fullRent: fullRent,
      // To the whole rupee: "₹5,677 of ₹8,000".
      rent: days == full || terms.part == PartRent.full
          ? fullRent
          : (fullRent * days / full).roundToDouble(),
    );
  }

  /// Every month or week begun up to [today] (or [end]), oldest first.
  /// Rent is due from a period's first day. Empty for rent by the day.
  List<RentPeriod> periodsUntil(Day today) {
    if (terms.per == RentPer.day) return const [];
    final last = _lastDay(today);
    final periods = <RentPeriod>[];
    var day = start;
    while (!(day > last)) {
      periods.add(periodAt(day));
      day = terms.nextStart(start, terms.periodStart(start, day));
    }
    return periods;
  }

  Day _lastDay(Day today) => end != null && end! < today ? end! : today;

  /// The next month or week, to pay it early; null once ended, or for rent
  /// by the day.
  RentPeriod? nextPeriod(Day today) {
    if (terms.per == RentPer.day || !isRunning) return null;
    final day = today < start ? start : today;
    return periodAt(terms.nextStart(start, terms.periodStart(start, day)));
  }

  /// Rent by the day from the start up to [today] (or [end]), both days
  /// counted.
  double dailyRentUntil(Day today) {
    final last = _lastDay(today);
    var total = 0.0;
    for (var d = start; !(d > last); d = d.next) {
      total += rentOn(d);
    }
    return roundMoney(total);
  }

  /// Running ones first (the newest first), then the ended ones.
  static int runningFirst(Rental a, Rental b) {
    if (a.isRunning != b.isRunning) return a.isRunning ? -1 : 1;
    final byDate = a.isRunning
        ? b.start.compareTo(a.start)
        : b.end!.compareTo(a.end!);
    return byDate != 0 ? byDate : a.item.compareTo(b.item);
  }
}

/// What a [rental] costs, what was paid and what is unpaid as of [today],
/// from its [payments] (other rentals' are left out).
class RentalAccount {
  RentalAccount(this.rental, Iterable<Expense> payments, this.today)
    : payments = [
        for (final p in payments)
          if (p.rentalId == rental.id) p,
      ]..sort(Expense.newestFirst);

  final Rental rental;
  final Day today;

  /// Newest first.
  final List<Expense> payments;

  bool get isDaily => rental.terms.per == RentPer.day;

  /// ₹ paid for [period].
  double paidFor(RentPeriod period) =>
      Expense.total(payments.where((p) => p.rentalPeriod == period.from));

  /// Oldest first; empty for rent by the day.
  late final List<PeriodDue> periods = [
    for (final p in rental.periodsUntil(today)) PeriodDue(p, paidFor(p)),
  ];

  /// The next month or week, when it can be paid early.
  late final PeriodDue? next = switch (rental.nextPeriod(today)) {
    final p? => PeriodDue(p, paidFor(p)),
    null => null,
  };

  double get paid => Expense.total(payments);

  /// Rent due so far.
  double get due => isDaily
      ? rental.dailyRentUntil(today)
      : roundMoney(periods.fold(0.0, (s, p) => s + p.period.rent));

  /// Unpaid so far, never below 0.
  double get unpaid {
    if (!isDaily) return roundMoney(periods.fold(0.0, (s, p) => s + p.left));
    final left = roundMoney(due - paid);
    return left < 0 ? 0 : left;
  }
}
