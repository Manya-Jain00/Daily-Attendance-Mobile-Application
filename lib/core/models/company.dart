import 'geo.dart';
import 'role_names.dart';

/// A firm, as stored in `companies/{companyId}`.
class Company {
  const Company({
    required this.name,
    required this.settings,
    this.ownerPhone = '',
  });

  final String name;

  final CompanySettings settings;

  /// The director who set up the company (`createdBy`). Nobody else can
  /// change or deactivate them, even with director access.
  final String ownerPhone;

  factory Company.fromMap(Map<String, dynamic> data) => Company(
    name: data['name'] is String ? data['name'] as String : '',
    settings: CompanySettings.fromMap(data['settings']),
    ownerPhone: data['createdBy'] is String ? data['createdBy'] as String : '',
  );
}

/// Office rules the director sets in Settings. Times are 24-hour `HH:MM` strings,
/// which also sort correctly as text.
class CompanySettings {
  const CompanySettings({
    required this.officeStart,
    required this.officeEnd,
    required this.lateAfter,
    required this.halfDayBelowHours,
    required this.supervisorEditDays,
    this.office,
    this.officeRadiusM = defaultOfficeRadiusM,
    this.roleNames = RoleNames.defaults,
  });

  /// What every new company starts with.
  static const defaults = CompanySettings(
    officeStart: '09:30',
    officeEnd: '18:30',
    lateAfter: '09:45',
    halfDayBelowHours: 4,
    supervisorEditDays: 7,
  );

  /// Limits of the +/- buttons in Settings.
  static const maxHalfDayHours = 12;
  static const maxSupervisorEditDays = 31;

  /// Entries saved further than this from the office are flagged. GPS inside
  /// buildings can be off by 20-100 m, so it isn't tighter.
  static const defaultOfficeRadiusM = 200;
  static const minOfficeRadiusM = 100;
  static const maxOfficeRadiusM = 2000;

  static final _timePattern = RegExp(r'^([01][0-9]|2[0-3]):[0-5][0-9]$');

  static bool isValidTime(String value) => _timePattern.hasMatch(value);

  final String officeStart;
  final String officeEnd;

  /// Arriving after this time is marked late.
  final String lateAfter;

  /// No longer used: Half-day was removed (2026-11-28) and pay goes by the
  /// hours (Dihadi). Still stored because the security rules require it in
  /// the settings; drop it here and in the rules together.
  final num halfDayBelowHours;

  /// How many past days a supervisor may still correct. Older records are
  /// director-only.
  final int supervisorEditDays;

  /// Where the office is, set by the director. Null until set: then entries
  /// show a map link but no distance.
  final GeoPoint? office;

  /// How far from [office] an entry can be saved before it's flagged.
  final int officeRadiusM;

  /// What this company calls its roles on screen and in the Excel file.
  final RoleNames roleNames;

  /// Whether [location] is too far from the office (false while no office
  /// is set).
  bool isFarFromOffice(GeoPoint location) => isFarFrom(office, location);

  /// Whether [location] is too far from [site] (a team's own site, or the
  /// office). False while [site] is null.
  bool isFarFrom(GeoPoint? site, GeoPoint location) =>
      site != null && site.distanceTo(location) > officeRadiusM;

  /// Reads stored settings, falling back to the default for any field that's
  /// missing or malformed, so a bad record can't crash the app.
  factory CompanySettings.fromMap(Object? raw) {
    final map = raw is Map ? raw : const {};
    String time(String key, String fallback) {
      final value = map[key];
      return value is String && isValidTime(value) ? value : fallback;
    }

    final halfDay = map['halfDayBelowHours'];
    final editDays = map['supervisorEditDays'];
    final radius = map['officeRadiusM'];
    return CompanySettings(
      officeStart: time('officeStart', defaults.officeStart),
      officeEnd: time('officeEnd', defaults.officeEnd),
      lateAfter: time('lateAfter', defaults.lateAfter),
      halfDayBelowHours: halfDay is num ? halfDay : defaults.halfDayBelowHours,
      supervisorEditDays: editDays is int
          ? editDays
          : defaults.supervisorEditDays,
      office: GeoPoint.fromMap(map['office']),
      officeRadiusM:
          radius is int &&
              radius >= minOfficeRadiusM &&
              radius <= maxOfficeRadiusM
          ? radius
          : defaultOfficeRadiusM,
      roleNames: RoleNames.fromMap(map['roleNames']),
    );
  }

  Map<String, Object> toMap() => {
    'officeStart': officeStart,
    'officeEnd': officeEnd,
    'lateAfter': lateAfter,
    'halfDayBelowHours': halfDayBelowHours,
    'supervisorEditDays': supervisorEditDays,
    if (office case final o?) 'office': o.toMap(),
    'officeRadiusM': officeRadiusM,
    if (!roleNames.allDefault) 'roleNames': roleNames.toMap(),
  };

  CompanySettings copyWith({
    String? officeStart,
    String? officeEnd,
    String? lateAfter,
    num? halfDayBelowHours,
    int? supervisorEditDays,
    int? officeRadiusM,
    RoleNames? roleNames,
  }) => CompanySettings(
    officeStart: officeStart ?? this.officeStart,
    officeEnd: officeEnd ?? this.officeEnd,
    lateAfter: lateAfter ?? this.lateAfter,
    halfDayBelowHours: halfDayBelowHours ?? this.halfDayBelowHours,
    supervisorEditDays: supervisorEditDays ?? this.supervisorEditDays,
    office: office,
    officeRadiusM: officeRadiusM ?? this.officeRadiusM,
    roleNames: roleNames ?? this.roleNames,
  );

  /// The same settings with the office at [office] (null clears it).
  CompanySettings withOffice(GeoPoint? office) => CompanySettings(
    officeStart: officeStart,
    officeEnd: officeEnd,
    lateAfter: lateAfter,
    halfDayBelowHours: halfDayBelowHours,
    supervisorEditDays: supervisorEditDays,
    office: office,
    officeRadiusM: officeRadiusM,
    roleNames: roleNames,
  );

  @override
  bool operator ==(Object other) =>
      other is CompanySettings &&
      other.officeStart == officeStart &&
      other.officeEnd == officeEnd &&
      other.lateAfter == lateAfter &&
      other.halfDayBelowHours == halfDayBelowHours &&
      other.supervisorEditDays == supervisorEditDays &&
      other.office == office &&
      other.officeRadiusM == officeRadiusM &&
      other.roleNames == roleNames;

  @override
  int get hashCode => Object.hash(
    officeStart,
    officeEnd,
    lateAfter,
    halfDayBelowHours,
    supervisorEditDays,
    office,
    officeRadiusM,
    roleNames,
  );
}

/// A team, as stored in `companies/{companyId}/teams/{teamId}`.
///
/// Which supervisors look after a team is stored on each supervisor (`teamIds` in
/// their profile), not here, so the two can never disagree.
class Team {
  const Team({required this.id, required this.name, this.location});

  final String id;
  final String name;

  /// Where this team works (its office or site), set by the director. Null
  /// when it works at the company's main office ([CompanySettings.office]).
  final GeoPoint? location;

  /// Where this team's entries are measured from: its own site, or else the
  /// main office. Null when neither is set.
  GeoPoint? siteOr(CompanySettings settings) => location ?? settings.office;

  factory Team.fromMap(String id, Map<String, dynamic> data) => Team(
    id: id,
    name: data['name'] is String ? data['name'] as String : '',
    location: GeoPoint.fromMap(data['location']),
  );
}
