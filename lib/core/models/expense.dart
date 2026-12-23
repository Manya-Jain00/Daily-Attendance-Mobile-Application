import 'added_note.dart';
import 'attendance_report.dart' show roundMoney;
import 'day.dart';

/// How an expense was paid (optional).
enum PaymentMethod {
  cash('Cash'),
  upi('UPI'),
  bank('Bank transfer'),
  card('Card'),
  cheque('Cheque');

  const PaymentMethod(this.label);

  final String label;

  static PaymentMethod? tryParse(Object? value) {
    for (final m in values) {
      if (m.name == value) return m;
    }
    return null;
  }
}

/// Something bought for a team (Phase 24), kept in `companies/{id}/expenses`:
/// one entry per bill. Never changed once saved: mistakes are written in
/// [notes], and director access deletes a wrong one so it can be entered
/// again. Separate from advances: it never changes Dihadi or pay.
///
/// A rental's payment is an ordinary expense too, with [rentalId], and so is
/// a [PendingExpense] once it is paid, with [received].
class Expense {
  const Expense({
    required this.id,
    required this.teamId,
    required this.teamName,
    required this.date,
    required this.item,
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    this.paidByPhone = '',
    this.paidByName = '',
    this.quantity,
    this.unit = '',
    this.supplier = '',
    this.billNo = '',
    this.method,
    this.note = '',
    this.hasBill = false,
    this.rentalId = '',
    this.rentalPeriod,
    this.received,
    this.receivedByPhone = '',
    this.receivedByName = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;
  final String teamId;

  /// The team's name when it was saved, shown once the team is deleted.
  final String teamName;

  /// The day it was paid.
  final Day date;

  /// What was bought.
  final String item;
  final String categoryId;

  /// The category's name when it was saved.
  final String categoryName;

  /// ₹.
  final double amount;

  /// The supervisor who paid, or empty when the firm paid directly. Only a
  /// supervisor's payments change their balance ([SupervisorBalance]).
  final String paidByPhone;
  final String paidByName;

  bool get paidByFirm => paidByPhone.isEmpty;

  /// e.g. 5 bags. Optional.
  final double? quantity;
  final String unit;

  /// The shop, or who a rental is from.
  final String supplier;
  final String billNo;
  final PaymentMethod? method;
  final String note;

  /// The bill's photo is kept apart, in `expenseBills/{id}`.
  final bool hasBill;

  /// For a rental's payment: the rental, and the first day of the month or
  /// week it is for (null for rent by the day).
  final String rentalId;
  final Day? rentalPeriod;

  bool get isRent => rentalId.isNotEmpty;

  /// Bought to pay later: the day the goods came, and who entered it then
  /// ([PendingExpense]). It still counts on [date], the day it was paid.
  final Day? received;
  final String receivedByPhone;
  final String receivedByName;

  bool get wasPending => received != null;

  final String byPhone;
  final String byName;
  final DateTime? at;

  /// Oldest first.
  final List<AddedNote> notes;

  static const maxItem = 100;
  static const maxUnit = 20;
  static const maxSupplier = 100;
  static const maxBillNo = 50;
  static const maxQuantity = 1000000.0;

  /// Largest single amount (₹), for expenses, rent and supervisors' money.
  static const maxAmount = 10000000.0;

  /// "5 bags", "2.5 m" or empty.
  String get quantityText => quantity == null
      ? ''
      : [numberText(quantity!), if (unit.isNotEmpty) unit].join(' ');

  static Expense? fromMap(String id, Map<String, dynamic> data) {
    final date = _day(data['date']);
    final amount = data['amount'];
    final teamId = data['teamId'];
    final byPhone = data['byPhone'];
    if (date == null ||
        amount is! num ||
        teamId is! String ||
        byPhone is! String) {
      return null;
    }
    final quantity = data['quantity'];
    final at = data['at'];
    return Expense(
      id: id,
      teamId: teamId,
      teamName: _string(data['teamName'], teamId),
      date: date,
      item: _string(data['item']),
      categoryId: _string(data['categoryId']),
      categoryName: _string(data['categoryName']),
      amount: amount.toDouble(),
      paidByPhone: _string(data['paidByPhone']),
      paidByName: _string(data['paidByName']),
      quantity: quantity is num ? quantity.toDouble() : null,
      unit: _string(data['unit']),
      supplier: _string(data['supplier']),
      billNo: _string(data['billNo']),
      method: PaymentMethod.tryParse(data['method']),
      note: _string(data['note']),
      hasBill: data['bill'] == true,
      rentalId: _string(data['rentalId']),
      rentalPeriod: _day(data['rentalPeriod']),
      received: _day(data['received']),
      receivedByPhone: _string(data['receivedByPhone']),
      receivedByName: _string(data['receivedByName']),
      byPhone: byPhone,
      byName: _string(data['byName']),
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  /// Newest date first, then the latest entered first.
  static int newestFirst(Expense a, Expense b) {
    final byDate = b.date.compareTo(a.date);
    return byDate != 0 ? byDate : oldestFirst(b.at, a.at);
  }

  static double total(Iterable<Expense> expenses) =>
      roundMoney(expenses.fold(0.0, (s, e) => s + e.amount));
}

String _string(Object? value, [String orElse = '']) =>
    value is String ? value : orElse;

Day? _day(Object? value) => value is String ? Day.tryParse(value) : null;

/// 5.0 to "5", 2.50 to "2.5".
String numberText(double value) =>
    value.toStringAsFixed(3).replaceFirst(RegExp(r'\.?0+$'), '');

/// An expense as filled in, before it is saved.
class ExpenseDraft {
  const ExpenseDraft({
    required this.teamId,
    required this.teamName,
    required this.date,
    required this.item,
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    this.paidByPhone = '',
    this.paidByName = '',
    this.quantity,
    this.unit = '',
    this.supplier = '',
    this.billNo = '',
    this.method,
    this.note = '',
    this.rentalId = '',
    this.rentalPeriod,
  });

  final String teamId;
  final String teamName;
  final Day date;
  final String item;
  final String categoryId;
  final String categoryName;
  final double amount;
  final String paidByPhone;
  final String paidByName;
  final double? quantity;
  final String unit;
  final String supplier;
  final String billNo;
  final PaymentMethod? method;
  final String note;
  final String rentalId;
  final Day? rentalPeriod;

  /// As saved, without who and when. Empty optional fields are left out.
  Map<String, Object> toMap() => {
    'teamId': teamId,
    'teamName': teamName.trim().isEmpty ? teamId : teamName.trim(),
    'date': date.key,
    'item': item.trim(),
    'categoryId': categoryId,
    'categoryName': categoryName,
    'amount': roundMoney(amount),
    if (paidByPhone.isNotEmpty) ...{
      'paidByPhone': paidByPhone,
      'paidByName': paidByName.trim().isEmpty ? paidByPhone : paidByName.trim(),
    },
    'quantity': ?quantity,
    if (quantity != null && unit.trim().isNotEmpty) 'unit': unit.trim(),
    if (supplier.trim().isNotEmpty) 'supplier': supplier.trim(),
    if (billNo.trim().isNotEmpty) 'billNo': billNo.trim(),
    'method': ?method?.name,
    if (note.trim().isNotEmpty) 'note': note.trim(),
    if (rentalId.isNotEmpty) 'rentalId': rentalId,
    'rentalPeriod': ?rentalPeriod?.key,
  };
}

// ---- Pending payments ----------------------------------------------------------

/// Goods a team got but hasn't paid for yet, to be paid later, kept in
/// `companies/{id}/pendingExpenses`. It isn't an expense: it is in no total
/// and no supervisor's balance until it is marked as paid. Then it becomes an
/// ordinary [Expense] under the same ID, dated the day it was paid and paid
/// by whoever marks it, and this entry goes in the same write. Never changed
/// otherwise: notes are added (they go with it), and director access deletes
/// a wrong one.
class PendingExpense {
  const PendingExpense({
    required this.id,
    required this.teamId,
    required this.teamName,
    required this.date,
    required this.item,
    required this.categoryId,
    required this.categoryName,
    required this.amount,
    this.quantity,
    this.unit = '',
    this.supplier = '',
    this.billNo = '',
    this.note = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;
  final String teamId;
  final String teamName;

  /// The day the goods came.
  final Day date;
  final String item;
  final String categoryId;
  final String categoryName;

  /// ₹ to pay, as known then. The amount paid can differ.
  final double amount;
  final double? quantity;
  final String unit;
  final String supplier;
  final String billNo;
  final String note;
  final String byPhone;
  final String byName;
  final DateTime? at;

  /// Oldest first.
  final List<AddedNote> notes;

  String get quantityText => quantity == null
      ? ''
      : [numberText(quantity!), if (unit.isNotEmpty) unit].join(' ');

  /// Days since the goods came: 0 the same day.
  int daysWaiting(Day today) => today.daysSince(date);

  static PendingExpense? fromMap(String id, Map<String, dynamic> data) {
    final date = _day(data['date']);
    final amount = data['amount'];
    final teamId = data['teamId'];
    final byPhone = data['byPhone'];
    if (date == null ||
        amount is! num ||
        teamId is! String ||
        byPhone is! String) {
      return null;
    }
    final quantity = data['quantity'];
    final at = data['at'];
    return PendingExpense(
      id: id,
      teamId: teamId,
      teamName: _string(data['teamName'], teamId),
      date: date,
      item: _string(data['item']),
      categoryId: _string(data['categoryId']),
      categoryName: _string(data['categoryName']),
      amount: amount.toDouble(),
      quantity: quantity is num ? quantity.toDouble() : null,
      unit: _string(data['unit']),
      supplier: _string(data['supplier']),
      billNo: _string(data['billNo']),
      note: _string(data['note']),
      byPhone: byPhone,
      byName: _string(data['byName']),
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  /// The longest waiting first.
  static int oldestFirst(PendingExpense a, PendingExpense b) {
    final byDate = a.date.compareTo(b.date);
    return byDate != 0 ? byDate : _oldestAt(a.at, b.at);
  }

  static double total(Iterable<PendingExpense> pending) =>
      roundMoney(pending.fold(0.0, (s, p) => s + p.amount));

  /// The expense it becomes, paid on [date] by [paidByPhone] (empty for the
  /// firm). The rest is as it was, except what is given here.
  ExpenseDraft paid({
    required Day date,
    required double amount,
    String paidByPhone = '',
    String paidByName = '',
    PaymentMethod? method,
    required String billNo,
  }) => ExpenseDraft(
    teamId: teamId,
    teamName: teamName,
    date: date,
    item: item,
    categoryId: categoryId,
    categoryName: categoryName,
    amount: amount,
    paidByPhone: paidByPhone,
    paidByName: paidByName,
    quantity: quantity,
    unit: unit,
    supplier: supplier,
    billNo: billNo,
    method: method,
    note: note,
  );
}

int _oldestAt(DateTime? a, DateTime? b) => oldestFirst(a, b);

// ---- Categories ------------------------------------------------------------

/// What expenses are grouped by, one list for the whole firm
/// (`companies/{id}/expenseCategories`). None come with the app.
class ExpenseCategory {
  const ExpenseCategory({
    required this.id,
    required this.name,
    this.hidden = false,
    this.deleted = false,
  });

  final String id;
  final String name;

  /// Can't be picked for new expenses; stays on past ones.
  final bool hidden;

  /// Off the list for good. The record is kept, so past expenses still show
  /// the name.
  final bool deleted;

  static const maxName = 40;

  /// "  Food " and "food" are the same name.
  static String nameKey(String name) =>
      name.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');

  static ExpenseCategory? fromMap(String id, Map<String, dynamic> data) {
    final name = data['name'];
    if (name is! String || name.trim().isEmpty) return null;
    return ExpenseCategory(
      id: id,
      name: name.trim(),
      hidden: data['hidden'] == true,
      deleted: data['deleted'] == true,
    );
  }

  /// The one on the list (hidden or not) called [name], or null. A deleted
  /// one doesn't count: its name can be used again.
  static ExpenseCategory? named(
    Iterable<ExpenseCategory> categories,
    String name,
  ) {
    final key = nameKey(name);
    return categories
        .where((c) => !c.deleted && nameKey(c.name) == key)
        .firstOrNull;
  }

  static int byName(ExpenseCategory a, ExpenseCategory b) =>
      nameKey(a.name).compareTo(nameKey(b.name));
}

/// Names as they are now (a rename changes past expenses too), by ID.
class ExpenseNames {
  ExpenseNames({
    Iterable<ExpenseCategory> categories = const [],
    this.teams = const {},
  }) : _categories = {for (final c in categories) c.id: c.name};

  final Map<String, String> _categories;

  /// Team ID to its current name. A deleted team isn't in it.
  final Map<String, String> teams;

  String category(Expense e) => categoryOf(e.categoryId, e.categoryName);
  String categoryOf(String id, String saved) => _categories[id] ?? saved;
  String team(Expense e) => teamOf(e.teamId, e.teamName);
  String teamOf(String id, String saved) => teams[id] ?? saved;
}

/// [expenses] added up by [keyOf], the largest first.
List<({String name, double total, int count})> totalsBy(
  Iterable<Expense> expenses,
  String Function(Expense) keyOf,
) {
  final totals = <String, ({double total, int count})>{};
  for (final e in expenses) {
    final now = totals[keyOf(e)] ?? (total: 0.0, count: 0);
    totals[keyOf(e)] = (total: now.total + e.amount, count: now.count + 1);
  }
  return [
    for (final t in totals.entries)
      (name: t.key, total: roundMoney(t.value.total), count: t.value.count),
  ]..sort((a, b) {
    final byTotal = b.total.compareTo(a.total);
    return byTotal != 0 ? byTotal : a.name.compareTo(b.name);
  });
}

// ---- Supervisors' money ----------------------------------------------------

enum MoneyKind {
  /// The firm gave the supervisor money (or paid them back).
  given('Money given'),

  /// They handed unused money back.
  returned('Money returned'),

  /// What they already had, or were owed (negative), when the firm started
  /// using this. Once for each supervisor.
  opening('Opening balance');

  const MoneyKind(this.label);

  final String label;

  static MoneyKind? tryParse(Object? value) {
    for (final k in values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

/// Money between the firm and a supervisor, kept in
/// `companies/{id}/supervisorMoney`. Not an expense, a wage or an advance.
class MoneyEntry {
  const MoneyEntry({
    required this.id,
    required this.supervisorPhone,
    required this.supervisorName,
    required this.kind,
    required this.date,
    required this.amount,
    this.note = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  final String id;
  final String supervisorPhone;
  final String supervisorName;
  final MoneyKind kind;
  final Day date;

  /// ₹, above 0; an opening balance is negative when the firm owed them.
  final double amount;
  final String note;
  final String byPhone;
  final String byName;
  final DateTime? at;
  final List<AddedNote> notes;

  /// What it adds to the money with the supervisor.
  double get change => kind == MoneyKind.returned ? -amount : amount;

  /// One opening balance each: its ID is made from the number.
  static String openingId(String phone) => 'opening_$phone';

  static MoneyEntry? fromMap(String id, Map<String, dynamic> data) {
    final kind = MoneyKind.tryParse(data['kind']);
    final date = _day(data['date']);
    final amount = data['amount'];
    final phone = data['supervisorPhone'];
    final byPhone = data['byPhone'];
    if (kind == null ||
        date == null ||
        amount is! num ||
        phone is! String ||
        byPhone is! String) {
      return null;
    }
    final at = data['at'];
    return MoneyEntry(
      id: id,
      supervisorPhone: phone,
      supervisorName: _string(data['supervisorName'], phone),
      kind: kind,
      date: date,
      amount: amount.toDouble(),
      note: _string(data['note']),
      byPhone: byPhone,
      byName: _string(data['byName']),
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }
}

/// One line of a supervisor's cash book: a [money] entry or an [expense]
/// they paid, and the balance after it.
class BalanceLine {
  const BalanceLine({
    this.money,
    this.expense,
    required this.change,
    required this.balance,
  });

  final MoneyEntry? money;
  final Expense? expense;
  final double change;
  final double balance;

  Day get date => money?.date ?? expense!.date;
}

/// A supervisor's cash book (khata) across all their teams: money given,
/// less what they spent and returned. Worked out, never typed or stored.
class SupervisorBalance {
  SupervisorBalance._(this.phone, this.name, this.lines);

  /// From [money] and [expenses] of any supervisor; only [phone]'s count.
  factory SupervisorBalance.of(
    String phone,
    String name,
    Iterable<MoneyEntry> money,
    Iterable<Expense> expenses,
  ) {
    final all = <({MoneyEntry? m, Expense? e})>[
      for (final m in money)
        if (m.supervisorPhone == phone) (m: m, e: null),
      for (final e in expenses)
        if (e.paidByPhone == phone) (m: null, e: e),
    ];
    int rank(MoneyEntry? m) => m?.kind == MoneyKind.opening ? 0 : 1;
    all.sort((a, b) {
      final byDate = (a.m?.date ?? a.e!.date).compareTo(b.m?.date ?? b.e!.date);
      if (byDate != 0) return byDate;
      final byRank = rank(a.m) - rank(b.m);
      if (byRank != 0) return byRank;
      return oldestFirst(a.m?.at ?? a.e?.at, b.m?.at ?? b.e?.at);
    });
    var balance = 0.0;
    final lines = <BalanceLine>[];
    for (final x in all) {
      final change = x.m?.change ?? -x.e!.amount;
      balance = roundMoney(balance + change);
      lines.add(
        BalanceLine(money: x.m, expense: x.e, change: change, balance: balance),
      );
    }
    return SupervisorBalance._(phone, name, lines);
  }

  final String phone;
  final String name;

  /// Oldest first.
  final List<BalanceLine> lines;

  /// ₹ with the supervisor; negative when it is to be paid to them.
  double get balance => lines.isEmpty ? 0 : lines.last.balance;

  bool get hasOpening => lines.any((l) => l.money?.kind == MoneyKind.opening);
}
