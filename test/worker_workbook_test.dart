// One worker's Excel file, shared from their history: a table for each team,
// side by side.
import 'dart:io';
import 'dart:typed_data';

import 'package:daily_attendance/core/export/worker_workbook.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/advance.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/features/director/employee_history_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_employee_repository.dart';
import 'reports_test.dart' show unzip;

void main() {
  const rules = CompanySettings.defaults;
  final month = Month(2026, 11);
  Day day(int d) => Day(month.year, month.month, d);
  const ramesh = Employee(empId: 'E1', name: 'Ramesh', designation: 'Labour');
  const names = {'a': 'Team A', 'b': 'Team B'};

  AttendanceEntry present(
    String inTime,
    String? outTime, {
    bool guest = false,
    bool forHours = false,
  }) => AttendanceEntry.mark(
    AttendanceStatus.present,
    inTime: inTime,
    outTime: outTime,
    settings: rules,
    guest: guest,
    forHours: forHours,
  );
  final absent = AttendanceEntry.mark(AttendanceStatus.absent, settings: rules);
  AttendanceSheet sheetOf(String team, Day date, AttendanceEntry entry) =>
      AttendanceSheet(teamId: team, date: date, entries: {'E1': entry});
  Advance advance(Day date, double amount, [String note = '']) => Advance(
    id: 'x${date.key}',
    empId: 'E1',
    empName: 'Ramesh',
    date: date,
    amount: amount,
    note: note,
    byPhone: '+910000000000',
    byName: 'Meena',
  );

  // 1 a full day in A; 2 split; 3 lent to B; 4 absent; 5 nobody marked.
  final sheets = [
    sheetOf('a', day(1), present('09:55', '18:00')),
    sheetOf('a', day(2), present('09:00', '13:00')),
    sheetOf(
      'b',
      day(2),
      present('14:00', '18:00', guest: true, forHours: true),
    ),
    sheetOf('a', day(3), const AttendanceEntry.workingIn('b')),
    sheetOf('b', day(3), present('09:00', '18:00', guest: true)),
    sheetOf('a', day(4), absent),
  ];
  final period = ReportPeriod(day(1), day(5));

  ReportRow row({
    List<AttendanceSheet>? on,
    double? rate = 600,
    List<Advance> advances = const [],
  }) => AttendanceReport(
    period: period,
    employees: const [ramesh],
    rosters: [
      Roster(teamId: 'a', month: month, empIds: ['E1']),
    ],
    teamIds: names.keys,
    sheets: on ?? sheets,
    rates: {'E1': ?rate},
    advances: advances,
  ).rows.single;

  String xml(Uint8List bytes) => unzip(bytes)['xl/worksheets/sheet1.xml']!;
  String cell(String sheet, String ref) =>
      RegExp('<c r="$ref"[^>]*?(/>|>.*?</c>)').firstMatch(sheet)?[0] ?? '';

  group('the file', () {
    late String sheet;
    setUp(
      () => sheet = xml(
        workerWorkbook(
          period,
          row(advances: [advance(day(3), 500, 'Medicine')]),
          names,
        ),
      ),
    );

    test('has a table per team, with the same date on the same row', () {
      expect(cell(sheet, 'A1'), contains('Labour Ramesh   '));
      expect(cell(sheet, 'A5'), contains('Team A'));
      expect(cell(sheet, 'I5'), contains('Team B'));
      for (var d = 1; d <= 5; d++) {
        expect(cell(sheet, 'A${6 + d}'), contains(sheetDate(day(d))));
        expect(cell(sheet, 'I${6 + d}'), contains(sheetDate(day(d))));
      }
    });

    test('each day is in the table of the team it was worked in', () {
      expect(cell(sheet, 'B7'), contains('09:55'));
      expect(cell(sheet, 'G7'), contains('Late'));
      expect(cell(sheet, 'J7'), contains('–'));
      // Split between them.
      expect(cell(sheet, 'E8'), contains('<v>0.5</v>'));
      expect(cell(sheet, 'J8'), contains('14:00'));
      expect(cell(sheet, 'M8'), contains('<v>0.5</v>'));
      // Lent to B for the day: not absent in A.
      expect(cell(sheet, 'B9'), contains('–'));
      expect(cell(sheet, 'M9'), contains('<v>1</v>'));
    });

    test('Absent and Not marked are only in their own team', () {
      expect(cell(sheet, 'B10'), contains('Absent'));
      expect(cell(sheet, 'B11'), contains('Not marked'));
      expect('Absent'.allMatches(sheet).length, 1);
      expect('Not marked'.allMatches(sheet).length, 1);
      expect(sheet, contains('<mergeCell ref="B11:D11"/>'));
    });

    test('the amounts and the summary follow the rate cell', () {
      expect(cell(sheet, 'B3'), contains('<v>600</v>'));
      expect(
        cell(sheet, 'F7'),
        contains(
          r'<f>IF($B$3=&quot;&quot;,&quot;&quot;,E7*$B$3)</f><v>525</v>',
        ),
      );
      expect(cell(sheet, 'E12'), contains('<f>SUM(E7:E11)</f><v>1.375</v>'));
      expect(cell(sheet, 'N12'), contains('<f>SUM(N7:N11)</f><v>900</v>'));
      expect(cell(sheet, 'E15'), contains('<f>F12</f><v>825</v>'));
      expect(cell(sheet, 'E16'), contains('<f>N12</f><v>900</v>'));
      expect(cell(sheet, 'D17'), contains('<f>SUM(D15:D16)</f><v>2.875</v>'));
      expect(cell(sheet, 'E17'), contains('<f>SUM(E15:E16)</f><v>1725</v>'));
      expect(cell(sheet, 'A18'), contains('Advance 03-11-2026'));
      expect(cell(sheet, 'F18'), contains('Medicine'));
      expect(
        cell(sheet, 'E19'),
        contains('<f>E17-SUM(E18:E18)</f><v>1225</v>'),
      );
    });
  });

  test('one team has one table, and no advances no balance', () {
    final sheet = xml(workerWorkbook(period, row(on: [sheets.first]), names));
    expect(sheet, isNot(contains('Team B')));
    expect(cell(sheet, 'I5'), isEmpty);
    expect(sheet, isNot(contains('Balance to pay')));
  });

  test('no rate leaves the rate cell empty to type in', () {
    final sheet = xml(workerWorkbook(period, row(rate: null), names));
    expect(cell(sheet, 'B3'), endsWith('/>'));
    expect(cell(sheet, 'F7'), isNot(contains('<v>')));
  });

  test('after moving to another team, Not marked goes with them', () {
    final sheet = xml(
      workerWorkbook(
        period,
        row(
          on: [
            sheetOf('a', day(1), present('09:00', '18:00')),
            sheetOf('b', day(3), present('09:00', '18:00')),
          ],
        ),
        names,
      ),
    );
    expect(cell(sheet, 'B8'), contains('Not marked'));
    expect(cell(sheet, 'J8'), contains('–'));
    expect(cell(sheet, 'B10'), contains('–'));
    expect(cell(sheet, 'J10'), contains('Not marked'));
  });

  test('a missing out time is pointed out', () {
    final sheet = xml(
      workerWorkbook(
        period,
        row(on: [sheetOf('a', day(1), present('09:00', null))]),
        names,
      ),
    );
    expect(cell(sheet, 'G7'), contains('Time missing'));
  });

  test('the file name has the dates and who it is', () {
    expect(
      workerFileName(period, row()),
      'attendance-2026-11-01_2026-11-05-E1 Ramesh.xlsx',
    );
  });

  // Set WORKER_XLSX to a path to get a copy to open in Excel.
  final copyTo = Platform.environment['WORKER_XLSX'];
  if (copyTo != null) {
    test('a copy to look at', () {
      File(copyTo).writeAsBytesSync(
        workerWorkbook(
          period,
          row(advances: [advance(day(3), 500, 'Medicine')]),
          names,
        ),
      );
    });
  }

  group('the button in the history', () {
    final today = Day.today();
    late FakeEmployeeRepository repo;
    String? sharedName;
    Uint8List? sharedBytes;

    setUp(() {
      sharedName = null;
      sharedBytes = null;
      repo = FakeEmployeeRepository()..isDirector = true;
      repo.teams.add(const Team(id: 'a', name: 'Team A'));
      repo.employees.addAll(const [
        ramesh,
        Employee(empId: 'E2', name: 'Sunil'),
      ]);
      repo.rosters.add(
        Roster(teamId: 'a', month: today.monthOf, empIds: ['E1', 'E2']),
      );
      repo.rates['E1'] = 600;
      repo.sheets.add(sheetOf('a', today, present('09:00', '18:00')));
    });

    Future<void> open(WidgetTester tester, String name) async {
      tester.view
        ..physicalSize = const Size(400, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: EmployeeHistoryPage(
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
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text(name));
      await tester.pumpAndSettle();
    }

    testWidgets('shares that worker, for the dates shown', (tester) async {
      await open(tester, 'Ramesh');
      await tester.tap(find.text('Share as Excel file'));
      await tester.pumpAndSettle();
      final dates = ReportPeriod(Day(today.year, today.month, 1), today);
      expect(sharedName, 'attendance-${dates.key}-E1 Ramesh.xlsx');
      final sheet = xml(sharedBytes!);
      expect(sheet, contains('Team A'));
      expect(sheet, contains('<v>600</v>'));
      expect(sheet, isNot(contains('Sunil')));
    });

    testWidgets('not there with nothing to share', (tester) async {
      await open(tester, 'Sunil');
      expect(find.text('Nothing recorded'), findsOneWidget);
      expect(find.text('Share as Excel file'), findsNothing);
    });

    testWidgets('only for those who may see Reports', (tester) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = {Perm.attendanceSee};
      await open(tester, 'Ramesh');
      expect(find.textContaining('1 day recorded'), findsOneWidget);
      expect(find.text('Share as Excel file'), findsNothing);
    });
  });
}
