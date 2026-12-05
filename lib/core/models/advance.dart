import 'attendance_report.dart';
import 'day.dart';

/// A note added to an advance after it was saved, e.g. "should be ₹500".
/// Notes are only ever added, never changed or removed.
class AdvanceNote {
  const AdvanceNote({
    required this.id,
    required this.text,
    required this.byPhone,
    required this.byName,
    this.at,
  });

  final String id;
  final String text;
  final String byPhone;
  final String byName;

  /// Null for a moment after saving, until the server time arrives.
  final DateTime? at;

  static AdvanceNote? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    final byPhone = raw['byPhone'];
    if (text is! String || byPhone is! String) return null;
    final at = raw['at'];
    return AdvanceNote(
      id: id,
      text: text,
      byPhone: byPhone,
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: at is DateTime ? at : null,
    );
  }
}

/// Part of a worker's wages paid before pay day (Phase 12), kept in
/// `companies/{id}/advances`. It is taken off the pay of the period its
/// [date] falls in. Never changed once saved: mistakes are written in
/// [notes], and a wrong one is deleted by director access and entered again.
class Advance {
  const Advance({
    required this.id,
    required this.empId,
    required this.empName,
    required this.date,
    required this.amount,
    this.note = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;
  final String empId;

  /// The worker's name when it was given.
  final String empName;

  /// The day it was given.
  final Day date;

  /// ₹.
  final double amount;

  /// Typed with it, e.g. "for a wedding". May be empty.
  final String note;

  /// Who entered it (E.164) and their name at the time.
  final String byPhone;
  final String byName;

  /// When it was entered; null for a moment after saving.
  final DateTime? at;

  /// Oldest first.
  final List<AdvanceNote> notes;

  /// "Note by Meena: should be ₹500" for each note added later, oldest
  /// first, as shown on Reports and in the Excel file.
  List<String> get addedNotesText => [
    for (final n in notes)
      'Note${n.byName.isEmpty ? '' : ' by ${n.byName}'}: ${n.text}',
  ];

  /// Longest note, typed with it or added later.
  static const maxNote = 200;

  /// Largest single advance (₹).
  static const maxAmount = 1000000.0;

  static Advance? fromMap(String id, Map<String, dynamic> data) {
    final empId = data['empId'];
    final date = data['date'] is String
        ? Day.tryParse(data['date'] as String)
        : null;
    final amount = data['amount'];
    final byPhone = data['byPhone'];
    if (empId is! String ||
        date == null ||
        amount is! num ||
        byPhone is! String) {
      return null;
    }
    final rawNotes = data['notes'];
    final notes = [
      if (rawNotes is Map)
        for (final MapEntry(:key, :value) in rawNotes.entries)
          ?AdvanceNote.fromMap('$key', value),
    ]..sort(_byTime);
    final at = data['at'];
    return Advance(
      id: id,
      empId: empId,
      empName: data['empName'] is String ? data['empName'] as String : empId,
      date: date,
      amount: amount.toDouble(),
      note: data['note'] is String ? data['note'] as String : '',
      byPhone: byPhone,
      byName: data['byName'] is String ? data['byName'] as String : '',
      at: at is DateTime ? at : null,
      notes: notes,
    );
  }

  /// Oldest first; one still waiting for its server time is last.
  static int _byTime(AdvanceNote a, AdvanceNote b) {
    if (a.at == null || b.at == null) {
      return (a.at == null ? 1 : 0) - (b.at == null ? 1 : 0);
    }
    return a.at!.compareTo(b.at!);
  }

  /// Newest date first, then the latest entered first.
  static int newestFirst(Advance a, Advance b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    if (a.at == null || b.at == null) {
      return (a.at == null ? 0 : 1) - (b.at == null ? 0 : 1);
    }
    return b.at!.compareTo(a.at!);
  }

  /// [advances] added up by Emp ID, rounded to the paisa.
  static Map<String, double> totalsByWorker(Iterable<Advance> advances) {
    final totals = <String, double>{};
    for (final a in advances) {
      totals[a.empId] = (totals[a.empId] ?? 0) + a.amount;
    }
    return totals.map((k, v) => MapEntry(k, roundMoney(v)));
  }
}

/// Workers are paid every 15 days: the 1st to the 15th, and the 16th to the
/// month's end. The period [day] falls in.
ReportPeriod payPeriodOf(Day day) {
  final whole = ReportPeriod.month(day.monthOf);
  return day.day <= 15
      ? ReportPeriod(whole.from, Day(day.year, day.month, 15))
      : ReportPeriod(Day(day.year, day.month, 16), whole.to);
}

/// The pay period before [period]'s start (for stepping back).
ReportPeriod previousPayPeriod(ReportPeriod period) =>
    payPeriodOf(period.from.previous);

/// The pay period after [period]'s end.
ReportPeriod nextPayPeriod(ReportPeriod period) => payPeriodOf(period.to.next);

/// Whether [period] is exactly one pay period (1–15 or 16–end).
bool isPayPeriod(ReportPeriod period) => payPeriodOf(period.from) == period;
