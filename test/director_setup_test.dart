import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/location/maps_link.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/designation.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/geo.dart';
import 'package:daily_attendance/core/models/machine.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

void main() {
  final realFollowLink = followLink;
  late FakeCompanyRepository repo;

  Future<void> openTab(WidgetTester tester, String tab) async {
    // Phone width, and tall enough that the longest form fits on screen.
    tester.view
      ..physicalSize = const Size(400, 3200)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final app = FakeAuthService(initial: const SignedIn(directorUser));
    await tester.pumpWidget(
      DailyAttendanceApp(
        auth: app,
        openCompany: (_) => repo,
        openEmployees: (_) => FakeEmployeeRepository(),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(
      find.descendant(of: find.byType(NavigationBar), matching: find.text(tab)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> fill(WidgetTester tester, String label, String text) =>
      tester.enterText(find.widgetWithText(TextFormField, label), text);

  Future<void> tapTooltip(WidgetTester tester, String tooltip) async {
    await tester.tap(find.byTooltip(tooltip));
    await tester.pump();
  }

  /// Taps a button by its text, preferring a real button over a title with
  /// the same words (e.g. "Add supervisor" is both).
  Future<void> tapButton(WidgetTester tester, String text) async {
    // Includes buttons scrolled out of view; ensureVisible brings them back.
    final label = find.text(text, skipOffstage: false);
    final button = find.ancestor(
      of: label,
      matching: find.byWidgetPredicate(
        (w) => w is ButtonStyleButton,
        skipOffstage: false,
      ),
    );
    final target = button.evaluate().isNotEmpty ? button.last : label.last;
    await tester.ensureVisible(target);
    await tester.tap(target);
    await tester.pumpAndSettle();
  }

  /// The People tab's "Add" asks for the designation of the new person.
  Future<void> startAdding(WidgetTester tester, String kind) async {
    await tapButton(tester, 'Add');
    await tester.tap(find.text(kind).last);
    await tester.pumpAndSettle();
  }

  setUp(() => repo = FakeCompanyRepository());

  group('teams', () {
    testWidgets('the director adds a team', (tester) async {
      await openTab(tester, 'Teams');
      expect(find.text('No teams yet'), findsOneWidget);

      await tapButton(tester, 'Add team');
      await fill(tester, 'Team name', '  Marketing ');
      await tapButton(tester, 'Add');

      expect(repo.teams.map((t) => t.name), ['Marketing']);
      expect(find.text('Marketing'), findsOneWidget);
      expect(find.text('No supervisor yet'), findsOneWidget);
    });

    testWidgets('two teams cannot share a name', (tester) async {
      repo.teams.add(const Team(id: 't1', name: 'Finance'));
      await openTab(tester, 'Teams');

      await tapButton(tester, 'Add team');
      await fill(tester, 'Team name', 'finance');
      await tapButton(tester, 'Add');

      expect(
        find.text('There is already a team with this name'),
        findsOneWidget,
      );
      expect(repo.teams, hasLength(1));
    });

    testWidgets('rename and delete a team', (tester) async {
      repo.teams.add(const Team(id: 't1', name: 'Legl'));
      repo.people.add(_supervisor('m1', 'Ravi', teamIds: ['t1']));
      await openTab(tester, 'Teams');
      expect(find.text('Ravi'), findsOneWidget);

      await tester.tap(find.byTooltip('Options for Legl'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Rename');
      await fill(tester, 'Team name', 'Legal');
      await tapButton(tester, 'Save');
      expect(repo.teams.single.name, 'Legal');

      await tester.tap(find.byTooltip('Options for Legal'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete');
      expect(find.textContaining('Its supervisor'), findsOneWidget);
      await tapButton(tester, 'Delete');

      expect(repo.teams, isEmpty);
      expect(repo.people.single.teamIds, isEmpty);
    });

    testWidgets('a team with employees cannot be deleted', (tester) async {
      repo.teams.add(const Team(id: 't1', name: 'Sales'));
      repo.employeeCounts['t1'] = 3;
      await openTab(tester, 'Teams');

      await tester.tap(find.byTooltip('Options for Sales'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete');
      await tapButton(tester, 'Delete');

      expect(find.textContaining('still has employees'), findsOneWidget);
      expect(repo.teams, hasLength(1));
    });

    testWidgets('the director sets where a team works, then removes it', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 't1', name: 'Site B'));
      await openTab(tester, 'Teams');
      expect(find.text('No location set'), findsOneWidget);

      await tester.tap(find.byTooltip('Options for Site B'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Enter location'));
      await tester.pumpAndSettle();
      expect(find.text('Location of Site B'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextField, 'Google Maps link or numbers'),
        '19.0760, 72.8777',
      );
      await tapButton(tester, 'Set location');

      expect(repo.teams.single.location, const GeoPoint(19.076, 72.8777));
      expect(find.text('Own site'), findsOneWidget);

      await tester.tap(find.byTooltip('Options for Site B'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Set location'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Use the main office'));
      await tester.pumpAndSettle();

      expect(repo.teams.single.location, isNull);
      expect(find.text('No location set'), findsOneWidget);
    });
  });

  group('people', () {
    testWidgets('the director adds a supervisor under a designation', (
      tester,
    ) async {
      repo.teams
        ..add(const Team(id: 't1', name: 'Sales'))
        ..add(const Team(id: 't2', name: 'Legal'));
      await openTab(tester, 'People');
      expect(find.text('No one added yet'), findsOneWidget);

      // Add asks for the designation first.
      await startAdding(tester, 'Supervisor');
      expect(find.text('Add Supervisor'), findsWidgets);
      await fill(tester, 'Name', 'Ravi Kumar');
      await fill(tester, 'Mobile number', '98765 43210');
      await tester.tap(find.widgetWithText(FilterChip, 'Sales'));
      await tester.tap(find.widgetWithText(FilterChip, 'Legal'));
      await tester.pump();
      await tapButton(tester, 'Add Supervisor');

      expect(find.text('Supervisor added'), findsOneWidget);
      expect(
        find.textContaining('Ravi Kumar can now log in with +91 98765 43210'),
        findsOneWidget,
      );
      await tapButton(tester, 'Done');

      final added = repo.people.single;
      expect(added.name, 'Ravi Kumar');
      expect(added.phone, '+919876543210');
      expect(added.role, UserRole.supervisor);
      expect(added.designationId, Designation.supervisorId);
      expect(added.teamIds, ['t2', 't1']);
      // Back on the list, under their designation, with their teams.
      expect(find.text('+91 98765 43210 · Legal, Sales'), findsOneWidget);
    });

    testWidgets('checks the number', (tester) async {
      repo.people.add(_supervisor('m1', 'Ravi'));
      await openTab(tester, 'People');

      await startAdding(tester, 'Supervisor');
      await fill(tester, 'Name', 'Another Ravi');
      await fill(tester, 'Mobile number', '12345');
      await tapButton(tester, 'Add Supervisor');
      expect(find.text('Enter a valid 10-digit mobile number'), findsOneWidget);

      // Already in the company, typed another way.
      await fill(tester, 'Mobile number', '+91 98000 00001');
      await tapButton(tester, 'Add Supervisor');
      expect(find.text('Ravi already has this number'), findsOneWidget);
      expect(repo.people, hasLength(1));
    });

    testWidgets('the director edits teams and deactivates a supervisor', (
      tester,
    ) async {
      repo.teams
        ..add(const Team(id: 't1', name: 'Sales'))
        ..add(const Team(id: 't2', name: 'Legal'));
      repo.people.add(_supervisor('m1', 'Ravi', teamIds: ['t1']));
      await openTab(tester, 'People');

      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      // The number is their login, so it's shown but not editable.
      expect(find.widgetWithText(TextFormField, 'Mobile number'), findsNothing);
      expect(find.text('+91 98000 00001'), findsOneWidget);

      await tester.tap(find.widgetWithText(FilterChip, 'Legal'));
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tapButton(tester, 'Save changes');
      expect(find.text('Deactivate Ravi?'), findsOneWidget);
      await tapButton(tester, 'Deactivate');

      final edited = repo.people.single;
      expect(edited.active, isFalse);
      // In the order the teams are listed (by name).
      expect(edited.teamIds, ['t2', 't1']);
      expect(find.text('Inactive'), findsOneWidget);
    });

    testWidgets('a supervisor who still has machines: warned, then allowed', (
      tester,
    ) async {
      repo.people.add(_supervisor('m1', 'Ravi'));
      MachineIssue issued(String id, String machineId, String name, int n) =>
          MachineIssue(
            id: id,
            machineId: machineId,
            machineName: name,
            quantity: n,
            date: Day(2026, 12, 1),
            supervisorPhone: '+919800000001',
            supervisorName: 'Ravi',
            teamId: '',
            teamName: '',
            byPhone: '+919800000009',
            byName: 'Meena',
          );
      repo.machineIssues.addAll([
        issued('i1', 'M-0004', 'Drill machine', 2),
        issued('i2', 'M-0004', 'Drill machine', 1),
        issued('i3', 'M-0002', 'Mixer', 1),
      ]);
      await openTab(tester, 'People');

      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(Switch));
      await tester.pump();
      await tapButton(tester, 'Save changes');
      expect(
        find.textContaining(
          'Ravi still has 1 × Mixer (M-0002) and 3 × Drill machine (M-0004). '
          'The machines stay listed under them',
        ),
        findsOneWidget,
      );
      await tapButton(tester, 'Deactivate anyway');
      expect(repo.people.single.active, isFalse);

      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete Ravi');
      expect(find.textContaining('Ravi still has'), findsOneWidget);
      await tapButton(tester, 'Delete anyway');
      expect(repo.people, isEmpty);
    });

    testWidgets('the director deletes someone and adds them again', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 't1', name: 'Sales'));
      repo.people.add(_supervisor('m1', 'Ravi', teamIds: ['t1']));
      await openTab(tester, 'People');

      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete Ravi');
      expect(find.text('Delete Ravi?'), findsOneWidget);
      await tapButton(tester, 'Delete');

      // Their profile is gone (the number is free), but they're listed as
      // deleted, in red.
      expect(repo.people, isEmpty);
      expect(repo.deleted.single.phone, '+919800000001');
      final name = tester.widget<Text>(find.text('Ravi (deleted)'));
      expect(name.style?.color, isNotNull);

      // Tapping them adds the same number again.
      await tester.tap(find.text('Ravi (deleted)'));
      await tester.pumpAndSettle();
      expect(find.text('Add Ravi again as'), findsOneWidget);
      await tester.tap(find.text('Supervisor').last);
      await tester.pumpAndSettle();
      expect(find.widgetWithText(TextFormField, '98000 00001'), findsOneWidget);
      await tapButton(tester, 'Add Supervisor');
      await tapButton(tester, 'Done');

      expect(repo.deleted, isEmpty);
      expect(repo.people.single.phone, '+919800000001');
      expect(find.text('Ravi (deleted)'), findsNothing);
    });

    testWidgets('an accountant is added under the Accountant designation', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 't1', name: 'Sales'));
      await openTab(tester, 'People');

      await startAdding(tester, 'Accountant');
      // Custom access sees every team, so there are none to pick.
      expect(find.byType(FilterChip), findsNothing);
      expect(find.textContaining('See only'), findsWidgets);
      await fill(tester, 'Name', 'Meena');
      await fill(tester, 'Mobile number', '98111 22233');
      await tapButton(tester, 'Add Accountant');
      expect(find.text('Accountant added'), findsOneWidget);
      await tapButton(tester, 'Done');

      final added = repo.people.single;
      expect(added.role, UserRole.accountant);
      expect(added.perms, Perm.seeOnly);
      expect(added.teamIds, isEmpty);
      expect(find.text('+91 98111 22233 · See only'), findsOneWidget);
    });

    testWidgets('moving someone to another designation changes their access', (
      tester,
    ) async {
      repo.teams.add(const Team(id: 't1', name: 'Sales'));
      repo.people.add(_supervisor('m1', 'Ravi', teamIds: ['t1']));
      await openTab(tester, 'People');

      await tester.tap(find.text('Ravi'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownButtonFormField<String>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accountant').last);
      await tester.pumpAndSettle();
      // No teams for Custom access.
      expect(find.byType(FilterChip), findsNothing);
      await tapButton(tester, 'Save changes');

      final moved = repo.people.single;
      expect(moved.role, UserRole.accountant);
      expect(moved.designationId, Designation.accountantId);
      expect(moved.teamIds, isEmpty);
      expect(moved.perms, Perm.seeOnly);
    });

    testWidgets('without designations, Add points to Personnel', (
      tester,
    ) async {
      repo.designations.clear();
      await openTab(tester, 'People');
      await tapButton(tester, 'Add');
      expect(find.text('No designations yet'), findsOneWidget);
      await tester.tap(find.text('Open Personnel'));
      await tester.pumpAndSettle();
      expect(find.text('Personnel'), findsWidgets);
      expect(find.text('Add designation'), findsOneWidget);
    });

    testWidgets('the director who set up the company is shown, not editable', (
      tester,
    ) async {
      repo.people
        ..add(
          const AppUser(
            phone: '+919000000001',
            companyId: 'company-1',
            role: UserRole.director,
            name: 'Test director',
          ),
        )
        ..add(_supervisor('m1', 'Ravi'));
      await openTab(tester, 'People');
      expect(find.text('+91 90000 00001 · Set up the company'), findsOneWidget);
      await tester.tap(find.text('Test director'));
      await tester.pumpAndSettle();
      expect(find.text('Save changes'), findsNothing);
    });

    testWidgets('people from before designations are set up once', (
      tester,
    ) async {
      await openTab(tester, 'Dashboard');
      expect(repo.setUps, 1);
    });
  });

  group('personnel', () {
    Future<void> openPersonnel(WidgetTester tester) async {
      await openTab(tester, 'Settings');
      await tapButton(tester, 'Designations and access');
    }

    testWidgets('lists designations with their access and people', (
      tester,
    ) async {
      repo.people.add(
        _supervisor('m1', 'Ravi').withDesignation(supervisorDesignation),
      );
      await openPersonnel(tester);
      expect(find.text('Supervisor · 1 person'), findsOneWidget);
      expect(find.text('See only · 0 people'), findsOneWidget);
    });

    testWidgets('the director adds a designation with Custom access', (
      tester,
    ) async {
      await openPersonnel(tester);
      await tapButton(tester, 'Add designation');
      await fill(tester, 'Designation', 'supervisor');
      await tapButton(tester, 'Add designation');
      expect(
        find.text('There is already a designation with this name'),
        findsOneWidget,
      );

      await fill(tester, 'Designation', ' HR ');
      await tester.tap(find.text('Custom'));
      await tester.pumpAndSettle();
      // Starts as See only; the Accountant set is one tap away.
      expect(
        find.text('Everyone who logs in sees daily rates and pay.'),
        findsOneWidget,
      );
      await tester.tap(find.widgetWithText(ChoiceChip, 'Accountant'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Add designation');
      final hr = repo.designations.last;
      expect(hr.name, 'HR');
      expect(hr.access, UserRole.accountant);
      expect(hr.perms, Perm.accountant);
      expect(find.text('Accountant · 0 people'), findsOneWidget);
    });

    testWidgets("Supervisor access can change others' attendance when ticked "
        '(Phase 20)', (tester) async {
      repo.people.add(
        _supervisor('m1', 'Ravi').withDesignation(supervisorDesignation),
      );
      await openPersonnel(tester);
      await tester.tap(find.text('Supervisor · 1 person'));
      await tester.pumpAndSettle();
      final tick = find.widgetWithText(
        CheckboxListTile,
        'Can change attendance another person saved first',
      );
      expect(tester.widget<CheckboxListTile>(tick).value, isFalse);
      await tester.ensureVisible(tick);
      await tester.tap(tick);
      await tester.pump();
      await tapButton(tester, 'Save changes');

      final supervisor = repo.designations.firstWhere(
        (d) => d.id == Designation.supervisorId,
      );
      expect(supervisor.perms, {Perm.attendanceOthers});
      expect(repo.people.single.perms, {Perm.attendanceOthers});
      expect(
        find.text("Supervisor · changes others' attendance · 1 person"),
        findsOneWidget,
      );
      // Switching to Custom drops it.
      expect(
        Designation.allowedFor(UserRole.accountant, {Perm.attendanceOthers}),
        isEmpty,
      );
    });

    test("the firm's Accountant designation gets the Accountant set, once", () {
      Map<String, dynamic> saved(Object? perms, {bool marked = false}) => {
        'name': 'Accountant',
        'access': 'accountant',
        'perms': ?perms,
        if (marked) Designation.accountantSetKey: true,
      };
      bool needs(Map<String, dynamic> data, [String id = 'accountant']) =>
          Designation.needsAccountantSet(id, data);
      // As made: View only from before Phase 10 (no list), or See only.
      expect(needs(saved(null)), isTrue);
      expect(needs(saved(Perm.keysOf(Perm.viewOnly))), isTrue);
      expect(needs(saved(Perm.keysOf(Perm.seeOnly))), isTrue);
      // Already switched, or saved by the director since: kept.
      expect(needs(saved(null, marked: true)), isFalse);
      expect(needs(saved(Perm.keysOf(Perm.seeOnly), marked: true)), isFalse);
      // The director's own choice of rights: kept.
      expect(needs(saved(Perm.keysOf({Perm.attendanceSee}))), isFalse);
      expect(needs(saved(Perm.keysOf(Perm.accountant))), isFalse);
      // Only that designation, with Custom access.
      expect(needs(saved(null), 'hr'), isFalse);
      expect(needs({...saved(null), 'access': 'supervisor'}), isFalse);

      // Saving it marks it; other designations aren't.
      expect(
        accountantDesignation.toMap()[Designation.accountantSetKey],
        isTrue,
      );
      expect(
        supervisorDesignation.toMap().containsKey(Designation.accountantSetKey),
        isFalse,
      );
    });

    test('a designation reads and writes its supervisor tick', () {
      final d = Designation.fromMap('lead', {
        'name': 'Lead',
        'access': 'supervisor',
        'perms': ['attendance.others', 'people.see'],
      })!;
      expect(d.perms, {Perm.attendanceOthers});
      expect(d.toMap()['perms'], ['attendance.others']);
      expect(d.changesOthersAttendance, isTrue);
      final plain = Designation.fromMap('s', {
        'name': 'S',
        'access': 'supervisor',
      })!;
      expect(plain.perms, isEmpty);
      expect(plain.toMap()['perms'], isEmpty);
    });

    testWidgets('director access has no list of rights', (tester) async {
      await openPersonnel(tester);
      await tapButton(tester, 'Add designation');
      await fill(tester, 'Designation', 'Partner');
      await tester.tap(find.text('Same as director'));
      await tester.pumpAndSettle();
      expect(find.byType(CheckboxListTile), findsNothing);
      await tapButton(tester, 'Add designation');
      expect(repo.designations.last.perms, isEmpty);
      expect(repo.designations.last.access, UserRole.director);
    });

    testWidgets('ticking a right ticks See, and everyone with it follows', (
      tester,
    ) async {
      repo.people.add(
        _supervisor('m1', 'Meena').withDesignation(accountantDesignation),
      );
      await openPersonnel(tester);
      await tester.tap(find.text('Accountant'));
      await tester.pumpAndSettle();
      // Untick Teams' See, then tick Teams' Delete: See comes back.
      final teamsSee = find.byType(CheckboxListTile).at(7);
      await tester.ensureVisible(teamsSee);
      await tester.tap(teamsSee);
      await tester.pump();
      final delete = find.widgetWithText(CheckboxListTile, 'Delete').first;
      await tester.ensureVisible(delete);
      await tester.tap(delete);
      await tester.pump();
      await tapButton(tester, 'Save changes');
      final perms = repo.designations
          .firstWhere((d) => d.id == Designation.accountantId)
          .perms;
      expect(perms, containsAll([Perm.teamsSee, Perm.teamsDelete]));
      expect(perms, isNot(contains(Perm.employeesDelete)));
      expect(repo.people.single.perms, perms);
    });

    testWidgets("a designation someone has can't be deleted", (tester) async {
      repo.people.add(
        _supervisor('m1', 'Ravi').withDesignation(supervisorDesignation),
      );
      await openPersonnel(tester);
      await tester.tap(find.text('Supervisor'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete designation');
      await tapButton(tester, 'Delete');
      expect(find.text('Someone still has this designation.'), findsOneWidget);
      expect(repo.designations, hasLength(2));

      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Accountant'));
      await tester.pumpAndSettle();
      await tapButton(tester, 'Delete designation');
      await tapButton(tester, 'Delete');
      expect(repo.designations.map((d) => d.name), ['Supervisor']);
    });
  });

  group('settings', () {
    testWidgets('the director changes the rules and saves them', (
      tester,
    ) async {
      await openTab(tester, 'Settings');
      expect(find.text('9:30 AM'), findsOneWidget);
      expect(find.text('7 d'), findsOneWidget);

      await tapTooltip(tester, 'More edit window days');
      expect(find.text('Half day'), findsNothing);
      await fill(tester, 'Company name', 'Acme Pvt Ltd');
      await tapButton(tester, 'Save changes');

      expect(repo.company.name, 'Acme Pvt Ltd');
      expect(repo.company.settings.supervisorEditDays, 8);
      expect(find.text('Settings saved'), findsOneWidget);
    });

    testWidgets('the director enters the office location from Google Maps', (
      tester,
    ) async {
      await openTab(tester, 'Settings');
      await tapButton(tester, 'Enter location');

      await tester.enterText(
        find.widgetWithText(TextField, 'Google Maps link or numbers'),
        'somewhere',
      );
      await tapButton(tester, 'Set location');
      expect(
        find.text(
          'No location found. Paste a Google Maps link, or numbers like '
          '28.6139, 77.2090',
        ),
        findsOneWidget,
      );

      await tester.enterText(
        find.widgetWithText(TextField, 'Google Maps link or numbers'),
        '28.613939, 77.209021',
      );
      await tapButton(tester, 'Set location');
      expect(find.text('Office set'), findsOneWidget);

      await tapButton(tester, 'Save changes');
      expect(
        repo.company.settings.office,
        const GeoPoint(28.613939, 77.209021),
      );
    });

    testWidgets('a shared short Google Maps link is followed', (tester) async {
      final asked = <Uri>[];
      followLink = (link) async {
        asked.add(link);
        return [
          'https://maps.google.com/?q=India+Gate',
          'https://www.google.com/maps/place/India+Gate/@28.6129,77.2295,17z',
        ];
      };
      addTearDown(() => followLink = realFollowLink);

      await openTab(tester, 'Settings');
      await tapButton(tester, 'Enter location');
      await tester.enterText(
        find.widgetWithText(TextField, 'Google Maps link or numbers'),
        'India Gate https://maps.app.goo.gl/AbC123xyz',
      );
      await tapButton(tester, 'Set location');

      expect(asked, [Uri.parse('https://maps.app.goo.gl/AbC123xyz')]);
      await tapButton(tester, 'Save changes');
      expect(repo.company.settings.office, const GeoPoint(28.6129, 77.2295));
    });

    testWidgets('a shared link without the exact spot is explained', (
      tester,
    ) async {
      followLink = (_) async => ['https://maps.google.com/?q=India+Gate'];
      addTearDown(() => followLink = realFollowLink);

      await openTab(tester, 'Settings');
      await tapButton(tester, 'Enter location');
      await tester.enterText(
        find.widgetWithText(TextField, 'Google Maps link or numbers'),
        'https://maps.app.goo.gl/AbC123xyz',
      );
      await tapButton(tester, 'Set location');

      expect(find.textContaining('not the exact spot'), findsOneWidget);
      expect(repo.company.settings.office, isNull);
    });

    testWidgets('deleting the company needs the Excel first, then the name', (
      tester,
    ) async {
      await openTab(tester, 'Settings');
      await tapButton(tester, 'Delete Acme');
      expect(find.text('Delete Acme?'), findsOneWidget);

      Finder deleteButton() => find.ancestor(
        of: find.text('Delete company'),
        matching: find.byWidgetPredicate((w) => w is ButtonStyleButton),
      );
      bool enabled() =>
          tester.widget<ButtonStyleButton>(deleteButton()).enabled;

      // The name can't be typed until the attendance is downloaded.
      expect(tester.widget<TextField>(find.byType(TextField)).enabled, isFalse);
      expect(enabled(), isFalse);
      await tapButton(tester, 'Download Excel');
      // Nothing was ever marked here, so there is nothing to keep.
      expect(find.textContaining('nothing to keep'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Acme Ltd');
      await tester.pump();
      expect(enabled(), isFalse);
      await tester.enterText(find.byType(TextField), 'acme');
      await tester.pump();
      expect(enabled(), isTrue);
      await tester.ensureVisible(deleteButton());
      await tester.tap(deleteButton());
      await tester.pumpAndSettle();
      expect(repo.companyDeleted, isTrue);
    });

    testWidgets('undo puts back the saved settings', (tester) async {
      await openTab(tester, 'Settings');
      await tapTooltip(tester, 'More edit window days');
      expect(find.text('8 d'), findsOneWidget);

      await tapButton(tester, 'Undo changes');
      expect(find.text('7 d'), findsOneWidget);
    });
  });

  group('permsDescription', () {
    test('the Accountant set: what they see and what they change', () {
      expect(
        permsDescription(Perm.accountant),
        'Sees attendance, employees, teams, people who log in, settings, '
        'reports and Excel, machinery register, and team expenses. '
        'Can also change: '
        'Employees: add and change, and their team lists; deactivate and '
        'turn back on. Daily rates and pay: set and change daily rates. '
        'Advance payments: add, and add notes to them. Wage payments: '
        'record, and add notes to them. Machinery register: '
        'add machines, issue them, record returns and losses, add notes. '
        'Team expenses: add expenses and rentals, rename or hide categories; '
        'manage rentals (end one, change its rent); record supervisors\' '
        'money.',
      );
    });

    test('See only changes nothing; nothing ticked says so', () {
      expect(permsDescription(Perm.seeOnly), endsWith('Changes nothing.'));
      expect(permsDescription({}), contains('empty screen'));
    });
  });

  group('GeoPoint.parse', () {
    test('reads coordinates copied from Google Maps', () {
      expect(
        GeoPoint.parse(' 28.613939, 77.209021 '),
        const GeoPoint(28.613939, 77.209021),
      );
      expect(
        GeoPoint.parse('28.6139° N, 77.2090° E'),
        const GeoPoint(28.6139, 77.2090),
      );
      expect(
        GeoPoint.parse('33.8688° S, 151.2093° E'),
        const GeoPoint(-33.8688, 151.2093),
      );
      expect(
        GeoPoint.parse('-33.8688 151.2093'),
        const GeoPoint(-33.8688, 151.2093),
      );
    });

    test('reads full Google Maps links', () {
      expect(
        GeoPoint.parse('https://www.google.com/maps/@28.6139,77.209,17z'),
        const GeoPoint(28.6139, 77.209),
      );
      expect(
        GeoPoint.parse(
          'https://www.google.com/maps/place/India+Gate/@28.61,77.22,15z/'
          'data=!3m1!4b1!4m6!3m5!1s0x0:0x0!8m2!3d28.6129!4d77.2295',
        ),
        const GeoPoint(28.6129, 77.2295),
      );
      expect(
        GeoPoint.parse(
          'https://www.google.com/maps/search/?api=1&query=12.97,77.59',
        ),
        const GeoPoint(12.97, 77.59),
      );
    });

    test('refuses anything else', () {
      expect(GeoPoint.parse(''), isNull);
      expect(GeoPoint.parse('Connaught Place'), isNull);
      expect(GeoPoint.parse('12 34'), isNull);
      expect(GeoPoint.parse('95.0, 77.2'), isNull);
      expect(GeoPoint.parse('https://maps.app.goo.gl/AbC123'), isNull);
    });
  });

  group('CompanySettings', () {
    test('falls back to defaults for bad stored values', () {
      final s = CompanySettings.fromMap({
        'officeStart': '9:30',
        'officeEnd': '17:00',
        'halfDayBelowHours': 'four',
      });
      expect(s.officeStart, '09:30');
      expect(s.officeEnd, '17:00');
      expect(s.halfDayBelowHours, 4);
      expect(CompanySettings.fromMap(null), CompanySettings.defaults);
    });
  });
}

/// [id] is 'm1' to 'm9', giving +919800000001 to +919800000009.
AppUser _supervisor(
  String id,
  String name, {
  List<String> teamIds = const [],
}) => AppUser(
  phone: '+91980000000${id.substring(1)}',
  companyId: 'company-1',
  role: UserRole.supervisor,
  name: name,
  teamIds: teamIds,
);

extension on AppUser {
  AppUser withDesignation(Designation d) => AppUser(
    phone: phone,
    companyId: companyId,
    role: d.access,
    name: name,
    teamIds: teamIds,
    active: active,
    designationId: d.id,
    perms: d.perms,
  );
}
