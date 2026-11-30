import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../models/app_user.dart';
import '../models/company.dart';
import '../models/designation.dart';
import '../models/geo.dart';

/// Everything the director's setup screens read and change in their own
/// company: the company itself, its teams, its designations (Settings →
/// Personnel) and the people who log in.
///
/// Streams update live. Methods throw [DataFailure] with a message that can
/// be shown as is.
abstract class CompanyRepository {
  Stream<Company> watchCompany();

  /// Sorted by name.
  Stream<List<Team>> watchTeams();

  /// Active and inactive supervisors, sorted by name.
  Stream<List<AppUser>> watchSupervisors();

  /// Everyone who logs in to this company (the director who set it up
  /// too), active and inactive, sorted by name.
  Stream<List<AppUser>> watchPeople();

  /// Settings → Personnel, sorted by name.
  Stream<List<Designation>> watchDesignations();

  Future<void> addTeam(String name);

  Future<void> renameTeam(String teamId, String name);

  /// Sets where a team works, or (with null) puts it back on the company's
  /// main office.
  Future<void> setTeamLocation(String teamId, GeoPoint? location);

  /// Also takes the team off every supervisor who had it. Refused while the team
  /// still has employees.
  Future<void> deleteTeam(String teamId);

  /// Adds a designation (Settings → Personnel).
  Future<void> addDesignation({
    required String name,
    required UserRole access,
    required bool canSeePay,
  });

  /// Renames a designation or changes its access, for everyone who has it.
  /// Someone moved off Supervisor access loses their teams.
  Future<void> updateDesignation(Designation designation);

  /// Refused while anyone has it.
  Future<void> deleteDesignation(String designationId);

  /// Adds someone under [designation] by their mobile number ([phone],
  /// E.164). They can log in with it straight away, using a code sent by SMS.
  /// [teamIds] only count for Supervisor access. Refused if the number is
  /// already in the app, in this company or another.
  Future<void> addPerson({
    required String name,
    required String phone,
    required Designation designation,
    List<String> teamIds = const [],
  });

  /// Changes someone's name, designation, teams or active state. The number
  /// can't change, because it's their login; add them again with the new
  /// number. The director who set up the company can't be changed.
  Future<void> updatePerson(
    String phone, {
    required String name,
    required Designation designation,
    List<String> teamIds = const [],
    required bool active,
  });

  /// Once per company: people added before designations get "Supervisor" or
  /// "Accountant" (named as in Settings), with the access and pay they
  /// already had. Does nothing when everyone has a designation.
  Future<void> setUpDesignations();

  /// Sets or (with null) removes someone's photo.
  Future<void> setPersonPhoto(String phone, Uint8List? photo);

  Future<void> updateCompany({
    required String name,
    required CompanySettings settings,
  });
}

class DataFailure implements Exception {
  const DataFailure(this.message);
  final String message;

  @override
  String toString() => message;
}

/// Opens the [CompanyRepository] for a signed-in director (or an accountant,
/// who only reads it).
typedef CompanyRepositoryFactory = CompanyRepository Function(AppUser user);

/// Makes the [CompanyRepositoryFactory] available to every screen, so tests
/// can swap Firestore for an in-memory fake.
class CompanyDataScope extends InheritedWidget {
  const CompanyDataScope({super.key, required this.open, required super.child});

  final CompanyRepositoryFactory open;

  static CompanyRepositoryFactory of(BuildContext context) {
    final scope = context.getInheritedWidgetOfExactType<CompanyDataScope>();
    assert(scope != null, 'No CompanyDataScope above this widget');
    return scope!.open;
  }

  @override
  bool updateShouldNotify(CompanyDataScope oldWidget) => open != oldWidget.open;
}
