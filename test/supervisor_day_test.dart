import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/location/location_service.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/geo.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/core/models/supervisor_day.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/supervisor/attendance_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

/// Phase 11: supervisors' own attendance.
void main() {
  const rules = CompanySettings.defaults;
  final today = Day.today();
  late FakeEmployeeRepository repo;

  setUp(() {
    repo = FakeEmployeeRepository();
    repo.teams
      ..add(const Team(id: 'team-1', name: 'Sales'))
      ..add(const Team(id: 'team-2', name: 'Accounts'));
    repo.myTeamIds = ['team-1'];
    repo.employees.addAll(const [
      Employee(empId: 'E1', name: 'Asha'),
      Employee(empId: 'E2', name: 'Bala'),
    ]);
    repo.rosters.add(
      Roster(teamId: 'team-1', month: today.monthOf, empIds: ['E1', 'E2']),
    );
  });

  Future<void> start(WidgetTester tester, AppUser user) async {
    tester.view
      ..physicalSize = const Size(420, 1600)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      DailyAttendanceApp(
        auth: FakeAuthService(initial: SignedIn(user)),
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

  /// Lets the "saved" message go, so it doesn't cover the Save button.
  Future<void> hideMessage(WidgetTester tester) async {
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
  }

  /// The status button [label] on the card showing [text].
  Finder button(String text, String label) => find.descendant(
    of: find.ancestor(of: find.text(text), matching: find.byType(Card)),
    matching: find.widgetWithText(OutlinedButton, label),
  );

  group('a supervisor', () {
    testWidgets("marks themselves before their team's sheet can be saved", (
      tester,
    ) async {
      await start(tester, supervisorUser);
      expect(find.text('You: not marked yet'), findsOneWidget);

      await tap(tester, find.text('Mark everyone present'));
      expect(
        find.widgetWithText(FilledButton, 'Mark yourself first'),
        findsOneWidget,
      );
      await tap(
        tester,
        find.widgetWithText(FilledButton, 'Mark yourself first'),
      );
      expect(repo.savedSheet('team-1', today), isNull);
      expect(find.textContaining('Mark your own attendance first'), findsOne);

      // Marking themselves saves straight away, with where the phone is.
      await tap(tester, button('You: not marked yet', 'Present'));
      final mine = repo.savedDay(repo.phone, today)!;
      expect(mine.entry.status, AttendanceStatus.present);
      expect(mine.entry.inTime, rules.officeStart);
      expect(mine.entry.stamp!.location, FakeLocationService.office);
      expect(find.text('You: Present'), findsOneWidget);
      expect(
        find.descendant(
          of: find.ancestor(
            of: find.text('You: Present'),
            matching: find.byType(Card),
          ),
          matching: find.text('In 9:30 AM'),
        ),
        findsOneWidget,
      );
      await hideMessage(tester);

      // The workers' changes were kept, and can now be saved.
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(repo.savedSheet('team-1', today)!.entries, hasLength(2));
    });

    testWidgets(
      'who is away marks themselves Absent and still marks the team',
      (tester) async {
        await start(tester, supervisorUser);
        await tap(tester, button('You: not marked yet', 'Absent'));
        expect(
          repo.savedDay(repo.phone, today)!.entry.status,
          AttendanceStatus.absent,
        );
        expect(find.text('You: Absent'), findsOneWidget);
        await hideMessage(tester);

        await tap(tester, find.text('Mark everyone present'));
        await tap(tester, find.widgetWithText(FilledButton, 'Save'));
        expect(repo.savedSheet('team-1', today), isNotNull);
      },
    );

    testWidgets("isn't asked on past days (today only)", (tester) async {
      tester.view
        ..physicalSize = const Size(420, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AttendancePage(repository: repo, date: today.previous),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('You:'), findsNothing);

      await tap(tester, find.text('Mark everyone present'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(repo.savedSheet('team-1', today.previous), isNotNull);
      expect(repo.supervisorDays, isEmpty);
    });

    testWidgets('keeps where they marked in and where they marked out', (
      tester,
    ) async {
      const site = EntryLocation(point: GeoPoint(28.7, 77.1), accuracy: 9);
      await start(tester, supervisorUser);
      await tap(tester, button('You: not marked yet', 'Present'));
      var mine = repo.savedDay(repo.phone, today)!;
      expect(mine.inPlace!.location, FakeLocationService.office);
      expect(mine.outPlace, isNull);

      // Out from somewhere else: the in place is kept.
      repo.location.result = const Located(site);
      await hideMessage(tester);
      await tap(
        tester,
        find.descendant(
          of: find.ancestor(
            of: find.text('You: Present'),
            matching: find.byType(Card),
          ),
          matching: find.text('Out --:--'),
        ),
      );
      await tap(tester, find.text('OK'));
      mine = repo.savedDay(repo.phone, today)!;
      expect(mine.entry.outTime, rules.officeEnd);
      expect(mine.inPlace!.location, FakeLocationService.office);
      expect(mine.outPlace!.location, site);

      // Absent has neither.
      await hideMessage(tester);
      await tap(tester, button('You: Present', 'Absent'));
      mine = repo.savedDay(repo.phone, today)!;
      expect(mine.inPlace, isNull);
      expect(mine.outPlace, isNull);
    });

    testWidgets('changing their own entry keeps it the same day', (
      tester,
    ) async {
      repo.markMyselfToday();
      await start(tester, supervisorUser);
      expect(find.text('You: Present'), findsOneWidget);
      await tap(tester, button('You: Present', 'Absent'));
      final mine = repo.savedDay(repo.phone, today)!;
      expect(mine.entry.status, AttendanceStatus.absent);
      expect(mine.entry.inTime, isNull);
      expect(repo.supervisorDays, hasLength(1));
    });
  });

  group('the director', () {
    const ravi = AppUser(
      phone: '+919800000011',
      companyId: 'company-1',
      role: UserRole.supervisor,
      name: 'Ravi',
      teamIds: ['team-1'],
    );
    const meena = AppUser(
      phone: '+919800000012',
      companyId: 'company-1',
      role: UserRole.supervisor,
      name: 'Meena',
      teamIds: ['team-2'],
    );

    setUp(() {
      repo
        ..isDirector = true
        ..phone = directorUser.phone
        ..name = 'Director'
        ..settings = CompanySettings.defaults.withOffice(
          const GeoPoint(28.6139, 77.2090),
        );
      repo.supervisors.addAll([ravi, meena]);
      repo.supervisorDays.add(
        SupervisorDay(
          phone: ravi.phone,
          name: ravi.name,
          date: today,
          entry:
              AttendanceEntry.mark(
                AttendanceStatus.present,
                inTime: '09:00',
                outTime: '18:00',
                settings: rules,
              ).withStamp(
                EntryStamp(
                  byPhone: ravi.phone,
                  byName: 'Ravi',
                  at: DateTime(today.year, today.month, today.day, 9, 4),
                  location: const EntryLocation(
                    point: GeoPoint(28.6139, 77.2090),
                    accuracy: 10,
                  ),
                ),
              ),
          inPlace: Place(
            location: const EntryLocation(
              point: GeoPoint(28.6139, 77.2090),
              accuracy: 10,
            ),
            at: DateTime(today.year, today.month, today.day, 9, 4),
          ),
          outPlace: Place(
            location: const EntryLocation(
              point: GeoPoint(28.6339, 77.2090),
              accuracy: 10,
            ),
            at: DateTime(today.year, today.month, today.day, 18, 2),
          ),
        ),
      );
    });

    testWidgets("sees each supervisor's own day, with where it was marked", (
      tester,
    ) async {
      await start(tester, directorUser);
      await tester.scrollUntilVisible(find.text('Meena'), 200);
      expect(find.text('Supervisors · 1 of 2 marked'), findsOneWidget);
      expect(find.text('Present · 9:00 AM – 6:00 PM · 9 h'), findsOneWidget);
      expect(find.text('Not marked'), findsOneWidget);
      expect(find.textContaining('by Ravi'), findsOneWidget);
      // Where they marked in, and where they marked out, each with a map.
      expect(find.text('In marked 9:04 AM'), findsOneWidget);
      expect(find.text('· 0 m from office'), findsOneWidget);
      expect(find.text('Out marked 6:02 PM'), findsOneWidget);
      expect(find.text('· 2.2 km from office'), findsOneWidget);
      expect(find.text('Map'), findsNWidgets(2));
    });

    testWidgets("a correction keeps where they marked in and out", (
      tester,
    ) async {
      await start(tester, directorUser);
      await tap(tester, find.byTooltip('Correct Ravi'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      final saved = repo.savedDay('+919800000011', today)!;
      expect(
        saved.inPlace!.at,
        DateTime(today.year, today.month, today.day, 9, 4),
      );
      expect(
        saved.outPlace!.at,
        DateTime(today.year, today.month, today.day, 18, 2),
      );
      expect(saved.entry.stamp!.location, isNull);
    });

    testWidgets("corrects a supervisor's day, without a location", (
      tester,
    ) async {
      await start(tester, directorUser);
      await tap(tester, find.byTooltip('Correct Meena'));
      await tap(tester, find.text('Absent').last);
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));

      final saved = repo.savedDay(meena.phone, today)!;
      expect(saved.entry.status, AttendanceStatus.absent);
      expect(saved.entry.stamp!.location, isNull);
      expect(saved.entry.stamp!.byName, 'Director');
      expect(repo.savedSelfLocations, [null]);
      expect(find.text('Supervisors · 2 of 2 marked'), findsOneWidget);
    });

    testWidgets("opens a supervisor's history", (tester) async {
      await start(tester, directorUser);
      await tap(tester, find.text('Ravi'));
      expect(find.text('1 day recorded · 1 present · 0 absent'), findsOne);
      expect(find.text(today.longLabel), findsOneWidget);
    });

    testWidgets('Custom access with attendance See only looks', (tester) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = Perm.seeOnly;
      await start(tester, accountantUser);
      await tester.scrollUntilVisible(find.text('Meena'), 200);
      expect(find.text('Supervisors · 1 of 2 marked'), findsOneWidget);
      expect(find.byTooltip('Correct Meena'), findsNothing);
    });
  });

  group('nearestSiteOf', () {
    const office = GeoPoint(28.6139, 77.2090);
    const site = GeoPoint(28.7000, 77.1000);
    final settings = CompanySettings.defaults.withOffice(office);
    const teams = [
      Team(id: 't1', name: 'A'),
      Team(id: 't2', name: 'B', location: site),
    ];
    const sup = AppUser(
      phone: '+919800000011',
      companyId: 'c',
      role: UserRole.supervisor,
      name: 'R',
      teamIds: ['t1', 't2'],
    );

    test("is the nearest of the supervisor's teams' sites", () {
      expect(nearestSiteOf(sup, teams, settings, site)!.own, isTrue);
      expect(nearestSiteOf(sup, teams, settings, office)!.own, isFalse);
    });

    test('a team without its own site uses the office', () {
      const onlyA = AppUser(
        phone: '+919800000011',
        companyId: 'c',
        role: UserRole.supervisor,
        name: 'R',
        teamIds: ['t1'],
      );
      expect(nearestSiteOf(onlyA, teams, settings, site)!.site, office);
      expect(
        nearestSiteOf(onlyA, teams, CompanySettings.defaults, site),
        isNull,
      );
    });

    test('no team: no fixed place, so no distance', () {
      const noTeam = AppUser(
        phone: '+919800000013',
        companyId: 'c',
        role: UserRole.supervisor,
        name: 'K',
      );
      expect(nearestSiteOf(noTeam, teams, settings, site), isNull);
      // No longer a supervisor (or deleted): the same.
      expect(nearestSiteOf(null, teams, settings, site), isNull);
    });
  });
}
