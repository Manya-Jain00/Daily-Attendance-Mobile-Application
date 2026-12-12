import 'company.dart';
import 'day.dart';
import 'geo.dart';

/// How someone's day is recorded.
enum AttendanceStatus {
  present('Present', 'P'),
  absent('Absent', 'A');

  const AttendanceStatus(this.label, this.letter);

  final String label;

  /// Short form, as on a paper register.
  final String letter;

  /// Present has in/out times; absent doesn't. (Pay goes by the hours, so a
  /// short day is still present.)
  bool get worked => this == present;

  static AttendanceStatus? tryParse(Object? value) => switch (value) {
    'present' => present,
    'absent' => absent,
    // Entries saved before Half-day and Leave were removed (2026-11-28).
    'halfDay' => present,
    'leave' => absent,
    _ => null,
  };
}

/// `HH:MM` (24-hour) to minutes after midnight; null if it isn't a time.
int? minutesOf(String? time) {
  if (time == null || !CompanySettings.isValidTime(time)) return null;
  return int.parse(time.substring(0, 2)) * 60 + int.parse(time.substring(3));
}

/// Lunch, 1 PM to 2 PM (minutes after midnight). Not counted as work.
const lunchStart = 13 * 60;
const lunchEnd = 14 * 60;

/// Minutes worked from [start] to [end] (minutes after midnight); null
/// unless [end] is after [start]. The lunch hour comes off only when all of
/// it falls between them: 9 AM to 6 PM is 8 hours. Someone who comes or
/// leaves during lunch has no lunch taken off: 9 AM to 1:30 PM is 4 h 30 m.
int? workedMinutes(int? start, int? end) {
  if (start == null || end == null || end <= start) return null;
  final hadLunch = start <= lunchStart && end >= lunchEnd;
  return end - start - (hadLunch ? lunchEnd - lunchStart : 0);
}

/// Minutes after midnight to `HH:MM`.
String timeOf(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

/// `HH:MM` to "9:30 AM".
String displayTime(String time) {
  final minutes = minutesOf(time);
  if (minutes == null) return time;
  final h = minutes ~/ 60;
  final m = (minutes % 60).toString().padLeft(2, '0');
  final hour12 = h % 12 == 0 ? 12 : h % 12;
  return '$hour12:$m ${h < 12 ? 'AM' : 'PM'}';
}

/// 495 to "8 h 15 m".
String displayDuration(int minutes) {
  final h = minutes ~/ 60;
  final m = minutes % 60;
  if (h == 0) return '$m m';
  return m == 0 ? '$h h' : '$h h $m m';
}

/// Who saved an entry, when, and where their phone was. Kept on each entry,
/// so the director can see when every person was marked, not just when the
/// sheet was last saved.
class EntryStamp {
  const EntryStamp({
    required this.byPhone,
    this.byName = '',
    this.at,
    this.location,
  });

  /// Mobile number of whoever marked it.
  final String byPhone;

  /// Their name when they marked it (supervisors can't read each other's
  /// profiles, so it's kept here).
  final String byName;

  /// Server time it was saved. Null for a moment while the save is on its
  /// way.
  final DateTime? at;

  /// Where the phone was. Always there for a supervisor's entries; the
  /// director's corrections don't need one.
  final EntryLocation? location;

  static EntryStamp? fromMap(Map raw) {
    final by = raw['markedBy'];
    if (by is! String || by.isEmpty) return null;
    final at = raw['markedAt'];
    final name = raw['markedByName'];
    return EntryStamp(
      byPhone: by,
      byName: name is String ? name : '',
      at: at is DateTime ? at : null,
      location: EntryLocation.fromMap(raw['location']),
    );
  }
}

/// One employee's day in one team.
class AttendanceEntry {
  const AttendanceEntry._({
    required this.status,
    this.inTime,
    this.outTime,
    this.minutes,
    this.late = false,
    this.guest = false,
    this.forHours = false,
    this.workingIn,
    this.stamp,
  });

  /// Works out hours and the late flag from the times. Absent has no times.
  factory AttendanceEntry.mark(
    AttendanceStatus status, {
    String? inTime,
    String? outTime,
    required CompanySettings settings,
    bool guest = false,
    bool forHours = false,
  }) {
    forHours = guest && forHours;
    if (!status.worked) {
      return AttendanceEntry._(
        status: status,
        guest: guest,
        forHours: forHours,
      );
    }
    final start = minutesOf(inTime);
    final end = minutesOf(outTime);
    return AttendanceEntry._(
      status: status,
      inTime: start == null ? null : inTime,
      outTime: end == null ? null : outTime,
      minutes: workedMinutes(start, end),
      // Someone borrowed for some hours comes when they're needed: never
      // late.
      late:
          !forHours && start != null && start > minutesOf(settings.lateAfter)!,
      guest: guest,
      forHours: forHours,
    );
  }

  /// Absent from their own team because another team borrowed them for the
  /// day (they're present in [teamId]'s sheet).
  const AttendanceEntry.workingIn(String teamId)
    : this._(status: AttendanceStatus.absent, workingIn: teamId);

  final AttendanceStatus status;

  /// `HH:MM`, only when [status] is present.
  final String? inTime;
  final String? outTime;

  /// Time between in and out less lunch ([workedMinutes]), once both are
  /// known.
  final int? minutes;

  /// Came in after the company's late cutoff.
  final bool late;

  /// Not on this team's monthly list: lent from another team for the day,
  /// or for [forHours].
  final bool guest;

  /// A [guest] borrowed for some hours only (Phase 16): they stay on their
  /// own team's sheet as normal, and each team marks and pays its own part.
  /// Without it a guest is borrowed for the whole day.
  final bool forHours;

  /// Set when absent because they worked in this other team for the day.
  final String? workingIn;

  /// When and where it was saved, and by whom. Null for a new or changed
  /// entry that isn't saved yet: saving stamps it. Not part of [==], so an
  /// unchanged entry compares equal to its saved copy.
  final EntryStamp? stamp;

  /// Same status and times with the hours and late flag worked out again
  /// (e.g. after the director changed the late cutoff).
  AttendanceEntry recalculated(CompanySettings settings) {
    final entry = AttendanceEntry.mark(
      status,
      inTime: inTime,
      outTime: outTime,
      settings: settings,
      guest: guest,
      forHours: forHours,
    );
    return AttendanceEntry._(
      status: entry.status,
      inTime: entry.inTime,
      outTime: entry.outTime,
      minutes: entry.minutes,
      late: entry.late,
      guest: guest,
      forHours: forHours,
      stamp: stamp,
    );
  }

  /// The same entry with [stamp] (used once it's saved).
  AttendanceEntry withStamp(EntryStamp? stamp) => AttendanceEntry._(
    status: status,
    inTime: inTime,
    outTime: outTime,
    minutes: minutes,
    late: late,
    guest: guest,
    forHours: forHours,
    workingIn: workingIn,
    stamp: stamp,
  );

  /// Changes the times (hours and the late flag are worked out again).
  AttendanceEntry withTimes(
    String? inTime,
    String? outTime,
    CompanySettings settings,
  ) => AttendanceEntry.mark(
    status,
    inTime: inTime,
    outTime: outTime,
    settings: settings,
    guest: guest,
    forHours: forHours,
  );

  static AttendanceEntry? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final status = AttendanceStatus.tryParse(raw['status']);
    if (status == null) return null;
    String? text(String key) => raw[key] is String ? raw[key] as String : null;
    final stored = raw['minutes'];
    // Worked out again from the times, so entries saved before lunch was
    // taken off (2026-12-10) follow the rule too.
    final minutes =
        workedMinutes(minutesOf(text('inTime')), minutesOf(text('outTime'))) ??
        (stored is int ? stored : null);
    return AttendanceEntry._(
      status: status,
      inTime: text('inTime'),
      outTime: text('outTime'),
      minutes: minutes,
      late: raw['late'] == true,
      guest: raw['guest'] == true,
      forHours: raw['guest'] == true && raw['forHours'] == true,
      workingIn: text('workingIn'),
      stamp: EntryStamp.fromMap(raw),
    );
  }

  /// The entry itself, without its [stamp] (the repository adds that).
  Map<String, Object> toMap() => {
    'status': status.name,
    'inTime': ?inTime,
    'outTime': ?outTime,
    'minutes': ?minutes,
    if (status.worked) 'late': late,
    if (guest) 'guest': true,
    if (forHours) 'forHours': true,
    'workingIn': ?workingIn,
  };

  @override
  bool operator ==(Object other) =>
      other is AttendanceEntry &&
      other.status == status &&
      other.inTime == inTime &&
      other.outTime == outTime &&
      other.minutes == minutes &&
      other.late == late &&
      other.guest == guest &&
      other.forHours == forHours &&
      other.workingIn == workingIn;

  @override
  int get hashCode => Object.hash(
    status,
    inTime,
    outTime,
    minutes,
    late,
    guest,
    forHours,
    workingIn,
  );

  /// "9:00 AM – 3:00 PM" (or "9:00 AM – --:--" while the out time is
  /// missing).
  String get timesText =>
      '${inTime == null ? '--:--' : displayTime(inTime!)} – '
      '${outTime == null ? '--:--' : displayTime(outTime!)}';
}

/// A team's attendance for one day, as stored in
/// `companies/{companyId}/attendance/{teamId}_{yyyy-MM-dd}`. One document per
/// team per day, so a sheet is saved in one go and "done" is easy to see.
class AttendanceSheet {
  const AttendanceSheet({
    required this.teamId,
    required this.date,
    required this.entries,
    this.markedBy = '',
    this.ownedBy,
    this.ownedByName,
  });

  final String teamId;
  final Day date;

  /// Emp ID -> their day.
  final Map<String, AttendanceEntry> entries;

  /// Number of whoever saved it last.
  final String markedBy;

  /// The supervisor who saved this team's day first (Phase 20). Other
  /// supervisors can only look at it, unless their designation has
  /// [Perm.attendanceOthers]; director access and Custom access with
  /// [Perm.attendanceEdit] change it as before. Null for a sheet only the
  /// director has saved, and for sheets from before Phase 20: the next
  /// supervisor to save becomes its owner.
  final String? ownedBy;

  /// The owner's name as it was when they took the day, so it can be shown
  /// after others have changed every entry. Null on sheets saved before it
  /// was kept.
  final String? ownedByName;

  /// Whether [phone] (a supervisor without [Perm.attendanceOthers]) is kept
  /// out of this sheet.
  bool lockedFor(String phone) => ownedBy != null && ownedBy != phone;

  /// The owner's name: as kept on the sheet, or from an entry they
  /// stamped, or null.
  String? get ownerName {
    if (ownedByName case final name? when name.isNotEmpty) return name;
    for (final e in entries.values) {
      if (e.stamp case final s? when s.byPhone == ownedBy && s.byName != '') {
        return s.byName;
      }
    }
    return null;
  }

  /// Most entries a sheet can hold (the security rules check the same).
  static const maxEntries = 600;

  static String docId(String teamId, Day date) => '${teamId}_${date.key}';

  static AttendanceSheet? fromMap(Map<String, dynamic> data) {
    final teamId = data['teamId'];
    final date = data['date'];
    final entries = data['entries'];
    if (teamId is! String || date is! String || entries is! Map) return null;
    final day = Day.tryParse(date);
    if (day == null) return null;
    return AttendanceSheet(
      teamId: teamId,
      date: day,
      entries: {
        for (final e in entries.entries)
          if (e.key is String)
            e.key as String: ?AttendanceEntry.fromMap(e.value),
      },
      markedBy: data['markedBy'] is String ? data['markedBy'] as String : '',
      ownedBy: data['ownedBy'] is String ? data['ownedBy'] as String : null,
      ownedByName: data['ownedByName'] is String
          ? data['ownedByName'] as String
          : null,
    );
  }
}

/// Why a supervisor can't change a team's day another supervisor saved
/// first (Phase 20).
String lockedText(String? ownerName) =>
    '${ownerName ?? 'Another supervisor'} saved this team\'s attendance for '
    'the day first, so only they can change it.';

/// Every team's sheet for one day, to see who was lent to another team.
class DaySheets {
  DaySheets(Iterable<AttendanceSheet> sheets, this.date)
    : byTeam = {
        for (final s in sheets)
          if (s.date == date) s.teamId: s,
      };

  final Day date;
  final Map<String, AttendanceSheet> byTeam;

  /// The team (other than [teamId]) that borrowed [empId] for the whole day
  /// and marked them as working there, or null. Borrowing for some hours
  /// doesn't count: they stay on their own team's sheet.
  String? lentTo(String empId, String teamId) {
    for (final sheet in byTeam.values) {
      if (sheet.teamId == teamId) continue;
      final entry = sheet.entries[empId];
      if (entry != null &&
          entry.guest &&
          !entry.forHours &&
          entry.status.worked) {
        return sheet.teamId;
      }
    }
    return null;
  }

  /// Where else [empId] is marked present today, other than [teamId]: each
  /// other team's entry, earliest first. Used for "Also in Team B 4:00 PM –
  /// 7:00 PM" and to stop times overlapping.
  List<(String teamId, AttendanceEntry entry)> alsoIn(
    String empId,
    String teamId,
  ) {
    final parts = <(String, AttendanceEntry)>[
      for (final sheet in byTeam.values)
        if (sheet.teamId != teamId)
          if (sheet.entries[empId] case final entry?
              when entry.status.worked && entry.workingIn == null)
            (sheet.teamId, entry),
    ];
    parts.sort(
      (a, b) =>
          (minutesOf(a.$2.inTime) ?? 0).compareTo(minutesOf(b.$2.inTime) ?? 0),
    );
    return parts;
  }
}

/// The first of [others] whose times overlap [entry]'s, or null. Only
/// present entries with an in time are checked. While an out time is
/// missing, that entry is just its in time: the in time can't fall inside
/// the other one.
(String teamId, AttendanceEntry entry)? clashOf(
  AttendanceEntry entry,
  Iterable<(String teamId, AttendanceEntry entry)> others,
) {
  final start = minutesOf(entry.inTime);
  if (!entry.status.worked || start == null) return null;
  final end = minutesOf(entry.outTime);
  for (final other in others) {
    final o = other.$2;
    final oStart = minutesOf(o.inTime);
    if (!o.status.worked || oStart == null) continue;
    final oEnd = minutesOf(o.outTime);
    final bool overlaps;
    if (end != null && oEnd != null) {
      overlaps = start < oEnd && oStart < end;
    } else if (end != null) {
      overlaps = oStart >= start && oStart < end;
    } else if (oEnd != null) {
      overlaps = start >= oStart && start < oEnd;
    } else {
      overlaps = start == oStart;
    }
    if (overlaps) return other;
  }
  return null;
}

/// How far a team's sheet for a day has got.
class SheetProgress {
  const SheetProgress({required this.marked, required this.total});

  final int marked;
  final int total;

  /// Everyone on the sheet has a status. (An empty team has nothing to do.)
  bool get done => marked >= total;

  int get pending => total - marked;
}
