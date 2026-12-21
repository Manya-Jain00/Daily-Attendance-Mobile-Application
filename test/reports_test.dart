import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:daily_attendance/core/export/attendance_workbook.dart';
import 'package:daily_attendance/core/export/xlsx.dart';
import 'package:daily_attendance/core/models/advance.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/day_value.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/features/director/delete_company_page.dart';
import 'package:daily_attendance/features/director/reports_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

/// The files inside an `.xlsx`, as text.
Map<String, String> unzip(Uint8List bytes) => {
  for (final f in ZipDecoder().decodeBytes(bytes))
    f.name: utf8.decode(f.content),
};

void main() {
  group('Dihadi (day value)', () {
    test("matches the firm's table for whole hours", () {
      const table = {
        0: 0.0,
        1: 0.125,
        2: 0.25,
        3: 0.375,
        4: 0.5,
        5: 0.625,
        6: 0.75,
        7: 0.875,
        8: 1.0,
        9: 1.125,
        10: 1.25,
        11: 1.5,
        12: 1.625,
        13: 1.75,
        14: 2.0,
      };
      table.forEach((hours, value) {
        expect(dayValue(hours * 60), value, reason: '$hours h');
      });
    });

    test('a half hour adds 0.0625', () {
      expect(dayValue(30), 0.0625);
      expect(dayValue(8 * 60 + 30), 1.0625);
      expect(dayValue(9 * 60 + 30), 1.1875);
      expect(dayValue(3 * 60 + 30), 0.4375);
    });

    test('rounds to the nearest half hour', () {
      expect(dayValue(8 * 60 + 14), 1.0); // 8 h
      expect(dayValue(8 * 60 + 15), 1.0625); // 8 h 30 m
      expect(dayValue(8 * 60 + 44), 1.0625); // 8 h 30 m
      expect(dayValue(8 * 60 + 45), 1.125); // 9 h
      expect(dayValue(14), 0);
    });

    test('past 14 hours, 1/8 a day per hour', () {
      expect(dayValue(15 * 60), 2.125);
      expect(dayValue(16 * 60 + 30), 2.3125);
    });
  });

  group('lunch (1 PM to 2 PM) is not counted', () {
    int? worked(String inTime, String outTime) =>
        workedMinutes(minutesOf(inTime), minutesOf(outTime));

    test('the whole hour comes off when they work through it', () {
      expect(worked('09:00', '18:00'), 8 * 60);
      expect(dayValue(worked('09:00', '18:00')!), 1.0);
      expect(dayValue(worked('08:00', '20:00')!), 1.5); // 11 h
      expect(dayValue(worked('07:00', '22:00')!), 2.0); // 14 h
    });

    test('coming at 1 or leaving at 2 still takes lunch off', () {
      expect(worked('13:00', '18:00'), 4 * 60);
      expect(worked('09:00', '14:00'), 4 * 60);
    });

    test('nothing comes off when they come or leave during lunch', () {
      expect(worked('09:00', '13:30'), 4 * 60 + 30);
      expect(worked('13:30', '18:00'), 4 * 60 + 30);
      expect(worked('13:15', '13:45'), 30);
      expect(worked('09:00', '13:59'), 4 * 60 + 59);
      expect(worked('13:01', '18:00'), 4 * 60 + 59);
    });

    test('nothing comes off outside lunch', () {
      expect(worked('09:00', '13:00'), 4 * 60);
      expect(worked('14:00', '22:00'), 8 * 60);
      expect(worked('18:00', '17:00'), null);
    });

    test('entries saved before the change follow it when read', () {
      final entry = AttendanceEntry.fromMap({
        'status': 'present',
        'inTime': '09:00',
        'outTime': '18:00',
        'minutes': 540,
      })!;
      expect(entry.minutes, 480);
    });
  });

  const rules = CompanySettings.defaults;
  // The page opens on last month.
  final month = Month.now().previous;
  Day day(int d) => Day(month.year, month.month, d);

  AttendanceEntry worked(
    AttendanceStatus status,
    String inTime,
    String? out, {
    bool guest = false,
  }) => AttendanceEntry.mark(
    status,
    inTime: inTime,
    outTime: out,
    settings: rules,
    guest: guest,
  );
  final absent = AttendanceEntry.mark(AttendanceStatus.absent, settings: rules);

  late FakeEmployeeRepository repo;

  setUp(() {
    repo = FakeEmployeeRepository()..isDirector = true;
    repo.teams
      ..add(const Team(id: 'team-1', name: 'Sector 122'))
      ..add(const Team(id: 'team-2', name: 'Accounts'));
    repo.employees.addAll(const [
      Employee(empId: 'E10', name: 'Suraj', designation: 'Labour'),
      Employee(empId: 'E2', name: 'Bala, Jr.'),
      Employee(empId: 'E3', name: 'Chitra'),
      Employee(empId: 'E4', name: 'Dev', active: false),
    ]);
    repo.rosters
      ..add(Roster(teamId: 'team-1', month: month, empIds: ['E10', 'E2']))
      ..add(Roster(teamId: 'team-2', month: month, empIds: ['E3', 'E4']));
    repo.sheets.addAll([
      AttendanceSheet(
        teamId: 'team-1',
        date: day(1),
        entries: {
          // 12 h less lunch, 11 h: 1.5
          'E10': worked(AttendanceStatus.present, '08:00', '20:00'),
          'E2': absent,
        },
      ),
      AttendanceSheet(
        teamId: 'team-1',
        date: day(2),
        entries: {
          // 9 h less lunch, 8 h, late: 1
          'E10': worked(AttendanceStatus.present, '10:00', '19:00'),
          'E2': absent,
          // Lent from Accounts: 8 h 20 m rounds to 8 h 30 m: 1.0625
          'E3': worked(AttendanceStatus.present, '09:00', '18:20', guest: true),
        },
      ),
      AttendanceSheet(
        teamId: 'team-2',
        date: day(2),
        entries: {'E3': const AttendanceEntry.workingIn('team-1')},
      ),
      AttendanceSheet(
        teamId: 'team-1',
        date: day(16),
        entries: {
          // No out time: counts 0, flagged.
          'E10': worked(AttendanceStatus.present, '09:00', null),
          // A short day (4 h 30 m, before lunch) is still present: 0.5625
          'E2': worked(AttendanceStatus.present, '08:00', '12:30'),
        },
      ),
      // Next month: not in this report.
      AttendanceSheet(
        teamId: 'team-1',
        date: Day(month.next.year, month.next.month, 1),
        entries: {'E10': worked(AttendanceStatus.present, '08:00', '20:00')},
      ),
    ]);
  });

  AttendanceReport report([ReportPeriod? period]) => AttendanceReport(
    period: period ?? ReportPeriod.month(month),
    employees: repo.employees,
    rosters: repo.rosters,
    teamIds: repo.teams.map((t) => t.id),
    sheets: repo.sheets,
    rates: repo.rates,
  );

  ReportRow rowOf(AttendanceReport r, String empId) =>
      r.rows.firstWhere((row) => row.employee.empId == empId);

  group('the report', () {
    test('counts each employee in the period only', () {
      final r = report();
      // Inactive Dev, with nothing marked, is left out.
      expect(r.rows.map((row) => row.employee.empId), ['E2', 'E3', 'E10']);

      final suraj = rowOf(r, 'E10');
      expect(suraj.summary.present, 3);
      expect(suraj.summary.late, 1);
      expect(suraj.dihadi, 2.5);
      expect(suraj.timesMissing, 1);
      expect(suraj.days.map((d) => d.date), [day(1), day(2), day(16)]);

      final bala = rowOf(r, 'E2');
      expect(bala.summary.present, 1);
      expect(bala.summary.absent, 2);
      expect(bala.dihadi, 0.5625); // absent earns nothing

      expect(r.dihadi, 2.5 + 0.5625 + 1.0625);
      expect(r.fileName, 'attendance-${month.key}.xlsx');
    });

    test('a lent worker counts once, in both teams', () {
      final chitra = rowOf(report(), 'E3');
      expect(chitra.daysRecorded, 1);
      expect(chitra.summary.present, 1);
      expect(chitra.dihadi, 1.0625);
      expect(chitra.teamIds, ['team-2', 'team-1']);
    });

    test('covers any dates', () {
      final half = ReportPeriod(day(1), day(15));
      expect(half.month, isNull);
      expect(
        half.label,
        '1 ${month.name.substring(0, 3)} ${month.year} – '
        '15 ${month.name.substring(0, 3)} ${month.year}',
      );
      final r = report(half);
      expect(rowOf(r, 'E10').dihadi, 2.5);
      expect(rowOf(r, 'E10').timesMissing, 0);
      expect(r.fileName, 'attendance-${day(1).key}_${day(15).key}.xlsx');
    });

    test('pay is Dihadi × the daily rate', () {
      repo.rates.addAll({'E10': 550, 'E3': 612.5});
      final r = report();
      expect(rowOf(r, 'E10').rate, 550);
      expect(rowOf(r, 'E10').pay, 1375); // 2.5 × 550
      expect(rowOf(r, 'E3').pay, 650.78); // 1.0625 × 612.5, to the paisa
      expect(rowOf(r, 'E2').pay, isNull);
      expect(r.pay, 2025.78);
      expect(r.withoutRate.map((row) => row.employee.empId), ['E2']);
    });

    test('lists people on a team list even with nothing marked', () {
      repo.sheets.clear();
      final rows = report().rows;
      expect(rows.map((r) => r.employee.empId), ['E2', 'E3', 'E10']);
      expect(rows.every((r) => r.daysRecorded == 0 && r.dihadi == 0), isTrue);
    });
  });

  group("one team's report", () {
    // Suraj (Sector 122's list) works the 3rd and 4th in Accounts.
    setUp(() {
      for (final d in [3, 4]) {
        repo.sheets
          ..add(
            AttendanceSheet(
              teamId: 'team-1',
              date: day(d),
              entries: {'E10': const AttendanceEntry.workingIn('team-2')},
            ),
          )
          ..add(
            AttendanceSheet(
              teamId: 'team-2',
              date: day(d),
              entries: {
                'E10': worked(
                  AttendanceStatus.present,
                  '09:00',
                  '18:00',
                  guest: true,
                ),
              },
            ),
          );
      }
      repo.rates['E10'] = 500;
    });

    AttendanceReport withAdvance() => AttendanceReport(
      period: ReportPeriod.month(month),
      employees: repo.employees,
      rosters: repo.rosters,
      teamIds: repo.teams.map((t) => t.id),
      sheets: repo.sheets,
      rates: repo.rates,
      advances: [
        Advance(
          id: 'a1',
          empId: 'E10',
          empName: 'Suraj',
          date: day(5),
          amount: 200,
          byPhone: '+910000000000',
          byName: 'Meena',
        ),
      ],
    );

    test('days in another team are only in that team', () {
      final all = report();
      final one = all.forTeam('team-1', 'Sector 122');
      final two = all.forTeam('team-2', 'Accounts');
      expect(rowOf(one, 'E10').days.map((d) => d.date), [
        day(1),
        day(2),
        day(16),
      ]);
      expect(rowOf(two, 'E10').days.map((d) => d.date), [day(3), day(4)]);
      expect(rowOf(two, 'E10').pay, 1000);
      // Chitra is on Accounts' list but only worked in Sector 122.
      expect(two.rows.map((r) => r.employee.empId), ['E10']);
      expect(one.dihadi + two.dihadi, all.dihadi);
      expect(one.pay + two.pay, all.pay);
      expect(one.fileName, 'attendance-${month.key}-Sector 122.xlsx');
    });

    test('an advance comes off in one team only', () {
      final all = withAdvance();
      final one = all.forTeam('team-1', 'Sector 122');
      final two = all.forTeam('team-2', 'Accounts');
      expect(one.advance, 200);
      expect(two.advance, 0);
      expect(rowOf(two, 'E10').advancesInTeam, 'team-1');
      expect(one.balance + two.balance, all.balance);
    });

    test("the other team's Excel file says where the advance comes off", () {
      String sheetOf(String id, {bool withPay = true}) => unzip(
        attendanceWorkbook(withAdvance().forTeam(id, 'x'), {
          'team-1': 'Sector 122',
          'team-2': 'Accounts',
        }, withPay: withPay),
      )['xl/worksheets/sheet1.xml']!;
      const note =
          'Had an advance of ₹200: it comes off in the report of Sector 122';
      final two = sheetOf('team-2');
      // Under Suraj's total and under the summary; the pay stays the same.
      expect(note.allMatches(two).length, 2);
      expect(two, contains('Labour Suraj (500): $note'));
      expect(two, isNot(contains('Balance to pay')));
      expect(two, contains('<v>1000</v>'));
      // Not where it does come off, nor for someone who can't see pay.
      expect(sheetOf('team-1'), isNot(contains('Had an advance')));
      expect(sheetOf('team-1'), contains('Balance to pay'));
      expect(
        sheetOf('team-2', withPay: false),
        isNot(contains('Had an advance')),
      );
    });

    test('the Excel file has no rows for days in another team', () {
      String sheetOf(String id, String name) => unzip(
        attendanceWorkbook(report().forTeam(id, name), {
          'team-1': 'Sector 122',
          'team-2': 'Accounts',
        }),
      )['xl/worksheets/sheet1.xml']!;
      int count(String sheet, Day d) =>
          '>${sheetDate(d)}<'.allMatches(sheet).length;

      final one = sheetOf('team-1', 'Sector 122');
      // Bala only on the 3rd; both of them on the 5th ("Not marked").
      expect(count(one, day(3)), 1);
      expect(count(one, day(5)), 2);
      expect(one, isNot(contains('Accounts')));

      // Lent to Accounts: just the two days.
      final two = sheetOf('team-2', 'Accounts');
      expect(count(two, day(3)), 1);
      expect(count(two, day(4)), 1);
      expect(two, isNot(contains('Not marked')));
      expect(two, contains('<f>SUM(F3:F4)</f><v>2</v>'));
    });

    testWidgets('picked on the page, and shared', (tester) async {
      tester.view
        ..physicalSize = const Size(400, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? sharedName;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsPage(
              repository: repo,
              share: ({
                required fileName,
                required bytes,
                required mimeType,
                required subject,
                origin,
              }) async => sharedName = fileName,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('3 employees'), findsOneWidget);

      await tester.tap(find.text('All teams'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accounts').last);
      await tester.pumpAndSettle();
      expect(find.text('1 employee'), findsOneWidget);
      expect(find.text('Dihadi 2 · Pay ₹1,000'), findsOneWidget);

      await tester.tap(find.text('Share as Excel file'));
      await tester.pumpAndSettle();
      expect(sharedName, 'attendance-${month.key}-Accounts.xlsx');

      // Still that team in another month; then back to all.
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.textContaining('worked in Accounts'), findsOneWidget);
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accounts').first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('All teams').last);
      await tester.pumpAndSettle();
      expect(find.text('3 employees'), findsOneWidget);
    });
  });

  group('people in no team', () {
    Advance advance(String empId, String name, Day date, double amount) =>
        Advance(
          id: '$empId-${date.key}',
          empId: empId,
          empName: name,
          date: date,
          amount: amount,
          byPhone: '+910000000000',
          byName: 'Meena',
        );

    setUp(() {
      repo.employees.addAll(const [
        Employee(empId: 'E5', name: 'Esha'),
        Employee(empId: 'E6', name: 'Farid', active: false),
      ]);
      repo.advances.addAll([
        advance('E10', 'Suraj', day(5), 200),
        // No longer active, but still owed for.
        advance('E6', 'Farid', day(6), 700),
      ]);
      repo.rates['E10'] = 500;
    });

    AttendanceReport full([ReportPeriod? period]) => AttendanceReport(
      period: period ?? ReportPeriod.month(month),
      employees: repo.employees,
      rosters: repo.rosters,
      teamIds: repo.teams.map((t) => t.id),
      sheets: repo.sheets,
      rates: repo.rates,
      advances: repo.advances,
    );

    test('active ones, and others with an advance', () {
      final none = full().noTeam();
      // Dev is inactive and had no advance.
      expect(none.rows.map((r) => r.employee.empId), ['E5', 'E6']);
      expect(none.dihadi, 0);
      expect(none.advance, 700);
      expect(none.balance, -700);
      expect(none.fileName, 'attendance-${month.key}-No team.xlsx');
      expect(full().rows.map((r) => r.employee.empId), ['E2', 'E3', 'E10']);
    });

    test('the Excel file has one row each, then their advances', () {
      final sheet = unzip(
        attendanceWorkbook(full().noTeam(), const {}),
      )['xl/worksheets/sheet1.xml']!;
      expect('Not in any team'.allMatches(sheet).length, 2);
      expect(sheet, isNot(contains('Not marked')));
      expect(sheet, contains('>${month.label}   No team<'));
      expect(sheet, contains('>${sheetDate(day(6))}<'));
      expect(sheet, contains('<v>-700</v>'));
    });

    test('the full copy keeps every advance', () {
      final later = month.next;
      repo.advances.add(
        advance('E6', 'Farid', Day(later.year, later.month, 2), 50),
      );
      final out = unzip(
        attendanceArchive([full(), full(ReportPeriod.month(later))], const {}),
      );
      final book = out['xl/workbook.xml']!;
      for (final name in [
        month.label,
        '${month.label} No team',
        '${later.label} No team',
      ]) {
        expect(book, contains('name="$name"'));
      }
      expect(out['xl/worksheets/sheet1.xml'], contains('Balance to pay'));
      expect(out['xl/worksheets/sheet1.xml'], isNot(contains('Farid')));
      expect(out['xl/worksheets/sheet2.xml'], contains('Farid'));
      // Esha had no advance: nothing to keep.
      expect(out['xl/worksheets/sheet2.xml'], isNot(contains('Esha')));
    });

    Future<void> open(WidgetTester tester, Widget page) async {
      tester.view
        ..physicalSize = const Size(400, 2400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(home: Scaffold(body: page)));
      await tester.pumpAndSettle();
    }

    testWidgets('picked in the Team list', (tester) async {
      await open(tester, ReportsPage(repository: repo));
      expect(find.textContaining('Pick No team above'), findsOneWidget);
      await tester.tap(find.text('All teams'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No team').last);
      await tester.pumpAndSettle();
      expect(find.text('2 employees'), findsOneWidget);
      expect(find.text('Esha'), findsOneWidget);
      expect(find.text('Farid'), findsOneWidget);
      expect(find.text('Suraj'), findsNothing);
      expect(find.textContaining('Advance ₹700'), findsOneWidget);
    });

    testWidgets("a supervisor doesn't get it", (tester) async {
      repo
        ..isDirector = false
        ..myTeamIds = ['team-1', 'team-2'];
      await open(tester, ReportsPage(repository: repo));
      await tester.tap(find.text('All teams'));
      await tester.pumpAndSettle();
      expect(find.text('Accounts'), findsWidgets);
      expect(find.text('No team'), findsNothing);
    });

    testWidgets('deleting the company downloads the advances too', (
      tester,
    ) async {
      // Only an advance, no attendance at all.
      repo.sheets.clear();
      Uint8List? shared;
      await open(
        tester,
        DeleteCompanyPage(
          repository: FakeCompanyRepository(),
          attendance: repo,
          companyName: 'Acme',
          share: ({
            required fileName,
            required bytes,
            required mimeType,
            required subject,
            origin,
          }) async => shared = bytes,
        ),
      );
      await tester.tap(find.text('Download Excel'));
      await tester.pumpAndSettle();
      final out = unzip(shared!).values.join();
      expect(out, contains('Farid'));
      expect(out, contains('>${sheetDate(day(5))}<'));
      expect(out, contains('Balance to pay'));
    });
  });

  group('the Excel file', () {
    late Map<String, String> files;

    setUp(() {
      files = unzip(
        attendanceWorkbook(report(), {
          'team-1': 'Sector 122',
          'team-2': 'Accounts',
        }),
      );
    });

    String text(String t) => '<t xml:space="preserve">$t</t>';

    // One sheet, a row for every date of the month (n days): title on
    // row 1; Bala's block from row 2 (headings, n days, total), then
    // Chitra's, then Suraj's; two empty rows, then the summary.
    late String sheet;
    late int n, suraj, surajTotal, summary;
    setUp(() {
      sheet = files['xl/worksheets/sheet1.xml']!;
      n = ReportPeriod.month(month).days;
      suraj = 7 + 2 * n; // Suraj's day 1
      surajTotal = 7 + 3 * n;
      summary = 11 + 3 * n; // Bala's summary line
    });

    test("is one sheet in the firm's layout", () {
      expect(files.keys, isNot(contains('xl/worksheets/sheet2.xml')));
      expect(files['xl/workbook.xml'], contains('name="Attendance"'));
      // Yellow title with the dates and the teams.
      expect(sheet, contains(text('${month.label}   Sector 122, Accounts')));
      expect(sheet, contains('<mergeCell ref="A1:I1"/>'));
      for (final h in [
        'Date',
        'Name',
        'In',
        'Out',
        'Time in hr',
        'Dihadi',
        'Amount',
        'D*A',
      ]) {
        expect(sheet, contains(text(h)));
      }
    });

    test('each block has a row for every date and a yellow total', () {
      final s = suraj;
      expect(sheet, contains(text('Labour Suraj')));
      expect(sheet, contains(text(sheetDate(day(1)))));
      expect(sheet, contains(text(sheetDate(day(n)))));
      expect(sheet, contains(text('11:00'))); // 8 to 8, less lunch
      // Suraj's day 1: 1.5, rate empty to type, D*A = Dihadi × Amount.
      expect(sheet, contains('<c r="F$s" s="5"><v>1.5</v></c>'));
      expect(sheet, contains('<c r="G$s" s="6"/>'));
      expect(sheet, contains('IF(G$s=&quot;&quot;,&quot;&quot;,F$s*G$s)'));
      // Later days follow the first day's rate.
      expect(sheet, contains('IF(\$G\$$s=&quot;&quot;,&quot;&quot;,\$G\$$s)'));
      expect(sheet, contains(text('Late')));
      expect(sheet, contains(text('Time missing')));
      // Day 3 was never marked: "Not marked" across In, Out and Time, 0.
      expect(sheet, contains('<mergeCell ref="C${s + 2}:E${s + 2}"/>'));
      expect(sheet, contains('<c r="F${s + 2}" s="5"><v>0</v></c>'));
      expect(sheet, contains(text('Not marked')));
      final last = surajTotal - 1;
      expect(sheet, contains('<f>SUM(F$s:F$last)</f><v>2.5</v>'));
      expect(sheet, contains('<f>SUM(H$s:H$last)</f>'));
      expect(sheet, contains('<mergeCell ref="A$surajTotal:E$surajTotal"/>'));
      // Bala's absent day 1 (row 3): "Absent" across In, Out and Time.
      expect(sheet, contains(text('Absent')));
      expect(sheet, contains('<mergeCell ref="C3:E3"/>'));
      expect(sheet, contains('<c r="F3" s="5"><v>0</v></c>'));
    });

    test('the team summary is at the bottom', () {
      final last = summary + 2;
      expect(
        sheet,
        contains('<c r="C$last" s="5"><f>F$surajTotal</f><v>2.5</v></c>'),
      );
      expect(sheet, contains('<f>H$surajTotal</f>'));
      expect(sheet, contains('<f>SUM(C$summary:C$last)</f><v>4.125</v>'));
      expect(sheet, contains('<f>SUM(D$summary:D$last)</f>'));
    });

    test('has no phone or Aadhaar numbers (Phase 10)', () {
      repo.employees[0] = repo.employees[0].copyWith(
        phone: '9876543210',
        aadhaarLast4: () => '7058',
      );
      final out = unzip(attendanceWorkbook(report(), {}));
      for (final file in out.values) {
        expect(file, isNot(contains('9876543210')));
        expect(file, isNot(contains('98765')));
        expect(file, isNot(contains('7058')));
        expect(file, isNot(contains('Aadhaar')));
        expect(file, isNot(contains('Phone')));
      }
    });

    test('someone deleted is named in red', () {
      repo.employees[0] = const Employee(
        empId: 'E10',
        name: 'Suraj',
        designation: 'Labour',
        active: false,
        deleted: true,
      );
      final out = unzip(attendanceWorkbook(report(), {}));
      final sheet = out['xl/worksheets/sheet1.xml']!;
      final red = XlsxStyle.boldRed.index;
      final bold = XlsxStyle.bold.index;
      expect(
        sheet,
        contains(
          't="inlineStr" s="$red"><is>${text('Labour Suraj (deleted)')}',
        ),
      );
      expect(sheet, contains('t="inlineStr" s="$bold"><is>${text('Chitra')}'));
      expect(out['xl/styles.xml'], contains('<color rgb="FFC00000"/>'));
    });

    test('the archive has a sheet for each month', () {
      final first = report();
      final second = report(ReportPeriod.month(month.next));
      final out = unzip(attendanceArchive([first, second], {}));
      expect(out.keys, contains('xl/worksheets/sheet2.xml'));
      expect(out['xl/workbook.xml'], contains('name="${month.label}"'));
      expect(out['xl/workbook.xml'], contains('name="${month.next.label}"'));
    });

    test('rates set in the app come filled in, still as formulas', () {
      repo.rates['E10'] = 550;
      final withRates = unzip(
        attendanceWorkbook(report(), {
          'team-1': 'Sector 122',
          'team-2': 'Accounts',
        }),
      )['xl/worksheets/sheet1.xml']!;
      final s = suraj;
      expect(withRates, contains(text('Labour Suraj (550)')));
      expect(withRates, contains('<c r="G$s" s="6"><v>550</v></c>'));
      expect(
        withRates,
        contains(
          '<c r="H$s" s="6"><f>IF(G$s=&quot;&quot;,&quot;&quot;,F$s*G$s)</f>'
          '<v>825</v></c>',
        ),
      );
      expect(
        withRates,
        contains('<f>SUM(H$s:H${surajTotal - 1})</f><v>1375</v>'),
      );
      // Bala has no rate: left empty to type.
      expect(withRates, contains('<c r="G3" s="6"/>'));
      expect(
        withRates,
        contains('<f>SUM(D$summary:D${summary + 2})</f><v>1375</v>'),
      );
    });

    test('text is escaped and never a formula', () {
      final sheet = XlsxSheet('A/B: test')
        ..addRow([const XlsxCell('=1 & <b>')]);
      final out = unzip(buildXlsx([sheet]));
      expect(
        out['xl/worksheets/sheet1.xml'],
        contains(text('=1 &amp; &lt;b&gt;')),
      );
      expect(out['xl/workbook.xml'], contains('name="A B  test"'));
    });
  });

  test('money shows in rupees with Indian grouping', () {
    expect(moneyText(0), '₹0');
    expect(moneyText(550), '₹550');
    expect(moneyText(13475), '₹13,475');
    expect(moneyText(123456.5), '₹1,23,456.50');
    expect(moneyText(12345678), '₹1,23,45,678');
  });

  test('Dihadi shows without trailing zeros', () {
    expect(dihadiText(18), '18');
    expect(dihadiText(1.0625), '1.0625');
  });

  group('the reports page', () {
    testWidgets("shows last month's Dihadi and shares it", (tester) async {
      tester.view
        ..physicalSize = const Size(400, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      String? sharedName;
      Uint8List? sharedBytes;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ReportsPage(
              repository: repo,
              share:
                  ({
                    required fileName,
                    required bytes,
                    required mimeType,
                    required subject,
                    origin,
                  }) async {
                    sharedName = fileName;
                    sharedBytes = bytes;
                  },
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(month.label), findsOneWidget);
      expect(find.text('3 employees'), findsOneWidget);
      expect(find.text('4.125'), findsOneWidget);
      // No rates set yet: everyone is flagged, the total pay is 0.
      expect(find.text('Dihadi 2.5 · No daily rate'), findsOneWidget);
      expect(find.text('Dihadi 1.0625 · No daily rate'), findsOneWidget);
      expect(find.text('₹0'), findsOneWidget);
      expect(
        find.textContaining('3 employees have no daily rate'),
        findsOneWidget,
      );
      expect(find.textContaining('1 day has an in or out'), findsOneWidget);

      await tester.tap(find.text('Share as Excel file'));
      await tester.pumpAndSettle();
      expect(sharedName, 'attendance-${month.key}.xlsx');
      expect(unzip(sharedBytes!).keys, contains('xl/workbook.xml'));

      // The month before has nothing.
      await tester.tap(find.byTooltip('Previous month'));
      await tester.pumpAndSettle();
      expect(find.text('Nothing on these dates'), findsOneWidget);
      expect(find.text('Custom dates'), findsOneWidget);
    });

    testWidgets('shows pay once rates are set', (tester) async {
      tester.view
        ..physicalSize = const Size(400, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      repo.rates.addAll({'E10': 550, 'E2': 400, 'E3': 600});
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReportsPage(repository: repo)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dihadi 2.5 · Pay ₹1,375'), findsOneWidget);
      expect(find.text('₹550 a day'), findsOneWidget);
      // 1375 + 0.5625 × 400 + 1.0625 × 600
      expect(find.text('₹2,237.50'), findsOneWidget);
      expect(find.textContaining('no daily rate'), findsNothing);

      // A rate the director changes shows straight away.
      await repo.setRate('E10', 600);
      await tester.pumpAndSettle();
      expect(find.text('Dihadi 2.5 · Pay ₹1,500'), findsOneWidget);
    });

    testWidgets('an accountant sees pay too', (tester) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..rates['E10'] = 550;
      tester.view
        ..physicalSize = const Size(400, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReportsPage(repository: repo)),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Dihadi 2.5 · Pay ₹1,375'), findsOneWidget);
    });

    testWidgets('a supervisor gets pay for their own teams only', (
      tester,
    ) async {
      repo
        ..isDirector = false
        ..myTeamIds = ['team-1']
        ..rates['E10'] = 550;
      tester.view
        ..physicalSize = const Size(400, 2000)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReportsPage(repository: repo)),
        ),
      );
      await tester.pumpAndSettle();
      // Team 1's list (Suraj, Bala) and Chitra, lent to it for a day; not
      // Accounts' own sheets.
      expect(find.text('3 employees'), findsOneWidget);
      expect(find.text('Dihadi 2.5 · Pay ₹1,375'), findsOneWidget);
      expect(find.textContaining('Only your teams are shown.'), findsOneWidget);
    });
  });
}
