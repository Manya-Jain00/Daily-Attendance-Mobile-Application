// Named parameters can't be private, so the constructor can't use an
// initializing formal.
// ignore_for_file: prefer_initializing_formals

import 'app_user.dart';

/// A kind of person the director adds in Settings → Personnel, e.g.
/// "Supervisor", "Accountant", "HR" or "Partner", stored in
/// `companies/{id}/designations/{designationId}`.
///
/// It sets what everyone with it can do ([access]) and whether they see daily
/// rates and pay ([canSeePay]). People are then added under it on the People
/// tab, and several people can share one.
class Designation {
  const Designation({
    required this.id,
    required this.name,
    required this.access,
    bool canSeePay = false,
  }) : _canSeePay = canSeePay;

  final String id;
  final String name;

  /// [UserRole.director] (same as the director), [UserRole.accountant] (view
  /// only) or [UserRole.supervisor] (marks attendance for their teams).
  final UserRole access;

  final bool _canSeePay;

  /// Director access always sees pay.
  bool get canSeePay => access == UserRole.director || _canSeePay;

  static const maxNameLength = 40;

  /// The ids used for the designations made from the old fixed roles.
  static const supervisorId = 'supervisor';
  static const accountantId = 'accountant';

  static Designation? fromMap(String id, Map<String, dynamic> data) {
    final name = data['name'];
    final access = UserRole.tryParse(data['access']);
    if (name is! String || name.trim().isEmpty || access == null) return null;
    return Designation(
      id: id,
      name: name.trim(),
      access: access,
      canSeePay: data['canSeePay'] == true,
    );
  }

  Map<String, Object> toMap() => {
    'name': name.trim(),
    'access': access.name,
    'canSeePay': canSeePay,
  };

  Designation copyWith({String? name, UserRole? access, bool? canSeePay}) =>
      Designation(
        id: id,
        name: name ?? this.name,
        access: access ?? this.access,
        canSeePay: canSeePay ?? _canSeePay,
      );

  static int compareByName(Designation a, Designation b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// "Same as director", "View only" or "Supervisor".
String accessLabel(UserRole access) => switch (access) {
  UserRole.director => 'Same as director',
  UserRole.accountant => 'View only',
  UserRole.supervisor => 'Supervisor',
};

/// What each access lets someone do, for the Personnel screens.
String accessDescription(UserRole access) => switch (access) {
  UserRole.director =>
    'Sees and changes everything, like the director: teams, people, '
        'personnel, settings and pay. Cannot change the director who set up '
        'the company.',
  UserRole.accountant =>
    'Sees the dashboard, every team, history and reports, with the Excel '
        "file. Can't change anything.",
  UserRole.supervisor =>
    'Marks attendance for the teams they are given on the People tab.',
};

/// "Same as director · Sees pay".
String designationSummary(Designation d) =>
    [accessLabel(d.access), d.canSeePay ? 'Sees pay' : 'No pay'].join(' · ');
