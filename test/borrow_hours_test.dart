// Phase 16: borrowing a worker for some hours. Each team marks and pays its
// own part of the day.
import 'package:daily_attendance/core/export/attendance_workbook.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/core/models/team_day.dart';
import 'package:flutter_test/flutter_test.dart';

import 'reports_test.dart' show unzip;

void main() {
  const rules = CompanySettings.defaults;
  final month = Month(2026, 11);
  Day day(int d) => Day(month.year, month.month, d);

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
  AttendanceEntry hours(String inTime, String? outTime) =>
      present(inTime, outTime, guest: true, forHours: true);
  final absent = AttendanceEntry.mark(AttendanceStatus.absent, settings: rules);

  group('an entry borrowed for some hours', () {
    test('reads back what it saves', () {
      final entry = hours('16:00', '19:00');
      expect(entry.toMap()['forHours'], isTrue);
      expect(AttendanceEntry.fromMap(entry.toMap()), entry);
      expect(entry.withTimes('16:00', '20:00', rules).forHours, isTrue);
      expect(entry.recalculated(rules).forHours, isTrue);
    });

    test('only a guest can be borrowed for some hours', () {
      expect(present('09:00', '15:00', forHours: true).forHours, isFalse);
      expect(
        AttendanceEntry.fromMap({'status': 'present', 'forHours': true})!
            .forHours,
        isFalse,
      );
    });
  });

  group('on the sheets', () {
    // Ramesh (E1) is on Team A's list. Team B borrowed him 4 to 7 PM.
    DayData data(
      Map<String, AttendanceEntry> a,
      Map<String, AttendanceEntry> b,
    ) => DayData(
      date: day(2),
      sheets: [
        AttendanceSheet(teamId: 'a', date: day(2), entries: a),
        AttendanceSheet(teamId: 'b', date: day(2), entries: b),
      ],
      rosters: [
        Roster(teamId: 'a', month: month, empIds: ['E1']),
      ],
      employees: const [Employee(empId: 'E1', name: 'Ramesh')],
    );

    test('they stay on their own team, with a note of the other part', () {
      final d = data(
        {'E1': present('09:00', '15:00')},
        {'E1': hours('16:00', '19:00')},
      );
      final own = d.rows('a').single;
      expect(own.lentTo, isNull);
      expect(own.entry!.inTime, '09:00');
      expect(own.alsoIn.single.$1, 'b');
      expect(own.alsoIn.single.$2.timesText, '4:00 PM – 7:00 PM');

      final borrowed = d.rows('b').single;
      expect(borrowed.guest, isTrue);
      expect(borrowed.alsoIn.single.$1, 'a');
    });

    test('borrowed for the whole day, they are absent on their own team', () {
      final d = data({}, {'E1': present('09:30', null, guest: true)});
      expect(d.rows('a').single.lentTo, 'b');
      expect(d.rows('a').single.alsoIn, isEmpty);
    });

    test('three teams in a day are listed earliest first', () {
      final d = DayData(
        date: day(2),
        sheets: [
          AttendanceSheet(
            teamId: 'c',
            date: day(2),
            entries: {'E1': hours('16:00', '19:00')},
          ),
          AttendanceSheet(
            teamId: 'b',
            date: day(2),
            entries: {'E1': hours('12:00', '15:00')},
          ),
        ],
        rosters: [
          Roster(teamId: 'a', month: month, empIds: ['E1']),
        ],
        employees: const [Employee(empId: 'E1', name: 'Ramesh')],
      );
      expect(d.rows('a').single.alsoIn.map((p) => p.$1), ['b', 'c']);
    });
  });

  group('times in two teams', () {
    final teamA = [('a', present('09:00', '15:00'))];

    test("can't overlap", () {
      expect(clashOf(hours('14:00', '18:00'), teamA)?.$1, 'a');
      expect(clashOf(hours('08:00', '10:00'), teamA)?.$1, 'a');
      expect(clashOf(hours('10:00', '11:00'), teamA)?.$1, 'a');
    });

    test('can follow on, with or without a gap', () {
      expect(clashOf(hours('15:00', '18:00'), teamA), isNull);
      expect(clashOf(hours('16:00', '19:00'), teamA), isNull);
      expect(clashOf(hours('07:00', '09:00'), teamA), isNull);
    });

    test('a missing out time counts as the in time only', () {
      expect(clashOf(hours('16:00', null), teamA), isNull);
      expect(clashOf(hours('12:00', null), teamA)?.$1, 'a');
      expect(
        clashOf(hours('16:00', '19:00'), [('a', present('17:00', null))]),
        isNotNull,
      );
      expect(
        clashOf(hours('16:00', '19:00'), [('a', present('09:00', null))]),
        isNull,
      );
    });

    test('absent parts are not checked', () {
      expect(clashOf(hours('10:00', '12:00'), [('a', absent)]), isNull);
      expect(clashOf(absent, teamA), isNull);
    });
  });

  group('the report', () {
    // Ramesh (E1, Team A's list, ₹600 a day) and Sunil (E2, Team A's list).
    AttendanceReport report(
      List<AttendanceSheet> sheets, {
      Iterable<String> teamIds = const ['a', 'b'],
    }) => AttendanceReport(
      period: ReportPeriod(day(1), day(3)),
      employees: const [
        Employee(empId: 'E1', name: 'Ramesh'),
        Employee(empId: 'E2', name: 'Sunil'),
      ],
      rosters: [
        Roster(teamId: 'a', month: month, empIds: ['E1', 'E2']),
      ],
      teamIds: teamIds,
      sheets: sheets,
      rates: const {'E1': 600},
    );

    final split = [
      AttendanceSheet(
        teamId: 'a',
        date: day(2),
        entries: {'E1': present('09:00', '15:00'), 'E2': absent},
      ),
      AttendanceSheet(
        teamId: 'b',
        date: day(2),
        entries: {'E1': hours('16:00', '19:00'), 'E2': hours('10:00', '12:00')},
      ),
    ];

    test('each team pays its own part', () {
      final ramesh = report(split).rows.first;
      // 9–3 is 5 h after lunch (0.625); 4–7 is 3 h (0.375).
      expect(ramesh.days.single.dihadi, 0.625 + 0.375);
      expect(ramesh.dihadiByTeam, {'a': 0.625, 'b': 0.375});
      expect(ramesh.pay, 600);
      expect(ramesh.summary.present, 1);
    });

    test('a longer day gives a little less than in one team', () {
      final row = report([
        AttendanceSheet(
          teamId: 'a',
          date: day(2),
          entries: {'E1': present('07:00', '13:00')},
        ),
        AttendanceSheet(
          teamId: 'b',
          date: day(2),
          entries: {'E1': hours('14:00', '20:00')},
        ),
      ]).rows.first;
      expect(row.dihadi, 1.5); // 0.75 + 0.75, where 12 h in one team is 1.625
    });

    test('absent in their own team, paid only for the hours elsewhere', () {
      final sunil = report(split).rows.last;
      expect(sunil.dihadi, 0.25);
      expect(sunil.dihadiByTeam, {'a': 0.0, 'b': 0.25});
      expect(sunil.summary.present, 1);
    });

    test("one team's report has only its part", () {
      final teamB = report(
        [
          for (final s in split)
            if (s.teamId == 'b') s,
        ],
        teamIds: const ['b'],
      );
      expect(teamB.rows.first.dihadi, 0.375);
    });

    group('in Excel', () {
      late String sheet;
      setUp(() {
        sheet = unzip(
          attendanceWorkbook(report(split), {'a': 'Team A', 'b': 'Team B'}),
        )['xl/worksheets/sheet1.xml']!;
      });

      String text(String t) => '<t xml:space="preserve">$t</t>';

      test('a row per team on that date, earliest first', () {
        // Title on row 1, Ramesh's headings on row 2, then 1, 2 (two rows)
        // and 3 Nov.
        expect(sheet, contains(text(sheetDate(day(2)))));
        expect(sheet, contains('<c r="F4" s="5"><v>0.625</v></c>'));
        expect(sheet, contains('<c r="F5" s="5"><v>0.375</v></c>'));
        expect(sheet, contains(text('Team A')));
        expect(sheet, contains(text('Team B')));
        expect(sheet, contains(text('16:00')));
        expect(sheet, contains('<f>SUM(F3:F6)</f><v>1</v>'));
      });

      test('the summary has a line per team', () {
        expect(sheet, contains(text('Ramesh (600) · Team A')));
        expect(sheet, contains(text('Ramesh (600) · Team B')));
        expect(sheet, contains('<f>F4</f><v>0.625</v>'));
        expect(sheet, contains('<f>F5</f><v>0.375</v>'));
        expect(sheet, contains('<f>H4</f><v>375</v>'));
        expect(sheet, contains('<f>H5</f><v>225</v>'));
      });
    });
  });
}
