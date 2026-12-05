import 'access.dart';
import 'app_user.dart';

/// A kind of person the director adds in Settings → Personnel, e.g.
/// "Supervisor", "Accountant", "HR" or "Partner", stored in
/// `companies/{id}/designations/{designationId}`.
///
/// It sets what everyone with it can do: an [access], and for Custom access
/// the rights ticked area by area ([perms]). People are then added under it
/// on the People tab, and several people can share one.
class Designation {
  const Designation({
    required this.id,
    required this.name,
    required this.access,
    this.perms = const {},
  });

  final String id;
  final String name;

  /// [UserRole.director] (same as the director), [UserRole.accountant]
  /// (Custom: what [perms] allow) or [UserRole.supervisor] (marks
  /// attendance for their teams).
  final UserRole access;

  /// For Custom access only; empty for the others. A designation from
  /// before Phase 10 (View only) has none saved and gets [Perm.viewOnly].
  final Set<Perm> perms;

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
      perms: permsFrom(access, data['perms']),
    );
  }

  /// The rights stored for [access]: only Custom has any, and Custom saved
  /// before Phase 10 (View only, no list) sees everything.
  static Set<Perm> permsFrom(UserRole access, Object? raw) {
    if (access != UserRole.accountant) return const {};
    return raw is List ? Perm.setFrom(raw) : Perm.viewOnly;
  }

  Map<String, Object> toMap() => {
    'name': name.trim(),
    'access': access.name,
    'perms': access == UserRole.accountant
        ? Perm.keysOf(perms)
        : const <String>[],
  };

  Designation copyWith({String? name, UserRole? access, Set<Perm>? perms}) =>
      Designation(
        id: id,
        name: name ?? this.name,
        access: access ?? this.access,
        perms: perms ?? this.perms,
      );

  static int compareByName(Designation a, Designation b) =>
      a.name.toLowerCase().compareTo(b.name.toLowerCase());
}

/// "Same as director", "Custom" or "Supervisor".
String accessLabel(UserRole access) => switch (access) {
  UserRole.director => 'Same as director',
  UserRole.accountant => 'Custom',
  UserRole.supervisor => 'Supervisor',
};

/// What each access lets someone do, for the Personnel screens.
String accessDescription(UserRole access) => switch (access) {
  UserRole.director =>
    'Sees and changes everything, like the director: teams, people, '
        'personnel and settings. Cannot change the director who set up '
        'the company.',
  UserRole.accountant =>
    'You tick what they can do, area by area: attendance, employees, '
        'daily rates, teams, people, settings, reports, advance payments '
        'and the machinery register.',
  UserRole.supervisor =>
    'Marks attendance for the teams they are given on the People tab, and '
        "sees their teams' pay in Reports.",
};

/// "See only", "Accountant" or "Custom" for a set of rights.
String permsLabel(Set<Perm> perms) {
  bool same(Set<Perm> other) =>
      perms.length == other.length && perms.containsAll(other);
  if (same(Perm.seeOnly)) return 'See only';
  if (same(Perm.accountant)) return 'Accountant';
  if (perms.isEmpty) return 'Nothing ticked';
  return 'Custom';
}

/// What a Custom set of rights lets someone do, area by area, for the
/// People form: "Sees attendance, employees, … Can also: Employees: add and
/// change, …; deactivate and turn back on. Daily rates and pay: …".
String permsDescription(Set<Perm> perms) {
  final sees = [
    for (final area in PermArea.all)
      if (area.see case final see? when perms.contains(see))
        _lowerFirst(area.label),
  ];
  final does = [
    for (final area in PermArea.all)
      if ([
            for (final (perm, label) in area.perms)
              if (perm != area.see && perms.contains(perm)) _lowerFirst(label),
          ]
          case final labels when labels.isNotEmpty)
        '${area.label}: ${labels.join('; ')}.',
  ];
  if (sees.isEmpty && does.isEmpty) {
    return 'Nothing is ticked yet, so they see an empty screen.';
  }
  return [
    if (sees.isNotEmpty) 'Sees ${_listed(sees)}.',
    if (does.isNotEmpty) 'Can also change: ${does.join(' ')}',
    if (does.isEmpty) 'Changes nothing.',
  ].join(' ');
}

/// "a, b, and c" (the comma before "and" keeps "reports and Excel" whole).
String _listed(List<String> items) => items.length < 2
    ? items.join()
    : '${items.sublist(0, items.length - 1).join(', ')}, and ${items.last}';

/// "Reports and Excel" as "reports and Excel".
String _lowerFirst(String s) =>
    s.isEmpty ? s : s[0].toLowerCase() + s.substring(1);

/// "Same as director", "Supervisor", or for Custom "See only" etc.
String designationSummary(Designation d) => d.access == UserRole.accountant
    ? permsLabel(d.perms)
    : accessLabel(d.access);
