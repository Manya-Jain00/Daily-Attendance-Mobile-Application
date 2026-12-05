import 'app_user.dart';
import 'attendance.dart';
import 'company.dart';
import 'day.dart';
import 'geo.dart';

/// A supervisor's own attendance for one day (Phase 11), as stored in
/// `companies/{companyId}/supervisorDays/{phone}_{yyyy-MM-dd}`.
///
/// Record keeping only: supervisors are paid differently, so this has no
/// Dihadi or pay and stays out of the workers' Reports and Excel file. The
/// supervisor marks it for today only; director access corrects any day.
class SupervisorDay {
  const SupervisorDay({
    required this.phone,
    required this.name,
    required this.date,
    required this.entry,
    this.inPlace,
    this.outPlace,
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
    );
  }

  /// Newest day first, then by name.
  static int newestFirst(SupervisorDay a, SupervisorDay b) {
    if (a.date != b.date) return a.date > b.date ? -1 : 1;
    return a.name.toLowerCase().compareTo(b.name.toLowerCase());
  }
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
