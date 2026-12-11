import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/core/models/worker_ids.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

void main() {
  late FakeEmployeeRepository repo;

  /// Opens the Employees tab as the supervisor, or as the director (who sees
  /// every team and is the only one who adds or changes employees).
  Future<void> openEmployees(
    WidgetTester tester, {
    bool asDirector = false,
    AppUser? user,
  }) async {
    tester.view
      ..physicalSize = const Size(400, 1200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    repo.isDirector = asDirector;
    await tester.pumpWidget(
      DailyAttendanceApp(
        auth: FakeAuthService(
          initial: SignedIn(
            user ?? (asDirector ? directorUser : supervisorUser),
          ),
        ),
        openCompany: (_) => FakeCompanyRepository(),
        openEmployees: (_) => repo,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(
        of: find.byType(NavigationBar),
        matching: find.text('Employees'),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String label, String text) =>
      tester.enterText(find.widgetWithText(TextFormField, label), text);

  Future<void> tapButton(WidgetTester tester, String text) async {
    final label = find.text(text, skipOffstage: false);
    final button = find.ancestor(
      of: label,
      matching: find.byWidgetPredicate(
        (w) => w is ButtonStyleButton || w is FloatingActionButton,
        skipOffstage: false,
      ),
    );
    final target = button.evaluate().isNotEmpty ? button.last : label.last;
    await tester.ensureVisible(target);
    await tester.pumpAndSettle();
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  setUp(() => repo = FakeEmployeeRepository());

  final thisMonth = Month.now();

  /// Two of the supervisor's own teams, plus one they don't look after.
  void seedTeams() {
    repo.teams
      ..add(const Team(id: 'team-1', name: 'Sales'))
      ..add(const Team(id: 'team-2', name: 'Accounts'))
      ..add(const Team(id: 'team-9', name: 'Legal'));
    repo.myTeamIds = ['team-1', 'team-2'];
  }

  void onList(String teamId, Month month, List<String> empIds) =>
      repo.rosters.add(Roster(teamId: teamId, month: month, empIds: empIds));

  /// The director's Add button offers a new employee or someone already in
  /// the company.
  Future<void> startAdding(WidgetTester tester, String choice) async {
    await tapButton(tester, 'Add employee');
    await tester.tap(find.text(choice));
    await tester.pumpAndSettle();
  }

  testWidgets('a supervisor without teams is told to ask the director', (
    tester,
  ) async {
    repo.teams.add(const Team(id: 'team-9', name: 'Legal'));
    await openEmployees(tester);
    expect(find.text('No teams yet'), findsOneWidget);
    expect(find.text('Add employee'), findsNothing);
  });

  testWidgets("the director's new employee goes on this month's list", (
    tester,
  ) async {
    repo.teams.add(const Team(id: 'team-1', name: 'Sales'));
    await openEmployees(tester, asDirector: true);
    // One team: named, nothing to choose. This month is shown.
    expect(find.text('Sales'), findsOneWidget);
    expect(find.byType(ChoiceChip), findsNothing);
    expect(find.text(thisMonth.label), findsOneWidget);
    expect(find.text('Nobody on the list'), findsOneWidget);

    await startAdding(tester, 'New employee');
    await fill(tester, 'Emp ID', 'emp-7');
    await fill(tester, 'Name', '  Asha Rao ');
    await fill(tester, 'Designation (optional)', 'Accountant');
    await tapButton(tester, 'Add employee');

    final added = repo.employees.single;
    expect(added.empId, 'EMP-7');
    expect(added.name, 'Asha Rao');
    expect(added.designation, 'Accountant');
    expect(repo.savedList('team-1', thisMonth), ['EMP-7']);
    expect(find.text('Asha Rao'), findsOneWidget);
    expect(find.text('EMP-7 · Accountant'), findsOneWidget);
    expect(find.text('1 employee'), findsOneWidget);
  });

  testWidgets('a new month starts with last month’s people', (tester) async {
    seedTeams();
    repo.employees
      ..add(const Employee(empId: 'S1', name: 'Asha'))
      ..add(const Employee(empId: 'S2', name: 'Bilal'));
    onList('team-1', thisMonth.previous, ['S1', 'S2']);
    await openEmployees(tester);
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sales'));
    await tester.pumpAndSettle();

    // Nothing saved for this month yet, but the same people are listed.
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('Bilal'), findsOneWidget);
    expect(
      find.textContaining('Same people as ${thisMonth.previous.label}'),
      findsOneWidget,
    );
    expect(repo.savedList('team-1', thisMonth), isNull);

    // Bilal moved: take him off. Saved for this month only.
    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    await tapButton(tester, 'Take off Sales list');
    expect(find.text('Take Bilal off Sales?'), findsOneWidget);
    await tapButton(tester, 'Take off');

    expect(repo.savedList('team-1', thisMonth), ['S1']);
    expect(repo.savedList('team-1', thisMonth.previous), ['S1', 'S2']);
    expect(find.text('Bilal'), findsNothing);
    expect(find.textContaining('Same people as'), findsNothing);
    // He's still a company employee.
    expect(repo.employees, hasLength(2));
  });

  testWidgets('an Emp ID is required and must be free', (tester) async {
    seedTeams();
    repo.employees.add(const Employee(empId: 'E2', name: 'Bilal'));
    await openEmployees(tester, asDirector: true);

    await startAdding(tester, 'New employee');
    await tapButton(tester, 'Add employee');
    expect(find.text('Enter the Emp ID'), findsOneWidget);
    expect(find.text("Enter the employee's name"), findsOneWidget);

    await fill(tester, 'Emp ID', 'e2');
    await fill(tester, 'Name', 'Someone');
    await tapButton(tester, 'Add employee');
    expect(find.textContaining('Already used by Bilal'), findsOneWidget);
    expect(repo.employees, hasLength(1));
  });

  testWidgets('the supervisor puts someone from another team on their list', (
    tester,
  ) async {
    seedTeams();
    repo.employees
      ..add(const Employee(empId: 'L1', name: 'Leela', designation: 'Lawyer'))
      ..add(const Employee(empId: 'A1', name: 'Bilal'))
      ..add(const Employee(empId: 'N1', name: 'Nobody yet'))
      ..add(const Employee(empId: 'X1', name: 'Gone', active: false));
    onList('team-9', thisMonth, ['L1', 'X1']);
    onList('team-2', thisMonth, ['A1']);
    await openEmployees(tester);

    // Accounts (first by name) is on screen. A supervisor can't add someone
    // new, so Add goes straight to the staff list.
    await tapButton(tester, 'Add to team');
    expect(find.text('New employee'), findsNothing);
    expect(find.text('Add to Accounts'), findsOneWidget);
    // Bilal is already on Accounts' list; people who left aren't offered.
    expect(find.text('Leela'), findsOneWidget);
    expect(find.text('L1 · Lawyer\nIn Legal'), findsOneWidget);
    expect(find.text('N1\nNot on any team this month'), findsOneWidget);
    expect(find.text('Bilal'), findsNothing);
    expect(find.text('Gone'), findsNothing);

    await tester.enterText(find.byType(TextField), 'zzz');
    await tester.pump();
    expect(find.text('No match'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'lee');
    await tester.pump();

    await tester.tap(find.text('Leela'));
    await tester.pumpAndSettle();
    expect(find.text('Add Leela to Accounts?'), findsOneWidget);
    await tapButton(tester, 'Add');

    expect(repo.savedList('team-2', thisMonth), ['A1', 'L1']);
    // Still on Legal's list too.
    expect(repo.savedList('team-9', thisMonth), ['L1', 'X1']);
    expect(find.text('L1 · Lawyer\nAlso in Legal'), findsOneWidget);
  });

  testWidgets('the team selector switches between teams', (tester) async {
    seedTeams();
    repo.employees
      ..add(const Employee(empId: 'S1', name: 'Asha'))
      ..add(const Employee(empId: 'A1', name: 'Bilal'));
    onList('team-1', thisMonth, ['S1']);
    onList('team-2', thisMonth, ['A1']);
    await openEmployees(tester);

    // Only the supervisor's own teams; sorted by name, so Accounts is first.
    expect(find.byType(ChoiceChip), findsNWidgets(2));
    expect(find.text('Bilal'), findsOneWidget);
    expect(find.text('Asha'), findsNothing);

    await tester.tap(find.widgetWithText(ChoiceChip, 'Sales'));
    await tester.pumpAndSettle();
    expect(find.text('Asha'), findsOneWidget);
    expect(find.text('Bilal'), findsNothing);
  });

  testWidgets("the director sees every team and adds to the one on screen", (
    tester,
  ) async {
    seedTeams();
    repo.employees.add(const Employee(empId: 'S1', name: 'Asha'));
    onList('team-1', thisMonth, ['S1']);
    onList('team-2', thisMonth, const []);
    await openEmployees(tester, asDirector: true);

    // Legal too, though it isn't a team the director "manages".
    expect(find.byType(ChoiceChip), findsNWidgets(3));
    await tester.tap(find.widgetWithText(ChoiceChip, 'Sales'));
    await tester.pumpAndSettle();

    await startAdding(tester, 'New employee');
    await fill(tester, 'Emp ID', 'S2');
    await fill(tester, 'Name', 'Chitra');
    await tapButton(tester, 'Add employee');
    expect(repo.savedList('team-1', thisMonth), ['S1', 'S2']);
    expect(repo.savedList('team-2', thisMonth), isEmpty);
  });

  testWidgets('past months are view only; next month can be planned', (
    tester,
  ) async {
    seedTeams();
    repo.employees.add(const Employee(empId: 'A1', name: 'Bilal'));
    onList('team-2', thisMonth.previous, ['A1']);
    await openEmployees(tester);

    await tester.tap(find.byTooltip('Previous month'));
    await tester.pumpAndSettle();
    expect(find.text(thisMonth.previous.label), findsOneWidget);
    expect(find.textContaining('view only'), findsOneWidget);
    expect(find.text('Add to team'), findsNothing);
    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    expect(find.text('Take off Accounts list'), findsNothing);
    await tester.pageBack();
    await tester.pumpAndSettle();

    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Next month'));
      await tester.pumpAndSettle();
    }
    expect(find.text(thisMonth.next.label), findsOneWidget);
    expect(find.text('Add to team'), findsOneWidget);
    // No further than next month.
    final next = tester.widget<IconButton>(
      find.widgetWithIcon(IconButton, Icons.chevron_right),
    );
    expect(next.onPressed, isNull);
  });

  testWidgets("a supervisor can't change an employee's details", (
    tester,
  ) async {
    seedTeams();
    repo.employees.add(
      const Employee(empId: 'A1', name: 'Bilal', designation: 'Clerk'),
    );
    onList('team-2', thisMonth, ['A1']);
    await openEmployees(tester);

    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    expect(find.text('Employee'), findsOneWidget);
    expect(find.text('Save changes'), findsNothing);
    expect(find.byType(Switch), findsNothing);
    expect(
      find.textContaining(
        'Only the director, and those they allow, can change',
      ),
      findsOneWidget,
    );
    final name = tester.widget<TextField>(
      find.descendant(
        of: find.widgetWithText(TextFormField, 'Name'),
        matching: find.byType(TextField),
      ),
    );
    expect(name.readOnly, isTrue);
    // Moving them off the team is still the supervisor's to do.
    expect(find.text('Take off Accounts list'), findsOneWidget);
  });

  testWidgets('the director deactivates an employee', (tester) async {
    seedTeams();
    repo.employees.add(const Employee(empId: 'A1', name: 'Bilal'));
    onList('team-2', thisMonth, ['A1']);
    await openEmployees(tester, asDirector: true);

    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    await fill(tester, 'Name', 'Bilal Khan');
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    await tapButton(tester, 'Save changes');

    // Deactivating asks first.
    expect(find.text('Deactivate Bilal?'), findsOneWidget);
    await tapButton(tester, 'Deactivate');

    expect(repo.employees.single.name, 'Bilal Khan');
    expect(repo.employees.single.active, isFalse);
    expect(find.text('Inactive'), findsOneWidget);
    expect(find.text('0 employees · 1 inactive'), findsOneWidget);
  });

  testWidgets('the director deletes an employee and restores them', (
    tester,
  ) async {
    seedTeams();
    repo.employees
      ..add(const Employee(empId: 'A1', name: 'Bilal'))
      ..add(const Employee(empId: 'A2', name: 'Chand'));
    onList('team-2', thisMonth, ['A1', 'A2']);
    // Next month's list was already planned with them on it.
    onList('team-2', thisMonth.next, ['A1', 'A2']);
    await openEmployees(tester, asDirector: true);

    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    await tapButton(tester, 'Delete Bilal');
    expect(find.text('Delete Bilal?'), findsOneWidget);
    await tapButton(tester, 'Delete');

    // Kept, marked deleted, and off this month's and next month's lists.
    final bilal = repo.employees.firstWhere((e) => e.empId == 'A1');
    expect(bilal.deleted, isTrue);
    expect(bilal.active, isFalse);
    expect(repo.savedList('team-2', thisMonth), ['A2']);
    expect(repo.savedList('team-2', thisMonth.next), ['A2']);
    expect(find.text('Bilal'), findsNothing);

    // The director finds them under Deleted, in red, and restores them.
    await tapButton(tester, 'Deleted (1)');
    final name = tester.widget<Text>(find.text('Bilal (deleted)'));
    expect(name.style?.color, isNotNull);
    await tester.tap(find.text('Bilal (deleted)'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Bilal'), findsNothing);
    await tapButton(tester, 'Restore to Accounts');

    final back = repo.employees.firstWhere((e) => e.empId == 'A1');
    expect(back.deleted, isFalse);
    expect(back.active, isTrue);
    expect(repo.savedList('team-2', thisMonth), ['A2', 'A1']);
    expect(find.text('Bilal'), findsOneWidget);
  });

  testWidgets("a supervisor can't delete employees", (tester) async {
    seedTeams();
    repo.employees.add(const Employee(empId: 'A1', name: 'Bilal'));
    onList('team-2', thisMonth, ['A1']);
    await openEmployees(tester);

    await tester.tap(find.text('Bilal'));
    await tester.pumpAndSettle();
    expect(find.text('Delete Bilal'), findsNothing);
  });

  test("deleting someone leaves a copied month's list a copy", () {
    final rosters = [
      Roster(teamId: 't1', month: thisMonth.previous, empIds: ['A1', 'A2']),
      Roster(teamId: 't2', month: thisMonth, empIds: ['A2']),
    ];
    final saved = rostersWithout(rosters, ['t1', 't2'], 'A1', thisMonth);
    // This month's list for t1 is saved without them; next month copies it.
    expect(saved.single.teamId, 't1');
    expect(saved.single.month, thisMonth);
    expect(saved.single.empIds, ['A2']);
  });

  group('daily rates', () {
    const rateField = 'Daily rate (₹) (optional)';

    testWidgets('the director sets a rate when adding an employee', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 'team-1', name: 'Sales'));
      await openEmployees(tester, asDirector: true);
      await startAdding(tester, 'New employee');
      await fill(tester, 'Emp ID', 'E1');
      await fill(tester, 'Name', 'Asha');
      await fill(tester, rateField, '0');
      await tapButton(tester, 'Add employee');
      expect(find.text('Enter more than 0, or leave it empty'), findsOneWidget);
      expect(repo.employees, isEmpty);

      await fill(tester, rateField, '612.5');
      await tapButton(tester, 'Add employee');
      expect(repo.employees.single.empId, 'E1');
      expect(repo.rates, {'E1': 612.5});
    });

    testWidgets('the director changes and removes a rate', (tester) async {
      seedTeams();
      repo.employees.add(const Employee(empId: 'A1', name: 'Bilal'));
      repo.rates['A1'] = 500;
      onList('team-2', thisMonth, ['A1']);
      await openEmployees(tester, asDirector: true);

      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '500'), findsOneWidget);
      await fill(tester, rateField, '550');
      await tapButton(tester, 'Save changes');
      expect(repo.rates, {'A1': 550});
      // The other details are left as they were.
      expect(repo.employees.single.name, 'Bilal');

      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();
      await fill(tester, rateField, '');
      await tapButton(tester, 'Save changes');
      expect(repo.rates, isEmpty);
    });

    testWidgets('a supervisor sees rates, read only (Phase 10)', (
      tester,
    ) async {
      seedTeams();
      repo
        ..employees.add(const Employee(empId: 'A1', name: 'Bilal'))
        ..rates['A1'] = 500;
      onList('team-2', thisMonth, ['A1']);
      await openEmployees(tester);
      // A Reports tab for their own teams.
      expect(
        find.descendant(
          of: find.byType(NavigationBar),
          matching: find.text('Reports'),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();
      final rate = tester.widget<TextField>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Daily rate (₹)'),
          matching: find.byType(TextField),
        ),
      );
      expect(rate.controller!.text, '500');
      expect(rate.readOnly, isTrue);
      expect(find.text('Save changes'), findsNothing);
    });

    testWidgets('Custom access changes only what its designation ticks', (
      tester,
    ) async {
      seedTeams();
      repo
        ..isAccountant = true
        ..perms = Perm.accountant
        ..employees.add(const Employee(empId: 'A1', name: 'Bilal'))
        ..rates['A1'] = 500;
      // Every team is shown; Accounts comes first.
      onList('team-2', thisMonth, ['A1']);
      await openEmployees(
        tester,
        user: const AppUser(
          phone: '+919000000021',
          companyId: 'company-1',
          role: UserRole.accountant,
          name: 'Meena',
          perms: Perm.accountant,
        ),
      );
      // Adds new people, like the director.
      expect(find.text('Add employee'), findsOneWidget);

      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();
      // Details, wage and the Active switch, but no delete.
      expect(find.widgetWithText(TextFormField, 'Name'), findsOneWidget);
      expect(find.text('Active'), findsOneWidget);
      expect(find.text('Delete Bilal'), findsNothing);
      await fill(tester, rateField, '650');
      await tester.tap(find.byType(Switch));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Save changes');
      await tapButton(tester, 'Deactivate');
      expect(repo.rates['A1'], 650);
      expect(repo.employees.single.active, isFalse);
    });
  });

  group('phone and Aadhaar (Phase 10)', () {
    const aadhaar = '999941057058';
    const phoneField = 'Phone number (optional)';
    const aadhaarField = 'Aadhaar number (optional)';

    test('Aadhaar numbers are checked, formatted and masked', () {
      expect(Aadhaar.problem(''), isNull);
      expect(Aadhaar.problem('9999 4105 7058'), isNull);
      expect(
        Aadhaar.problem('9999 4105 705'),
        'An Aadhaar number has 12 digits',
      );
      // A wrong check digit (one digit mistyped), or starting with 1.
      expect(Aadhaar.problem('999941057057'), isNotNull);
      expect(Aadhaar.problem('199941057058'), isNotNull);
      expect(Aadhaar.problem('9999-4105-ab58'), 'Use digits only');
      expect(Aadhaar.format('999941057058'), '9999 4105 7058');
      expect(Aadhaar.masked('7058'), 'XXXX XXXX 7058');
    });

    test('phone numbers are 10 digits; +91 and a leading 0 are dropped', () {
      expect(WorkerPhone.problem(''), isNull);
      for (final ok in ['98765 43210', '+91 98765 43210', '098765-43210']) {
        expect(WorkerPhone.problem(ok), isNull, reason: ok);
        expect(WorkerPhone.digitsOf(ok), '9876543210');
      }
      expect(WorkerPhone.problem('98765 4321'), 'Enter the 10-digit number');
      expect(WorkerPhone.problem('98765x43210'), 'Use digits only');
      expect(WorkerPhone.format('9876543210'), '98765 43210');
    });

    testWidgets('the director adds both, and sees the full Aadhaar number', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 'team-1', name: 'Sales'));
      await openEmployees(tester, asDirector: true);
      await tapButton(tester, 'Add employee');
      await tapButton(tester, 'New employee');
      await fill(tester, 'Emp ID', 'A1');
      await fill(tester, 'Name', 'Bilal');
      await fill(tester, phoneField, '+91 98765 43210');
      await fill(tester, aadhaarField, '9999 4105 7057');
      await tapButton(tester, 'Add employee');
      expect(
        find.text('This is not a valid Aadhaar number. Check it'),
        findsOneWidget,
      );
      await fill(tester, aadhaarField, '9999 4105 7058');
      await tapButton(tester, 'Add employee');

      final added = repo.employees.single;
      expect(added.phone, '9876543210');
      expect(added.aadhaarLast4, '7058');
      expect(repo.aadhaar, {'A1': aadhaar});

      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();
      expect(find.text('9999 4105 7058'), findsOneWidget);
      expect(find.text('98765 43210'), findsOneWidget);

      // Removing it removes the last 4 digits too.
      await fill(tester, aadhaarField, '');
      await tapButton(tester, 'Save changes');
      expect(repo.aadhaar, isEmpty);
      expect(repo.employees.single.aadhaarLast4, isNull);
    });

    testWidgets('a supervisor sees the phone and a masked Aadhaar only', (
      tester,
    ) async {
      seedTeams();
      repo.employees.add(
        const Employee(
          empId: 'A1',
          name: 'Bilal',
          phone: '9876543210',
          aadhaarLast4: '7058',
        ),
      );
      repo.aadhaar['A1'] = aadhaar;
      // Accounts comes first.
      onList('team-2', thisMonth, ['A1']);
      await openEmployees(tester);
      await tester.tap(find.text('Bilal'));
      await tester.pumpAndSettle();

      expect(find.text('XXXX XXXX 7058'), findsOneWidget);
      expect(find.textContaining('4105'), findsNothing);
      expect(repo.aadhaarReads, 0);
      final phone = tester.widget<TextField>(
        find.descendant(
          of: find.widgetWithText(TextFormField, 'Phone number'),
          matching: find.byType(TextField),
        ),
      );
      expect(phone.controller!.text, '98765 43210');
      expect(phone.readOnly, isTrue);
    });
  });

  group('months and lists', () {
    test('months step, sort and print', () {
      const dec = Month(2026, 12);
      expect(dec.key, '2026-12');
      expect(dec.next, const Month(2027, 1));
      expect(const Month(2027, 1).previous, dec);
      expect(dec.minus(12), const Month(2025, 12));
      expect(dec.label, 'December 2026');
      expect(Month.tryParse('2026-03'), const Month(2026, 3));
      expect(Month.tryParse('2026-13'), isNull);
      expect(const Month(2026, 9) < const Month(2026, 10), isTrue);
    });

    test('a month without its own list copies the latest earlier one', () {
      final rosters = [
        const Roster(teamId: 't1', month: Month(2026, 8), empIds: ['A']),
        const Roster(teamId: 't1', month: Month(2026, 10), empIds: ['A', 'B']),
        const Roster(teamId: 't2', month: Month(2026, 11), empIds: ['C']),
      ];
      final nov = EffectiveRoster.of(rosters, 't1', const Month(2026, 11));
      expect(nov.empIds, ['A', 'B']);
      expect(nov.copiedFrom, const Month(2026, 10));
      final oct = EffectiveRoster.of(rosters, 't1', const Month(2026, 10));
      expect(oct.copiedFrom, isNull);
      final sep = EffectiveRoster.of(rosters, 't1', const Month(2026, 9));
      expect(sep.empIds, ['A']);
      final jul = EffectiveRoster.of(rosters, 't1', const Month(2026, 7));
      expect(jul.empIds, isEmpty);
    });
  });

  test('Emp IDs sort like a register', () {
    final ids = ['EMP-10', 'emp-2', 'B1', 'EMP-9', '100', '20'];
    ids.sort(compareNatural);
    expect(ids, ['20', '100', 'B1', 'emp-2', 'EMP-9', 'EMP-10']);
  });

  test('Emp ID rules', () {
    expect(Employee.normalizeEmpId(' emp-01 '), 'EMP-01');
    expect(Employee.isValidEmpId('EMP-01'), isTrue);
    expect(Employee.isValidEmpId('102'), isTrue);
    expect(Employee.isValidEmpId('-1'), isFalse);
    expect(Employee.isValidEmpId('A/B'), isFalse);
    expect(Employee.isValidEmpId('A' * 21), isFalse);
  });

  group('workers with no team, and search (Phase 17)', () {
    testWidgets('the director adds a worker with no team, then puts them on '
        'a team', (tester) async {
      repo.teams.add(const Team(id: 'team-1', name: 'Sales'));
      await openEmployees(tester, asDirector: true);
      expect(find.text('No team (0)'), findsOneWidget);

      await startAdding(tester, 'New employee');
      // The team on screen is chosen unless No team is picked.
      expect(find.textContaining("Goes on Sales's list"), findsOneWidget);
      await tester.tap(find.widgetWithText(SegmentedButton<bool>, 'No team'));
      await tester.pumpAndSettle();
      expect(find.textContaining("On no team's list"), findsOneWidget);
      await fill(tester, 'Emp ID', 'e9');
      await fill(tester, 'Name', 'Neha');
      await tapButton(tester, 'Add employee');

      expect(repo.employees.single.empId, 'E9');
      expect(repo.savedList('team-1', thisMonth), isNull);
      expect(find.text('Nobody on the list'), findsOneWidget);

      await tester.tap(find.text('No team (1)'));
      await tester.pumpAndSettle();
      expect(
        find.text("1 employee on no team's list in ${thisMonth.label}"),
        findsOneWidget,
      );
      expect(find.text('E9\nNo team'), findsOneWidget);

      await tester.tap(find.text('Neha'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining("Not on any team's list this month"),
        findsOneWidget,
      );
      await tapButton(tester, "Put on Sales's list");

      expect(repo.savedList('team-1', thisMonth), ['E9']);
      expect(find.text('No team (0)'), findsOneWidget);
      expect(find.text('Everyone has a team'), findsOneWidget);
    });

    testWidgets('a supervisor searches the whole company', (tester) async {
      seedTeams();
      repo.employees
        ..add(const Employee(empId: 'L1', name: 'Leela', designation: 'Lawyer'))
        ..add(const Employee(empId: 'A1', name: 'Bilal', phone: '9876543210'))
        ..add(const Employee(empId: 'N1', name: 'Neha', designation: 'Mason'))
        ..add(const Employee(empId: 'X1', name: 'Gone', active: false))
        ..add(const Employee(empId: 'D1', name: 'Deleted', deleted: true));
      onList('team-9', thisMonth, ['L1']);
      onList('team-2', thisMonth, ['A1']);
      await openEmployees(tester);

      Future<void> search(String text) async {
        await tester.enterText(
          find.widgetWithText(TextField, 'Search all employees'),
          text,
        );
        await tester.pumpAndSettle();
      }

      // By name, across every team, with their teams this month.
      await search('lee');
      expect(find.text('L1 · Lawyer\nLegal'), findsOneWidget);
      // By designation; Neha is on no list.
      await search('mason');
      expect(find.text('N1 · Mason\nNo team'), findsOneWidget);
      // By Emp ID, and by mobile number (spaces ignored).
      await search('a1');
      expect(find.text('A1\nAccounts'), findsOneWidget);
      await search('98765 432');
      expect(find.text('A1\nAccounts'), findsOneWidget);
      // People who left show as inactive; deleted people aren't searched.
      await search('g');
      expect(find.text('X1\nInactive'), findsOneWidget);
      await search('deleted');
      expect(find.text('No match'), findsOneWidget);

      // No team: only Neha. The supervisor puts her on Accounts.
      await tester.tap(find.byTooltip('Clear'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('No team (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Leela'), findsNothing);
      await tester.tap(find.text('Neha'));
      await tester.pumpAndSettle();
      await tapButton(tester, "Put on Accounts's list");
      expect(repo.savedList('team-2', thisMonth), ['A1', 'N1']);
    });
  });
}
