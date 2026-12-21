import 'advance.dart';
import 'attendance.dart';
import 'day.dart';
import 'day_value.dart';
import 'employee.dart';
import 'month.dart';
import 'overview.dart';
import 'roster.dart';

/// The dates a report covers, both included.
class ReportPeriod {
  ReportPeriod(this.from, this.to) : assert(!(to < from));

  /// A whole calendar month.
  factory ReportPeriod.month(Month month) => ReportPeriod(
    Day(month.year, month.month, 1),
    Day(month.next.year, month.next.month, 1).previous,
  );

  final Day from;
  final Day to;

  /// The month, when the period is exactly one whole month.
  Month? get month {
    final m = from.monthOf;
    final whole = ReportPeriod.month(m);
    return whole.from == from && whole.to == to ? m : null;
  }

  int get days => to.daysSince(from) + 1;

  /// Every month the period touches, oldest first.
  List<Month> get months => [
    for (var m = from.monthOf; !(m > to.monthOf); m = m.next) m,
  ];

  /// "November 2026", or "1 Nov 2026 – 15 Nov 2026".
  String get label =>
      month?.label ??
      (from == to ? shortDate(from) : '${shortDate(from)} – ${shortDate(to)}');

  /// For file names: `2026-11` or `2026-11-01_2026-11-15`.
  String get key => month?.key ?? '${from.key}_${to.key}';

  bool contains(Day day) => !(day < from) && !(day > to);

  @override
  bool operator ==(Object other) =>
      other is ReportPeriod && other.from == from && other.to == to;

  @override
  int get hashCode => Object.hash(from, to);
}

/// "1 Nov 2026".
String shortDate(Day d) =>
    '${d.day} ${d.monthOf.name.substring(0, 3)} ${d.year}';

/// "16-10-2026", as on the firm's sheets.
String sheetDate(Day d) =>
    '${d.day.toString().padLeft(2, '0')}-'
    '${d.month.toString().padLeft(2, '0')}-${d.year}';

/// "08:20" (hours and minutes worked), as on the firm's sheets.
String hoursAndMinutes(int minutes) =>
    '${(minutes ~/ 60).toString().padLeft(2, '0')}:'
    '${(minutes % 60).toString().padLeft(2, '0')}';

/// [name] without the characters a file name can't have.
String safeFileName(String name) =>
    name.replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]'), ' ').trim();

/// One day of an employee's report.
class ReportDay {
  ReportDay(this.day);

  final EmployeeDay day;

  Day get date => day.date;
  AttendanceStatus get status => day.status;
  bool get late => day.late;

  /// Hours worked, as far as both times are known.
  int get minutes => day.minutes;

  /// Worked, but an in or out time is missing, so the hours are short.
  bool get timeMissing =>
      day.entries.any((e) => e.entry.status.worked && e.entry.minutes == null);

  /// Earliest in-time and latest out-time across teams (`HH:MM`).
  String? get inTime => _pick([
    for (final e in day.entries) ?e.entry.inTime,
  ], (a, b) => a.compareTo(b) < 0);
  String? get outTime => _pick([
    for (final e in day.entries) ?e.entry.outTime,
  ], (a, b) => a.compareTo(b) > 0);

  /// Share of a day's pay the hours earn (absent earns nothing). Each
  /// team's part is worked out on its own and added up (Phase 16: each team
  /// pays its own part), so 9–3 in Team A and 4–7 in Team B is 0.625 +
  /// 0.375.
  double get dihadi => day.entries.fold(0, (sum, e) => sum + dihadiOf(e));

  /// What one team's part of the day earns.
  static double dihadiOf(TeamEntry part) =>
      part.entry.status.worked ? dayValue(part.entry.minutes ?? 0) : 0;

  /// Marked by more than one team that day.
  bool get split => day.entries.length > 1;

  static String? _pick(List<String> times, bool Function(String, String) wins) {
    String? best;
    for (final t in times) {
      if (best == null || wins(t, best)) best = t;
    }
    return best;
  }
}

/// One employee over the period.
class ReportRow {
  ReportRow({
    required this.employee,
    required this.teamIds,
    required List<EmployeeDay> days,
    this.rate,
    List<Advance> advances = const [],
    this.listTeamIds = const {},
    this.elsewhere = const {},
    this.onList = true,
    this.advancesInTeam,
    this.advanceElsewhere = 0,
  }) : advances = [...advances]..sort((a, b) => a.date.compareTo(b.date)),
       summary = HistorySummary(days),
       days = [for (final d in days.reversed) ReportDay(d)]
         ..sort((a, b) => a.date.compareTo(b.date));

  final Employee employee;

  /// Teams whose list they were on, then any other team that marked them
  /// (e.g. lent for a day).
  final List<String> teamIds;

  /// The teams in [teamIds] whose list they were on.
  final Set<String> listTeamIds;

  /// In one team's report ([AttendanceReport.forTeam]): the dates only
  /// other teams marked them on, which are left out of it.
  final Set<Day> elsewhere;

  /// In one team's report: on that team's list, not just lent to it.
  final bool onList;

  /// In one team's report: the team whose report their advances come off
  /// in, when it's another one.
  final String? advancesInTeam;

  /// The advances (₹) that come off in [advancesInTeam]'s report.
  final double advanceElsewhere;

  /// Whether a date nobody marked shows as "Not marked".
  bool showsUnmarked(Day date) => onList && !elsewhere.contains(date);

  final HistorySummary summary;

  /// Days any team marked them, oldest first.
  final List<ReportDay> days;

  int get daysRecorded => days.length;

  /// Sum of each day's share of pay.
  double get dihadi => days.fold(0, (sum, d) => sum + d.dihadi);

  /// Dihadi earned in each team, for teams that marked them (in [teamIds]
  /// order). Two or more when they worked in more than one team.
  Map<String, double> get dihadiByTeam {
    final byTeam = <String, double>{};
    for (final d in days) {
      for (final part in d.day.entries) {
        byTeam[part.teamId] =
            (byTeam[part.teamId] ?? 0) + ReportDay.dihadiOf(part);
      }
    }
    return {
      for (final t in teamIds)
        if (byTeam.containsKey(t)) t: byTeam[t]!,
      for (final e in byTeam.entries)
        if (!teamIds.contains(e.key)) e.key: e.value,
    };
  }

  /// Days worked with an in or out time missing.
  int get timesMissing => days.where((d) => d.timeMissing).length;

  /// What 1 Dihadi pays them (₹), or null if the director hasn't set it.
  final double? rate;

  /// Dihadi × rate, rounded to the paisa; null without a rate.
  double? get pay => rate == null ? null : roundMoney(dihadi * rate!);

  /// Advances given to them on the period's dates, oldest first.
  final List<Advance> advances;

  /// The advances added up (₹).
  double get advance => roundMoney(advances.fold(0, (s, a) => s + a.amount));

  /// What is still to be paid: pay − advances. Null without a rate. Below
  /// zero when they were given more than they earned.
  double? get balance => pay == null ? null : roundMoney(pay! - advance);
}

/// Rounds to 2 decimal places (paise).
double roundMoney(double value) => (value * 100).roundToDouble() / 100;

/// Every employee's attendance, Dihadi and (with [rates]) pay over a
/// [period].
///
/// Lists everyone a team marked in the period, and every active employee on
/// a team's list in one of its months even if nothing was marked (so nobody
/// is missed).
class AttendanceReport {
  factory AttendanceReport({
    required ReportPeriod period,
    required Iterable<Employee> employees,
    required Iterable<Roster> rosters,
    required Iterable<String> teamIds,
    required Iterable<AttendanceSheet> sheets,
    Map<String, double> rates = const {},
    Iterable<Advance> advances = const [],
  }) {
    final inPeriod = [
      for (final s in sheets)
        if (period.contains(s.date)) s,
    ];
    final byId = {for (final e in employees) e.empId: e};

    // Emp ID -> teams, in order: list teams first, then teams that marked them.
    final teamsOf = <String, Set<String>>{};
    final listsOf = <String, Set<String>>{};
    for (final month in period.months) {
      for (final teamId in teamIds) {
        for (final empId in EffectiveRoster.of(rosters, teamId, month).empIds) {
          if (byId[empId]?.active ?? false) {
            (teamsOf[empId] ??= <String>{}).add(teamId);
            (listsOf[empId] ??= <String>{}).add(teamId);
          }
        }
      }
    }
    final sorted = [...inPeriod]..sort((a, b) => a.date.compareTo(b.date));
    for (final sheet in sorted) {
      sheet.entries.forEach((empId, entry) {
        if (entry.workingIn != null) return;
        (teamsOf[empId] ??= <String>{}).add(sheet.teamId);
      });
    }

    final advancesOf = <String, List<Advance>>{};
    for (final a in advances) {
      if (period.contains(a.date)) (advancesOf[a.empId] ??= []).add(a);
    }

    final rows = [
      for (final MapEntry(key: empId, value: teams) in teamsOf.entries)
        ReportRow(
          // Deleted employees keep their record, but a bad one shouldn't
          // drop a day.
          employee: byId[empId] ?? Employee(empId: empId, name: '(Unknown)'),
          teamIds: teams.toList(),
          days: historyOf(empId, inPeriod),
          rate: rates[empId],
          advances: advancesOf[empId] ?? const [],
          listTeamIds: listsOf[empId] ?? const {},
        ),
    ]..sort((a, b) => Employee.compareByEmpId(a.employee, b.employee));
    final listed = {for (final r in rows) r.employee.empId};
    return AttendanceReport._(
      period,
      rows,
      [
        for (final MapEntry(key: empId, value: list) in advancesOf.entries)
          if (!listed.contains(empId)) ...list,
      ],
      noTeamRows: [
        for (final empId in {
          for (final e in employees)
            if (e.active) e.empId,
          ...advancesOf.keys,
        })
          if (!listed.contains(empId))
            ReportRow(
              employee:
                  byId[empId] ??
                  Employee(
                    empId: empId,
                    name: advancesOf[empId]!.first.empName,
                  ),
              teamIds: const [],
              days: const [],
              rate: rates[empId],
              advances: advancesOf[empId] ?? const [],
              onList: false,
            ),
      ]..sort((a, b) => Employee.compareByEmpId(a.employee, b.employee)),
    );
  }

  AttendanceReport._(
    this.period,
    this.rows,
    this.advancesLeftOut, {
    this.teamName,
    this.noTeamRows = const [],
    this.isNoTeam = false,
  });

  /// Only what [teamId] marked: its part of each day, and its Dihadi and
  /// pay. A date someone worked in another team is left out here and is in
  /// that team's report, so the teams' reports add up to this one.
  ///
  /// Someone on the team's list who only worked in other teams is left out.
  /// An advance isn't given for a team, so it comes off in one team's report
  /// only: the first of their teams (list teams first) that marked them, as
  /// in the Excel summary.
  AttendanceReport forTeam(String teamId, String teamName) {
    final teamRows = <ReportRow>[];
    for (final row in rows) {
      if (!row.teamIds.contains(teamId)) continue;
      final days = <EmployeeDay>[];
      final elsewhere = <Day>{};
      for (final d in row.days.reversed) {
        final mine = [
          for (final e in d.day.entries)
            if (e.teamId == teamId) e,
        ];
        if (mine.isEmpty) {
          elsewhere.add(d.date);
        } else {
          days.add(EmployeeDay(d.date, mine));
        }
      }
      if (days.isEmpty && elsewhere.isNotEmpty) continue;
      final home = row.dihadiByTeam.keys.firstOrNull ?? row.teamIds.first;
      teamRows.add(
        ReportRow(
          employee: row.employee,
          teamIds: [teamId],
          days: days,
          rate: row.rate,
          advances: home == teamId ? row.advances : const [],
          listTeamIds: row.listTeamIds.intersection({teamId}),
          elsewhere: elsewhere,
          onList: row.listTeamIds.contains(teamId),
          advancesInTeam: home == teamId || row.advances.isEmpty ? null : home,
          advanceElsewhere: home == teamId ? 0 : row.advance,
        ),
      );
    }
    return AttendanceReport._(period, teamRows, const [], teamName: teamName);
  }

  /// People in no team in the period: active employees on no team's list
  /// and never marked, and anyone else like that who was given an advance.
  final List<ReportRow> noTeamRows;

  /// The report of the [noTeamRows]: no attendance, only their advances.
  /// With [advancesOnly], just those who had one.
  AttendanceReport noTeam({bool advancesOnly = false}) => AttendanceReport._(
    period,
    [
      for (final r in noTeamRows)
        if (!advancesOnly || r.advances.isNotEmpty) r,
    ],
    const [],
    teamName: 'No team',
    isNoTeam: true,
  );

  /// Whether this is the report of people in no team ([noTeam]).
  final bool isNoTeam;

  /// The team's name, when this is one team's report ([forTeam]), or "No
  /// team" ([noTeam]).
  final String? teamName;

  final ReportPeriod period;

  /// Sorted by Emp ID.
  final List<ReportRow> rows;

  double get dihadi => rows.fold(0, (sum, r) => sum + r.dihadi);

  /// Everyone's pay added up (people without a rate count as 0).
  double get pay => roundMoney(rows.fold(0, (sum, r) => sum + (r.pay ?? 0)));

  /// Everyone's advances added up.
  double get advance => roundMoney(rows.fold(0, (sum, r) => sum + r.advance));

  /// Everyone's pay less their advances (people without a rate count as 0
  /// pay, so their advances still come off).
  double get balance => roundMoney(pay - advance);

  /// Whether anyone in the report was given an advance.
  bool get hasAdvances => rows.any((r) => r.advances.isNotEmpty);

  /// Advances in the period for people who aren't in the report (on no
  /// team's list and never marked), so they can be pointed out.
  final List<Advance> advancesLeftOut;

  /// People with no daily rate set.
  List<ReportRow> get withoutRate => [
    for (final r in rows)
      if (r.rate == null) r,
  ];

  /// `attendance-2026-11.xlsx`, or `attendance-2026-11-Team A.xlsx` for one
  /// team.
  String get fileName {
    final team = teamName == null ? null : safeFileName(teamName!);
    return 'attendance-${period.key}'
        '${team == null || team.isEmpty ? '' : '-$team'}.xlsx';
  }
}
