import 'app_user.dart';
import 'attendance.dart';
import 'company.dart';
import 'day.dart';
import 'geo.dart';

/// A supervisor's own attendance for one day (Phase 11), as stored in
/// `companies/{companyId}/supervisorDays/{phone}_{yyyy-MM-dd}`.
///
/// Record keeping only: supervisors are paid differently, so this has no
/// Dihadi or pay and stays out of the workers' Reports and Excel file (the
/// hours have an Excel file of their own). The
/// supervisor marks it for today only; director access corrects any day.
class SupervisorDay {
  const SupervisorDay({
    required this.phone,
    required this.name,
    required this.date,
    required this.entry,
    this.inPlace,
    this.outPlace,
    this.visits = const [],
    this.places = const {},
  });

  /// The supervisor's mobile number (E.164).
  final String phone;

  /// Their name when it was saved, so it still shows if they're deleted.
  final String name;
  final Day date;

  /// Present (with in and out times) or Absent, stamped with who saved it,
  /// when and where (the last save). Never a guest or lent entry.
  final AttendanceEntry entry;

  /// Where the phone was when the supervisor marked their in time, and when.
  /// Kept when they later set the out time. Null when Absent, for a day the
  /// director filled in, and for entries from before in and out places were
  /// kept.
  final Place? inPlace;

  /// Where the phone was when they set their out time, and when.
  final Place? outPlace;

  /// One visit per team the supervisor went to (Phase 15), by in time.
  /// Empty for Absent, for a supervisor with no team (one plain in and
  /// out, as in Phase 11), and for days saved before visits.
  final List<Visit> visits;

  /// Where the phone was at each visit's in and out, by place id
  /// ([Visit.inPlaceId]). Never changed once saved.
  final Map<String, Place> places;

  /// The visit still open (no out time yet), if any. Only ever the last.
  Visit? get openVisit => visits.where((v) => v.open).lastOrNull;

  /// Time at sites: every closed visit's minutes added up.
  int get visitMinutes => visits.fold(0, (sum, v) => sum + (v.minutes ?? 0));

  /// The day's hours: the time at sites, or in to out on a day without
  /// visits. Null when not known (Absent, or no out time yet).
  int? get minutesWorked {
    if (!entry.status.worked) return null;
    if (visits.isEmpty) return supervisorMinutes(entry);
    return visitMinutes == 0 ? null : visitMinutes;
  }

  Place? placeOf(String? id) => id == null ? null : places[id];

  static String docId(String phone, Day date) => '${phone}_${date.key}';

  static SupervisorDay? fromMap(Map<String, dynamic> data) {
    final phone = data['phone'];
    final date = data['date'];
    if (phone is! String || date is! String) return null;
    final day = Day.tryParse(date);
    final entry = AttendanceEntry.fromMap(data['entry']);
    if (day == null || entry == null) return null;
    final name = data['name'];
    return SupervisorDay(
      phone: phone,
      name: name is String ? name : '',
      date: day,
      entry: entry,
      inPlace: Place.fromMap(data['inAt'], data['inLocation']),
      outPlace: Place.fromMap(data['outAt'], data['outLocation']),
      visits: Visit.listFrom(data['visits']),
      places: {
        if (data['places'] case final Map raw)
          for (final e in raw.entries)
            if (e.key is String && e.value is Map)
              e.key as String: ?Place.fromMap(
                e.value['at'],
                e.value['location'],
              ),
      },
    );
  }

  /// Newest day first, then by name.
  static int newestFirst(SupervisorDay a, SupervisorDay b) {
    if (a.date != b.date) return a.date > b.date ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
}

/// One stop in a supervisor's day (Phase 15): the team (site) they went
/// to, when they came and left, and where their phone was each time.
class Visit {
  const Visit({
    required this.teamId,
    required this.teamName,
    required this.inTime,
    this.outTime,
    this.inPlaceId,
    this.outPlaceId,
  });

  final String teamId;

  /// The team's name when it was saved, so it still shows if the team is
  /// renamed or deleted.
  final String teamName;

  /// `HH:MM`.
  final String inTime;

  /// `HH:MM`, or null while they are still there.
  final String? outTime;

  /// Ids in [SupervisorDay.places]: where the phone was when they marked in
  /// (or out). Null for a time the director entered, and for an out time
  /// set by marking In at the next team.
  final String? inPlaceId;
  final String? outPlaceId;

  /// Most visits in a day (the security rules check the same).
  static const maxPerDay = 12;

  bool get open => outTime == null;

  /// Time at the site, in to out. Supervisors have no fixed lunch time, so
  /// none is taken off.
  int? get minutes {
    final start = minutesOf(inTime);
    final end = minutesOf(outTime);
    if (start == null || end == null || end <= start) return null;
    return end - start;
  }

  Visit copyWith({
    String? inTime,
    String? Function()? outTime,
    String? Function()? inPlaceId,
    String? Function()? outPlaceId,
  }) => Visit(
    teamId: teamId,
    teamName: teamName,
    inTime: inTime ?? this.inTime,
    outTime: outTime == null ? this.outTime : outTime(),
    inPlaceId: inPlaceId == null ? this.inPlaceId : inPlaceId(),
    outPlaceId: outPlaceId == null ? this.outPlaceId : outPlaceId(),
  );

  Map<String, Object> toMap() => {
    'teamId': teamId,
    'teamName': teamName.trim().isEmpty ? teamId : teamName.trim(),
    'inTime': inTime,
    'outTime': ?outTime,
    'inPlace': ?inPlaceId,
    'outPlace': ?outPlaceId,
  };

  static Visit? fromMap(Object? raw) {
    if (raw is! Map) return null;
    final teamId = raw['teamId'];
    final inTime = raw['inTime'];
    if (teamId is! String || inTime is! String) return null;
    if (minutesOf(inTime) == null) return null;
    String? text(String key) => raw[key] is String ? raw[key] as String : null;
    return Visit(
      teamId: teamId,
      teamName: text('teamName') ?? '',
      inTime: inTime,
      outTime: minutesOf(text('outTime')) == null ? null : text('outTime'),
      inPlaceId: text('inPlace'),
      outPlaceId: text('outPlace'),
    );
  }

  static List<Visit> listFrom(Object? raw) {
    if (raw is! List) return const [];
    return sortedVisits(raw.map(Visit.fromMap).nonNulls);
  }

  @override
  bool operator ==(Object other) =>
      other is Visit &&
      other.teamId == teamId &&
      other.teamName == teamName &&
      other.inTime == inTime &&
      other.outTime == outTime &&
      other.inPlaceId == inPlaceId &&
      other.outPlaceId == outPlaceId;

  @override
  int get hashCode =>
      Object.hash(teamId, teamName, inTime, outTime, inPlaceId, outPlaceId);
}

/// A supervisor's time from in to out on a one-entry day. Unlike workers'
/// hours, no lunch is taken off: supervisors have no fixed lunch time
/// (director, 2026-12-11). Null until both times are known.
int? supervisorMinutes(AttendanceEntry entry) {
  final start = minutesOf(entry.inTime);
  final end = minutesOf(entry.outTime);
  if (start == null || end == null || end <= start) return null;
  return end - start;
}

/// [visits] by in time.
List<Visit> sortedVisits(Iterable<Visit> visits) =>
    [...visits]
      ..sort((a, b) => minutesOf(a.inTime)!.compareTo(minutesOf(b.inTime)!));

/// "9:00 AM – 12:00 PM", or "9:00 AM – not out yet" while still open.
String visitTimesText(Visit v) =>
    '${displayTime(v.inTime)} – '
    '${v.outTime == null ? 'not out yet' : displayTime(v.outTime!)}';

/// Why [visits] can't all be kept, or null when they can: each visit's out
/// time is after its in time, they don't overlap, and only the last one
/// may still be open.
String? visitsProblem(List<Visit> visits) {
  final sorted = sortedVisits(visits);
  for (var i = 0; i < sorted.length; i++) {
    final v = sorted[i];
    final start = minutesOf(v.inTime)!;
    final end = minutesOf(v.outTime);
    if (end != null && end <= start) {
      return '${v.teamName}: the out time must be after the in time.';
    }
    if (i + 1 < sorted.length) {
      final next = sorted[i + 1];
      final nextStart = minutesOf(next.inTime)!;
      if (end == null) {
        return '${v.teamName} (${displayTime(v.inTime)}) has no out time, '
            'but ${next.teamName} starts after it. Give it an out time.';
      }
      if (nextStart < end) {
        return '${v.teamName} (${visitTimesText(v)}) overlaps '
            '${next.teamName} (${visitTimesText(next)}).';
      }
    }
  }
  if (sorted.length > Visit.maxPerDay) {
    return 'At most ${Visit.maxPerDay} visits in a day.';
  }
  return null;
}

/// The day's entry as kept alongside its visits: Present, in at the first
/// visit, out at the last once every visit is closed. Older app versions
/// (and anything else that reads one in and out) show this.
AttendanceEntry entryOfVisits(List<Visit> visits, CompanySettings settings) {
  final sorted = sortedVisits(visits);
  final last = sorted.lastOrNull;
  return AttendanceEntry.mark(
    AttendanceStatus.present,
    inTime: sorted.firstOrNull?.inTime,
    outTime: last?.outTime,
    settings: settings,
  );
}

/// Where a supervisor's entry is measured from: the nearest of their teams'
/// sites (a team without its own uses the main office). Null for a
/// supervisor with no team (or no longer a supervisor): there's no fixed
/// place they're meant to be, so their location and Map are shown without
/// a distance (director, 2026-12-05). Also null when none of their teams
/// has a site and no office is set.
({GeoPoint site, bool own})? nearestSiteOf(
  AppUser? supervisor,
  List<Team> teams,
  CompanySettings settings,
  GeoPoint? point,
) {
  final candidates = <({GeoPoint site, bool own})>[
    for (final t in teams)
      if (supervisor?.teamIds.contains(t.id) ?? false)
        if (t.siteOr(settings) case final site?)
          (site: site, own: t.location != null),
  ];
  if (candidates.isEmpty) return null;
  if (point == null) return candidates.first;
  candidates.sort(
    (a, b) => a.site.distanceTo(point).compareTo(b.site.distanceTo(point)),
  );
  return candidates.first;
}

/// Where a phone was at a moment (a supervisor's in or out mark).
class Place {
  const Place({required this.location, this.at});

  final EntryLocation location;

  /// Server time it was saved. Null for a moment while the save is on its
  /// way.
  final DateTime? at;

  static Place? fromMap(Object? at, Object? location) {
    final where = EntryLocation.fromMap(location);
    if (where == null) return null;
    return Place(location: where, at: at is DateTime ? at : null);
  }
}
