import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/location/location_service.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/geo.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/supervisor/attendance_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

void main() {
  const rules = CompanySettings.defaults;

  group('an entry', () {
    test('works out hours and the late flag', () {
      final onTime = AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: '09:45',
        outTime: '18:30',
        settings: rules,
      );
      expect(onTime.minutes, 465); // 8 h 45 m less lunch
      expect(onTime.late, isFalse);

      final late = AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: '09:46',
        settings: rules,
      );
      expect(late.late, isTrue);
      expect(late.minutes, isNull);
    });

    test('absent has no times', () {
      final entry = AttendanceEntry.mark(
        AttendanceStatus.absent,
        inTime: '10:00',
        outTime: '12:00',
        settings: rules,
      );
      expect(entry.inTime, isNull);
      expect(entry.minutes, isNull);
      expect(entry.late, isFalse);
      expect(entry.toMap(), {'status': 'absent'});
    });

    test('a short day stays present (pay goes by the hours)', () {
      final present = AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: '09:30',
        settings: rules,
      );
      final short = present.withTimes('09:30', '13:00', rules);
      expect(short.status, AttendanceStatus.present);
      expect(short.minutes, 210);
    });

    test('old half-day and leave entries read as present and absent', () {
      final halfDay = AttendanceEntry.fromMap({
        'status': 'halfDay',
        'inTime': '09:00',
        'outTime': '12:30',
        'minutes': 210,
        'late': false,
      })!;
      expect(halfDay.status, AttendanceStatus.present);
      expect(halfDay.minutes, 210);
      expect(
        AttendanceEntry.fromMap({'status': 'leave'})!.status,
        AttendanceStatus.absent,
      );
      expect(AttendanceStatus.values, [
        AttendanceStatus.present,
        AttendanceStatus.absent,
      ]);
    });

    test('reads back what it saves', () {
      final entry = AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: '10:00',
        outTime: '13:00',
        settings: rules,
        guest: true,
      );
      expect(AttendanceEntry.fromMap(entry.toMap()), entry);
    });
  });

  group('a day', () {
    test('reads and writes yyyy-MM-dd', () {
      expect(Day(2026, 3, 1).key, '2026-03-01');
      expect(Day.tryParse('2026-02-30'), isNull);
      expect(Day.tryParse('2026-2-3'), isNull);
      expect(Day.tryParse('2026-11-15'), Day(2026, 11, 15));
      expect(Day(2026, 3, 1).previous, Day(2026, 2, 28));
      expect(Day(2026, 11, 15).label, 'Sun, 15 Nov');
    });

    test('supervisors edit today and the edit window only', () {
      final today = Day(2026, 11, 15);
      expect(supervisorMayEdit(today, today, rules), isTrue);
      expect(supervisorMayEdit(today.addDays(-7), today, rules), isTrue);
      expect(supervisorMayEdit(today.addDays(-8), today, rules), isFalse);
      expect(supervisorMayEdit(today.next, today, rules), isFalse);
    });
  });

  group('locations', () {
    test('distance between two points', () {
      const a = GeoPoint(28.6139, 77.2090);
      const b = GeoPoint(28.6339, 77.2090);
      expect(a.distanceTo(b), closeTo(2224, 5));
      expect(displayDistance(35.4), '35 m');
      expect(displayDistance(2224), '2.2 km');
    });

    test('the office location is kept in the settings', () {
      final s = rules.withOffice(const GeoPoint(28.6, 77.2));
      final back = CompanySettings.fromMap(s.toMap());
      expect(back, s);
      expect(back.isFarFromOffice(const GeoPoint(28.6, 77.2)), isFalse);
      expect(back.isFarFromOffice(const GeoPoint(28.61, 77.2)), isTrue);
      expect(rules.isFarFromOffice(const GeoPoint(0, 0)), isFalse);
    });

    test('a map link needs no key', () {
      expect(
        const GeoPoint(28.6, 77.2).mapsUri.toString(),
        'https://www.google.com/maps/search/?api=1&query=28.6%2C77.2',
      );
    });
  });

  group('the attendance screens', () {
    late FakeEmployeeRepository repo;
    final today = Day.today();

    setUp(() {
      repo = FakeEmployeeRepository();
      repo.teams
        ..add(const Team(id: 'team-1', name: 'Sales'))
        ..add(const Team(id: 'team-2', name: 'Accounts'))
        ..add(const Team(id: 'team-9', name: 'Legal'));
      repo.myTeamIds = ['team-1'];
      repo.employees.addAll(const [
        Employee(empId: 'E1', name: 'Asha'),
        Employee(empId: 'E2', name: 'Bala'),
        Employee(empId: 'E3', name: 'Chitra'),
        Employee(empId: 'E4', name: 'Dev', active: false),
      ]);
      repo.rosters
        ..add(
          Roster(
            teamId: 'team-1',
            month: today.monthOf,
            empIds: ['E1', 'E2', 'E4'],
          ),
        )
        ..add(Roster(teamId: 'team-9', month: today.monthOf, empIds: ['E3']));
      // Supervisors mark themselves before their team (Phase 11); the own
      // attendance tests below start without it.
      repo.markMyselfToday();
    });

    Future<void> start(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(420, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        DailyAttendanceApp(
          auth: FakeAuthService(initial: const SignedIn(supervisorUser)),
          openCompany: (_) => FakeCompanyRepository(),
          openEmployees: (_) => repo,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// The status button [label] on [name]'s card.
    Finder statusButton(String name, String label) => find.descendant(
      of: find.ancestor(of: find.text(name), matching: find.byType(Card)),
      matching: find.widgetWithText(OutlinedButton, label),
    );

    testWidgets('lists the monthly list and saves the marks', (tester) async {
      await start(tester);

      expect(find.text('Asha'), findsOneWidget);
      expect(find.text('Bala'), findsOneWidget);
      // Inactive, and not marked that day: left off.
      expect(find.text('Dev'), findsNothing);
      expect(find.text('0 of 2 marked'), findsOneWidget);
      expect(find.text('Pending'), findsOneWidget);

      await tap(tester, statusButton('Asha', 'Present'));
      expect(find.text('In 9:30 AM'), findsOneWidget);
      expect(statusButton('Bala', 'Leave'), findsNothing);
      expect(statusButton('Bala', 'Half-day'), findsNothing);
      await tap(tester, statusButton('Bala', 'Absent'));
      expect(find.textContaining('2 of 2 marked'), findsOneWidget);

      await tap(tester, find.widgetWithText(FilledButton, 'Save'));

      final saved = repo.savedSheet('team-1', today)!;
      expect(saved.entries['E1']!.status, AttendanceStatus.present);
      expect(saved.entries['E1']!.inTime, '09:30');
      expect(saved.entries['E2']!.status, AttendanceStatus.absent);
      expect(find.text('Done'), findsOneWidget);
      expect(find.widgetWithText(FilledButton, 'Save'), findsNothing);
    });

    testWidgets('people deleted since show in red', (tester) async {
      // Bala was deleted after being marked; Kiran, who marked the sheet,
      // was deleted from the company.
      repo.employees[1] = const Employee(
        empId: 'E2',
        name: 'Bala',
        active: false,
        deleted: true,
      );
      repo.deletedPhones.add('+919800000099');
      final entry =
          AttendanceEntry.mark(
            AttendanceStatus.present,
            inTime: '09:30',
            settings: CompanySettings.defaults,
          ).withStamp(
            EntryStamp(
              byPhone: '+919800000099',
              byName: 'Kiran',
              at: DateTime(2026, 11, 27, 9, 42),
            ),
          );
      repo.sheets.add(
        AttendanceSheet(teamId: 'team-1', date: today, entries: {'E2': entry}),
      );
      await start(tester);

      final bala = tester.widget<Text>(find.text('Bala (deleted)'));
      expect(bala.style?.color, isNotNull);
      final kiran = tester.widget<Text>(find.text('Kiran (deleted)'));
      // The same red as Bala's name.
      expect(kiran.style?.color, bala.style?.color);
      expect(find.textContaining('9:42 AM by'), findsOneWidget);
    });

    testWidgets('marks everyone present in one tap', (tester) async {
      await start(tester);
      await tap(tester, find.text('Mark everyone present'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));

      final saved = repo.savedSheet('team-1', today)!;
      expect(saved.entries.keys, unorderedEquals(['E1', 'E2']));
      expect(
        saved.entries.values.map((e) => e.status),
        everyElement(AttendanceStatus.present),
      );
    });

    testWidgets('shows a save error and keeps the changes', (tester) async {
      await start(tester);
      await tap(tester, statusButton('Asha', 'Absent'));
      repo.failNextSave = 'No internet connection. Please try again.';
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save (1 not marked)'),
      );

      expect(
        find.text('No internet connection. Please try again.'),
        findsOneWidget,
      );
      expect(repo.savedSheet('team-1', today), isNull);
      expect(
        find.widgetWithText(FilledButton, 'Save (1 not marked)'),
        findsOneWidget,
      );
    });

    group("another supervisor's day (Phase 20)", () {
      /// Ravi saved Sales today first.
      void raviSavedFirst() => repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-1',
          date: today,
          markedBy: '+919800000011',
          ownedBy: '+919800000011',
          entries: {
            'E1':
                AttendanceEntry.mark(
                  AttendanceStatus.present,
                  inTime: '09:30',
                  settings: CompanySettings.defaults,
                ).withStamp(
                  EntryStamp(
                    byPhone: '+919800000011',
                    byName: 'Ravi',
                    at: DateTime(2026, 11, 27, 9, 30),
                  ),
                ),
          },
        ),
      );

      testWidgets('is view only for another supervisor', (tester) async {
        raviSavedFirst();
        await start(tester);

        expect(
          find.textContaining(
            "Ravi saved Sales's attendance first, so it's view only for you",
          ),
          findsOneWidget,
        );
        expect(find.text('Mark everyone present'), findsNothing);
        final bala = tester.widget<OutlinedButton>(
          statusButton('Bala', 'Absent'),
        );
        expect(bala.onPressed, isNull);
      });

      testWidgets("names the owner after others changed all their entries", (
        tester,
      ) async {
        repo.sheets.add(
          AttendanceSheet(
            teamId: 'team-1',
            date: today,
            ownedBy: '+919800000011',
            ownedByName: 'Ravi',
            entries: const {},
          ),
        );
        await start(tester);
        expect(
          find.textContaining("Ravi saved Sales's attendance first"),
          findsOneWidget,
        );
      });

      testWidgets('the first to save owns it and keeps changing it', (
        tester,
      ) async {
        await start(tester);
        await tap(tester, find.text('Mark everyone present'));
        await tap(tester, find.widgetWithText(FilledButton, 'Save'));
        expect(repo.savedSheet('team-1', today)!.ownedBy, repo.phone);
        expect(repo.savedSheet('team-1', today)!.ownedByName, repo.name);
        // Let the "saved" message go, so it doesn't cover Save.
        await tester.pump(const Duration(seconds: 10));
        await tester.pumpAndSettle();

        await tap(tester, statusButton('Bala', 'Absent'));
        await tap(tester, find.widgetWithText(FilledButton, 'Save'));
        final saved = repo.savedSheet('team-1', today)!;
        expect(saved.ownedBy, repo.phone);
        expect(saved.entries['E2']!.status, AttendanceStatus.absent);
      });

      testWidgets('saving after the other supervisor got there first is '
          'refused, naming them', (tester) async {
        await start(tester);
        await tap(tester, statusButton('Asha', 'Absent'));
        raviSavedFirst();
        await tap(
          tester,
          find.widgetWithText(FilledButton, 'Save (1 not marked)'),
        );

        expect(find.text(lockedText('Ravi')), findsOneWidget);
        final saved = repo.savedSheet('team-1', today)!;
        expect(saved.ownedBy, '+919800000011');
        expect(saved.entries['E1']!.status, AttendanceStatus.present);
      });

      testWidgets("a designation with the tick changes it, keeping Ravi's "
          'ownership', (tester) async {
        raviSavedFirst();
        repo.othersAttendance = true;
        await start(tester);

        expect(find.textContaining('view only'), findsNothing);
        await tap(tester, statusButton('Bala', 'Absent'));
        await tap(tester, find.widgetWithText(FilledButton, 'Save'));
        final saved = repo.savedSheet('team-1', today)!;
        expect(saved.ownedBy, '+919800000011');
        expect(saved.entries['E2']!.status, AttendanceStatus.absent);
      });
    });

    testWidgets('someone lent to another team shows as working there', (
      tester,
    ) async {
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-9',
          date: today,
          entries: {
            'E1': AttendanceEntry.mark(
              AttendanceStatus.present,
              inTime: '09:30',
              settings: rules,
              guest: true,
            ),
          },
        ),
      );
      await start(tester);

      expect(find.text('Working in Legal today (absent here)'), findsOneWidget);
      expect(statusButton('Asha', 'Present'), findsNothing);
      expect(find.text('1 of 2 marked · 1 A'), findsOneWidget);

      await tap(tester, statusButton('Bala', 'Present'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      final saved = repo.savedSheet('team-1', today)!;
      expect(saved.entries['E1']!.status, AttendanceStatus.absent);
      expect(saved.entries['E1']!.workingIn, 'team-9');
    });

    testWidgets('adds someone from another team for the day', (tester) async {
      await start(tester);
      await tap(tester, find.text('Add someone from another team'));

      // Asha and Bala are already on the sheet; Dev has left.
      expect(find.text('Asha'), findsNothing);
      expect(find.text('Dev'), findsNothing);
      expect(find.text('E3\nIn Legal'), findsOneWidget);
      await tap(tester, find.text('Chitra'));
      await tap(tester, find.text('Whole day'));

      expect(find.textContaining('From another team today'), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save (2 not marked)'),
      );
      final guest = repo.savedSheet('team-1', today)!.entries['E3']!;
      expect(guest.guest, isTrue);
      expect(guest.forHours, isFalse);
      expect(guest.status, AttendanceStatus.present);
    });

    testWidgets('borrows someone for some hours (Phase 16)', (tester) async {
      // Legal marked Chitra 9 AM to 3 PM.
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-9',
          date: today,
          entries: {
            'E3': AttendanceEntry.mark(
              AttendanceStatus.present,
              inTime: '09:00',
              outTime: '15:00',
              settings: rules,
            ),
          },
        ),
      );
      await start(tester);
      await tap(tester, find.text('Add someone from another team'));
      await tap(tester, find.text('Chitra'));
      await tap(tester, find.text('Some hours'));
      // The in time starts where Legal's part ends; the out time at office
      // end.
      await tap(tester, find.text('OK'));
      await tap(tester, find.text('OK'));

      expect(
        find.textContaining('From another team, some hours'),
        findsOneWidget,
      );
      expect(find.text('Also in Legal 9:00 AM – 3:00 PM'), findsOneWidget);
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save (2 not marked)'),
      );
      final guest = repo.savedSheet('team-1', today)!.entries['E3']!;
      expect(guest.guest, isTrue);
      expect(guest.forHours, isTrue);
      expect(guest.inTime, '15:00');
      expect(guest.outTime, rules.officeEnd);
    });

    testWidgets('times overlapping another team are not saved', (tester) async {
      repo.sheets.addAll([
        AttendanceSheet(
          teamId: 'team-1',
          date: today,
          entries: {
            'E3': AttendanceEntry.mark(
              AttendanceStatus.present,
              inTime: '14:00',
              outTime: '18:00',
              settings: rules,
              guest: true,
              forHours: true,
            ),
          },
        ),
        // Legal saved 9 to 3 afterwards.
        AttendanceSheet(
          teamId: 'team-9',
          date: today,
          entries: {
            'E3': AttendanceEntry.mark(
              AttendanceStatus.present,
              inTime: '09:00',
              outTime: '15:00',
              settings: rules,
            ),
          },
        ),
      ]);
      await start(tester);
      // Borrowed for some hours: still on Legal's sheet, not "lent".
      expect(find.text('Also in Legal 9:00 AM – 3:00 PM'), findsOneWidget);

      await tap(tester, statusButton('Asha', 'Present'));
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Save (1 not marked)'),
      );
      expect(
        find.text(
          "Chitra is in Legal from 9:00 AM until 3:00 PM. Times in two teams "
          "can't overlap.",
        ),
        findsOneWidget,
      );
      // Only the sheet as it was before: Asha isn't saved.
      expect(repo.savedSheet('team-1', today)!.entries['E1'], isNull);
    });

    testWidgets('a supervisor with several teams sees which are done', (
      tester,
    ) async {
      repo.myTeamIds = ['team-1', 'team-2'];
      repo.rosters.add(
        Roster(teamId: 'team-2', month: today.monthOf, empIds: ['E3']),
      );
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-2',
          date: today,
          entries: {
            'E3': AttendanceEntry.mark(
              AttendanceStatus.absent,
              settings: rules,
            ),
          },
        ),
      );
      await start(tester);

      expect(find.text('All my teams: 1 of 2 done'), findsOneWidget);
      expect(find.text('Accounts · Done'), findsOneWidget);
      expect(find.text('Sales · Pending'), findsOneWidget);

      // Switching with unsaved changes asks first.
      await tap(tester, statusButton('Asha', 'Present'));
      await tap(tester, find.text('Accounts · Done'));
      expect(find.text('Discard changes?'), findsOneWidget);
      await tap(
        tester,
        find.descendant(
          of: find.byType(AlertDialog),
          matching: find.text('Discard'),
        ),
      );
      expect(find.text('Chitra'), findsOneWidget);
      expect(find.text('Asha'), findsNothing);
    });

    testWidgets('past days can be corrected within the edit window', (
      tester,
    ) async {
      repo.settings = rules.copyWith(supervisorEditDays: 2);
      await start(tester);
      await tap(
        tester,
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Past days'),
        ),
      );

      final yesterday = today.previous;
      expect(find.text(yesterday.longLabel), findsOneWidget);
      expect(find.text(today.addDays(-2).longLabel), findsOneWidget);
      expect(find.text(today.addDays(-3).longLabel), findsNothing);

      await tap(tester, find.text('Sales').first);
      await tap(tester, find.text('Mark everyone present'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));

      expect(repo.savedSheet('team-1', yesterday), isNotNull);
      expect(repo.savedSheet('team-1', today), isNull);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Done · 2 marked'), findsOneWidget);
    });

    group('entry time and location', () {
      Future<void> save(WidgetTester tester) =>
          tap(tester, find.widgetWithText(FilledButton, 'Save'));

      Future<void> openAsDirector(WidgetTester tester) async {
        tester.view
          ..physicalSize = const Size(420, 1400)
          ..devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pumpWidget(
          MaterialApp(
            home: AttendancePage(
              repository: repo,
              date: today,
              teamId: 'team-1',
            ),
          ),
        );
        await tester.pumpAndSettle();
      }

      /// Taps Save; the save button spins while a location dialog is open,
      /// so this doesn't wait for everything to settle.
      Future<void> saveToDialog(WidgetTester tester, String label) async {
        await tester.ensureVisible(find.widgetWithText(FilledButton, label));
        await tester.tap(find.widgetWithText(FilledButton, label));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
      }

      /// Taps a dialog button, then lets the save finish.
      Future<void> answer(WidgetTester tester, String button) async {
        await tester.tap(find.text(button));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 400));
        await tester.pump(const Duration(milliseconds: 400));
      }

      testWidgets('a supervisor save is stamped with time, name and place', (
        tester,
      ) async {
        await start(tester);
        await tap(tester, find.text('Mark everyone present'));
        await save(tester);

        expect(repo.savedLocations, [FakeLocationService.office]);
        final stamp = repo.savedSheet('team-1', today)!.entries['E1']!.stamp!;
        expect(stamp.byName, 'Sunita');
        expect(stamp.location, FakeLocationService.office);
        expect(find.textContaining('9:42 AM by Sunita'), findsNWidgets(2));
        // The supervisor doesn't get the map link; the director does.
        expect(find.text('Map'), findsNothing);
      });

      testWidgets('only changed entries get a new stamp', (tester) async {
        final earlier = EntryStamp(
          byPhone: '+919800000002',
          byName: 'Ravi',
          at: DateTime(2026, 11, 27, 9, 5),
        );
        repo.sheets.add(
          AttendanceSheet(
            teamId: 'team-1',
            date: today,
            entries: {
              for (final id in ['E1', 'E2'])
                id: AttendanceEntry.mark(
                  AttendanceStatus.present,
                  inTime: '09:30',
                  settings: rules,
                ).withStamp(earlier),
            },
          ),
        );
        await start(tester);
        await tap(tester, statusButton('Bala', 'Absent'));
        await save(tester);

        final saved = repo.savedSheet('team-1', today)!.entries;
        expect(saved['E1']!.stamp!.byName, 'Ravi');
        expect(saved['E2']!.stamp!.byName, 'Sunita');
      });

      testWidgets('saving is blocked while location is off', (tester) async {
        repo.location.result = const LocationOff();
        await start(tester);
        await tap(tester, statusButton('Asha', 'Present'));
        await saveToDialog(tester, 'Save (1 not marked)');

        expect(find.text('Turn on location'), findsOneWidget);
        await answer(tester, 'Open settings');
        await tester.pumpAndSettle();
        expect(repo.location.locationSettingsOpened, 1);
        expect(repo.savedSheet('team-1', today), isNull);
        // The changes are kept for when location is on.
        expect(
          find.widgetWithText(FilledButton, 'Save (1 not marked)'),
          findsOneWidget,
        );
      });

      testWidgets('asks for permission first, then saves', (tester) async {
        repo.location.result = const LocationNotAllowed();
        await start(tester);
        await tap(tester, find.text('Mark everyone present'));
        await saveToDialog(tester, 'Save');

        expect(find.text('Allow location'), findsOneWidget);
        await answer(tester, 'Continue');
        await tester.pumpAndSettle();
        expect(repo.location.permissionRequests, 1);
        expect(repo.savedSheet('team-1', today), isNotNull);
      });

      testWidgets('refusing permission does not save', (tester) async {
        repo.location
          ..result = const LocationNotAllowed()
          ..allow = false;
        await start(tester);
        await tap(tester, find.text('Mark everyone present'));
        await saveToDialog(tester, 'Save');
        await answer(tester, 'Continue');

        expect(find.text('Location is needed to save.'), findsOneWidget);
        expect(repo.savedSheet('team-1', today), isNull);
      });

      testWidgets('the director saves without a location', (tester) async {
        repo
          ..isDirector = true
          ..location.result = const LocationOff();
        await openAsDirector(tester);
        await tap(tester, find.text('Mark everyone present'));
        await save(tester);

        expect(repo.savedLocations, [null]);
        expect(find.textContaining('no location'), findsNWidgets(2));
        // The director never owns a day (Phase 20).
        expect(repo.savedSheet('team-1', today)!.ownedBy, isNull);
      });

      testWidgets("the director corrects a supervisor's day, which stays "
          'theirs (Phase 20)', (tester) async {
        repo
          ..isDirector = true
          ..sheets.add(
            AttendanceSheet(
              teamId: 'team-1',
              date: today,
              ownedBy: '+919800000011',
              entries: const {},
            ),
          );
        await openAsDirector(tester);
        expect(find.textContaining('view only'), findsNothing);
        await tap(tester, find.text('Mark everyone present'));
        await save(tester);
        expect(repo.savedSheet('team-1', today)!.ownedBy, '+919800000011');
      });

      testWidgets('Custom access with attendance rights marks like the '
          'director; See only does not', (tester) async {
        repo
          ..isAccountant = true
          ..perms = {Perm.attendanceSee, Perm.attendanceEdit}
          ..location.result = const LocationOff();
        await openAsDirector(tester);
        await tap(tester, find.text('Mark everyone present'));
        await save(tester);
        expect(repo.savedLocations, [null]);
      });

      testWidgets('See only access marks nothing', (tester) async {
        repo
          ..isAccountant = true
          ..perms = Perm.seeOnly;
        await openAsDirector(tester);
        expect(find.text('Mark everyone present'), findsNothing);
        expect(find.text('View only.'), findsOneWidget);
      });

      testWidgets('the director sees entries far from the office flagged', (
        tester,
      ) async {
        // About 2.2 km north of the office.
        const far = EntryLocation(
          point: GeoPoint(28.6339, 77.2090),
          accuracy: 15,
        );
        const faked = EntryLocation(
          point: GeoPoint(28.6140, 77.2090),
          accuracy: 5,
          mocked: true,
        );
        repo
          ..isAccountant = true
          ..settings = rules.withOffice(FakeLocationService.office.point);
        AttendanceEntry at(EntryLocation where) =>
            AttendanceEntry.mark(
              AttendanceStatus.present,
              inTime: '09:30',
              settings: rules,
            ).withStamp(
              EntryStamp(byPhone: '+91', byName: 'Ravi', location: where),
            );
        repo.sheets.add(
          AttendanceSheet(
            teamId: 'team-1',
            date: today,
            entries: {'E1': at(far), 'E2': at(faked)},
          ),
        );
        await openAsDirector(tester);

        expect(find.text('· 2.2 km from office'), findsOneWidget);
        expect(
          find.text('· 11 m from office · location may be faked'),
          findsOneWidget,
        );
        expect(find.text('Map'), findsNWidgets(2));
      });

      testWidgets("a team with its own site is measured from it, not the "
          'main office', (tester) async {
        // The team works about 2.2 km north of the main office; the entry
        // was saved there.
        const site = GeoPoint(28.6339, 77.2090);
        repo
          ..isAccountant = true
          ..settings = rules.withOffice(FakeLocationService.office.point);
        repo.teams[0] = const Team(id: 'team-1', name: 'Sales', location: site);
        repo.sheets.add(
          AttendanceSheet(
            teamId: 'team-1',
            date: today,
            entries: {
              'E1':
                  AttendanceEntry.mark(
                    AttendanceStatus.present,
                    inTime: '09:30',
                    settings: rules,
                  ).withStamp(
                    const EntryStamp(
                      byPhone: '+91',
                      byName: 'Ravi',
                      location: EntryLocation(
                        point: GeoPoint(28.6340, 77.2090),
                        accuracy: 10,
                      ),
                    ),
                  ),
            },
          ),
        );
        await openAsDirector(tester);

        final line = find.text('· 11 m from site');
        expect(line, findsOneWidget);
        final style = tester.widget<Text>(line).style;
        expect(style?.fontWeight, isNot(FontWeight.w700)); // not flagged
      });
    });
  });
}
