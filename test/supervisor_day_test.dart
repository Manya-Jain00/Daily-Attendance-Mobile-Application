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
    timeNow = () => const TimeOfDay(hour: 9, minute: 10);
    addTearDown(() => timeNow = TimeOfDay.now);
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

  /// [text] inside the card that shows [title].
  Finder inCard(String title, String text) => find.descendant(
    of: find.ancestor(of: find.text(title), matching: find.byType(Card)),
    matching: find.text(text),
  );

  /// The team chip for [team] at the top of the page.
  Finder chip(String team) => find.ancestor(
    of: find.textContaining('$team · '),
    matching: find.byType(ChoiceChip),
  );

  group('a supervisor', () {
    testWidgets("marks themselves before their team's sheet can be saved", (
      tester,
    ) async {
      await start(tester, supervisorUser);
      expect(find.text('You at Sales: not marked yet'), findsOneWidget);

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

      // Marking themselves saves straight away, with where the phone is:
      // a visit to Sales. Marked by the late cutoff, the first visit starts
      // at the office start time.
      await tap(tester, button('You at Sales: not marked yet', 'Present'));
      final mine = repo.savedDay(repo.phone, today)!;
      expect(mine.entry.status, AttendanceStatus.present);
      expect(mine.entry.inTime, rules.officeStart);
      expect(mine.entry.stamp!.location, FakeLocationService.office);
      expect(mine.visits.single.teamId, 'team-1');
      expect(
        mine.placeOf(mine.visits.single.inPlaceId)!.location,
        FakeLocationService.office,
      );
      expect(find.text('You at Sales: in'), findsOneWidget);
      expect(inCard('You at Sales: in', 'In 9:30 AM'), findsOneWidget);
      await hideMessage(tester);

      // The workers' changes were kept, and can now be saved.
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(repo.savedSheet('team-1', today)!.entries, hasLength(2));
    });

    testWidgets(
      'who is away marks themselves Absent and still marks the team',
      (tester) async {
        await start(tester, supervisorUser);
        await tap(tester, button('You at Sales: not marked yet', 'Absent'));
        expect(
          repo.savedDay(repo.phone, today)!.entry.status,
          AttendanceStatus.absent,
        );
        expect(find.text('You: Absent today'), findsOneWidget);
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
      await tap(tester, button('You at Sales: not marked yet', 'Present'));
      var visit = repo.savedDay(repo.phone, today)!.visits.single;
      expect(visit.outPlaceId, isNull);

      // Out from somewhere else, at the time on the clock: the in place is
      // kept.
      timeNow = () => const TimeOfDay(hour: 12, minute: 0);
      repo.location.result = const Located(site);
      await hideMessage(tester);
      await tap(tester, inCard('You at Sales: in', 'Out --:--'));
      await tap(tester, find.text('OK'));
      final mine = repo.savedDay(repo.phone, today)!;
      visit = mine.visits.single;
      expect(visit.outTime, '12:00');
      expect(mine.entry.outTime, '12:00');
      expect(
        mine.placeOf(visit.inPlaceId)!.location,
        FakeLocationService.office,
      );
      expect(mine.placeOf(visit.outPlaceId)!.location, site);
      expect(find.text('You at Sales'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, 'In again'), findsOneWidget);
    });

    testWidgets('visits several teams in a day (Phase 15)', (tester) async {
      repo.myTeamIds = ['team-1', 'team-2'];
      const siteB = EntryLocation(point: GeoPoint(28.7, 77.1), accuracy: 9);
      await start(tester, supervisorUser);
      await tap(tester, button('You at Sales: not marked yet', 'Present'));
      await hideMessage(tester);

      // On to Accounts: the card belongs to the team on screen.
      await tap(tester, chip('Accounts'));
      expect(find.text('You at Accounts: not here yet'), findsOneWidget);
      expect(find.text('Sales 9:30 AM – not out yet'), findsOneWidget);
      expect(
        find.text('In here also marks you out of Sales at that time.'),
        findsOneWidget,
      );
      timeNow = () => const TimeOfDay(hour: 12, minute: 30);
      repo.location.result = const Located(siteB);
      await tap(tester, find.widgetWithText(OutlinedButton, 'In at Accounts'));
      var mine = repo.savedDay(repo.phone, today)!;
      expect(mine.visits, hasLength(2));
      // The next In closes the open visit at that time, with no place.
      expect(mine.visits[0].outTime, '12:30');
      expect(mine.visits[0].outPlaceId, isNull);
      expect(mine.visits[1].teamId, 'team-2');
      expect(mine.visits[1].inTime, '12:30');
      expect(mine.placeOf(mine.visits[1].inPlaceId)!.location, siteB);
      // The Sales place is kept as it was.
      expect(
        mine.placeOf(mine.visits[0].inPlaceId)!.location,
        FakeLocationService.office,
      );
      await hideMessage(tester);

      // Back to Sales the same day: a second visit, kept separately.
      await tap(tester, chip('Sales'));
      expect(inCard('You at Sales', 'In 9:30 AM'), findsOneWidget);
      timeNow = () => const TimeOfDay(hour: 15, minute: 0);
      await tap(tester, find.widgetWithText(OutlinedButton, 'In again'));
      mine = repo.savedDay(repo.phone, today)!;
      expect(mine.visits.map((v) => v.teamId), ['team-1', 'team-2', 'team-1']);
      expect(mine.visits[1].outTime, '15:00');
      expect(mine.openVisit!.inTime, '15:00');
      expect(mine.visitMinutes, 180 + 150);
      // One in and out for older app versions: first in, still open.
      expect(mine.entry.inTime, '09:30');
      expect(mine.entry.outTime, isNull);
      expect(find.text('Here 3 h · all sites 5 h 30 m'), findsOneWidget);
    });

    testWidgets('an In before the open visit started is refused', (
      tester,
    ) async {
      timeNow = () => const TimeOfDay(hour: 11, minute: 0);
      repo.myTeamIds = ['team-1', 'team-2'];
      await start(tester, supervisorUser);
      await tap(tester, button('You at Sales: not marked yet', 'Present'));
      expect(repo.savedDay(repo.phone, today)!.visits.single.inTime, '11:00');
      await hideMessage(tester);
      await tap(tester, chip('Accounts'));
      timeNow = () => const TimeOfDay(hour: 10, minute: 0);
      await tap(tester, find.widgetWithText(OutlinedButton, 'In at Accounts'));
      expect(find.textContaining('Change that time first'), findsOneWidget);
      expect(repo.savedDay(repo.phone, today)!.visits, hasLength(1));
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
      // No lunch taken off: supervisors have no fixed lunch time.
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

    testWidgets("sees each visit, measured from that team's site (Phase 15)", (
      tester,
    ) async {
      const accountsSite = GeoPoint(28.6339, 77.2090);
      repo.teams[1] = const Team(
        id: 'team-2',
        name: 'Accounts',
        location: accountsSite,
      );
      DateTime at(int h, int m) =>
          DateTime(today.year, today.month, today.day, h, m);
      const atAccounts = EntryLocation(point: accountsSite, accuracy: 8);
      const atOffice = EntryLocation(
        point: GeoPoint(28.6139, 77.2090),
        accuracy: 8,
      );
      const visits = [
        Visit(
          teamId: 'team-2',
          teamName: 'Accounts',
          inTime: '09:30',
          outTime: '12:00',
          inPlaceId: 'p1',
          outPlaceId: 'p2',
        ),
        Visit(
          teamId: 'team-1',
          teamName: 'Sales',
          inTime: '12:30',
          outTime: '15:00',
          inPlaceId: 'p3',
        ),
      ];
      repo.supervisorDays.add(
        SupervisorDay(
          phone: meena.phone,
          name: meena.name,
          date: today,
          entry: entryOfVisits(visits, rules).withStamp(
            EntryStamp(byPhone: meena.phone, byName: 'Meena', at: at(12, 31)),
          ),
          visits: visits,
          places: {
            'p1': Place(location: atAccounts, at: at(9, 31)),
            'p2': Place(location: atAccounts, at: at(12, 1)),
            'p3': Place(location: atOffice, at: at(12, 31)),
          },
        ),
      );
      await start(tester, directorUser);
      await tester.scrollUntilVisible(find.text('Meena'), 200);
      expect(find.text('Present · 2 visits · 5 h at sites'), findsOneWidget);
      expect(
        find.text('Accounts · 9:30 AM – 12:00 PM · 2 h 30 m'),
        findsOneWidget,
      );
      expect(find.text('Sales · 12:30 PM – 3:00 PM · 2 h 30 m'), findsOne);
      expect(find.text('In marked 9:31 AM'), findsOneWidget);
      expect(find.text('Out marked 12:01 PM'), findsOneWidget);
      expect(find.text('In marked 12:31 PM'), findsOneWidget);
      // Accounts from its own site; Sales (no site of its own) from the
      // office.
      expect(find.text('· 0 m from site'), findsNWidgets(2));
      expect(find.text('· 0 m from office'), findsWidgets);
    });

    testWidgets("adds a visit to a supervisor's day, without a location", (
      tester,
    ) async {
      await start(tester, directorUser);
      await tap(tester, find.byTooltip('Correct Meena'));
      // Present with no visit isn't saved.
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));
      expect(find.text('Add a visit, or mark them Absent.'), findsOneWidget);
      // Meena has one team, so the visit is to it.
      await tap(tester, find.text('Add a visit'));
      await tap(tester, find.text('OK'));
      await tap(tester, find.widgetWithText(FilledButton, 'Save'));

      final saved = repo.savedDay(meena.phone, today)!;
      expect(saved.visits.single.teamId, 'team-2');
      expect(saved.visits.single.inTime, rules.officeStart);
      expect(saved.visits.single.inPlaceId, isNull);
      expect(saved.entry.stamp!.location, isNull);
      expect(repo.savedSelfLocations, [null]);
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

  group('visits (Phase 15)', () {
    Visit visit(String team, String inTime, [String? outTime]) =>
        Visit(teamId: team, teamName: team, inTime: inTime, outTime: outTime);

    test("don't overlap, and only the last may be open", () {
      expect(
        visitsProblem([visit('A', '09:00', '12:00'), visit('B', '12:30')]),
        isNull,
      );
      // Back to back is fine.
      expect(
        visitsProblem([
          visit('A', '09:00', '12:00'),
          visit('B', '12:00', '15:00'),
        ]),
        isNull,
      );
      expect(
        visitsProblem([
          visit('B', '11:00', '15:00'),
          visit('A', '09:00', '12:00'),
        ]),
        'A (9:00 AM – 12:00 PM) overlaps B (11:00 AM – 3:00 PM).',
      );
      expect(
        visitsProblem([visit('A', '09:00'), visit('B', '12:30')]),
        contains('A (9:00 AM) has no out time'),
      );
      expect(
        visitsProblem([visit('A', '12:00', '09:00')]),
        'A: the out time must be after the in time.',
      );
    });

    test("the day's single in and out, for older app versions", () {
      final open = entryOfVisits([
        visit('B', '12:30'),
        visit('A', '10:00', '12:00'),
      ], rules);
      expect(open.status, AttendanceStatus.present);
      expect(open.inTime, '10:00');
      expect(open.outTime, isNull);
      expect(open.late, isTrue);
      final closed = entryOfVisits([
        visit('A', '09:30', '12:00'),
        visit('B', '12:30', '18:30'),
      ], rules);
      expect(closed.outTime, '18:30');
      expect(closed.late, isFalse);
    });

    test('read sorted by in time, with their places', () {
      final day = SupervisorDay.fromMap({
        'phone': '+919800000011',
        'name': 'Ravi',
        'date': today.key,
        'entry': {'status': 'present', 'inTime': '09:00'},
        'visits': [
          {'teamId': 't2', 'teamName': 'B', 'inTime': '12:30'},
          {
            'teamId': 't1',
            'teamName': 'A',
            'inTime': '09:00',
            'outTime': '12:00',
            'inPlace': 'p1',
          },
          {'teamId': 't3', 'inTime': 'junk'},
        ],
        'places': {
          'p1': {
            'at': DateTime(2026, 12, 11, 9, 1),
            'location': {'lat': 28.6, 'lng': 77.2, 'accuracy': 10},
          },
        },
      })!;
      expect(day.visits.map((v) => v.teamId), ['t1', 't2']);
      expect(day.openVisit!.teamId, 't2');
      expect(day.visitMinutes, 180);
      expect(day.placeOf('p1')!.at, DateTime(2026, 12, 11, 9, 1));
    });

    test('a day saved before visits has none', () {
      final day = SupervisorDay.fromMap({
        'phone': '+919800000011',
        'name': 'Ravi',
        'date': today.key,
        'entry': {'status': 'present', 'inTime': '09:00'},
      })!;
      expect(day.visits, isEmpty);
      expect(day.places, isEmpty);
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
