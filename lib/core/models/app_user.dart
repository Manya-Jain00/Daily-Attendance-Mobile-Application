import 'dart:typed_data';

import 'access.dart';
import 'designation.dart';

/// What a signed-in person is allowed to do.
enum UserRole {
  director,
  supervisor,

  /// Custom access: what their designation ticks ([AppUser.perms]). Kept
  /// as "accountant" in the saved data, from when this was View only.
  accountant;

  static UserRole? tryParse(Object? value) {
    for (final role in values) {
      if (role.name == value) return role;
    }
    return null;
  }
}

/// A director, supervisor or accountant, as stored in `users/{phone}`.
///
/// The document is keyed by the person's mobile number (E.164, see
/// `PhoneNumber`), the same number Firebase puts in their login. So after
/// logging in the app can read it directly to find out which company the
/// person belongs to and what their role is, and a director can add a
/// supervisor before the supervisor has ever logged in.
class AppUser {
  const AppUser({
    required this.phone,
    required this.companyId,
    required this.role,
    required this.name,
    this.teamIds = const [],
    this.active = true,
    this.photo,
    this.designationId,
    this.perms = const {},
    this.notesSeenAt,
  });

  /// Mobile number in E.164 form, e.g. `+919876543210`. Also the document id.
  final String phone;
  final String companyId;
  final UserRole role;
  final String name;

  /// Teams a supervisor looks after. Empty for a director, who sees every team.
  final List<String> teamIds;

  /// Deactivated users can still sign in to Firebase but are kept out of the
  /// app (and out of the data by the security rules).
  final bool active;

  /// Small JPEG of their face, shown on their profile. Null until added.
  final Uint8List? photo;

  /// Their designation (Settings → Personnel), which sets [role] and
  /// [perms]. Null for the director who set up the company, and for
  /// people added before designations existed.
  final String? designationId;

  /// What Custom access lets them do, copied from their designation. For
  /// Supervisor access only [Perm.attendanceOthers]; empty for director
  /// access.
  final Set<Perm> perms;

  /// When they last opened Notes (director access), so the Dashboard can
  /// count the notes since. Null when never.
  final DateTime? notesSeenAt;

  /// Whether they may do [perm]: director access always, Custom access when
  /// their designation ticks it. Supervisors have their own fixed rights
  /// (their teams' attendance and lists), so never.
  bool can(Perm perm) => switch (role) {
    UserRole.director => true,
    UserRole.accountant => perms.contains(perm),
    UserRole.supervisor => false,
  };

  /// The same person with [photo] (null removes it).
  AppUser withPhoto(Uint8List? photo) => AppUser(
    phone: phone,
    companyId: companyId,
    role: role,
    name: name,
    teamIds: teamIds,
    active: active,
    photo: photo,
    designationId: designationId,
    perms: perms,
    notesSeenAt: notesSeenAt,
  );

  /// Returns null when the document is missing a required field or has an
  /// unknown role, so a bad record can't crash the app.
  static AppUser? fromMap(String phone, Map<String, dynamic> data) {
    final companyId = data['companyId'];
    final role = UserRole.tryParse(data['role']);
    if (companyId is! String || companyId.isEmpty || role == null) return null;
    final teamIds = data['teamIds'];
    return AppUser(
      phone: phone,
      companyId: companyId,
      role: role,
      name: data['name'] as String? ?? '',
      teamIds: teamIds is List
          ? teamIds.whereType<String>().toList()
          : const [],
      active: data['active'] == true,
      photo: data['photo'] is Uint8List ? data['photo'] as Uint8List : null,
      designationId: data['designationId'] is String
          ? data['designationId'] as String
          : null,
      perms: Designation.permsFrom(role, data['perms']),
      notesSeenAt: data['notesSeenAt'] is DateTime
          ? data['notesSeenAt'] as DateTime
          : null,
    );
  }
}

/// Someone who logged in and was deleted from the company, as kept in
/// `companies/{companyId}/deletedPeople/{phone}`. Their profile is gone, so
/// the number is free for another company, but their past entries still
/// show who they were, in red. Adding the number back to the same company
/// removes this.
class DeletedPerson {
  const DeletedPerson({required this.phone, required this.name});

  /// E.164, also the document id.
  final String phone;
  final String name;

  static DeletedPerson? fromMap(String phone, Map<String, dynamic> data) {
    final name = data['name'];
    return name is String ? DeletedPerson(phone: phone, name: name) : null;
  }
}
