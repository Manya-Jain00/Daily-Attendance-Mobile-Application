import 'dart:typed_data';

import 'package:cloud_firestore/cloud_firestore.dart';

import '../location/location_service.dart';
import '../models/access.dart';
import '../models/advance.dart';
import '../models/app_user.dart';
import '../models/attendance.dart';
import '../models/attendance_report.dart';
import '../models/chat.dart';
import '../models/company.dart';
import '../models/day.dart';
import '../models/employee.dart';
import '../models/geo.dart';
import '../models/machine.dart';
import '../models/month.dart';
import '../models/pay_period.dart';
import '../models/roster.dart';
import '../models/supervisor_day.dart';
import '../models/worker_ids.dart';
import '../models/worker_note.dart';
import 'company_repository.dart';
import 'employee_repository.dart';
import 'expense_repository.dart';
import 'firestore_expense_repository.dart';
import 'firestore_helpers.dart';

/// [EmployeeRepository] backed by Firestore, for [supervisor]'s company
/// ([supervisor] may also be the director).
///
/// [supervisor] is the profile at the time this was opened; open a new one when
/// the supervisor's teams change.
class FirestoreEmployeeRepository implements EmployeeRepository {
  FirestoreEmployeeRepository(
    this.supervisor, {
    FirebaseFirestore? firestore,
    this.location = const DeviceLocationService(),
  }) : _db = firestore ?? FirebaseFirestore.instance;

  final AppUser supervisor;
  final FirebaseFirestore _db;

  @override
  final LocationService location;

  DocumentReference<Map<String, dynamic>> get _company =>
      _db.collection('companies').doc(supervisor.companyId);

  CollectionReference<Map<String, dynamic>> get _employees =>
      _company.collection('employees');

  CollectionReference<Map<String, dynamic>> get _rosters =>
      _company.collection('rosters');

  CollectionReference<Map<String, dynamic>> get _attendance =>
      _company.collection('attendance');

  @override
  late final ExpenseRepository expenses = FirestoreExpenseRepository(
    supervisor,
    db: _db,
    teams: watchTeams,
    supervisors: watchSupervisors,
  );

  @override
  List<String> get myTeamIds => supervisor.teamIds;

  @override
  bool get isDirector => supervisor.role == UserRole.director;

  @override
  bool get isAccountant => supervisor.role == UserRole.accountant;

  @override
  bool can(Perm perm) => supervisor.can(perm);

  @override
  bool get seesAllTeams => isDirector || isAccountant;

  @override
  bool get correctsAnyDay =>
      isDirector || (isAccountant && can(Perm.attendanceEdit));

  @override
  bool get changesOthersAttendance =>
      correctsAnyDay ||
      (supervisor.role == UserRole.supervisor &&
          supervisor.perms.contains(Perm.attendanceOthers));

  @override
  Stream<List<Team>> watchTeams() => friendlyErrors(
    _company
        .collection('teams')
        .snapshots()
        .map(
          (q) =>
              q.docs.map((d) => Team.fromMap(d.id, d.data())).toList()
                ..sort((a, b) => compareByName(a.name, b.name)),
        ),
  );

  @override
  Stream<List<Employee>> watchEmployees() => friendlyErrors(
    _employees.snapshots().map(
      (q) =>
          q.docs
              .map((d) => Employee.fromMap(d.id, plainData(d.data())))
              .nonNulls
              .toList()
            ..sort(Employee.compareByEmpId),
    ),
  );

  /// A range on one field only, so no extra index is needed.
  @override
  Stream<List<Roster>> watchRosters(Month month) => friendlyErrors(
    _rosters
        .where('month', isGreaterThanOrEqualTo: month.minus(12).key)
        .where('month', isLessThanOrEqualTo: month.key)
        .snapshots()
        .map(
          (q) => q.docs.map((d) => Roster.fromMap(d.data())).nonNulls.toList(),
        ),
  );

  /// Checks the Emp ID is free, then adds the employee and puts them on the
  /// list in one transaction, so two supervisors can't take the same ID at
  /// once.
  @override
  Future<void> addEmployee({
    required String empId,
    required String name,
    required String designation,
    String? teamId,
    Month? month,
    List<String> listEmpIds = const [],
    String phone = '',
  }) async {
    assert((teamId == null) == (month == null));
    final id = Employee.normalizeEmpId(empId);
    final ref = _employees.doc(id);
    try {
      await transact(_db, (tx) async {
        final existing = await tx.get(ref);
        if (existing.exists) {
          final other = existing.data()?['name'];
          throw DataFailure(
            'Emp ID $id is already used by '
            '${other is String ? other : 'someone else'}. Choose another, or '
            'use "From another team" to put them on your list.',
          );
        }
        tx.set(ref, {
          'empId': id,
          'name': name.trim(),
          'designation': designation.trim(),
          if (phone.isNotEmpty) 'phone': phone,
          'active': true,
          'createdAt': FieldValue.serverTimestamp(),
        });
        if (teamId != null && month != null) {
          tx.set(
            _rosters.doc(Roster.docId(teamId, month)),
            _rosterData(teamId, month, [...listEmpIds, id]),
          );
        }
      });
    } on DataFailure {
      rethrow;
    } on FirebaseException catch (e) {
      throw DataFailure(firestoreMessage(e));
    }
  }

  @override
  Future<void> updateEmployee(
    String empId, {
    required String name,
    required String designation,
    required String phone,
    required bool active,
  }) => guardFirestore(() async {
    final ref = _employees.doc(empId);
    final fields = <String, Object>{
      'name': name.trim(),
      'designation': designation.trim(),
      'phone': phone.isEmpty ? FieldValue.delete() : phone,
      'active': active,
    };
    if (active) return ref.update(fields);
    // Deactivating: read first, so someone already inactive gets no note.
    await transact(_db, (tx) async {
      final before = await tx.get(ref);
      final note = before.data()?['active'] == true
          ? _addNote(tx.set, WorkerNoteKind.deactivated, empId, name.trim())
          : null;
      tx.update(ref, {...fields, 'noteId': ?note});
    });
  });

  CollectionReference<Map<String, dynamic>> get _notes =>
      _company.collection('notes');

  /// Writes a note with [set] (a batch's or a transaction's) and returns its
  /// id, which goes on the employee record in the same write: the rules
  /// check the two together.
  String _addNote(
    void Function(DocumentReference<Map<String, dynamic>>, Map<String, dynamic>)
    set,
    WorkerNoteKind kind,
    String empId,
    String empName,
  ) {
    final ref = _notes.doc();
    set(ref, {
      'kind': kind.name,
      'empId': empId,
      'empName': empName.isEmpty ? empId : empName,
      'byPhone': supervisor.phone,
      'byName': supervisor.name,
      'at': FieldValue.serverTimestamp(),
    });
    return ref.id;
  }

  @override
  Stream<List<WorkerNote>> watchNotes() => friendlyErrors(
    _notes
        .orderBy('at', descending: true)
        .limit(200)
        .snapshots()
        .map(
          (q) =>
              q.docs
                  .map((d) => WorkerNote.fromMap(d.id, plainData(d.data())))
                  .nonNulls
                  .toList()
                ..sort(WorkerNote.newestFirst),
        ),
  );

  @override
  Future<void> markNotesSeen() => guardFirestore(
    () => _db.collection('users').doc(supervisor.phone).update({
      'notesSeenAt': FieldValue.serverTimestamp(),
    }),
  );

  DocumentReference<Map<String, dynamic>> _aadhaar(String empId) =>
      _company.collection('aadhaar').doc(empId);

  @override
  Future<String?> readAadhaar(String empId) => guardFirestore(() async {
    final number = (await _aadhaar(empId).get()).data()?['number'];
    return number is String ? number : null;
  });

  /// One batch, so the record's last 4 digits always match the number (the
  /// rules check it).
  @override
  Future<void> setAadhaar(String empId, String? number) => guardFirestore(() {
    final batch = _db.batch();
    if (number == null) {
      batch
        ..delete(_aadhaar(empId))
        ..update(_employees.doc(empId), {'aadhaarLast4': FieldValue.delete()});
    } else {
      final digits = Aadhaar.digitsOf(number);
      batch
        ..set(_aadhaar(empId), {
          'number': digits,
          'updatedAt': FieldValue.serverTimestamp(),
        })
        ..update(_employees.doc(empId), {
          'aadhaarLast4': Aadhaar.last4(digits),
        });
    }
    return batch.commit();
  });

  @override
  Future<void> deleteEmployee(String empId) => guardFirestore(() async {
    final month = Month.now();
    // Lists reach back 12 months (see watchRosters); teams that no longer
    // exist are skipped (the rules refuse lists for them).
    final saved = await _rosters
        .where('month', isGreaterThanOrEqualTo: month.minus(12).key)
        .get();
    final teams = await _company.collection('teams').get();
    final rosters = saved.docs.map((d) => Roster.fromMap(d.data())).nonNulls;
    final record = (await _employees.doc(empId).get()).data();
    final batch = _db.batch();
    // Someone still active: a note for the director.
    final note = record?['active'] == true
        ? _addNote(
            batch.set,
            WorkerNoteKind.deleted,
            empId,
            record?['name'] as String? ?? empId,
          )
        : null;
    batch.update(_employees.doc(empId), {
      'active': false,
      'deleted': true,
      'noteId': ?note,
    });
    for (final r in rostersWithout(
      rosters,
      teams.docs.map((d) => d.id),
      empId,
      month,
    )) {
      batch.set(
        _rosters.doc(Roster.docId(r.teamId, r.month)),
        _rosterData(r.teamId, r.month, r.empIds),
      );
    }
    await batch.commit();
  });

  @override
  Future<void> restoreEmployee(
    String empId, {
    String? teamId,
    Month? month,
    List<String> listEmpIds = const [],
  }) => guardFirestore(() {
    final batch = _db.batch()
      ..update(_employees.doc(empId), {'active': true, 'deleted': false});
    if (teamId != null && month != null) {
      batch.set(
        _rosters.doc(Roster.docId(teamId, month)),
        _rosterData(teamId, month, [...listEmpIds, empId]),
      );
    }
    return batch.commit();
  });

  @override
  Stream<Set<String>> watchDeletedPhones() => friendlyErrors(
    _company
        .collection('deletedPeople')
        .snapshots()
        .map((q) => {for (final d in q.docs) d.id}),
  );

  @override
  Future<void> setEmployeePhoto(String empId, Uint8List? photo) =>
      guardFirestore(
        () => _employees.doc(empId).update({'photo': photoValue(photo)}),
      );

  @override
  Stream<Map<String, double>> watchRates() =>
      friendlyErrors(_company.collection('rates').snapshots().map(_ratesOf));

  static Map<String, double> _ratesOf(QuerySnapshot<Map<String, dynamic>> q) =>
      {
        for (final d in q.docs)
          if (d.data()['rate'] case final num rate when rate > 0)
            d.id: rate.toDouble(),
      };

  @override
  Future<void> setRate(String empId, double? rate) => guardFirestore(() {
    final ref = _company.collection('rates').doc(empId);
    return rate == null
        ? ref.delete()
        : ref.set({'rate': rate, 'updatedAt': FieldValue.serverTimestamp()});
  });

  // ---- Advance payments (Phase 12) --------------------------------------

  CollectionReference<Map<String, dynamic>> get _advances =>
      _company.collection('advances');

  /// A range on one field only, so no extra index is needed.
  @override
  Stream<List<Advance>> watchAdvances(Day from, Day to) => friendlyErrors(
    _advances
        .where('date', isGreaterThanOrEqualTo: from.key)
        .where('date', isLessThanOrEqualTo: to.key)
        .snapshots()
        .map(
          (q) =>
              q.docs
                  .map((d) => Advance.fromMap(d.id, plainData(d.data())))
                  .nonNulls
                  .toList()
                ..sort(Advance.newestFirst),
        ),
  );

  @override
  Future<void> addAdvance({
    required String empId,
    required String empName,
    required Day date,
    required double amount,
    String note = '',
  }) => _orLocked(
    () async => date,
    () => _advances.add({
      'empId': empId,
      'empName': empName.trim().isEmpty ? empId : empName.trim(),
      'date': date.key,
      'amount': roundMoney(amount),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      'byPhone': supervisor.phone,
      'byName': supervisor.name,
      'at': FieldValue.serverTimestamp(),
    }),
  );

  /// Notes are a map keyed by a new id, and `lastNoteId` names the one
  /// added: the rules check that only that one is new.
  @override
  Future<void> addAdvanceNote(String advanceId, String text) =>
      guardFirestore(() {
        final id = _advances.doc().id;
        return _advances.doc(advanceId).update({
          'notes.$id': {
            'text': text.trim(),
            'byPhone': supervisor.phone,
            'byName': supervisor.name,
            'at': FieldValue.serverTimestamp(),
          },
          'lastNoteId': id,
        });
      });

  @override
  Future<void> deleteAdvance(String advanceId) => _orLocked(() async {
    final date = (await _advances.doc(advanceId).get()).data()?['date'];
    return date is String ? Day.tryParse(date) : null;
  }, () => _advances.doc(advanceId).delete());

  /// Runs [action]; when the server refuses it, says so plainly if that is
  /// because the pay period of [dateOf] is locked.
  Future<void> _orLocked(
    Future<Day?> Function() dateOf,
    Future<Object?> Function() action,
  ) => guardFirestore(() async {
    try {
      await action();
    } on FirebaseException catch (e) {
      if (e.code != 'permission-denied') rethrow;
      final date = await dateOf();
      final period = date == null
          ? null
          : _periodOf(await _payPeriods.doc(payPeriodKey(date)).get());
      if (period == null || !period.locked) rethrow;
      throw DataFailure(_lockedMessage(period));
    }
  });

  // ---- Pay periods (Phase 25) --------------------------------------------

  CollectionReference<Map<String, dynamic>> get _payPeriods =>
      _company.collection('payPeriods');

  CollectionReference<Map<String, dynamic>> get _wagePayments =>
      _company.collection('wagePayments');

  static PayPeriod? _periodOf(DocumentSnapshot<Map<String, dynamic>> d) =>
      d.exists ? PayPeriod.fromMap(d.id, plainData(d.data()!)) : null;

  static String _lockedMessage(PayPeriod period) =>
      '${payPeriodName(payPeriodFromKey(period.key)!)} is locked, so nothing '
      'in it can change. ${period.lockedText}.';

  /// Keys sort by date, so this is a range on the document ID.
  @override
  Stream<Map<String, PayPeriod>> watchPayPeriods(Day from, Day to) =>
      friendlyErrors(
        _payPeriods
            .where(
              FieldPath.documentId,
              isGreaterThanOrEqualTo: payPeriodKey(from),
            )
            .where(FieldPath.documentId, isLessThanOrEqualTo: payPeriodKey(to))
            .snapshots()
            .map((q) => {for (final d in q.docs) d.id: ?_periodOf(d)}),
      );

  @override
  Stream<Day?> watchCompanySince() => friendlyErrors(
    _company.snapshots().map((s) {
      final at = s.data()?['createdAt'];
      return at is Timestamp ? Day.of(at.toDate()) : null;
    }),
  );

  /// One new event in the history, like notes: `lastEventId` names it and
  /// the rules check that only it is new.
  Map<String, Object> _periodEvent(PeriodEventKind kind, [String? reason]) {
    final id = _payPeriods.doc().id;
    return {
      'history': {
        id: {'kind': kind.name, 'reason': ?reason, ..._stamp()},
      },
      'lastEventId': id,
    };
  }

  @override
  Future<void> lockPayPeriod(ReportPeriod period) => guardFirestore(() async {
    final ref = _payPeriods.doc(payPeriodKey(period.from));
    final closed = await transact(_db, (tx) async {
      final now = _periodOf(await tx.get(ref));
      if (now != null && now.finished) return false;
      if (now == null || !now.locked) {
        tx.set(ref, {
          'locked': true,
          'saving': true,
          ..._periodEvent(PeriodEventKind.locked),
        }, SetOptions(merge: true));
      }
      return true;
    });
    // Someone else locked it meanwhile.
    if (!closed) return;

    // From here on nothing in it can change. All read from the server, so
    // nothing still waiting on this phone is counted.
    const server = GetOptions(source: Source.server);
    Future<QuerySnapshot<Map<String, dynamic>>> dated(
      CollectionReference<Map<String, dynamic>> from,
    ) => from
        .where('date', isGreaterThanOrEqualTo: period.from.key)
        .where('date', isLessThanOrEqualTo: period.to.key)
        .get(server);
    final sheets = await dated(_attendance);
    final advances = await dated(_advances);
    final rates = await _company.collection('rates').get(server);
    final employees = await _employees.get(server);
    final before = _periodOf(await ref.get(server));
    final report = AttendanceReport(
      period: period,
      employees: [
        for (final d in employees.docs)
          ?Employee.fromMap(d.id, plainData(d.data())),
      ],
      rosters: const [],
      teamIds: const [],
      sheets: [
        for (final d in sheets.docs)
          ?AttendanceSheet.fromMap(plainData(d.data())),
      ],
      rates: _ratesOf(rates),
      advances: [
        for (final d in advances.docs)
          ?Advance.fromMap(d.id, plainData(d.data())),
      ],
      payPeriods: {payPeriodKey(period.from): ?before},
    );
    final workers = {
      for (final w in PeriodSummary.workersOf(report)) w.empId: w.toMap(),
    };
    await transact(_db, (tx) async {
      final now = _periodOf(await tx.get(ref));
      // Finished or unlocked by someone else meanwhile.
      if (now == null || !now.locked || !now.saving) return;
      tx.update(ref, {'workers': workers, 'saving': false});
    });
  });

  @override
  Future<void> unlockPayPeriod(ReportPeriod period, String reason) =>
      guardFirestore(
        () => transact(_db, (tx) async {
          final ref = _payPeriods.doc(payPeriodKey(period.from));
          final now = _periodOf(await tx.get(ref));
          if (now == null || !now.locked) return;
          tx.set(ref, {
            'locked': false,
            'saving': false,
            ..._periodEvent(PeriodEventKind.unlocked, reason.trim()),
          }, SetOptions(merge: true));
        }),
      );

  @override
  Future<void> setPeriodRate(
    ReportPeriod period, {
    required String empId,
    required String empName,
    required double rate,
  }) => guardFirestore(
    () => transact(_db, (tx) async {
      final ref = _payPeriods.doc(payPeriodKey(period.from));
      final now = _periodOf(await tx.get(ref));
      if (now == null || now.locked) {
        throw const DataFailure('Unlock the pay period first.');
      }
      tx.set(ref, {
        'workers': {
          empId: {
            if (!now.workers.containsKey(empId)) 'name': empName,
            'rate': rate,
          },
        },
        'lastRateId': empId,
      }, SetOptions(merge: true));
    }),
  );

  @override
  Stream<List<WagePayment>> watchWagePayments(Day from, Day to) =>
      friendlyErrors(
        _wagePayments
            .where('period', isGreaterThanOrEqualTo: payPeriodKey(from))
            .where('period', isLessThanOrEqualTo: payPeriodKey(to))
            .snapshots()
            .map(
              (q) => [
                for (final d in q.docs)
                  ?WagePayment.fromMap(d.id, plainData(d.data())),
              ]..sort(WagePayment.byDate),
            ),
      );

  /// One batch, so nobody is left out if it fails halfway.
  @override
  Future<void> addWagePayments({
    required ReportPeriod period,
    required List<({String empId, String empName, double amount})> workers,
    required Day date,
    required WageMethod method,
    String note = '',
  }) => guardFirestore(() {
    final batch = _db.batch();
    for (final w in workers) {
      batch.set(_wagePayments.doc(), {
        'period': payPeriodKey(period.from),
        'empId': w.empId,
        'empName': w.empName.trim().isEmpty ? w.empId : w.empName.trim(),
        'date': date.key,
        'amount': roundMoney(w.amount),
        'method': method.name,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        ..._stamp(),
      });
    }
    return batch.commit();
  });

  @override
  Future<void> addWagePaymentNote(String paymentId, String text) =>
      _addEntryNote(_wagePayments.doc(paymentId), text);

  @override
  Future<void> deleteWagePayment(String paymentId) =>
      guardFirestore(() => _wagePayments.doc(paymentId).delete());

  // ---- Machinery register (Phase 13) -------------------------------------

  CollectionReference<Map<String, dynamic>> get _machines =>
      _company.collection('machines');

  CollectionReference<Map<String, dynamic>> get _machineIssues =>
      _company.collection('machineIssues');

  CollectionReference<Map<String, dynamic>> get _machineBills =>
      _company.collection('machineBills');

  /// The last machine number given out, so IDs are never used twice.
  DocumentReference<Map<String, dynamic>> get _machineCounter =>
      _company.collection('counters').doc('machines');

  Map<String, Object> _stamp() => {
    'byPhone': supervisor.phone,
    'byName': supervisor.name,
    'at': FieldValue.serverTimestamp(),
  };

  @override
  Stream<List<Machine>> watchMachines() => friendlyErrors(
    _machines.snapshots().map(
      (q) =>
          q.docs
              .map((d) => Machine.fromMap(d.id, plainData(d.data())))
              .nonNulls
              .toList()
            ..sort(Machine.byId),
    ),
  );

  /// A supervisor may only read the entries issued to them, so they ask
  /// for just those (the rules check the number asked for).
  @override
  Stream<List<MachineIssue>> watchMachineIssues() {
    Query<Map<String, dynamic>> query = _machineIssues;
    if (!seesAllTeams) {
      query = query.where('supervisorPhone', isEqualTo: supervisor.phone);
    }
    return friendlyErrors(
      query.snapshots().map(
        (q) =>
            q.docs
                .map((d) => MachineIssue.fromMap(d.id, plainData(d.data())))
                .nonNulls
                .toList()
              ..sort(MachineIssue.newestFirst),
      ),
    );
  }

  @override
  Future<Uint8List?> readMachineBill(String billId) => guardFirestore(() async {
    final doc = await _machineBills.doc(billId).get();
    final photo = doc.data()?['photo'];
    return photo is Blob ? photo.bytes : null;
  });

  /// In a transaction with the counter, so two people adding at once get
  /// different IDs; the rules check the ID is the next one.
  @override
  Future<String> addMachine({
    required String name,
    required int quantity,
    required Day purchaseDate,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  }) => guardFirestore(
    () => transact(_db, (tx) async {
      final counter = await tx.get(_machineCounter);
      final next = ((counter.data()?['last'] as num?)?.toInt() ?? 0) + 1;
      final id = Machine.idFor(next);
      tx.set(_machines.doc(id), {
        'name': name.trim(),
        'quantity': quantity,
        'purchaseDate': purchaseDate.key,
        'totalPrice': roundMoney(totalPrice),
        if (supplier.trim().isNotEmpty) 'supplier': supplier.trim(),
        ..._stamp(),
      });
      tx.set(_machineCounter, {'last': next});
      if (bill != null) {
        tx.set(_machineBills.doc(id), {'photo': Blob(bill), ..._billStamp()});
      }
      return id;
    }),
  );

  Map<String, Object> _billStamp() => {
    'byPhone': supervisor.phone,
    'at': FieldValue.serverTimestamp(),
  };

  @override
  Future<void> addMachineBill(String billId, Uint8List bill) => guardFirestore(
    () => _machineBills.doc(billId).set({'photo': Blob(bill), ..._billStamp()}),
  );

  /// How many [data]'s entry counts: `bought` once it has one, else its
  /// first purchase (entries from before Phase 19).
  static int _boughtOf(Map<String, dynamic>? data) =>
      ((data?['bought'] ?? data?['quantity']) as num?)?.toInt() ?? 0;

  /// Like notes: a map keyed by a new id, `lastPurchaseId` naming the new
  /// one, and `bought` going up by its quantity, in a transaction so two
  /// purchases at once both count. The bill goes in the same write.
  @override
  Future<void> addMachinePurchase(
    String machineId, {
    required int quantity,
    required Day date,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  }) => guardFirestore(
    () => transact(_db, (tx) async {
      final ref = _machines.doc(machineId);
      final snap = await tx.get(ref);
      final id = _machineIssues.doc().id;
      tx.update(ref, {
        'purchases.$id': {
          'quantity': quantity,
          'date': date.key,
          'totalPrice': roundMoney(totalPrice),
          if (supplier.trim().isNotEmpty) 'supplier': supplier.trim(),
          ..._stamp(),
        },
        'lastPurchaseId': id,
        'bought': _boughtOf(snap.data()) + quantity,
      });
      if (bill != null) {
        tx.set(_machineBills.doc('$machineId~$id'), {
          'photo': Blob(bill),
          ..._billStamp(),
        });
      }
    }),
  );

  /// The purchase leaves the `purchases` map, `lastRemovedPurchaseId`
  /// names it and `bought` goes down by its quantity, in a transaction so a
  /// Buy more at the same moment still counts. Its bill goes in the same
  /// write.
  @override
  Future<void> deleteMachinePurchase(MachinePurchase purchase) =>
      guardFirestore(
        () => transact(_db, (tx) async {
          final ref = _machines.doc(purchase.machineId);
          final data = (await tx.get(ref)).data();
          final purchases = data?['purchases'];
          if (purchase.isFirst ||
              purchases is! Map ||
              !purchases.containsKey(purchase.id)) {
            throw const DataFailure('That purchase was already deleted.');
          }
          tx.update(ref, {
            'purchases.${purchase.id}': FieldValue.delete(),
            'lastRemovedPurchaseId': purchase.id,
            'bought': _boughtOf(data) - purchase.quantity,
          });
          tx.delete(_machineBills.doc(purchase.billId));
        }),
      );

  /// Both entries in one transaction: [intoId] lists [machineId] (and the
  /// entries joined into it) and counts its machines; [machineId] says
  /// where it went. The rules check each side against the other.
  @override
  Future<void> joinMachine(String machineId, {required String intoId}) =>
      guardFirestore(
        () => transact(_db, (tx) async {
          final from = await tx.get(_machines.doc(machineId));
          final into = await tx.get(_machines.doc(intoId));
          final fromData = from.data();
          final intoData = into.data();
          if (fromData == null || intoData == null) {
            throw const DataFailure('That machine entry was deleted.');
          }
          List<String> ids(Map<String, dynamic> d) => [
            for (final j in d['joinedIds'] as List? ?? const [])
              if (j is String) j,
          ];
          tx.update(into.reference, {
            'joinedIds': [...ids(intoData), machineId, ...ids(fromData)],
            'lastJoinedId': machineId,
            'bought': _boughtOf(intoData) + _boughtOf(fromData),
          });
          tx.update(from.reference, {'joinedInto': intoId});
        }),
      );

  /// Notes are a map keyed by a new id, and `lastNoteId` names the one
  /// added: the rules check that only that one is new.
  Future<void> _addEntryNote(
    DocumentReference<Map<String, dynamic>> ref,
    String text,
  ) => guardFirestore(() {
    final id = _machineIssues.doc().id;
    return ref.update({
      'notes.$id': {'text': text.trim(), ..._stamp()},
      'lastNoteId': id,
    });
  });

  @override
  Future<void> addMachineNote(String machineId, String text) =>
      _addEntryNote(_machines.doc(machineId), text);

  @override
  Future<void> deleteMachine(MachineKind kind) => guardFirestore(() async {
    final issues = await _machineIssues
        .where('machineId', whereIn: kind.ids)
        .get();
    final batch = _db.batch();
    for (final d in issues.docs) {
      batch.delete(d.reference);
    }
    for (final p in kind.purchases) {
      batch.delete(_machineBills.doc(p.billId));
    }
    for (final id in kind.ids) {
      batch.delete(_machines.doc(id));
    }
    await batch.commit();
  });

  @override
  Future<void> issueMachine({
    required Machine machine,
    required int quantity,
    required Day date,
    required AppUser supervisor,
    Team? team,
    ChatMessage? request,
  }) async {
    final issue = _machineIssues.doc();
    final supervisorName = supervisor.name.trim().isEmpty
        ? supervisor.phone
        : supervisor.name.trim();
    final teamName = team == null
        ? ''
        : team.name.trim().isEmpty
        ? team.id
        : team.name.trim();
    final data = {
      'machineId': machine.id,
      'machineName': machine.name,
      'quantity': quantity,
      'date': date.key,
      'supervisorPhone': supervisor.phone,
      'supervisorName': supervisorName,
      // Empty when no team or site is noted: still a string, so the
      // 1.1.0 app reads it.
      'teamId': team?.id ?? '',
      'teamName': teamName,
      'requestId': ?request?.id,
      ..._stamp(),
    };
    if (request == null) {
      return guardFirestore(() => issue.set(data));
    }
    // Phase 21: the request counts them, and the chat says so, in the same
    // write. Read first, in case it was cancelled or answered meanwhile.
    try {
      await transact(_db, (tx) async {
        final ref = _chat.doc(request.id);
        final now = await tx.get(ref);
        final current = now.exists
            ? ChatMessage.fromMap(now.id, plainData(now.data()!))
            : null;
        if (current == null || !current.open) {
          throw const DataFailure(
            'That request was cancelled or answered meanwhile. Issue again '
            'without it.',
          );
        }
        final issued = current.issued + quantity;
        tx.set(issue, data);
        tx.update(ref, {
          'issued': issued,
          'open': issued < current.quantity,
          'lastIssueId': issue.id,
        });
        tx.set(_chat.doc(), {
          'kind': ChatKind.issued.name,
          'requestId': request.id,
          'issueId': issue.id,
          'machineId': machine.id,
          'machineName': machine.name,
          'quantity': quantity,
          'toPhone': supervisor.phone,
          'toName': supervisorName,
          'teamName': teamName,
          'byTitle': await _myTitle(),
          ..._stamp(),
        });
      });
    } on DataFailure {
      rethrow;
    } on FirebaseException catch (e) {
      throw DataFailure(firestoreMessage(e));
    }
  }

  /// Like notes: a map keyed by a new id, `lastEventId` naming the new one.
  @override
  Future<void> addIssueEvent(
    String issueId, {
    required IssueEventKind kind,
    required int quantity,
    required Day date,
    String note = '',
  }) => guardFirestore(() {
    final id = _machineIssues.doc().id;
    return _machineIssues.doc(issueId).update({
      'events.$id': {
        'kind': kind.name,
        'quantity': quantity,
        'date': date.key,
        if (note.trim().isNotEmpty) 'note': note.trim(),
        ..._stamp(),
      },
      'lastEventId': id,
    });
  });

  @override
  Future<void> addIssueNote(String issueId, String text) =>
      _addEntryNote(_machineIssues.doc(issueId), text);

  @override
  Future<void> deleteMachineIssue(String issueId) =>
      guardFirestore(() => _machineIssues.doc(issueId).delete());

  // ---- Machinery chat (Phase 21) -------------------------------------------

  CollectionReference<Map<String, dynamic>> get _chat =>
      _company.collection('chat');

  CollectionReference<Map<String, dynamic>> get _chatPhotos =>
      _company.collection('chatPhotos');

  DocumentReference<Map<String, dynamic>> get _machineNames =>
      _company.collection('machineNames').doc('all');

  List<ChatMessage> _messagesOf(QuerySnapshot<Map<String, dynamic>> q) =>
      [for (final d in q.docs) ?ChatMessage.fromMap(d.id, plainData(d.data()))]
        ..sort(ChatMessage.oldestFirst);

  @override
  Stream<List<ChatMessage>> watchChat({int limit = ChatMessage.pageSize}) =>
      friendlyErrors(
        _chat
            .orderBy('at', descending: true)
            .limit(limit)
            .snapshots()
            .map(_messagesOf),
      );

  @override
  Stream<List<ChatMessage>> watchOpenRequests() => friendlyErrors(
    _chat
        .where('kind', isEqualTo: ChatKind.request.name)
        .where('open', isEqualTo: true)
        .snapshots()
        .map(_messagesOf),
  );

  @override
  Stream<Map<String, String>> watchMachineNames() => friendlyErrors(
    _machineNames.snapshots().map((d) {
      final names = d.data()?['names'];
      return names is Map
          ? {
              for (final e in names.entries)
                if (e.key is String && e.value is String)
                  e.key as String: e.value as String,
            }
          : const <String, String>{};
    }),
  );

  @override
  Future<void> syncMachineNames(List<MachineKind> kinds) =>
      guardFirestore(() async {
        if (!can(Perm.machineryAdd)) return;
        final want = {for (final k in kinds) k.id: k.name};
        final now = await _machineNames.get();
        final have = now.data()?['names'];
        if (have is Map &&
            have.length == want.length &&
            want.entries.every((e) => have[e.key] == e.value)) {
          return;
        }
        await _machineNames.set({'names': want});
      });

  /// This person's designation, as messages show it: their designation's
  /// name, or for the director who set up the company the firm's word
  /// for director.
  Future<String> _myTitle() async {
    if (_title case final title?) return title;
    String title = '';
    try {
      if (supervisor.designationId case final id?) {
        final d = await _company.collection('designations').doc(id).get();
        title = (d.data()?['name'] as String?)?.trim() ?? '';
      }
      if (title.isEmpty) {
        final company = await _company.get();
        final names = CompanySettings.fromMap(company.data()?['settings'])
            .roleNames;
        title = switch (supervisor.role) {
          UserRole.director => names.director.title,
          UserRole.supervisor => names.supervisor.title,
          UserRole.accountant => names.accountant.title,
        };
      }
    } on FirebaseException {
      title = '';
    }
    if (title.length > ChatMessage.maxTitle) {
      title = title.substring(0, ChatMessage.maxTitle);
    }
    return _title = title;
  }

  String? _title;

  @override
  Future<void> sendChatMessage({String text = '', Uint8List? photo}) =>
      guardFirestore(() async {
        final ref = _chat.doc();
        final batch = _db.batch()
          ..set(ref, {
            'kind': ChatKind.text.name,
            if (text.trim().isNotEmpty) 'text': text.trim(),
            if (photo != null) 'photo': true,
            'byTitle': await _myTitle(),
            ..._stamp(),
          });
        if (photo != null) {
          batch.set(_chatPhotos.doc(ref.id), {
            'photo': Blob(photo),
            ..._billStamp(),
          });
        }
        await batch.commit();
      });

  @override
  Future<void> askForMachine({
    required String machineId,
    required String machineName,
    required int quantity,
    Team? team,
    String note = '',
  }) => guardFirestore(() async {
    await _chat.add({
      'kind': ChatKind.request.name,
      'machineId': machineId,
      'machineName': machineName,
      'quantity': quantity,
      'teamId': team?.id ?? '',
      'teamName': team == null
          ? ''
          : team.name.trim().isEmpty
          ? team.id
          : team.name.trim(),
      if (note.trim().isNotEmpty) 'note': note.trim(),
      'open': true,
      'issued': 0,
      'byTitle': await _myTitle(),
      ..._stamp(),
    });
  });

  @override
  Future<void> cancelRequest(String requestId) => guardFirestore(
    () => _chat.doc(requestId).update({
      'open': false,
      'cancelledBy': supervisor.phone,
      'cancelledByName': supervisor.name,
      'cancelledAt': FieldValue.serverTimestamp(),
    }),
  );

  @override
  Future<Uint8List?> readChatPhoto(String messageId) =>
      guardFirestore(() async {
        final doc = await _chatPhotos.doc(messageId).get();
        final photo = doc.data()?['photo'];
        return photo is Blob ? photo.bytes : null;
      });

  @override
  Stream<DateTime?> watchChatSeenAt() => friendlyErrors(
    _db.collection('users').doc(supervisor.phone).snapshots().map((d) {
      final at = d.data()?['chatSeenAt'];
      return at is Timestamp ? at.toDate() : null;
    }),
  );

  @override
  Future<void> markChatSeen() => guardFirestore(
    () => _db.collection('users').doc(supervisor.phone).update({
      'chatSeenAt': FieldValue.serverTimestamp(),
    }),
  );

  @override
  Future<void> saveRoster(String teamId, Month month, List<String> empIds) =>
      guardFirestore(
        () => _rosters
            .doc(Roster.docId(teamId, month))
            .set(_rosterData(teamId, month, empIds)),
      );

  @override
  Stream<CompanySettings> watchSettings() => friendlyErrors(
    _company.snapshots().map(
      (s) => CompanySettings.fromMap(s.data()?['settings']),
    ),
  );

  /// A range on one field only, so no extra index is needed.
  @override
  Stream<List<AttendanceSheet>> watchAttendance(Day from, Day to) =>
      friendlyErrors(
        _attendance
            .where('date', isGreaterThanOrEqualTo: from.key)
            .where('date', isLessThanOrEqualTo: to.key)
            .snapshots()
            .map(
              (q) => q.docs
                  .map((d) => AttendanceSheet.fromMap(plainData(d.data())))
                  .nonNulls
                  .toList(),
            ),
      );

  @override
  Future<void> saveAttendance(
    String teamId,
    Day date,
    Map<String, AttendanceEntry> entries, {
    EntryLocation? location,
  }) async {
    final ref = _attendance.doc(AttendanceSheet.docId(teamId, date));
    try {
      await transact(_db, (tx) async {
        final before = await tx.get(ref);
        // Read in the transaction too, so a lock at the same moment is seen.
        final period = _periodOf(
          await tx.get(_payPeriods.doc(payPeriodKey(date))),
        );
        if (period != null && period.locked) {
          throw DataFailure(_lockedMessage(period));
        }
        final saved = before.exists
            ? AttendanceSheet.fromMap(before.data()!)
            : null;
        final owner = saved?.ownedBy;
        if (saved != null &&
            !changesOthersAttendance &&
            saved.lockedFor(supervisor.phone)) {
          throw DataFailure(lockedText(saved.ownerName));
        }
        tx.set(ref, {
          'teamId': teamId,
          'date': date.key,
          'entries': {
            for (final e in entries.entries)
              e.key: {
                ...e.value.toMap(),
                ..._stampData(e.value.stamp, location),
              },
          },
          'markedBy': supervisor.phone,
          // The first supervisor to save owns the day; director access
          // never does.
          if (owner != null) ...{
            'ownedBy': owner,
            'ownedByName': ?saved?.ownedByName,
          } else if (supervisor.role == UserRole.supervisor) ...{
            'ownedBy': supervisor.phone,
            if (supervisor.name.isNotEmpty) 'ownedByName': supervisor.name,
          },
          'updatedAt': FieldValue.serverTimestamp(),
        });
      });
    } on DataFailure {
      rethrow;
    } on FirebaseException catch (e) {
      throw DataFailure(firestoreMessage(e));
    }
  }

  /// A kept stamp as it was, or a new one for a new or changed entry.
  Map<String, Object> _stampData(EntryStamp? kept, EntryLocation? location) {
    if (kept != null) {
      return {
        'markedBy': kept.byPhone,
        if (kept.byName.isNotEmpty) 'markedByName': kept.byName,
        'markedAt': kept.at == null
            ? FieldValue.serverTimestamp()
            : Timestamp.fromDate(kept.at!),
        if (kept.location case final l?) 'location': l.toMap(),
      };
    }
    return {
      'markedBy': supervisor.phone,
      if (supervisor.name.isNotEmpty) 'markedByName': supervisor.name,
      'markedAt': FieldValue.serverTimestamp(),
      if (location != null) 'location': location.toMap(),
    };
  }

  // ---- Supervisors' own attendance (Phase 11) ----------------------------

  CollectionReference<Map<String, dynamic>> get _supervisorDays =>
      _company.collection('supervisorDays');

  @override
  String get myPhone => supervisor.phone;

  @override
  String get myName => supervisor.name;

  /// One document, read by its id: the rules let a supervisor read only
  /// their own.
  @override
  Stream<SupervisorDay?> watchMyDay(Day date) => friendlyErrors(
    _supervisorDays
        .doc(SupervisorDay.docId(supervisor.phone, date))
        .snapshots()
        .map((s) {
          final data = s.data();
          return data == null ? null : SupervisorDay.fromMap(plainData(data));
        }),
  );

  /// A range on one field only, so no extra index is needed.
  @override
  Stream<List<SupervisorDay>> watchSupervisorDays(Day from, Day to) =>
      friendlyErrors(
        _supervisorDaysIn(from, to).snapshots().map(_supervisorDaysOf),
      );

  @override
  Future<List<SupervisorDay>> loadSupervisorDays(Day from, Day to) =>
      guardFirestore(
        () async => _supervisorDaysOf(
          await _supervisorDaysIn(
            from,
            to,
          ).get(const GetOptions(source: Source.server)),
        ),
      );

  Query<Map<String, dynamic>> _supervisorDaysIn(Day from, Day to) =>
      _supervisorDays
          .where('date', isGreaterThanOrEqualTo: from.key)
          .where('date', isLessThanOrEqualTo: to.key);

  static List<SupervisorDay> _supervisorDaysOf(
    QuerySnapshot<Map<String, dynamic>> q,
  ) =>
      q.docs
          .map((d) => SupervisorDay.fromMap(plainData(d.data())))
          .nonNulls
          .toList()
        ..sort(SupervisorDay.newestFirst);

  /// Two equality filters, so no extra index is needed. The rules let
  /// director and Custom access list their own company's profiles.
  @override
  Stream<List<AppUser>> watchSupervisors() => friendlyErrors(
    _db
        .collection('users')
        .where('companyId', isEqualTo: supervisor.companyId)
        .where('role', isEqualTo: UserRole.supervisor.name)
        .snapshots()
        .map(
          (q) =>
              q.docs
                  .map((d) => AppUser.fromMap(d.id, plainData(d.data())))
                  .nonNulls
                  .toList()
                ..sort((a, b) => compareByName(a.name, b.name)),
        ),
  );

  @override
  Future<void> saveSupervisorDay({
    required String phone,
    required String name,
    required Day date,
    required AttendanceEntry entry,
    EntryLocation? location,
    bool markIn = false,
    bool markOut = false,
    Place? inPlace,
    Place? outPlace,
  }) => guardFirestore(
    () => _supervisorDays.doc(SupervisorDay.docId(phone, date)).set({
      'phone': phone,
      'name': name.trim().isEmpty ? phone : name.trim(),
      'date': date.key,
      'entry': {...entry.toMap(), ..._stampData(null, location)},
      ..._placeData('in', markIn ? location : null, inPlace),
      ..._placeData('out', markOut ? location : null, outPlace),
      'updatedAt': FieldValue.serverTimestamp(),
    }),
  );

  @override
  Future<void> saveSupervisorVisits({
    required String phone,
    required String name,
    required Day date,
    required AttendanceEntry entry,
    required List<Visit> visits,
    required Map<String, Place> places,
    EntryLocation? location,
    String? newPlaceId,
  }) => guardFirestore(
    () => _supervisorDays.doc(SupervisorDay.docId(phone, date)).set({
      'phone': phone,
      'name': name.trim().isEmpty ? phone : name.trim(),
      'date': date.key,
      'entry': {...entry.toMap(), ..._stampData(null, location)},
      'visits': [for (final v in sortedVisits(visits)) v.toMap()],
      'places': {
        for (final p in places.entries)
          p.key: {
            'at': p.value.at == null
                ? FieldValue.serverTimestamp()
                : Timestamp.fromDate(p.value.at!),
            'location': p.value.location.toMap(),
          },
        if (newPlaceId != null && location != null)
          newPlaceId: {
            'at': FieldValue.serverTimestamp(),
            'location': location.toMap(),
          },
      },
      if (newPlaceId != null && location != null) 'lastPlace': newPlaceId,
      'updatedAt': FieldValue.serverTimestamp(),
    }),
  );

  /// `inAt` and `inLocation` (or `out...`): a new place at the server time,
  /// or a kept one exactly as it was (the rules check it's unchanged).
  Map<String, Object> _placeData(
    String prefix,
    EntryLocation? fresh,
    Place? kept,
  ) {
    if (fresh != null) {
      return {
        '${prefix}At': FieldValue.serverTimestamp(),
        '${prefix}Location': fresh.toMap(),
      };
    }
    if (kept == null) return const {};
    return {
      '${prefix}At': kept.at == null
          ? FieldValue.serverTimestamp()
          : Timestamp.fromDate(kept.at!),
      '${prefix}Location': kept.location.toMap(),
    };
  }

  Map<String, Object> _rosterData(
    String teamId,
    Month month,
    List<String> empIds,
  ) => {
    'teamId': teamId,
    'month': month.key,
    'empIds': empIds.toSet().toList(),
    'updatedAt': FieldValue.serverTimestamp(),
  };
}
