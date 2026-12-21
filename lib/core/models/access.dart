/// What a designation with Custom access may do, area by area (Settings →
/// Personnel). Stored as a list of keys such as `employees.edit`, on the
/// designation and copied onto each person who has it, where the security
/// rules check them.
///
/// Same as director access can do everything; Supervisor access has its own
/// fixed rights (its teams' attendance and lists). These are only for Custom.
enum Perm {
  attendanceSee('attendance.see'),

  /// Marks and corrects any team's attendance, any day, like the director.
  attendanceEdit('attendance.edit'),

  /// Supervisor access only (Phase 20): changes a team's sheet for a day
  /// another supervisor saved first. Without it, the first supervisor to
  /// save a team's day is the only one who can change it, besides
  /// [attendanceEdit] and director access. Not in the Custom grid.
  attendanceOthers('attendance.others'),
  employeesSee('employees.see'),

  /// Adds employees, changes their details and photo, and puts them on
  /// teams' monthly lists.
  employeesEdit('employees.edit'),
  employeesDeactivate('employees.deactivate'),

  /// Deletes and restores employees.
  employeesDelete('employees.delete'),

  /// Sets and changes daily rates. Everyone sees rates and pay.
  ratesEdit('rates.edit'),
  teamsSee('teams.see'),

  /// Adds and renames teams, and sets where they work.
  teamsEdit('teams.edit'),
  teamsDelete('teams.delete'),
  peopleSee('people.see'),

  /// Adds people and changes their name, designation, teams and photo.
  /// Never anyone with Same as director access, or themselves.
  peopleEdit('people.edit'),
  peopleDeactivate('people.deactivate'),
  peopleDelete('people.delete'),
  settingsSee('settings.see'),

  /// The company name, office hours, locations and role names. Personnel
  /// and deleting the company stay with director access.
  settingsEdit('settings.edit'),

  /// Reports with Dihadi and pay, and the Excel file.
  reportsSee('reports.see'),

  /// Records advance payments and adds notes to them (Phase 12). Everyone
  /// sees advances where they see pay; only director access deletes one.
  advancesAdd('advances.add'),

  /// Records wage payments and adds notes to them (Phase 25). Everyone sees
  /// them where they see pay; only director access deletes one, and only
  /// director access locks a pay period.
  wagesRecord('wages.record'),

  /// The machinery register (Phase 13): machines, where they are, their
  /// bills and the Excel file.
  machinerySee('machinery.see'),

  /// Adds machines, issues them to supervisors, records returns, losses and
  /// breakages, and adds notes. Only director access deletes.
  machineryAdd('machinery.add'),

  /// Every team's expenses and rentals, and supervisors' money (Phase 24).
  expensesSee('expenses.see'),

  /// Adds expenses and rentals for any team, records rent payments, adds
  /// notes and bills, and renames or hides categories. Supervisors add for
  /// their own teams without it. Only director access deletes.
  expensesAdd('expenses.add'),

  /// Ends rentals and changes their rent.
  expensesRentals('expenses.rentals'),

  /// Records money given to supervisors, returned by them, and opening
  /// balances.
  expensesMoney('expenses.money');

  const Perm(this.key);

  /// As stored, e.g. `employees.edit`.
  final String key;

  static Perm? tryParse(Object? value) {
    for (final p in values) {
      if (p.key == value) return p;
    }
    return null;
  }

  /// Unknown keys are dropped, so an older app ignores newer rights.
  static Set<Perm> setFrom(Object? raw) => {
    if (raw is List)
      for (final v in raw) ?tryParse(v),
  };

  /// In [values] order, for saving.
  static List<String> keysOf(Set<Perm> perms) => [
    for (final p in values)
      if (perms.contains(p)) p.key,
  ];

  /// What View only access gave, from before Phase 10. A Custom
  /// designation saved without a list of rights means this (the security
  /// rules agree, so it never changes).
  static const viewOnly = {
    attendanceSee,
    employeesSee,
    teamsSee,
    peopleSee,
    settingsSee,
    reportsSee,
  };

  /// Seeing everything, changing nothing.
  static const seeOnly = {...viewOnly, machinerySee, expensesSee};

  /// The director's accountant (2026-12-05): sees everything, adds and
  /// changes workers and their daily wage, deactivates and reactivates them.
  /// Doesn't mark attendance, and deletes nothing. Records advance
  /// payments (Phase 12) and wage payments (Phase 25), keeps the machinery register (Phase 13) and the
  /// team expenses, rentals and supervisors' money (Phase 24).
  static const accountant = {
    ...seeOnly,
    employeesEdit,
    employeesDeactivate,
    ratesEdit,
    advancesAdd,
    wagesRecord,
    machineryAdd,
    expensesAdd,
    expensesRentals,
    expensesMoney,
  };
}

/// One row of the Custom access grid.
class PermArea {
  const PermArea(this.label, this.perms);

  final String label;

  /// The rights in this area, "See" first when there is one.
  final List<(Perm, String)> perms;

  /// The area's "See", which every other right in it needs.
  Perm? get see => perms.first.$1.key.endsWith('.see') ? perms.first.$1 : null;

  static const all = [
    PermArea('Attendance', [
      (Perm.attendanceSee, 'See (dashboard and history)'),
      (Perm.attendanceEdit, 'Mark and correct, any team, any day'),
    ]),
    PermArea('Employees', [
      (Perm.employeesSee, 'See'),
      (Perm.employeesEdit, 'Add and change, and their team lists'),
      (Perm.employeesDeactivate, 'Deactivate and turn back on'),
      (Perm.employeesDelete, 'Delete and restore'),
    ]),
    PermArea('Daily rates and pay', [
      (Perm.ratesEdit, 'Set and change daily rates'),
    ]),
    PermArea('Teams', [
      (Perm.teamsSee, 'See'),
      (Perm.teamsEdit, 'Add and change'),
      (Perm.teamsDelete, 'Delete'),
    ]),
    PermArea('People who log in', [
      (Perm.peopleSee, 'See'),
      (Perm.peopleEdit, 'Add and change'),
      (Perm.peopleDeactivate, 'Deactivate and turn back on'),
      (Perm.peopleDelete, 'Delete'),
    ]),
    PermArea('Settings', [
      (Perm.settingsSee, 'See'),
      (Perm.settingsEdit, 'Change (not Personnel)'),
    ]),
    PermArea('Reports and Excel', [(Perm.reportsSee, 'See and share')]),
    PermArea('Advance payments', [
      (Perm.advancesAdd, 'Add, and add notes to them'),
    ]),
    PermArea('Wage payments', [
      (Perm.wagesRecord, 'Record, and add notes to them'),
    ]),
    PermArea('Machinery register', [
      (Perm.machinerySee, 'See'),
      (
        Perm.machineryAdd,
        'Add machines, issue them, record returns and losses, add notes',
      ),
    ]),
    PermArea('Team expenses', [
      (Perm.expensesSee, 'See (rentals and supervisors\' money too)'),
      (Perm.expensesAdd, 'Add expenses and rentals, rename or hide categories'),
      (Perm.expensesRentals, 'Manage rentals (end one, change its rent)'),
      (Perm.expensesMoney, 'Record supervisors\' money'),
    ]),
  ];

  /// The area [perm] is in.
  static PermArea of(Perm perm) =>
      all.firstWhere((a) => a.perms.any((p) => p.$1 == perm));
}

/// [perms] after ticking ([on]) or unticking [perm]: ticking a right ticks
/// its area's See; unticking See unticks the whole area.
Set<Perm> togglePerm(Set<Perm> perms, Perm perm, bool on) {
  final area = PermArea.of(perm);
  final next = {...perms};
  if (on) {
    next.add(perm);
    if (area.see case final see?) next.add(see);
  } else if (perm == area.see) {
    next.removeAll(area.perms.map((p) => p.$1));
  } else {
    next.remove(perm);
  }
  return next;
}
