import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../models/access.dart';
import '../models/app_user.dart';
import '../models/attendance_report.dart' show roundMoney;
import '../models/company.dart';
import '../models/day.dart';
import '../models/expense.dart';
import '../models/rental.dart';
import 'company_repository.dart';
import 'expense_repository.dart';
import 'firestore_helpers.dart';

/// [ExpenseRepository] backed by Firestore, for [user]'s company.
///
/// The rules let a supervisor read only their own teams' records, so every
/// query of theirs names the teams. A team together with a date (or a
/// rental) needs the indexes in `firestore.indexes.json`.
class FirestoreExpenseRepository implements ExpenseRepository {
  FirestoreExpenseRepository(
    this.user, {
    required this._db,
    required this._teams,
    required this._supervisors,
  });

  final AppUser user;
  final FirebaseFirestore _db;
  final Stream<List<Team>> Function() _teams;
  final Stream<List<AppUser>> Function() _supervisors;

  CollectionReference<Map<String, dynamic>> _collection(String name) =>
      _db.collection('companies').doc(user.companyId).collection(name);

  CollectionReference<Map<String, dynamic>> get _expenses =>
      _collection('expenses');
  CollectionReference<Map<String, dynamic>> get _bills =>
      _collection('expenseBills');
  CollectionReference<Map<String, dynamic>> get _categories =>
      _collection('expenseCategories');
  CollectionReference<Map<String, dynamic>> get _rentals =>
      _collection('rentals');
  CollectionReference<Map<String, dynamic>> get _money =>
      _collection('supervisorMoney');
  CollectionReference<Map<String, dynamic>> get _pending =>
      _collection('pendingExpenses');

  @override
  String get myPhone => user.phone;

  @override
  String get myName => user.name;

  @override
  bool get isDirector => user.role == UserRole.director;

  @override
  bool get seesAllTeams => user.role != UserRole.supervisor;

  @override
  List<String> get myTeamIds => user.teamIds;

  @override
  bool can(Perm perm) => user.can(perm);

  @override
  Stream<List<Team>> watchTeams() => _teams();

  @override
  Stream<List<AppUser>> watchSupervisors() => _supervisors();

  Map<String, Object> _stamp() => {
    'byPhone': user.phone,
    'byName': user.name,
    'at': FieldValue.serverTimestamp(),
  };

  Map<String, Object> _billData(Uint8List photo) => {
    'photo': Blob(photo),
    'byPhone': user.phone,
    'at': FieldValue.serverTimestamp(),
  };

  /// [query] for [teamId], or for the teams this person sees; null when that
  /// is none. Firestore takes at most 30 values in one query.
  Query<Map<String, dynamic>>? _forTeams(
    Query<Map<String, dynamic>> query,
    String? teamId,
  ) {
    if (teamId != null) return query.where('teamId', isEqualTo: teamId);
    if (seesAllTeams) return query;
    if (myTeamIds.isEmpty) return null;
    return myTeamIds.length == 1
        ? query.where('teamId', isEqualTo: myTeamIds.single)
        : query.where('teamId', whereIn: myTeamIds.take(30).toList());
  }

  Stream<List<T>> _watch<T>(
    Query<Map<String, dynamic>>? query,
    T? Function(String, Map<String, dynamic>) read, [
    int Function(T, T)? order,
  ]) {
    if (query == null) return Stream.value(const []);
    return friendlyErrors(
      query.snapshots().map((q) {
        final all = [for (final d in q.docs) ?read(d.id, plainData(d.data()))];
        if (order != null) all.sort(order);
        return all;
      }),
    );
  }

  /// Notes are a map keyed by a new id, and `lastNoteId` names the one
  /// added: the rules check that only that one is new.
  Future<void> _addNote(
    DocumentReference<Map<String, dynamic>> ref,
    String text,
  ) => guardFirestore(() {
    final id = _expenses.doc().id;
    return ref.update({
      'notes.$id': {'text': text.trim(), ..._stamp()},
      'lastNoteId': id,
    });
  });

  // ---- Expenses --------------------------------------------------------------

  @override
  Stream<List<Expense>> watchExpenses(Day from, Day to, {String? teamId}) =>
      _watch(
        _forTeams(_expenses, teamId)
            ?.where('date', isGreaterThanOrEqualTo: from.key)
            .where('date', isLessThanOrEqualTo: to.key),
        Expense.fromMap,
        Expense.newestFirst,
      );

  @override
  Stream<Expense?> watchExpense(String id) => friendlyErrors(
    _expenses.doc(id).snapshots().map((d) {
      final data = d.data();
      return data == null ? null : Expense.fromMap(d.id, plainData(data));
    }),
  );

  @override
  Future<void> addExpense(ExpenseDraft draft, {Uint8List? bill}) =>
      guardFirestore(() {
        final ref = _expenses.doc();
        final batch = _db.batch()
          ..set(ref, {
            ...draft.toMap(),
            if (bill != null) 'bill': true,
            ..._stamp(),
          });
        if (bill != null) batch.set(_bills.doc(ref.id), _billData(bill));
        return batch.commit();
      });

  @override
  Future<void> addExpenseBill(String expenseId, Uint8List bill) =>
      guardFirestore(
        () =>
            (_db.batch()
                  ..update(_expenses.doc(expenseId), {'bill': true})
                  ..set(_bills.doc(expenseId), _billData(bill)))
                .commit(),
      );

  @override
  Future<Uint8List?> readExpenseBill(String expenseId) =>
      guardFirestore(() async {
        final photo = (await _bills.doc(expenseId).get()).data()?['photo'];
        return photo is Blob ? photo.bytes : null;
      });

  @override
  Future<void> addExpenseNote(String expenseId, String text) =>
      _addNote(_expenses.doc(expenseId), text);

  @override
  Future<void> deleteExpense(Expense expense) => guardFirestore(
    () =>
        (_db.batch()
              ..delete(_bills.doc(expense.id))
              ..delete(_expenses.doc(expense.id)))
            .commit(),
  );

  // ---- Pending payments ----------------------------------------------------------

  @override
  Stream<List<PendingExpense>> watchPending({String? teamId}) => _watch(
    _forTeams(_pending, teamId),
    PendingExpense.fromMap,
    PendingExpense.oldestFirst,
  );

  @override
  Stream<PendingExpense?> watchPendingOne(String id) => friendlyErrors(
    _pending.doc(id).snapshots().map((d) {
      final data = d.data();
      return data == null
          ? null
          : PendingExpense.fromMap(d.id, plainData(data));
    }),
  );

  @override
  Future<void> addPending(ExpenseDraft draft) =>
      guardFirestore(() => _pending.add({...draft.toMap(), ..._stamp()}));

  /// Its notes are copied as saved (the rules check they are the same), so
  /// it is read afresh first.
  @override
  Future<void> payPending(
    PendingExpense pending,
    ExpenseDraft paid, {
    Uint8List? bill,
  }) => guardFirestore(() async {
    final now = await _pending
        .doc(pending.id)
        .get(const GetOptions(source: Source.server));
    final data = now.data();
    if (data == null) {
      throw const DataFailure('This was already marked as paid, or deleted.');
    }
    final ref = _expenses.doc(pending.id);
    final batch = _db.batch()
      ..set(ref, {
        ...paid.toMap(),
        'received': data['date'] as Object,
        'receivedByPhone': data['byPhone'] as Object,
        'receivedByName': data['byName'] as Object,
        if (data['notes'] case final Object notes) 'notes': notes,
        if (data['lastNoteId'] case final Object id) 'lastNoteId': id,
        if (bill != null) 'bill': true,
        ..._stamp(),
      })
      ..delete(now.reference);
    if (bill != null) batch.set(_bills.doc(ref.id), _billData(bill));
    await batch.commit();
  });

  @override
  Future<void> addPendingNote(String id, String text) =>
      _addNote(_pending.doc(id), text);

  @override
  Future<void> deletePending(String id) =>
      guardFirestore(() => _pending.doc(id).delete());

  // ---- Categories ------------------------------------------------------------

  @override
  Stream<List<ExpenseCategory>> watchCategories() =>
      _watch(_categories, ExpenseCategory.fromMap, ExpenseCategory.byName);

  /// Reads the list afresh first, in case someone else just added it.
  Future<ExpenseCategory?> _categoryNamed(String name) async {
    final now = await _categories.get();
    return ExpenseCategory.named([
      for (final d in now.docs)
        ?ExpenseCategory.fromMap(d.id, plainData(d.data())),
    ], name);
  }

  @override
  Future<ExpenseCategory> addCategory(String name) => guardFirestore(() async {
    if (await _categoryNamed(name) case final there?) return there;
    final ref = _categories.doc();
    await ref.set({'name': name.trim(), ..._stamp()});
    return ExpenseCategory(id: ref.id, name: name.trim());
  });

  @override
  Future<void> renameCategory(String id, String name) =>
      guardFirestore(() async {
        final there = await _categoryNamed(name);
        if (there != null && there.id != id) {
          throw DataFailure('"${there.name}" is already on the list.');
        }
        await _categories.doc(id).update({'name': name.trim()});
      });

  @override
  Future<void> setCategoryHidden(String id, bool hidden) =>
      guardFirestore(() => _categories.doc(id).update({'hidden': hidden}));

  @override
  Future<int> countExpensesIn(String categoryId) => guardFirestore(
    () async =>
        (await _expenses
                .where('categoryId', isEqualTo: categoryId)
                .count()
                .get())
            .count ??
        0,
  );

  @override
  Future<void> deleteCategory(String id) =>
      guardFirestore(() => _categories.doc(id).update({'deleted': true}));

  // ---- Rentals -----------------------------------------------------------------

  @override
  Stream<List<Rental>> watchRentals({String? teamId}) =>
      _watch(_forTeams(_rentals, teamId), Rental.fromMap, Rental.runningFirst);

  @override
  Stream<List<Expense>> watchRentalPayments({String? teamId}) => _watch(
    // Only payments have a rentalId.
    _forTeams(_expenses, teamId)?.where('rentalId', isGreaterThan: ''),
    Expense.fromMap,
    Expense.newestFirst,
  );

  @override
  Future<void> addRental(Rental r) => guardFirestore(
    () => _rentals.add({
      'teamId': r.teamId,
      'teamName': r.teamName.trim().isEmpty ? r.teamId : r.teamName.trim(),
      'item': r.item.trim(),
      'quantity': r.quantity,
      'rent': roundMoney(r.firstRent),
      ...r.terms.toMap(),
      'start': r.start.key,
      'categoryId': r.categoryId,
      'categoryName': r.categoryName,
      if (r.supplier.trim().isNotEmpty) 'supplier': r.supplier.trim(),
      if (r.supplierPhone.trim().isNotEmpty)
        'supplierPhone': r.supplierPhone.trim(),
      'deposit': ?r.deposit,
      if (r.note.trim().isNotEmpty) 'note': r.note.trim(),
      ..._stamp(),
    }),
  );

  /// Like notes: a map keyed by a new id, `lastChangeId` naming the new one.
  @override
  Future<void> changeRent(
    String rentalId, {
    required Day from,
    required double rent,
  }) => guardFirestore(() {
    final id = _rentals.doc().id;
    return _rentals.doc(rentalId).update({
      'changes.$id': {'from': from.key, 'rent': roundMoney(rent), ..._stamp()},
      'lastChangeId': id,
    });
  });

  @override
  Future<void> endRental(String rentalId, Day end) => guardFirestore(
    () => _rentals.doc(rentalId).update({
      'end': end.key,
      'endedByPhone': user.phone,
      'endedByName': user.name,
      'endedAt': FieldValue.serverTimestamp(),
    }),
  );

  @override
  Future<void> addRentalNote(String rentalId, String text) =>
      _addNote(_rentals.doc(rentalId), text);

  /// Rules can't look for payments, so the app does, on the server.
  @override
  Future<void> deleteRental(String rentalId) => guardFirestore(() async {
    final payments = await _expenses
        .where('rentalId', isEqualTo: rentalId)
        .limit(1)
        .get(const GetOptions(source: Source.server));
    if (payments.docs.isNotEmpty) {
      throw const DataFailure('Delete its payments first.');
    }
    await _rentals.doc(rentalId).delete();
  });

  // ---- Supervisors' money --------------------------------------------------------

  @override
  Stream<List<MoneyEntry>> watchMoney() => _watch(
    seesAllTeams
        ? _money
        : _money.where('supervisorPhone', isEqualTo: user.phone),
    MoneyEntry.fromMap,
  );

  @override
  Stream<List<Expense>> watchPaidBySupervisors() => _watch(
    seesAllTeams
        // Only what a supervisor paid has a paidByPhone.
        ? _expenses.where('paidByPhone', isGreaterThan: '')
        : _expenses.where('paidByPhone', isEqualTo: user.phone),
    Expense.fromMap,
  );

  @override
  Future<void> addMoney({
    required String supervisorPhone,
    required String supervisorName,
    required MoneyKind kind,
    required Day date,
    required double amount,
    String note = '',
  }) => guardFirestore(() async {
    final data = {
      'supervisorPhone': supervisorPhone,
      'supervisorName': supervisorName.trim().isEmpty
          ? supervisorPhone
          : supervisorName.trim(),
      'kind': kind.name,
      'date': date.key,
      'amount': roundMoney(amount),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      ..._stamp(),
    };
    if (kind != MoneyKind.opening) {
      await _money.add(data);
      return;
    }
    // Once each: under an ID made from their number.
    final ref = _money.doc(MoneyEntry.openingId(supervisorPhone));
    if ((await ref.get()).exists) {
      throw const DataFailure('They already have an opening balance.');
    }
    await ref.set(data);
  });

  @override
  Future<void> addMoneyNote(String entryId, String text) =>
      _addNote(_money.doc(entryId), text);

  @override
  Future<void> deleteMoney(String entryId) =>
      guardFirestore(() => _money.doc(entryId).delete());
}
