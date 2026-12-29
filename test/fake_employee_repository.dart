import 'dart:async';
import 'dart:typed_data';

import 'package:daily_attendance/core/data/company_repository.dart';
import 'package:daily_attendance/core/data/employee_repository.dart';
import 'package:daily_attendance/core/location/location_service.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/added_note.dart';
import 'package:daily_attendance/core/models/advance.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/chat.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/geo.dart';
import 'package:daily_attendance/core/models/machine.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/pay_period.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/core/models/supervisor_day.dart';
import 'package:daily_attendance/core/models/worker_note.dart';

import 'fake_expense_repository.dart';

/// In-memory [EmployeeRepository] for tests. [teams] are the whole
/// company's; [myTeamIds] are the supervisor's own.
class FakeEmployeeRepository implements EmployeeRepository {
  final teams = <Team>[];
  final employees = <Employee>[];
  final rosters = <Roster>[];

  @override
  late final FakeExpenseRepository expenses = FakeExpenseRepository(this);

  @override
  List<String> myTeamIds = [];

  @override
  bool isDirector = false;

  @override
  bool isAccountant = false;

  /// What Custom access ([isAccountant]) may do; See only by default.
  Set<Perm> perms = Perm.seeOnly;

  @override
  bool can(Perm perm) => isDirector || (isAccountant && perms.contains(perm));

  @override
  bool get seesAllTeams => isDirector || isAccountant;

  @override
  bool get correctsAnyDay =>
      isDirector || (isAccountant && can(Perm.attendanceEdit));

  /// A supervisor whose designation has [Perm.attendanceOthers].
  bool othersAttendance = false;

  @override
  bool get changesOthersAttendance => correctsAnyDay || othersAttendance;

  @override
  final FakeLocationService location = FakeLocationService();

  /// Who saves, for the stamps.
  String phone = '+919800000001';
  String name = 'Sunita';

  /// The location each save was given, in order.
  final savedLocations = <EntryLocation?>[];

  final _changes = StreamController<void>.broadcast();

  void _changed() => _changes.add(null);

  Stream<T> _watch<T>(T Function() read) async* {
    yield read();
    await for (final _ in _changes.stream) {
      yield read();
    }
  }

  /// The saved list for [teamId] in [month], or null if none was saved.
  List<String>? savedList(String teamId, Month month) => rosters
      .where((r) => r.teamId == teamId && r.month == month)
      .firstOrNull
      ?.empIds;

  @override
  Stream<List<Team>> watchTeams() =>
      _watch(() => [...teams]..sort((a, b) => a.name.compareTo(b.name)));

  @override
  Stream<List<Employee>> watchEmployees() =>
      _watch(() => [...employees]..sort(Employee.compareByEmpId));

  @override
  Stream<List<Roster>> watchRosters(Month month) => _watch(
    () => [
      for (final r in rosters)
        if (!(r.month > month) && !(r.month < month.minus(12))) r,
    ],
  );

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
    final id = Employee.normalizeEmpId(empId);
    if (employees.any((e) => e.empId == id)) {
      throw DataFailure('Emp ID $id is already used.');
    }
    employees.add(
      Employee(
        empId: id,
        name: name.trim(),
        designation: designation.trim(),
        phone: phone,
      ),
    );
    if (teamId != null && month != null) {
      _save(teamId, month, [...listEmpIds, id]);
    } else {
      _changed();
    }
  }

  @override
  Future<void> updateEmployee(
    String empId, {
    required String name,
    required String designation,
    required String phone,
    required bool active,
  }) async {
    final i = employees.indexWhere((e) => e.empId == empId);
    if (employees[i].active && !active) {
      _note(WorkerNoteKind.deactivated, empId, name.trim());
    }
    employees[i] = employees[i].copyWith(
      name: name.trim(),
      designation: designation.trim(),
      phone: phone,
      active: active,
    );
    _changed();
  }

  /// Notes for the director, newest first.
  final notes = <WorkerNote>[];
  int notesSeen = 0;

  void _note(WorkerNoteKind kind, String empId, String empName) => notes.insert(
    0,
    WorkerNote(
      id: 'n${notes.length + 1}',
      kind: kind,
      empId: empId,
      empName: empName,
      byPhone: phone,
      byName: name,
      at: DateTime.now(),
    ),
  );

  @override
  Stream<List<WorkerNote>> watchNotes() => _watch(() => [...notes]);

  @override
  Future<void> markNotesSeen() async => notesSeen++;

  /// Full Aadhaar numbers, by Emp ID.
  final aadhaar = <String, String>{};
  int aadhaarReads = 0;

  @override
  Future<String?> readAadhaar(String empId) async {
    aadhaarReads++;
    return aadhaar[empId];
  }

  @override
  Future<void> setAadhaar(String empId, String? number) async {
    final i = employees.indexWhere((e) => e.empId == empId);
    if (number == null) {
      aadhaar.remove(empId);
    } else {
      aadhaar[empId] = number;
    }
    employees[i] = employees[i].copyWith(
      aadhaarLast4: () => number?.substring(8),
    );
    _changed();
  }

  Employee _withDeleted(Employee e, bool deleted) =>
      e.copyWith(active: !deleted, deleted: deleted);

  @override
  Future<void> deleteEmployee(String empId) async {
    final i = employees.indexWhere((e) => e.empId == empId);
    if (employees[i].active) {
      _note(WorkerNoteKind.deleted, empId, employees[i].name);
    }
    employees[i] = _withDeleted(employees[i], true);
    final month = Month.now();
    for (final r in rostersWithout(
      rosters,
      teams.map((t) => t.id),
      empId,
      month,
    )) {
      _save(r.teamId, r.month, r.empIds);
    }
    _changed();
  }

  @override
  Future<void> restoreEmployee(
    String empId, {
    String? teamId,
    Month? month,
    List<String> listEmpIds = const [],
  }) async {
    final i = employees.indexWhere((e) => e.empId == empId);
    employees[i] = _withDeleted(employees[i], false);
    if (teamId != null && month != null) {
      _save(teamId, month, [...listEmpIds, empId]);
    }
    _changed();
  }

  /// Numbers of people deleted from the company.
  final deletedPhones = <String>{};

  @override
  Stream<Set<String>> watchDeletedPhones() => _watch(() => {...deletedPhones});

  @override
  Future<void> setEmployeePhoto(String empId, Uint8List? photo) async {
    final i = employees.indexWhere((e) => e.empId == empId);
    employees[i] = employees[i].withPhoto(photo);
    _changed();
  }

  /// Daily rates by Emp ID.
  final rates = <String, double>{};

  /// How many times rates were read (a supervisor must never read them).
  int rateReads = 0;

  @override
  Stream<Map<String, double>> watchRates() {
    rateReads++;
    return _watch(() => {...rates});
  }

  @override
  Future<void> setRate(String empId, double? rate) async {
    if (rate == null) {
      rates.remove(empId);
    } else {
      rates[empId] = rate;
    }
    _changed();
  }

  // ---- Advance payments ---------------------------------------------------

  final advances = <Advance>[];

  /// The time advances and their notes are stamped with.
  DateTime advanceAt = DateTime(2026, 11, 27, 11, 30);

  @override
  Stream<List<Advance>> watchAdvances(Day from, Day to) => _watch(
    () => [
      for (final a in advances)
        if (!(a.date < from) && !(a.date > to)) a,
    ]..sort(Advance.newestFirst),
  );

  @override
  Future<void> addAdvance({
    required String empId,
    required String empName,
    required Day date,
    required double amount,
    String note = '',
  }) async {
    if (failNextSave case final message?) {
      failNextSave = null;
      throw DataFailure(message);
    }
    _checkOpen(date);
    advances.add(
      Advance(
        id: 'a${advances.length + 1}',
        empId: empId,
        empName: empName,
        date: date,
        amount: amount,
        note: note.trim(),
        byPhone: phone,
        byName: name,
        at: advanceAt,
      ),
    );
    _changed();
  }

  @override
  Future<void> addAdvanceNote(String advanceId, String text) async {
    final i = advances.indexWhere((a) => a.id == advanceId);
    final a = advances[i];
    advances[i] = Advance(
      id: a.id,
      empId: a.empId,
      empName: a.empName,
      date: a.date,
      amount: a.amount,
      note: a.note,
      byPhone: a.byPhone,
      byName: a.byName,
      at: a.at,
      notes: [
        ...a.notes,
        AdvanceNote(
          id: 'n${a.notes.length + 1}',
          text: text.trim(),
          byPhone: phone,
          byName: name,
          at: advanceAt,
        ),
      ],
    );
    _changed();
  }

  @override
  Future<void> deleteAdvance(String advanceId) async {
    _checkOpen(advances.firstWhere((a) => a.id == advanceId).date);
    advances.removeWhere((a) => a.id == advanceId);
    _changed();
  }

  // ---- Pay periods ----------------------------------------------------------

  /// Those ever locked, by key.
  final payPeriods = <String, PayPeriod>{};
  final wagePayments = <WagePayment>[];

  /// The time pay period entries are stamped with.
  DateTime wagesAt = DateTime(2026, 12, 18, 11, 30);
  Day? companySince;

  /// Set to make the next lock stop halfway: closed, figures not saved.
  bool stopNextLock = false;
  int _events = 1;

  void _checkOpen(Day day) {
    if (lockedPeriodOf(payPeriods, day) != null) {
      throw const DataFailure('That pay period is locked.');
    }
  }

  bool _inPeriods(String key, Day from, Day to) =>
      key.compareTo(payPeriodKey(from)) >= 0 &&
      key.compareTo(payPeriodKey(to)) <= 0;

  @override
  Stream<Map<String, PayPeriod>> watchPayPeriods(Day from, Day to) => _watch(
    () => {
      for (final e in payPeriods.entries)
        if (_inPeriods(e.key, from, to)) e.key: e.value,
    },
  );

  @override
  Stream<Day?> watchCompanySince() => _watch(() => companySince);

  PeriodEvent _periodEvent(PeriodEventKind kind, [String reason = '']) =>
      PeriodEvent(
        id: 'h${_events++}',
        kind: kind,
        byPhone: phone,
        byName: name,
        at: wagesAt = wagesAt.add(const Duration(minutes: 1)),
        reason: reason,
      );

  @override
  Future<void> lockPayPeriod(ReportPeriod period) async {
    _failIfAsked();
    final key = payPeriodKey(period.from);
    final before = payPeriods[key];
    final history = [
      ...?before?.history,
      if (!(before?.locked ?? false)) _periodEvent(PeriodEventKind.locked),
    ];
    final closed = PayPeriod(
      key: key,
      locked: true,
      saving: true,
      workers: before?.workers ?? const {},
      history: history,
    );
    if (stopNextLock) {
      stopNextLock = false;
      payPeriods[key] = closed;
      _changed();
      throw const DataFailure('No internet connection. Please try again.');
    }
    final report = AttendanceReport(
      period: period,
      employees: employees,
      rosters: const [],
      teamIds: const [],
      sheets: sheets,
      rates: rates,
      advances: advances,
      payPeriods: {key: closed},
    );
    payPeriods[key] = PayPeriod(
      key: key,
      locked: true,
      workers: {
        for (final w in PeriodSummary.workersOf(report))
          // As it comes back from the database.
          w.empId: PeriodWorker.fromMap(w.empId, w.toMap())!,
      },
      history: history,
    );
    _changed();
  }

  @override
  Future<void> unlockPayPeriod(ReportPeriod period, String reason) async {
    _failIfAsked();
    final key = payPeriodKey(period.from);
    final before = payPeriods[key]!;
    payPeriods[key] = PayPeriod(
      key: key,
      workers: before.workers,
      history: [
        ...before.history,
        _periodEvent(PeriodEventKind.unlocked, reason),
      ],
    );
    _changed();
  }

  @override
  Future<void> setPeriodRate(
    ReportPeriod period, {
    required String empId,
    required String empName,
    required double rate,
  }) async {
    final key = payPeriodKey(period.from);
    final before = payPeriods[key]!;
    payPeriods[key] = PayPeriod(
      key: key,
      workers: {
        ...before.workers,
        empId: PeriodWorker(empId: empId, name: empName, rate: rate),
      },
      history: before.history,
    );
    _changed();
  }

  @override
  Stream<List<WagePayment>> watchWagePayments(Day from, Day to) => _watch(
    () => [
      for (final p in wagePayments)
        if (_inPeriods(p.period, from, to)) p,
    ]..sort(WagePayment.byDate),
  );

  @override
  Future<void> addWagePayments({
    required ReportPeriod period,
    required List<({String empId, String empName, double amount})> workers,
    required Day date,
    required WageMethod method,
    String note = '',
  }) async {
    _failIfAsked();
    for (final w in workers) {
      wagePayments.add(
        WagePayment(
          id: 'w${wagePayments.length + 1}',
          period: payPeriodKey(period.from),
          empId: w.empId,
          empName: w.empName,
          date: date,
          amount: w.amount,
          method: method,
          note: note,
          byPhone: phone,
          byName: name,
          at: wagesAt,
        ),
      );
    }
    _changed();
  }

  @override
  Future<void> addWagePaymentNote(String paymentId, String text) async {
    final i = wagePayments.indexWhere((p) => p.id == paymentId);
    final p = wagePayments[i];
    wagePayments[i] = WagePayment(
      id: p.id,
      period: p.period,
      empId: p.empId,
      empName: p.empName,
      date: p.date,
      amount: p.amount,
      method: p.method,
      note: p.note,
      byPhone: p.byPhone,
      byName: p.byName,
      at: p.at,
      notes: [...p.notes, _addedNote(p.notes.length, text)],
    );
    _changed();
  }

  @override
  Future<void> deleteWagePayment(String paymentId) async {
    wagePayments.removeWhere((p) => p.id == paymentId);
    _changed();
  }

  // ---- Machinery register --------------------------------------------------

  final machines = <Machine>[];
  final machineIssues = <MachineIssue>[];

  /// Bill photos by bill ID (the machine's ID for its first purchase).
  final machineBills = <String, Uint8List>{};

  /// The last machine number given out.
  int lastMachineNumber = 0;

  /// The time machinery entries are stamped with.
  DateTime machineAt = DateTime(2026, 12, 6, 10, 15);

  AddedNote _addedNote(int count, String text) => AddedNote(
    id: 'n${count + 1}',
    text: text.trim(),
    byPhone: phone,
    byName: name,
    at: machineAt,
  );

  void _failIfAsked() {
    if (failNextSave case final message?) {
      failNextSave = null;
      throw DataFailure(message);
    }
  }

  @override
  Stream<List<Machine>> watchMachines() =>
      _watch(() => [...machines]..sort(Machine.byId));

  @override
  Stream<List<MachineIssue>> watchMachineIssues() => _watch(
    () => [
      for (final i in machineIssues)
        if (seesAllTeams || i.supervisorPhone == phone) i,
    ]..sort(MachineIssue.newestFirst),
  );

  @override
  Future<Uint8List?> readMachineBill(String billId) async =>
      machineBills[billId];

  @override
  Future<String> addMachine({
    required String name,
    required int quantity,
    required Day purchaseDate,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  }) async {
    _failIfAsked();
    final id = Machine.idFor(++lastMachineNumber);
    machines.add(
      Machine(
        id: id,
        name: name.trim(),
        quantity: quantity,
        purchaseDate: purchaseDate,
        totalPrice: totalPrice,
        supplier: supplier.trim(),
        byPhone: phone,
        byName: this.name,
        at: machineAt,
      ),
    );
    if (bill != null) machineBills[id] = bill;
    _changed();
    return id;
  }

  @override
  Future<void> addMachineBill(String billId, Uint8List bill) async {
    _failIfAsked();
    machineBills[billId] = bill;
    _changed();
  }

  @override
  Future<void> addMachinePurchase(
    String machineId, {
    required int quantity,
    required Day date,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  }) async {
    _failIfAsked();
    final i = machines.indexWhere((m) => m.id == machineId);
    final m = machines[i];
    final id = 'p${m.purchases.length + 1}';
    machines[i] = m.copyWith(
      purchases: [
        ...m.purchases,
        MachinePurchase(
          id: id,
          machineId: machineId,
          quantity: quantity,
          date: date,
          totalPrice: totalPrice,
          supplier: supplier.trim(),
          byPhone: phone,
          byName: name,
          at: machineAt,
        ),
      ],
      bought: m.bought + quantity,
    );
    if (bill != null) machineBills['$machineId~$id'] = bill;
    _changed();
  }

  @override
  Future<void> joinMachine(String machineId, {required String intoId}) async {
    _failIfAsked();
    final from = machines.indexWhere((m) => m.id == machineId);
    final into = machines.indexWhere((m) => m.id == intoId);
    final f = machines[from];
    final t = machines[into];
    machines[into] = t.copyWith(
      joinedIds: [...t.joinedIds, f.id, ...f.joinedIds],
      bought: t.bought + f.bought,
    );
    machines[from] = f.copyWith(joinedInto: intoId);
    _changed();
  }

  @override
  Future<void> addMachineNote(String machineId, String text) async {
    final i = machines.indexWhere((m) => m.id == machineId);
    final m = machines[i];
    machines[i] = m.withNotes([...m.notes, _addedNote(m.notes.length, text)]);
    _changed();
  }

  @override
  Future<void> deleteMachinePurchase(MachinePurchase purchase) async {
    _failIfAsked();
    final i = machines.indexWhere((m) => m.id == purchase.machineId);
    final m = machines[i];
    machines[i] = m.copyWith(
      purchases: [
        for (final p in m.purchases)
          if (p.id != purchase.id) p,
      ],
      bought: m.bought - purchase.quantity,
    );
    machineBills.remove(purchase.billId);
    _changed();
  }

  @override
  Future<void> deleteMachine(MachineKind kind) async {
    final ids = kind.ids.toSet();
    machines.removeWhere((m) => ids.contains(m.id));
    machineIssues.removeWhere((i) => ids.contains(i.machineId));
    for (final p in kind.purchases) {
      machineBills.remove(p.billId);
    }
    _changed();
  }

  @override
  Future<void> issueMachine({
    required Machine machine,
    required int quantity,
    required Day date,
    required AppUser supervisor,
    Team? team,
    ChatMessage? request,
  }) async {
    _failIfAsked();
    final issueId = 'i${machineIssues.length + 1}';
    if (request != null) {
      final i = chat.indexWhere((m) => m.id == request.id);
      final current = chat[i];
      if (!current.open) {
        throw const DataFailure(
          'That request was cancelled or answered meanwhile. Issue again '
          'without it.',
        );
      }
      final issued = current.issued + quantity;
      chat[i] = _copy(current, issued: issued, open: issued < current.quantity);
      chat.add(
        ChatMessage(
          id: 'm${chat.length + 1}',
          kind: ChatKind.issued,
          byPhone: phone,
          byName: name,
          byTitle: title,
          at: _nextChatTime(),
          requestId: request.id,
          issueId: issueId,
          machineId: machine.id,
          machineName: machine.name,
          quantity: quantity,
          toPhone: supervisor.phone,
          toName: supervisor.name,
          teamName: team?.name ?? '',
        ),
      );
      issueRequests[issueId] = request.id;
    }
    machineIssues.add(
      MachineIssue(
        id: issueId,
        machineId: machine.id,
        machineName: machine.name,
        quantity: quantity,
        date: date,
        supervisorPhone: supervisor.phone,
        supervisorName: supervisor.name,
        teamId: team?.id ?? '',
        teamName: team?.name ?? '',
        byPhone: phone,
        byName: name,
        at: machineAt,
      ),
    );
    _changed();
  }

  @override
  Future<void> addIssueEvent(
    String issueId, {
    required IssueEventKind kind,
    required int quantity,
    required Day date,
    String note = '',
  }) async {
    _failIfAsked();
    final i = machineIssues.indexWhere((e) => e.id == issueId);
    final issue = machineIssues[i];
    machineIssues[i] = issue.copyWith(
      events: [
        ...issue.events,
        IssueEvent(
          id: 'e${issue.events.length + 1}',
          kind: kind,
          quantity: quantity,
          date: date,
          note: note.trim(),
          byPhone: phone,
          byName: name,
          at: machineAt,
        ),
      ],
    );
    _changed();
  }

  @override
  Future<void> addIssueNote(String issueId, String text) async {
    final i = machineIssues.indexWhere((e) => e.id == issueId);
    final issue = machineIssues[i];
    machineIssues[i] = issue.copyWith(
      notes: [...issue.notes, _addedNote(issue.notes.length, text)],
    );
    _changed();
  }

  @override
  Future<void> deleteMachineIssue(String issueId) async {
    machineIssues.removeWhere((i) => i.id == issueId);
    _changed();
  }

  @override
  Future<void> saveRoster(
    String teamId,
    Month month,
    List<String> empIds,
  ) async => _save(teamId, month, empIds);

  CompanySettings settings = CompanySettings.defaults;
  final sheets = <AttendanceSheet>[];

  /// The saved sheet for [teamId] on [date], or null.
  AttendanceSheet? savedSheet(String teamId, Day date) =>
      sheets.where((s) => s.teamId == teamId && s.date == date).firstOrNull;

  /// Set to make the next [saveAttendance] fail with this message.
  String? failNextSave;

  @override
  Stream<CompanySettings> watchSettings() => _watch(() => settings);

  @override
  Stream<List<AttendanceSheet>> watchAttendance(Day from, Day to) => _watch(
    () => [
      for (final s in sheets)
        if (!(s.date < from) && !(s.date > to)) s,
    ],
  );

  @override
  Future<void> saveAttendance(
    String teamId,
    Day date,
    Map<String, AttendanceEntry> entries, {
    EntryLocation? location,
  }) async {
    if (failNextSave case final message?) {
      failNextSave = null;
      throw DataFailure(message);
    }
    _checkOpen(date);
    final saved = savedSheet(teamId, date);
    if (saved != null && !changesOthersAttendance && saved.lockedFor(phone)) {
      throw DataFailure(lockedText(saved.ownerName));
    }
    savedLocations.add(location);
    final now = DateTime(2026, 11, 27, 9, 42);
    entries = {
      for (final e in entries.entries)
        e.key: e.value.stamp == null
            ? e.value.withStamp(
                EntryStamp(
                  byPhone: phone,
                  byName: name,
                  at: now,
                  location: location,
                ),
              )
            : e.value,
    };
    sheets
      ..removeWhere((s) => s.teamId == teamId && s.date == date)
      ..add(
        AttendanceSheet(
          teamId: teamId,
          date: date,
          entries: {...entries},
          markedBy: phone,
          ownedBy:
              saved?.ownedBy ?? (isDirector || isAccountant ? null : phone),
          ownedByName: saved?.ownedBy != null
              ? saved!.ownedByName
              : (isDirector || isAccountant ? null : name),
        ),
      );
    _changed();
  }

  // ---- Machinery chat (Phase 21) -------------------------------------------

  final chat = <ChatMessage>[];

  /// Machine kind ID -> name, as supervisors see the register.
  Map<String, String> machineNames = {};

  /// Issue entry -> the request it answered.
  final issueRequests = <String, String>{};

  /// Photos sent, by message.
  final chatPhotos = <String, Uint8List>{};

  /// The designation on messages sent.
  String title = 'Supervisor';
  DateTime? chatSeenAt;
  int markedSeen = 0;

  /// The message times, a minute apart.
  DateTime _chatClock = DateTime(2026, 12, 13, 9);
  DateTime _nextChatTime() =>
      _chatClock = _chatClock.add(const Duration(minutes: 1));

  ChatMessage _copy(
    ChatMessage m, {
    int? issued,
    bool? open,
    String? cancelledByName,
    DateTime? cancelledAt,
  }) => ChatMessage(
    id: m.id,
    kind: m.kind,
    byPhone: m.byPhone,
    byName: m.byName,
    byTitle: m.byTitle,
    at: m.at,
    text: m.text,
    hasPhoto: m.hasPhoto,
    machineId: m.machineId,
    machineName: m.machineName,
    quantity: m.quantity,
    teamId: m.teamId,
    teamName: m.teamName,
    open: open ?? m.open,
    issued: issued ?? m.issued,
    cancelledByName: cancelledByName ?? m.cancelledByName,
    cancelledAt: cancelledAt ?? m.cancelledAt,
    requestId: m.requestId,
    issueId: m.issueId,
    toPhone: m.toPhone,
    toName: m.toName,
  );

  /// Adds a request as [byName] ([byPhone]) would, for tests.
  ChatMessage addRequest({
    required String byPhone,
    required String byName,
    required String machineId,
    required String machineName,
    int quantity = 1,
    String teamId = '',
    String teamName = '',
    String note = '',
  }) {
    final m = ChatMessage(
      id: 'm${chat.length + 1}',
      kind: ChatKind.request,
      byPhone: byPhone,
      byName: byName,
      byTitle: 'Supervisor',
      at: _nextChatTime(),
      machineId: machineId,
      machineName: machineName,
      quantity: quantity,
      teamId: teamId,
      teamName: teamName,
      text: note,
      open: true,
    );
    chat.add(m);
    _changed();
    return m;
  }

  @override
  Stream<List<ChatMessage>> watchChat({int limit = ChatMessage.pageSize}) =>
      _watch(() {
        final all = [...chat]..sort(ChatMessage.oldestFirst);
        return all.length <= limit ? all : all.sublist(all.length - limit);
      });

  @override
  Stream<List<ChatMessage>> watchOpenRequests() => _watch(
    () => [
      for (final m in chat)
        if (m.isRequest && m.open) m,
    ]..sort(ChatMessage.oldestFirst),
  );

  @override
  Stream<Map<String, String>> watchMachineNames() =>
      _watch(() => {...machineNames});

  @override
  Future<void> syncMachineNames(List<MachineKind> kinds) async {
    if (!can(Perm.machineryAdd)) return;
    machineNames = {for (final k in kinds) k.id: k.name};
    _changed();
  }

  @override
  Future<void> sendChatMessage({String text = '', Uint8List? photo}) async {
    _failIfAsked();
    final id = 'm${chat.length + 1}';
    chat.add(
      ChatMessage(
        id: id,
        kind: ChatKind.text,
        byPhone: phone,
        byName: name,
        byTitle: title,
        at: _nextChatTime(),
        text: text.trim(),
        hasPhoto: photo != null,
      ),
    );
    if (photo != null) chatPhotos[id] = photo;
    _changed();
  }

  @override
  Future<void> askForMachine({
    required String machineId,
    required String machineName,
    required int quantity,
    Team? team,
    String note = '',
  }) async {
    _failIfAsked();
    addRequest(
      byPhone: phone,
      byName: name,
      machineId: machineId,
      machineName: machineName,
      quantity: quantity,
      teamId: team?.id ?? '',
      teamName: team?.name ?? '',
      note: note.trim(),
    );
  }

  @override
  Future<void> cancelRequest(String requestId) async {
    _failIfAsked();
    final i = chat.indexWhere((m) => m.id == requestId);
    chat[i] = _copy(
      chat[i],
      open: false,
      cancelledByName: name,
      cancelledAt: _nextChatTime(),
    );
    _changed();
  }

  @override
  Future<Uint8List?> readChatPhoto(String messageId) async =>
      chatPhotos[messageId];

  @override
  Stream<DateTime?> watchChatSeenAt() => _watch(() => chatSeenAt);

  @override
  Future<void> markChatSeen() async {
    markedSeen++;
    chatSeenAt = _chatClock;
    _changed();
  }

  // ---- Supervisors' own attendance ----------------------------------------

  @override
  String get myPhone => phone;

  @override
  String get myName => name;

  final supervisorDays = <SupervisorDay>[];

  /// The company's supervisors, for the Dashboard.
  final supervisors = <AppUser>[];

  /// The time own-entry saves are stamped with.
  DateTime savedAt = DateTime(2026, 11, 27, 9, 5);

  /// The location each own-entry save was given, in order.
  final savedSelfLocations = <EntryLocation?>[];

  /// [phone]'s saved entry for [date], or null.
  SupervisorDay? savedDay(String phone, Day date) => supervisorDays
      .where((d) => d.phone == phone && d.date == date)
      .firstOrNull;

  /// Marks the signed-in supervisor present today, as a test's starting
  /// point (so their team's sheet can be saved).
  void markMyselfToday() => supervisorDays.add(
    SupervisorDay(
      phone: phone,
      name: name,
      date: Day.today(),
      entry: AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: '09:00',
        settings: settings,
      ).withStamp(EntryStamp(byPhone: phone, byName: name)),
    ),
  );

  @override
  Stream<SupervisorDay?> watchMyDay(Day date) =>
      _watch(() => savedDay(phone, date));

  @override
  Stream<List<SupervisorDay>> watchSupervisorDays(Day from, Day to) => _watch(
    () => [
      for (final d in supervisorDays)
        if (!(d.date < from) && !(d.date > to)) d,
    ]..sort(SupervisorDay.newestFirst),
  );

  @override
  Future<List<SupervisorDay>> loadSupervisorDays(Day from, Day to) =>
      watchSupervisorDays(from, to).first;

  @override
  Stream<List<AppUser>> watchSupervisors() =>
      _watch(() => [...supervisors]..sort((a, b) => a.name.compareTo(b.name)));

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
  }) async {
    if (failNextSave case final message?) {
      failNextSave = null;
      throw DataFailure(message);
    }
    savedSelfLocations.add(location);
    supervisorDays
      ..removeWhere((d) => d.phone == phone && d.date == date)
      ..add(
        SupervisorDay(
          phone: phone,
          name: name,
          date: date,
          entry: entry.withStamp(
            EntryStamp(
              byPhone: this.phone,
              byName: this.name,
              at: savedAt,
              location: location,
            ),
          ),
          inPlace: markIn && location != null
              ? Place(location: location, at: savedAt)
              : inPlace,
          outPlace: markOut && location != null
              ? Place(location: location, at: savedAt)
              : outPlace,
        ),
      );
    _changed();
  }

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
  }) async {
    if (failNextSave case final message?) {
      failNextSave = null;
      throw DataFailure(message);
    }
    savedSelfLocations.add(location);
    supervisorDays
      ..removeWhere((d) => d.phone == phone && d.date == date)
      ..add(
        SupervisorDay(
          phone: phone,
          name: name,
          date: date,
          entry: entry.withStamp(
            EntryStamp(
              byPhone: this.phone,
              byName: this.name,
              at: savedAt,
              location: location,
            ),
          ),
          visits: sortedVisits(visits),
          places: {
            ...places,
            if (newPlaceId != null && location != null)
              newPlaceId: Place(location: location, at: savedAt),
          },
        ),
      );
    _changed();
  }

  void _save(String teamId, Month month, List<String> empIds) {
    rosters
      ..removeWhere((r) => r.teamId == teamId && r.month == month)
      ..add(
        Roster(teamId: teamId, month: month, empIds: empIds.toSet().toList()),
      );
    _changed();
  }
}

/// [LocationService] for tests: answers with [result], or with
/// [afterPermission] once permission is asked for and [allow] is true.
class FakeLocationService implements LocationService {
  static const office = EntryLocation(
    point: GeoPoint(28.6139, 77.2090),
    accuracy: 12,
  );

  LocationResult result = const Located(office);
  LocationResult afterPermission = const Located(office);
  bool allow = true;

  int permissionRequests = 0;
  int locationSettingsOpened = 0;
  int appSettingsOpened = 0;

  @override
  Future<LocationResult> current() async => result;

  @override
  Future<bool> requestPermission() async {
    permissionRequests++;
    if (allow) result = afterPermission;
    return allow;
  }

  @override
  Future<void> openLocationSettings() async => locationSettingsOpened++;

  @override
  Future<void> openAppSettings() async => appSettingsOpened++;
}
