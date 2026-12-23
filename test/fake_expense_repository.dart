import 'dart:async';
import 'dart:typed_data';

import 'package:daily_attendance/core/data/company_repository.dart';
import 'package:daily_attendance/core/data/employee_repository.dart';
import 'package:daily_attendance/core/data/expense_repository.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/added_note.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/expense.dart';
import 'package:daily_attendance/core/models/rental.dart';

/// In-memory [ExpenseRepository] for tests, for [person]. A supervisor gets
/// only what the security rules would let them read.
class FakeExpenseRepository implements ExpenseRepository {
  FakeExpenseRepository(this.person);

  final EmployeeRepository person;
  final expenses = <Expense>[];
  final categories = <ExpenseCategory>[];
  final rentals = <Rental>[];
  final money = <MoneyEntry>[];
  final pending = <PendingExpense>[];
  final bills = <String, Uint8List>{};

  final _changes = StreamController<void>.broadcast();

  /// The stamps, a minute apart.
  DateTime _clock = DateTime(2026, 12, 21, 9);
  DateTime _now() => _clock = _clock.add(const Duration(minutes: 1));
  int _ids = 0;
  String _id(String prefix) => '$prefix${++_ids}';

  Stream<T> _watch<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  void _changed() => _changes.add(null);

  bool _sees(String teamId, String? asked) =>
      (asked == null || asked == teamId) &&
      (seesAllTeams || myTeamIds.contains(teamId));

  AddedNote _note(String text) => AddedNote(
    id: _id('n'),
    text: text.trim(),
    byPhone: myPhone,
    byName: myName,
    at: _now(),
  );

  @override
  String get myPhone => person.myPhone;
  @override
  String get myName => person.myName;
  @override
  bool get isDirector => person.isDirector;
  @override
  bool get seesAllTeams => person.seesAllTeams;
  @override
  List<String> get myTeamIds => person.myTeamIds;
  @override
  bool can(Perm perm) => person.can(perm);
  @override
  Stream<List<Team>> watchTeams() => person.watchTeams();
  @override
  Stream<List<AppUser>> watchSupervisors() => person.watchSupervisors();

  @override
  Stream<List<Expense>> watchExpenses(Day from, Day to, {String? teamId}) =>
      _watch(
        () => [
          for (final e in expenses)
            if (_sees(e.teamId, teamId) && !(e.date < from) && !(e.date > to))
              e,
        ]..sort(Expense.newestFirst),
      );

  @override
  Stream<Expense?> watchExpense(String id) =>
      _watch(() => expenses.where((e) => e.id == id).firstOrNull);

  @override
  Future<void> addExpense(ExpenseDraft draft, {Uint8List? bill}) async {
    final id = _id('e');
    expenses.add(
      Expense.fromMap(id, {
        ...draft.toMap(),
        if (bill != null) 'bill': true,
        'byPhone': myPhone,
        'byName': myName,
        'at': _now(),
      })!,
    );
    if (bill != null) bills[id] = bill;
    _changed();
  }

  void _replace(String id, {List<AddedNote>? notes, bool? hasBill}) {
    final i = expenses.indexWhere((e) => e.id == id);
    final e = expenses[i];
    expenses[i] = Expense(
      id: e.id,
      teamId: e.teamId,
      teamName: e.teamName,
      date: e.date,
      item: e.item,
      categoryId: e.categoryId,
      categoryName: e.categoryName,
      amount: e.amount,
      paidByPhone: e.paidByPhone,
      paidByName: e.paidByName,
      hasBill: hasBill ?? e.hasBill,
      rentalId: e.rentalId,
      rentalPeriod: e.rentalPeriod,
      received: e.received,
      receivedByPhone: e.receivedByPhone,
      receivedByName: e.receivedByName,
      byPhone: e.byPhone,
      byName: e.byName,
      at: e.at,
      notes: notes ?? e.notes,
    );
    _changed();
  }

  @override
  Future<void> addExpenseBill(String expenseId, Uint8List bill) async {
    bills[expenseId] = bill;
    _replace(expenseId, hasBill: true);
  }

  @override
  Future<Uint8List?> readExpenseBill(String expenseId) async =>
      bills[expenseId];

  @override
  Future<void> addExpenseNote(String expenseId, String text) async {
    final e = expenses.firstWhere((e) => e.id == expenseId);
    _replace(expenseId, notes: [...e.notes, _note(text)]);
  }

  @override
  Future<void> deleteExpense(Expense expense) async {
    expenses.removeWhere((e) => e.id == expense.id);
    bills.remove(expense.id);
    _changed();
  }

  @override
  Stream<List<PendingExpense>> watchPending({String? teamId}) => _watch(
    () => [
      for (final p in pending)
        if (_sees(p.teamId, teamId)) p,
    ]..sort(PendingExpense.oldestFirst),
  );

  @override
  Stream<PendingExpense?> watchPendingOne(String id) =>
      _watch(() => pending.where((p) => p.id == id).firstOrNull);

  @override
  Future<void> addPending(ExpenseDraft draft) async {
    pending.add(
      PendingExpense.fromMap(_id('p'), {
        ...draft.toMap(),
        'byPhone': myPhone,
        'byName': myName,
        'at': _now(),
      })!,
    );
    _changed();
  }

  @override
  Future<void> payPending(
    PendingExpense p,
    ExpenseDraft paid, {
    Uint8List? bill,
  }) async {
    if (!pending.any((x) => x.id == p.id)) {
      throw const DataFailure('This was already marked as paid, or deleted.');
    }
    final now = pending.firstWhere((x) => x.id == p.id);
    final saved = Expense.fromMap(p.id, {
      ...paid.toMap(),
      'received': now.date.key,
      'receivedByPhone': now.byPhone,
      'receivedByName': now.byName,
      if (bill != null) 'bill': true,
      'byPhone': myPhone,
      'byName': myName,
      'at': _now(),
    })!;
    expenses.add(
      Expense(
        id: saved.id,
        teamId: saved.teamId,
        teamName: saved.teamName,
        date: saved.date,
        item: saved.item,
        categoryId: saved.categoryId,
        categoryName: saved.categoryName,
        amount: saved.amount,
        paidByPhone: saved.paidByPhone,
        paidByName: saved.paidByName,
        quantity: saved.quantity,
        unit: saved.unit,
        supplier: saved.supplier,
        billNo: saved.billNo,
        method: saved.method,
        note: saved.note,
        hasBill: saved.hasBill,
        received: saved.received,
        receivedByPhone: saved.receivedByPhone,
        receivedByName: saved.receivedByName,
        byPhone: saved.byPhone,
        byName: saved.byName,
        at: saved.at,
        notes: now.notes,
      ),
    );
    if (bill != null) bills[p.id] = bill;
    pending.removeWhere((x) => x.id == p.id);
    _changed();
  }

  @override
  Future<void> addPendingNote(String id, String text) async {
    final i = pending.indexWhere((p) => p.id == id);
    final p = pending[i];
    pending[i] = PendingExpense(
      id: p.id,
      teamId: p.teamId,
      teamName: p.teamName,
      date: p.date,
      item: p.item,
      categoryId: p.categoryId,
      categoryName: p.categoryName,
      amount: p.amount,
      quantity: p.quantity,
      unit: p.unit,
      supplier: p.supplier,
      billNo: p.billNo,
      note: p.note,
      byPhone: p.byPhone,
      byName: p.byName,
      at: p.at,
      notes: [...p.notes, _note(text)],
    );
    _changed();
  }

  @override
  Future<void> deletePending(String id) async {
    pending.removeWhere((p) => p.id == id);
    _changed();
  }

  @override
  Stream<List<ExpenseCategory>> watchCategories() =>
      _watch(() => [...categories]..sort(ExpenseCategory.byName));

  @override
  Future<ExpenseCategory> addCategory(String name) async {
    if (ExpenseCategory.named(categories, name) case final there?) return there;
    final added = ExpenseCategory(id: _id('c'), name: name.trim());
    categories.add(added);
    _changed();
    return added;
  }

  void _category(String id, {String? name, bool? hidden, bool? deleted}) {
    final i = categories.indexWhere((c) => c.id == id);
    final c = categories[i];
    categories[i] = ExpenseCategory(
      id: id,
      name: name ?? c.name,
      hidden: hidden ?? c.hidden,
      deleted: deleted ?? c.deleted,
    );
    _changed();
  }

  @override
  Future<void> renameCategory(String id, String name) async {
    final there = ExpenseCategory.named(categories, name);
    if (there != null && there.id != id) {
      throw DataFailure('"${there.name}" is already on the list.');
    }
    _category(id, name: name);
  }

  @override
  Future<void> setCategoryHidden(String id, bool hidden) async =>
      _category(id, hidden: hidden);

  @override
  Future<int> countExpensesIn(String categoryId) async =>
      expenses.where((e) => e.categoryId == categoryId).length;

  @override
  Future<void> deleteCategory(String id) async => _category(id, deleted: true);

  @override
  Stream<List<Rental>> watchRentals({String? teamId}) => _watch(
    () => [
      for (final r in rentals)
        if (_sees(r.teamId, teamId)) r,
    ]..sort(Rental.runningFirst),
  );

  @override
  Stream<List<Expense>> watchRentalPayments({String? teamId}) => _watch(
    () => [
      for (final e in expenses)
        if (e.isRent && _sees(e.teamId, teamId)) e,
    ],
  );

  @override
  Future<void> addRental(Rental rental) async {
    rentals.add(
      Rental.fromMap(_id('r'), {
        'teamId': rental.teamId,
        'teamName': rental.teamName,
        'item': rental.item,
        'quantity': rental.quantity,
        'rent': rental.firstRent,
        ...rental.terms.toMap(),
        'start': rental.start.key,
        'categoryId': rental.categoryId,
        'categoryName': rental.categoryName,
        'deposit': ?rental.deposit,
        'byPhone': myPhone,
        'byName': myName,
        'at': _now(),
      })!,
    );
    _changed();
  }

  void _rental(String id, Rental Function(Rental) change) {
    final i = rentals.indexWhere((r) => r.id == id);
    rentals[i] = change(rentals[i]);
    _changed();
  }

  @override
  Future<void> changeRent(
    String rentalId, {
    required Day from,
    required double rent,
  }) async => _rental(
    rentalId,
    (r) => r.copyWith(
      changes: [
        ...r.changes,
        RentChange(
          id: _id('x'),
          from: from,
          rent: rent,
          byPhone: myPhone,
          byName: myName,
          at: _now(),
        ),
      ],
    ),
  );

  @override
  Future<void> endRental(String rentalId, Day end) async =>
      _rental(rentalId, (r) => r.copyWith(end: end, endedByName: myName));

  @override
  Future<void> addRentalNote(String rentalId, String text) async =>
      _rental(rentalId, (r) => r.copyWith(notes: [...r.notes, _note(text)]));

  @override
  Future<void> deleteRental(String rentalId) async {
    if (expenses.any((e) => e.rentalId == rentalId)) {
      throw const DataFailure('Delete its payments first.');
    }
    rentals.removeWhere((r) => r.id == rentalId);
    _changed();
  }

  @override
  Stream<List<MoneyEntry>> watchMoney() => _watch(
    () => [
      for (final m in money)
        if (seesAllTeams || m.supervisorPhone == myPhone) m,
    ],
  );

  @override
  Stream<List<Expense>> watchPaidBySupervisors() => _watch(
    () => [
      for (final e in expenses)
        if (!e.paidByFirm && (seesAllTeams || e.paidByPhone == myPhone)) e,
    ],
  );

  @override
  Future<void> addMoney({
    required String supervisorPhone,
    required String supervisorName,
    required MoneyKind kind,
    required Day date,
    required double amount,
    String note = '',
  }) async {
    money.add(
      MoneyEntry(
        id: kind == MoneyKind.opening
            ? MoneyEntry.openingId(supervisorPhone)
            : _id('m'),
        supervisorPhone: supervisorPhone,
        supervisorName: supervisorName,
        kind: kind,
        date: date,
        amount: amount,
        note: note.trim(),
        byPhone: myPhone,
        byName: myName,
        at: _now(),
      ),
    );
    _changed();
  }

  @override
  Future<void> addMoneyNote(String entryId, String text) async {
    final i = money.indexWhere((m) => m.id == entryId);
    final m = money[i];
    money[i] = MoneyEntry(
      id: m.id,
      supervisorPhone: m.supervisorPhone,
      supervisorName: m.supervisorName,
      kind: m.kind,
      date: m.date,
      amount: m.amount,
      note: m.note,
      byPhone: m.byPhone,
      byName: m.byName,
      at: m.at,
      notes: [...m.notes, _note(text)],
    );
    _changed();
  }

  @override
  Future<void> deleteMoney(String entryId) async {
    money.removeWhere((m) => m.id == entryId);
    _changed();
  }
}
