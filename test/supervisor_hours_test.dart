// Supervisors' hours as an Excel file (Phase 11).
import 'dart:typed_data';

import 'package:daily_attendance/core/export/supervisor_hours_workbook.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/supervisor_day.dart';
import 'package:daily_attendance/features/director/supervisor_attendance.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_employee_repository.dart';
import 'reports_test.dart' show unzip;

void main() {
  const rules = CompanySettings.defaults;
  Day day(int d) => Day(2026, 11, d);
  SupervisorDay marked(
    Day date,
    String? inTime,
    String? outTime, {
    String phone = '1',
    String name = 'Ravi',
  }) => SupervisorDay(
    phone: phone,
    name: name,
    date: date,
    entry: AttendanceEntry.mark(
      AttendanceStatus.present,
      inTime: inTime,
      outTime: outTime,
      settings: rules,
    ),
  );
  const visits = [
    Visit(teamId: 'a', teamName: 'A', inTime: '09:00', outTime: '12:00'),
    Visit(teamId: 'b', teamName: 'B', inTime: '13:00', outTime: '19:30'),
  ];
  final visited = SupervisorDay(
    phone: '1',
    name: 'Ravi',
    date: day(2),
    entry: entryOfVisits(visits, rules),
    visits: visits,
  );
  final absent = SupervisorDay(
    phone: '1',
    name: 'Ravi',
    date: day(4),
    entry: AttendanceEntry.mark(AttendanceStatus.absent, settings: rules),
  );
  final ravi = [
    marked(day(1), '09:00', '18:00'),
    visited,
    marked(day(3), '09:00', null),
    absent,
  ];
  final period = ReportPeriod(day(1), day(5));

  test('one supervisor: hours each day and in total', () {
    final files = unzip(
      supervisorHoursWorkbook(period, [(name: 'Ravi', days: ravi)]),
    );
    expect(files.keys, isNot(contains('xl/worksheets/sheet2.xml')));
    final xml = files['xl/worksheets/sheet1.xml']!;
    // No lunch off; visits are added up without the hour between them.
    expect(xml, contains(RegExp(r'<c r="F3"[^>]*><v>9</v>')));
    expect(xml, contains(RegExp(r'<c r="F4"[^>]*><v>9.5</v>')));
    expect(xml, contains('09:30'));
    expect(xml, contains('A, B'));
    expect(xml, contains('Out time missing'));
    expect(xml, contains('Absent'));
    expect(xml, contains('Not marked'));
    expect(xml, contains('<f>SUM(F3:F7)</f><v>18.5</v>'));
    expect(xml, isNot(contains('Dihadi')));
    expect(xml, isNot(contains('Overtime')));
  });

  test('several: a summary, then a sheet each', () {
    final files = unzip(
      supervisorHoursWorkbook(period, [
        (name: 'Ravi', days: ravi),
        (name: "D'Souza", days: const []),
        (name: 'Summary', days: const []),
      ]),
    );
    final summary = files['xl/worksheets/sheet1.xml']!;
    expect(summary, contains("<f>'Ravi'!F8</f><v>18.5</v>"));
    expect(summary, contains("<f>'D''Souza'!F8</f>"));
    // Someone called Summary doesn't clash with the Summary sheet.
    expect(summary, contains("<f>'Summary (2)'!F8</f>"));
    expect(files['xl/workbook.xml'], contains('name="Summary (2)"'));
  });

  group('shared', () {
    late FakeEmployeeRepository repo;
    String? name;
    Uint8List? bytes;
    Future<void> share({
      required String fileName,
      required Uint8List bytes_,
    }) async {
      name = fileName;
      bytes = bytes_;
    }

    setUp(() {
      name = null;
      bytes = null;
      final today = Day.today();
      repo = FakeEmployeeRepository()..isDirector = true;
      repo.supervisorDays.addAll([
        marked(today, '09:00', '18:00'),
        marked(today, '09:00', '11:00', phone: '2', name: 'Meena'),
      ]);
    });

    testWidgets('from a history: only theirs', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: SupervisorHistoryPage(
            repository: repo,
            phone: '1',
            name: 'Ravi',
            share: ({
              required fileName,
              required bytes,
              required mimeType,
              required subject,
              origin,
            }) => share(fileName: fileName, bytes_: bytes),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Share hours as Excel'));
      await tester.pumpAndSettle();
      expect(name, startsWith('Hours of Ravi, '));
      final book = unzip(bytes!)['xl/workbook.xml']!;
      expect(book, contains('name="Ravi"'));
      expect(book, isNot(contains('Meena')));
    });

    testWidgets('for everyone, on the dates picked', (tester) async {
      const users = [
        AppUser(
          phone: '1',
          companyId: 'c',
          role: UserRole.supervisor,
          name: 'Ravi',
        ),
        AppUser(
          phone: '3',
          companyId: 'c',
          role: UserRole.supervisor,
          name: 'Suresh',
        ),
      ];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => shareSupervisorHours(
                  context,
                  repo,
                  users,
                  share: ({
                    required fileName,
                    required bytes,
                    required mimeType,
                    required subject,
                    origin,
                  }) => share(fileName: fileName, bytes_: bytes),
                ),
                child: const Text('Go'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Go'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Share'));
      await tester.pumpAndSettle();
      expect(name, startsWith('Supervisor hours, '));
      final book = unzip(bytes!)['xl/workbook.xml']!;
      // Meena is no longer a supervisor, Suresh hasn't marked himself.
      for (final tab in ['Summary', 'Meena', 'Ravi', 'Suresh']) {
        expect(book, contains('name="$tab"'));
      }
    });
  });
}
