import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/app_user.dart';
import '../location/location_service.dart';
import '../models/attendance.dart';
import '../models/company.dart';
import '../models/day.dart';
import '../models/employee.dart';
import '../models/geo.dart';
import '../models/month.dart';
import '../models/roster.dart';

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

  /// Opened for an accountant: every team is shown, like the director's, but
  /// nothing can be changed.
  bool get isAccountant;

  /// Whether daily rates and pay may be read ([watchRates]): director access
  /// always, others when their designation allows it.
  bool get canSeePay;

  /// Every team in the company, sorted by name.
  Stream<List<Team>> watchTeams();

  /// Every employee in the company, active and inactive, sorted by Emp ID.
  Stream<List<Employee>> watchEmployees();

  /// Every team's saved lists from [month] and the 12 months before it,
  /// which is enough to work out each team's list for [month] (see
  /// [EffectiveRoster]).
  Stream<List<Roster>> watchRosters(Month month);

  /// Adds a new employee and puts them on [teamId]'s list for [month], which
  /// then holds [listEmpIds] plus them. Refused if the Emp ID is already
  /// used anywhere in the company.
  Future<void> addEmployee({
    required String empId,
    required String name,
    required String designation,
    required String teamId,
    required Month month,
    required List<String> listEmpIds,
  });

  /// The Emp ID can't change: it's the record's key, and attendance refers
  /// to it.
  Future<void> updateEmployee(
    String empId, {
    required String name,
    required String designation,
    required bool active,
  });

  /// Marks [empId] deleted (and inactive) and takes them off this month's
  /// and next month's lists. Their record stays, so past attendance keeps
  /// their name (shown in red) and they can be restored. Director only.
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
  /// one is left out. Only when [canSeePay]; otherwise the server refuses.
  Stream<Map<String, double>> watchRates();

  /// Sets or (with null) removes [empId]'s daily rate. Director only.
  Future<void> setRate(String empId, double? rate);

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
  Future<void> saveAttendance(
    String teamId,
    Day date,
    Map<String, AttendanceEntry> entries, {
    EntryLocation? location,
  });

  /// The phone's position, needed when a supervisor saves attendance.
  LocationService get location;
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
