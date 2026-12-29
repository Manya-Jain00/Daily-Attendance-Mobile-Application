import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/access.dart';
import '../models/advance.dart';
import '../models/app_user.dart';
import '../location/location_service.dart';
import '../models/attendance.dart';
import '../models/chat.dart';
import '../models/company.dart';
import '../models/day.dart';
import '../models/employee.dart';
import '../models/geo.dart';
import '../models/machine.dart';
import '../models/month.dart';
import '../models/attendance_report.dart';
import '../models/pay_period.dart';
import '../models/roster.dart';
import '../models/supervisor_day.dart';
import '../models/worker_note.dart';
import 'expense_repository.dart';

/// What a supervisor reads and changes: the company's teams, its employees,
/// each team's monthly list of people and the daily attendance. The director's
/// dashboard opens one too, and then sees and corrects every team.
///
/// Every supervisor can see the whole staff list (to put someone from another
/// team on their own list), but can only change *their own* teams' lists.
///
/// Streams update live. Methods throw [DataFailure] (from
/// `company_repository.dart`) with a message that can be shown as is.
abstract class EmployeeRepository {
  /// The teams this supervisor looks after.
  List<String> get myTeamIds;

  /// Opened for the director: every team is theirs, and any day up to today can
  /// be corrected (no edit window).
  bool get isDirector;

  /// Opened for Custom access (stored as the accountant role): every team is
  /// shown, like the director's, and what can be changed depends on [can].
  bool get isAccountant;

  /// Whether the person may do [perm]: director access always, Custom access
  /// when their designation ticks it, supervisors never (their own teams'
  /// attendance and lists are theirs anyway).
  bool can(Perm perm);

  /// Every team is shown (director and Custom access), not only
  /// [myTeamIds].
  bool get seesAllTeams => isDirector || isAccountant;

  /// Marks and corrects any team's attendance on any day up to today, with
  /// no edit window: director access, and Custom access with
  /// [Perm.attendanceEdit].
  bool get correctsAnyDay =>
      isDirector || (isAccountant && can(Perm.attendanceEdit));

  /// Changes a team's day that another supervisor saved first (Phase 20):
  /// [correctsAnyDay], and supervisors whose designation has
  /// [Perm.attendanceOthers]. Others only look at it.
  bool get changesOthersAttendance;

  /// Team expenses, rentals and supervisors' money (Phase 24), for the same
  /// person.
  ExpenseRepository get expenses;

  /// Every team in the company, sorted by name.
  Stream<List<Team>> watchTeams();

  /// Every employee in the company, active and inactive, sorted by Emp ID.
  Stream<List<Employee>> watchEmployees();

  /// Every team's saved lists from [month] and the 12 months before it,
  /// which is enough to work out each team's list for [month] (see
  /// [EffectiveRoster]).
  Stream<List<Roster>> watchRosters(Month month);

  /// Adds a new employee and, with [teamId], puts them on that team's list
  /// for [month], which then holds [listEmpIds] plus them. Without a team
  /// (Phase 17) they're on no list: "No team" on the Employees tab. Refused
  /// if the Emp ID is already used anywhere in the company. [phone] is 10
  /// digits or empty.
  Future<void> addEmployee({
    required String empId,
    required String name,
    required String designation,
    String? teamId,
    Month? month,
    List<String> listEmpIds = const [],
    String phone = '',
  });

  /// The Emp ID can't change: it's the record's key, and attendance refers
  /// to it. [phone] is 10 digits or empty (removes it). Deactivating someone
  /// active leaves a note for the director ([watchNotes]), in the same
  /// write.
  Future<void> updateEmployee(
    String empId, {
    required String name,
    required String designation,
    required String phone,
    required bool active,
  });

  /// Notes for the director: workers deactivated (or deleted while
  /// active), newest first. Director access only; the server refuses
  /// anyone else.
  Stream<List<WorkerNote>> watchNotes();

  /// Records that the signed-in person has seen every note so far
  /// (`notesSeenAt` on their profile).
  Future<void> markNotesSeen();

  /// [empId]'s full Aadhaar number (12 digits), or null when none is saved.
  /// Only director access and [Perm.employeesEdit] may read it; the server
  /// refuses anyone else.
  Future<String?> readAadhaar(String empId);

  /// Saves [empId]'s Aadhaar number (12 digits) or, with null, removes it,
  /// together with the last 4 digits on the employee record
  /// ([Perm.employeesEdit]).
  Future<void> setAadhaar(String empId, String? number);

  /// Marks [empId] deleted (and inactive) and takes them off this month's
  /// and next month's lists. Their record stays, so past attendance keeps
  /// their name (shown in red) and they can be restored. Deleting someone
  /// still active leaves a note for the director ([watchNotes]).
  Future<void> deleteEmployee(String empId);

  /// Brings back someone deleted, active again, and (with [teamId]) puts
  /// them on that team's list for [month], which then holds [listEmpIds]
  /// plus them. Director only.
  Future<void> restoreEmployee(
    String empId, {
    String? teamId,
    Month? month,
    List<String> listEmpIds = const [],
  });

  /// Numbers of people who logged in and were deleted from the company, so
  /// entries they marked show their name in red.
  Stream<Set<String>> watchDeletedPhones();

  /// Sets or (with null) removes an employee's photo. Director only.
  Future<void> setEmployeePhoto(String empId, Uint8List? photo);

  /// Each employee's daily rate (₹ for 1 Dihadi), by Emp ID; anyone without
  /// one is left out. Everyone in the company may read them.
  Stream<Map<String, double>> watchRates();

  /// Sets or (with null) removes [empId]'s daily rate ([Perm.ratesEdit]).
  Future<void> setRate(String empId, double? rate);

  // ---- Advance payments (Phase 12) --------------------------------------

  /// Advances given from [from] to [to] (their dates), both included.
  /// Everyone in the company may read them, like rates.
  Stream<List<Advance>> watchAdvances(Day from, Day to);

  /// Records an advance to [empId] given on [date] ([Perm.advancesAdd]),
  /// stamped with who entered it and the server time. Never changed after.
  Future<void> addAdvance({
    required String empId,
    required String empName,
    required Day date,
    required double amount,
    String note = '',
  });

  /// Adds a note to an advance, e.g. to point out a mistake
  /// ([Perm.advancesAdd]). Notes are never changed or removed.
  Future<void> addAdvanceNote(String advanceId, String text);

  /// Deletes a wrong advance, so it can be entered again. Director access
  /// only.
  Future<void> deleteAdvance(String advanceId);

  // ---- Pay periods (Phase 25) --------------------------------------------

  /// The pay periods from the one [from] falls in to the one [to] does that
  /// were ever locked, by [payPeriodKey]. Everyone in the company may read
  /// them: a locked one says what its days are paid at.
  Stream<Map<String, PayPeriod>> watchPayPeriods(Day from, Day to);

  /// The day the company was set up, or null when that isn't known.
  Stream<Day?> watchCompanySince();

  /// Locks [period], which must be over: closes it, so nothing in it can
  /// change, then reads it again and saves everyone's figures. If only the
  /// first half got through ([PayPeriod.saving]), calling it again finishes
  /// the lock. Director access only.
  Future<void> lockPayPeriod(ReportPeriod period);

  /// Unlocks [period] with a [reason]. Its saved rates stay in use.
  /// Director access only.
  Future<void> unlockPayPeriod(ReportPeriod period, String reason);

  /// Changes what [empId] is paid at in [period] only, while it is unlocked
  /// after having been locked. Director access only.
  Future<void> setPeriodRate(
    ReportPeriod period, {
    required String empId,
    required String empName,
    required double rate,
  });

  /// Wages paid for the pay periods from the one [from] falls in to the one
  /// [to] does. Everyone in the company may read them, like rates.
  Stream<List<WagePayment>> watchWagePayments(Day from, Day to);

  /// Records what each of [workers] was paid for [period], which must be
  /// over ([Perm.wagesRecord]): all of them saved together, or none. Never
  /// changed after.
  Future<void> addWagePayments({
    required ReportPeriod period,
    required List<({String empId, String empName, double amount})> workers,
    required Day date,
    required WageMethod method,
    String note = '',
  });

  /// Adds a note to a wage payment ([Perm.wagesRecord]).
  Future<void> addWagePaymentNote(String paymentId, String text);

  /// Deletes a wrong wage payment. Director access only.
  Future<void> deleteWagePayment(String paymentId);

  // ---- Machinery register (Phase 13) -------------------------------------

  /// Every machine entry, M-0001 first. Director access and
  /// [Perm.machinerySee]; the server refuses anyone else.
  Stream<List<Machine>> watchMachines();

  /// Issue entries, newest first: every one for director access and
  /// [Perm.machinerySee], and for a supervisor those issued to them only.
  Stream<List<MachineIssue>> watchMachineIssues();

  /// The photo of a purchase's bill ([MachinePurchase.billId]), or null
  /// when none was added.
  Future<Uint8List?> readMachineBill(String billId);

  /// Adds a machine entry under the next free ID (M-0001, M-0002, …), with
  /// the photo of its [bill] if there is one, stamped with who entered it
  /// and the server time ([Perm.machineryAdd]). Returns the ID.
  Future<String> addMachine({
    required String name,
    required int quantity,
    required Day purchaseDate,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  });

  /// Adds the bill's photo to a purchase saved without one
  /// ([MachinePurchase.billId]; [Perm.machineryAdd]). It can't be changed
  /// afterwards.
  Future<void> addMachineBill(String billId, Uint8List bill);

  /// Buy more (Phase 19): adds a purchase to machine entry [machineId],
  /// with the photo of its [bill] if there is one ([Perm.machineryAdd]).
  Future<void> addMachinePurchase(
    String machineId, {
    required int quantity,
    required Day date,
    required double totalPrice,
    String supplier = '',
    Uint8List? bill,
  });

  /// Deletes a purchase added with Buy more by mistake, with its bill
  /// (Phase 13, added 2026-12-22; director access only): its machine counts
  /// that many fewer. Not the first purchase (that is deleting the entry),
  /// nor one saved on an entry joined into another.
  Future<void> deleteMachinePurchase(MachinePurchase purchase);

  /// Joins machine entry [machineId] into [intoId] (Phase 19, director
  /// access only): its purchases, issue entries and notes are counted
  /// there from now on. Can't be undone.
  Future<void> joinMachine(String machineId, {required String intoId});

  /// Adds a note to a machine entry ([Perm.machineryAdd]).
  Future<void> addMachineNote(String machineId, String text);

  /// Deletes a wrong kind of machine: its entries (with those joined into
  /// it), their bills and their issue entries. Director access only. Its
  /// IDs are never used again.
  Future<void> deleteMachine(MachineKind kind);

  /// Lends [quantity] of [machine] to [supervisor] on [date], noting the
  /// [team] or site it's for when there is one ([Perm.machineryAdd]).
  ///
  /// With [request] (Phase 21), an open request of theirs in the chat, the
  /// request counts them as issued (and is done once all are) and the chat
  /// gets an "Issued" line, in the same write.
  Future<void> issueMachine({
    required Machine machine,
    required int quantity,
    required Day date,
    required AppUser supervisor,
    Team? team,
    ChatMessage? request,
  });

  /// Records [quantity] of an issue entry's machines returned, lost or
  /// broken on [date] ([Perm.machineryAdd]).
  Future<void> addIssueEvent(
    String issueId, {
    required IssueEventKind kind,
    required int quantity,
    required Day date,
    String note = '',
  });

  /// Adds a note to an issue entry ([Perm.machineryAdd]).
  Future<void> addIssueNote(String issueId, String text);

  /// Deletes a wrong issue entry. Director access only.
  Future<void> deleteMachineIssue(String issueId);

  // ---- Machinery chat (Phase 21) -------------------------------------------

  /// The newest [limit] messages, oldest first. Everyone in the company.
  Stream<List<ChatMessage>> watchChat({int limit = ChatMessage.pageSize});

  /// Every request still waiting, oldest first.
  Stream<List<ChatMessage>> watchOpenRequests();

  /// The register's machines as supervisors may see them: kind ID -> name,
  /// no prices.
  Stream<Map<String, String>> watchMachineNames();

  /// Keeps the names list in step with the register: director access and
  /// [Perm.machineryAdd], when the register is open. Does nothing when it
  /// already matches.
  Future<void> syncMachineNames(List<MachineKind> kinds);

  /// Sends [text], a [photo] (a bill-sized JPEG), or both.
  Future<void> sendChatMessage({String text = '', Uint8List? photo});

  /// A supervisor asks for [quantity] of machine [machineId] (a kind's ID
  /// from [watchMachineNames]) for one of their teams, with an optional
  /// [note].
  Future<void> askForMachine({
    required String machineId,
    required String machineName,
    required int quantity,
    Team? team,
    String note = '',
  });

  /// Cancels an open request: the supervisor who asked, or (when they
  /// leave) whoever deactivates or deletes them.
  Future<void> cancelRequest(String requestId);

  /// A message's photo, or null.
  Future<Uint8List?> readChatPhoto(String messageId);

  /// When this person last opened the chat (null when never), for the
  /// unread badge.
  Stream<DateTime?> watchChatSeenAt();

  /// Notes that this person has seen the chat up to now.
  Future<void> markChatSeen();

  /// Saves [teamId]'s list for [month].
  Future<void> saveRoster(String teamId, Month month, List<String> empIds);

  /// The company's office rules (late cutoff, edit window).
  Stream<CompanySettings> watchSettings();

  /// Every team's attendance sheets from [from] to [to], both included.
  /// Everyone's teams are needed to see who was lent to another team.
  Stream<List<AttendanceSheet>> watchAttendance(Day from, Day to);

  /// Saves [teamId]'s sheet for [date], replacing what was there.
  ///
  /// Entries without a stamp (new or changed) are stamped with the server
  /// time, who saved them and [location]. Entries with one keep it.
  ///
  /// The first supervisor to save a team's day owns it (Phase 20): another
  /// supervisor without [changesOthersAttendance] is refused with a message
  /// naming the owner, even if the owner saved after the sheet was opened.
  /// Saving never changes the owner once there is one.
  Future<void> saveAttendance(
    String teamId,
    Day date,
    Map<String, AttendanceEntry> entries, {
    EntryLocation? location,
  });

  /// The phone's position, needed when a supervisor saves attendance.
  LocationService get location;

  // ---- Supervisors' own attendance (Phase 11) ----------------------------

  /// The signed-in person's mobile number and name, as their own entry is
  /// saved under.
  String get myPhone;
  String get myName;

  /// The signed-in supervisor's own entry for [date], or null while there is
  /// none.
  Stream<SupervisorDay?> watchMyDay(Day date);

  /// Every supervisor's own entries from [from] to [to], both included.
  /// Director access and [Perm.attendanceSee] only; the server refuses
  /// anyone else.
  Stream<List<SupervisorDay>> watchSupervisorDays(Day from, Day to);

  /// The same, once and straight from the server, for a file: a stream can
  /// start with only the days this phone already has. Fails when offline.
  Future<List<SupervisorDay>> loadSupervisorDays(Day from, Day to);

  /// The company's supervisors (active and inactive), sorted by name, to
  /// show who hasn't marked themselves yet. Not for supervisors.
  Stream<List<AppUser>> watchSupervisors();

  /// Saves [phone]'s own entry for [date], stamped with the server time,
  /// who saved it and [location]. A supervisor saves only their own, for
  /// today, with a location; director access corrects anyone's, any day.
  ///
  /// The in and out places: with [markIn] (or [markOut]) [location] becomes
  /// the new one, at the server time; otherwise [inPlace] (or [outPlace]),
  /// as saved before, is kept as it was. Null drops it.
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
  });

  /// Saves [phone]'s day as [visits], one per team they went to (Phase 15),
  /// with [entry] as the day's summary ([entryOfVisits]). [places] are kept
  /// exactly as saved before. With [newPlaceId], [location] is added as that
  /// place, at the server time (a visit's in or out marked now); a
  /// supervisor saves only their own, for today, with a location. Director
  /// access corrects anyone's visits, any day, and adds no place.
  Future<void> saveSupervisorVisits({
    required String phone,
    required String name,
    required Day date,
    required AttendanceEntry entry,
    required List<Visit> visits,
    required Map<String, Place> places,
    EntryLocation? location,
    String? newPlaceId,
  });
}

/// Opens the [EmployeeRepository] for a signed-in supervisor.
typedef EmployeeRepositoryFactory = EmployeeRepository Function(AppUser user);

/// Makes the [EmployeeRepositoryFactory] available to every screen, so tests
/// can swap Firestore for an in-memory fake.
class EmployeeDataScope extends InheritedWidget {
  const EmployeeDataScope({
    super.key,
    required this.open,
    required super.child,
  });

  final EmployeeRepositoryFactory open;

  static EmployeeRepositoryFactory of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<EmployeeDataScope>();
    assert(scope != null, 'No EmployeeDataScope above this widget');
    return scope!.open;
  }

  @override
  bool updateShouldNotify(EmployeeDataScope oldWidget) =>
      open != oldWidget.open;
}
