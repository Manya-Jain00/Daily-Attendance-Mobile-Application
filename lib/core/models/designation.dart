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

  /// For Custom access, what it may do. A designation from before Phase 10
  /// (View only) has none saved and gets [Perm.viewOnly]. Supervisor access
  /// can only have [Perm.attendanceOthers]; Same as director has none.
  final Set<Perm> perms;

  /// Supervisor access that changes a team's day another supervisor saved
  /// first (Phase 20).
  bool get changesOthersAttendance =>
      access == UserRole.supervisor && perms.contains(Perm.attendanceOthers);

  static const maxNameLength = 40;

  /// The ids used for the designations made from the old fixed roles.
  static const supervisorId = 'supervisor';
  static const accountantId = 'accountant';

  /// Saved on the Accountant designation ([accountantId]) once it has the
  /// Accountant set (2026-12-13), and with every save of it after that, so
  /// the switch below happens only once.
  static const accountantSetKey = 'accountantSet';

  /// Whether the firm's Accountant designation, saved as [data], still has
  /// the rights it was made with, from before the Accountant set: See only
  /// (with or without the machinery register), or View only from before
  /// Phase 10 (no list). The director's app then gives it the Accountant
  /// set by itself, once. Any other choice of the director's is kept.
  static bool needsAccountantSet(String id, Map<String, dynamic> data) {
    if (id != accountantId || data['access'] != UserRole.accountant.name) {
      return false;
    }
    if (data[accountantSetKey] == true) return false;
    final raw = data['perms'];
    if (raw == null) return true;
    if (raw is! List) return false;
    final perms = Perm.setFrom(raw);
    bool same(Set<Perm> other) =>
        perms.length == other.length && perms.containsAll(other);
    return same(Perm.viewOnly) ||
        // See only, before and since Phase 24.
        same(const {...Perm.viewOnly, Perm.machinerySee}) ||
        same(Perm.seeOnly);
  }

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

  /// The rights stored for [access]: Custom's list (Custom saved before
  /// Phase 10, View only with no list, sees everything), and for Supervisor
  /// access only [Perm.attendanceOthers].
  static Set<Perm> permsFrom(UserRole access, Object? raw) =>
      allowedFor(access, switch (access) {
        UserRole.accountant => raw is List ? Perm.setFrom(raw) : Perm.viewOnly,
        _ => Perm.setFrom(raw),
      });

  /// [perms] without what [access] can't have.
  static Set<Perm> allowedFor(UserRole access, Set<Perm> perms) =>
      switch (access) {
        UserRole.director => const {},
        UserRole.supervisor =>
          perms.contains(Perm.attendanceOthers)
              ? const {Perm.attendanceOthers}
              : const {},
        UserRole.accountant => perms.difference(const {Perm.attendanceOthers}),
      };

  Map<String, Object> toMap() => {
    'name': name.trim(),
    'access': access.name,
    'perms': Perm.keysOf(allowedFor(access, perms)),
    // Once saved by the new app (by the director, or the switch above),
    // the Accountant designation is never switched by itself again.
    if (id == accountantId) accountantSetKey: true,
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
        'daily rates, teams, people, settings, reports, advance payments, '
        'wage payments, the machinery register and team expenses.',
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
    : d.changesOthersAttendance
    ? "${accessLabel(d.access)} · changes others' attendance"
    : accessLabel(d.access);
