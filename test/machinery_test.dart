import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/export/machinery_workbook.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/added_note.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/machine.dart';
import 'package:daily_attendance/core/photos/photo_picker.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/machinery/machinery_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';
import 'reports_test.dart' show unzip;

class _FakeBillPicker extends PhotoPicker {
  Uint8List? next;

  @override
  Future<Uint8List?> pick(PhotoFrom from) async => next;
}

/// A 1x1 PNG.
final png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  ),
);

void main() {
  final bought = Day(2026, 11, 2);

  Machine machine(
    String id, {
    String name = 'Drill machine',
    int quantity = 5,
    double price = 42000,
    List<AddedNote> notes = const [],
  }) => Machine(
    id: id,
    name: name,
    quantity: quantity,
    purchaseDate: bought,
    totalPrice: price,
    supplier: 'Sharma Tools',
    byPhone: '+919800000009',
    byName: 'Meena',
    notes: notes,
  );

  IssueEvent event(IssueEventKind kind, int n, {String note = ''}) =>
      IssueEvent(
        id: '${kind.name}$n',
        kind: kind,
        quantity: n,
        date: Day(2026, 11, 20),
        note: note,
        byPhone: '+919800000009',
        byName: 'Meena',
      );

  MachineIssue issue(
    String id, {
    String machineId = 'M-0001',
    int quantity = 3,
    String teamId = 'team-1',
    String teamName = 'Sector 122',
    String supervisorPhone = '+919000000011',
    String supervisorName = 'Ravi',
    List<IssueEvent> events = const [],
    List<AddedNote> notes = const [],
  }) => MachineIssue(
    id: id,
    machineId: machineId,
    machineName: 'Drill machine',
    quantity: quantity,
    date: Day(2026, 11, 10),
    supervisorPhone: supervisorPhone,
    supervisorName: supervisorName,
    teamId: teamId,
    teamName: teamName,
    byPhone: '+919800000009',
    byName: 'Meena',
    events: events,
    notes: notes,
  );

  const ravi = AppUser(
    phone: '+919000000011',
    companyId: 'company-1',
    role: UserRole.supervisor,
    name: 'Ravi',
    teamIds: ['team-1'],
  );
  const kiran = AppUser(
    phone: '+919000000012',
    companyId: 'company-1',
    role: UserRole.supervisor,
    name: 'Kiran',
    teamIds: ['team-2', 'team-3'],
  );

  late FakeEmployeeRepository repo;
  late _FakeBillPicker picker;

  setUp(() {
    repo = FakeEmployeeRepository()
      ..isAccountant = true
      ..perms = Perm.accountant;
    repo.teams.addAll(const [
      Team(id: 'team-1', name: 'Sector 122'),
      Team(id: 'team-2', name: 'Noida site'),
      Team(id: 'team-3', name: 'Office'),
    ]);
    repo.supervisors.addAll([ravi, kiran]);
    picker = _FakeBillPicker();
    PhotoPicker.instance = picker;
  });
  tearDown(() => PhotoPicker.instance = const DevicePhotoPicker());

  group('the register', () {
    test('machine IDs: M-0001 onwards', () {
      expect(Machine.idFor(1), 'M-0001');
      expect(Machine.idFor(42), 'M-0042');
      expect(Machine.idFor(12345), 'M-12345');
    });

    test('price per machine is the total over the quantity', () {
      expect(
        machine('M-0001', quantity: 3, price: 1000).pricePerMachine,
        333.33,
      );
    });

    test('where the machines are: bought = store + out + lost + broken', () {
      final m = machine('M-0001', quantity: 10);
      final stock = MachineStock.of(m, [
        issue(
          'i1',
          quantity: 4,
          events: [
            event(IssueEventKind.returned, 1),
            event(IssueEventKind.broken, 1),
          ],
        ),
        issue('i2', quantity: 3, events: [event(IssueEventKind.lost, 1)]),
        // Another machine's.
        issue('i3', machineId: 'M-0002', quantity: 9),
      ]);
      expect(stock.out, 4);
      expect(stock.lost, 1);
      expect(stock.broken, 1);
      expect(stock.inStore, 4);
      expect(
        stock.summary,
        '10 bought · 4 in store · 4 out · 1 lost · 1 broken',
      );
    });

    test('issue entries read back with their returns and notes', () {
      final i = MachineIssue.fromMap('i1', {
        'machineId': 'M-0001',
        'machineName': 'Drill machine',
        'quantity': 3,
        'date': '2026-11-10',
        'supervisorPhone': '+919000000011',
        'supervisorName': 'Ravi',
        'teamId': 'team-1',
        'teamName': 'Sector 122',
        'byPhone': '+919800000009',
        'byName': 'Meena',
        'events': {
          'e2': {
            'kind': 'broken',
            'quantity': 1,
            'date': '2026-11-21',
            'at': DateTime(2026, 11, 21),
          },
          'e1': {
            'kind': 'returned',
            'quantity': 1,
            'date': '2026-11-20',
            'at': DateTime(2026, 11, 20),
          },
          'bad': {'kind': 'stolen', 'quantity': 1, 'date': '2026-11-20'},
        },
        'notes': {
          'n1': {'text': 'For Team B', 'byPhone': '+919800000009'},
        },
      })!;
      expect(i.events.map((e) => e.kind), [
        IssueEventKind.returned,
        IssueEventKind.broken,
      ]);
      expect(i.out, 1);
      expect(i.notes.single.text, 'For Team B');
    });
  });

  group('the Excel file', () {
    late Map<String, String> files;

    setUp(() {
      files = unzip(
        machineryWorkbook(
          [
            machine('M-0002', name: 'Mixer', quantity: 1, price: 9000),
            machine(
              'M-0001',
              quantity: 4,
              price: 42000,
              notes: const [
                AddedNote(
                  id: 'n1',
                  text: 'Price should be ₹40,000',
                  byPhone: '+919800000009',
                  byName: 'Meena',
                ),
              ],
            ),
          ],
          [
            issue(
              'i1',
              quantity: 3,
              events: [
                event(IssueEventKind.returned, 1),
                event(IssueEventKind.lost, 1, note: 'Left at the site'),
              ],
            ),
          ],
        ),
      );
    });

    test('a Machines sheet with the price per machine as a formula', () {
      final sheet = files['xl/worksheets/sheet1.xml']!;
      expect(files['xl/workbook.xml'], contains('name="Machines"'));
      expect(sheet, contains('Price per machine'));
      // M-0001 is first, on row 2.
      expect(sheet.indexOf('M-0001'), lessThan(sheet.indexOf('M-0002')));
      expect(sheet, contains('<f>IF(C2=0,0,E2/C2)</f>'));
      expect(sheet, contains('<v>10500</v>'));
      expect(sheet, contains('Note by Meena: Price should be ₹40,000'));
      expect(sheet, contains('Sharma Tools'));
      // The totals add up the machines.
      expect(sheet, contains('<f>SUM(C2:C3)</f>'));
    });

    test('an Issues sheet with what happened and what is still out', () {
      final sheet = files['xl/worksheets/sheet2.xml']!;
      expect(files['xl/workbook.xml'], contains('name="Issues"'));
      expect(sheet, contains('Sector 122'));
      expect(sheet, contains('Ravi'));
      // The supervisor first, then the team or site noted.
      expect(
        sheet.indexOf('Supervisor'),
        lessThan(sheet.indexOf('Team or site')),
      );
      expect(sheet.indexOf('Ravi'), lessThan(sheet.indexOf('Sector 122')));
      expect(sheet, contains('<f>E2-G2-H2-I2</f>'));
      expect(
        sheet,
        contains('1 returned 20-11-2026; 1 lost 20-11-2026 (Left at the site)'),
      );
    });
  });

  group('the register page', () {
    Future<void> openPage(WidgetTester tester, {ShareCall? onShare}) async {
      tester.view
        ..physicalSize = const Size(400, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: MachineryPage(
            repository: repo,
            share: ({
              required fileName,
              required bytes,
              required mimeType,
              required subject,
              origin,
            }) async => onShare?.call(fileName, bytes),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> fill(WidgetTester tester, String label, String text) =>
        tester.enterText(find.widgetWithText(TextFormField, label), text);

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('the accountant adds machines; each gets the next ID', (
      tester,
    ) async {
      await openPage(tester);
      expect(find.text('No machines yet'), findsOneWidget);

      await tap(tester, find.text('Add machine'));
      await fill(tester, 'Machine', 'Drill machine');
      await fill(tester, 'Quantity bought', '4');
      await fill(tester, 'Total price (for all of them)', '42000');
      await fill(tester, 'Supplier (optional)', 'Sharma Tools');
      picker.next = png;
      await tap(tester, find.text('Add photo'));
      await tap(tester, find.text('Gallery'));
      await tap(tester, find.text('Save machine'));
      expect(find.text('Save 4 × Drill machine?'), findsOneWidget);
      expect(find.textContaining('₹10,500 each'), findsOneWidget);
      expect(find.textContaining("can't be changed"), findsOneWidget);
      await tap(tester, find.text('Save'));

      expect(find.text('Saved as M-0001.'), findsOneWidget);
      final m = repo.machines.single;
      expect(m.id, 'M-0001');
      expect(m.quantity, 4);
      expect(m.totalPrice, 42000);
      expect(m.supplier, 'Sharma Tools');
      expect(repo.machineBills['M-0001'], png);
      expect(find.text('Drill machine · M-0001'), findsOneWidget);
      expect(find.text('4 bought · 4 in store'), findsOneWidget);

      // A wrong one deleted doesn't free its ID.
      await repo.deleteMachine('M-0001');
      await tap(tester, find.text('Add machine'));
      await fill(tester, 'Machine', 'Mixer');
      await fill(tester, 'Total price (for all of them)', '9000');
      await tap(tester, find.text('Save machine'));
      expect(find.textContaining('No bill photo'), findsOneWidget);
      await tap(tester, find.text('Save'));
      expect(repo.machines.single.id, 'M-0002');
    });

    testWidgets('a machine needs a name, a quantity and a price', (
      tester,
    ) async {
      await openPage(tester);
      await tap(tester, find.text('Add machine'));
      await fill(tester, 'Quantity bought', '0');
      await tap(tester, find.text('Save machine'));
      expect(find.text('Type what was bought'), findsOneWidget);
      expect(find.text('How many: 1 or more'), findsOneWidget);
      expect(find.text('Type the price in rupees'), findsOneWidget);
      expect(repo.machines, isEmpty);
    });

    testWidgets('issuing: the supervisor, a team noted, and no more than in '
        'store', (tester) async {
      repo.machines.add(machine('M-0001', quantity: 5));
      repo.machineIssues.add(issue('i1', quantity: 3));
      await openPage(tester);
      expect(find.text('5 bought · 2 in store · 3 out'), findsOneWidget);
      await tap(tester, find.text('Drill machine · M-0001'));
      expect(find.text('₹8,400'), findsOneWidget);

      await tap(tester, find.text('Issue to a supervisor'));
      expect(find.text('2 in the store'), findsOneWidget);
      await fill(tester, 'Quantity', '3');
      await tap(tester, find.text('Issue'));
      expect(find.text('Only 2 in the store'), findsOneWidget);
      expect(find.text('Pick who it is issued to'), findsOneWidget);

      await fill(tester, 'Quantity', '2');
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Kiran').last);
      // Kiran has two teams, so neither is picked for them.
      expect(find.text('None'), findsOneWidget);
      await tap(tester, find.byType(DropdownButtonFormField<String>));
      expect(find.text('Sector 122'), findsNothing);
      await tap(tester, find.text('Office').last);
      await tap(tester, find.text('Issue'));
      expect(find.text('Issue 2 × Drill machine?'), findsOneWidget);
      expect(
        find.textContaining('0 will be left in the store'),
        findsOneWidget,
      );
      await tap(tester, find.text('Save'));

      final added = repo.machineIssues.last;
      expect(added.quantity, 2);
      expect(added.supervisorName, 'Kiran');
      expect(added.teamId, 'team-3');
      expect(added.teamName, 'Office');
      expect(find.text('None in store'), findsOneWidget);
      // Where they are: with each supervisor.
      expect(find.text('Out with supervisors'), findsOneWidget);
      expect(find.text('3 with them'), findsOneWidget); // Ravi
      expect(find.text('2 with them'), findsOneWidget); // Kiran
    });

    testWidgets('the team is only noted: none, or one of theirs', (
      tester,
    ) async {
      repo.machines.add(machine('M-0001'));
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      await tap(tester, find.text('Issue to a supervisor'));
      await fill(tester, 'Quantity', '1');
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Kiran').last);
      await tap(tester, find.text('Issue'));
      // Kiran's issue: no team noted.
      expect(find.textContaining('to Kiran, on'), findsOneWidget);
      await tap(tester, find.text('Save'));
      final added = repo.machineIssues.single;
      expect(added.supervisorPhone, kiran.phone);
      expect(added.teamId, '');
      expect(added.hasTeam, isFalse);
      expect(find.text('Issued.'), findsOneWidget);
      // No team noted: just who has them.
      expect(find.text('To Kiran'), findsOneWidget);
    });

    testWidgets("a supervisor with one team gets it picked; none: issued to "
        'them', (tester) async {
      repo.supervisors.add(
        const AppUser(
          phone: '+919000000013',
          companyId: 'company-1',
          role: UserRole.supervisor,
          name: 'Suresh',
        ),
      );
      repo.machines.add(machine('M-0001'));
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      await tap(tester, find.text('Issue to a supervisor'));
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Ravi').last);
      expect(find.text('Sector 122'), findsOneWidget);
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Suresh').last);
      expect(
        find.text('Suresh has no teams. The machines are issued to them.'),
        findsOneWidget,
      );
      await fill(tester, 'Quantity', '2');
      await tap(tester, find.text('Issue'));
      await tap(tester, find.text('Save'));
      final added = repo.machineIssues.single;
      expect(added.supervisorName, 'Suresh');
      expect(added.teamName, '');
    });

    testWidgets('returns, losses and notes are added; nothing is changed', (
      tester,
    ) async {
      repo.machines.add(machine('M-0001', quantity: 5));
      repo.machineIssues.add(issue('i1', quantity: 3));
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      expect(find.text('3 still out'), findsOneWidget);

      await tap(tester, find.byTooltip('More for this issue entry'));
      expect(find.text('Delete'), findsNothing);
      await tap(tester, find.text('Returned to store'));
      // All of them by default.
      await fill(tester, 'How many', '4');
      await tap(tester, find.text('Save'));
      expect(find.text('Only 3 out'), findsOneWidget);
      await fill(tester, 'How many', '2');
      await tap(tester, find.text('Save'));
      expect(find.text('Returned recorded.'), findsOneWidget);

      await tap(tester, find.byTooltip('More for this issue entry'));
      // The menu's, not the Broken count.
      await tap(tester, find.text('Broken').last);
      await fill(tester, 'How many', '1');
      await fill(tester, 'What happened (optional)', 'Fell from the scaffold');
      await tap(tester, find.text('Save'));

      final i = repo.machineIssues.single;
      expect(i.returned, 2);
      expect(i.broken, 1);
      expect(i.out, 0);
      expect(
        find.textContaining('None out: 2 returned, 1 broken'),
        findsOneWidget,
      );
      expect(find.textContaining('Fell from the scaffold'), findsOneWidget);
      expect(find.text('4'), findsOneWidget); // in store
      // Nothing left out: only a note can be added now.
      await tap(tester, find.byTooltip('More for this issue entry'));
      expect(find.text('Returned to store'), findsNothing);
      // The menu's (the machine has its own button too).
      await tap(tester, find.text('Add a note').last);
      await tester.enterText(find.byType(TextField), 'This was for Team B');
      await tester.pump();
      await tap(tester, find.text('Add note'));
      expect(i.quantity, 3);
      expect(
        repo.machineIssues.single.notes.single.text,
        'This was for Team B',
      );

      // And on the machine itself.
      await tap(tester, find.widgetWithText(TextButton, 'Add a note'));
      await tester.enterText(find.byType(TextField), 'Price should be ₹40,000');
      await tester.pump();
      await tap(tester, find.text('Add note'));
      expect(repo.machines.single.notes.single.text, 'Price should be ₹40,000');
      expect(repo.machines.single.totalPrice, 42000);
      expect(find.textContaining('Price should be ₹40,000'), findsOneWidget);
    });

    testWidgets('a bill can be added later, then seen; never replaced', (
      tester,
    ) async {
      repo.machines.add(machine('M-0001'));
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      picker.next = png;
      await tap(tester, find.text("Add the bill's photo"));
      await tap(tester, find.text('Take photo'));
      expect(repo.machineBills['M-0001'], png);
      expect(find.text('See the bill'), findsOneWidget);
      expect(find.text("Add the bill's photo"), findsNothing);
    });

    testWidgets('a bill photo too large is refused', (tester) async {
      repo.machines.add(machine('M-0001'));
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      picker.next = Uint8List(PhotoPicker.maxBillBytes + 1);
      await tap(tester, find.text("Add the bill's photo"));
      await tap(tester, find.text('Gallery'));
      expect(
        find.text('That photo is too large. Try another one.'),
        findsOneWidget,
      );
      expect(repo.machineBills, isEmpty);
    });

    testWidgets('See only access sees it all and changes nothing', (
      tester,
    ) async {
      repo.perms = Perm.seeOnly;
      repo.machines.add(machine('M-0001'));
      repo.machineIssues.add(issue('i1'));
      await openPage(tester);
      expect(find.text('Add machine'), findsNothing);
      await tap(tester, find.text('Issued'));
      expect(find.text('Out with supervisors'), findsOneWidget);
      expect(find.text('3 × Drill machine · M-0001'), findsOneWidget);
      expect(find.byTooltip('More for this issue entry'), findsNothing);
      await tap(tester, find.text('Machines'));
      await tap(tester, find.text('Drill machine · M-0001'));
      expect(find.text('Issue to a supervisor'), findsNothing);
      expect(find.text('Add a note'), findsNothing);
      expect(find.byTooltip('Delete this machine entry'), findsNothing);
    });

    testWidgets('the director deletes a machine with its issue entries', (
      tester,
    ) async {
      repo
        ..isAccountant = false
        ..isDirector = true;
      repo.machines.addAll([machine('M-0001'), machine('M-0002')]);
      repo.machineIssues.addAll([
        issue('i1'),
        issue('i2', machineId: 'M-0002'),
      ]);
      await openPage(tester);
      await tap(tester, find.text('Drill machine · M-0001'));
      await tap(tester, find.byTooltip('Delete this machine entry'));
      expect(find.text('Delete M-0001?'), findsOneWidget);
      expect(find.textContaining('Its 1 issue entry goes too'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
      expect(repo.machines.map((m) => m.id), ['M-0002']);
      expect(repo.machineIssues.map((i) => i.id), ['i2']);
      expect(find.text('M-0001 deleted.'), findsOneWidget);
    });

    testWidgets('the director deletes a wrong issue entry', (tester) async {
      repo
        ..isAccountant = false
        ..isDirector = true;
      repo.machines.add(machine('M-0001'));
      repo.machineIssues.add(issue('i1'));
      await openPage(tester);
      await tap(tester, find.text('Issued'));
      await tap(tester, find.byTooltip('More for this issue entry'));
      await tap(tester, find.text('Delete'));
      await tap(tester, find.widgetWithText(FilledButton, 'Delete'));
      expect(repo.machineIssues, isEmpty);
      expect(find.text('Nothing issued yet'), findsOneWidget);
    });

    testWidgets('shares the register as an Excel file', (tester) async {
      repo.machines.add(machine('M-0001'));
      String? name;
      Uint8List? bytes;
      await openPage(
        tester,
        onShare: (n, b) {
          name = n;
          bytes = b;
        },
      );
      await tap(tester, find.byTooltip('Share as Excel'));
      expect(name, 'Machinery register.xlsx');
      expect(unzip(bytes!)['xl/worksheets/sheet1.xml'], contains('M-0001'));
    });

    testWidgets('a supervisor sees what is issued to them, read only', (
      tester,
    ) async {
      repo
        ..isAccountant = false
        ..phone = ravi.phone
        ..myTeamIds = ['team-1'];
      repo.machineIssues.addAll([
        issue('i1', quantity: 3, events: [event(IssueEventKind.returned, 1)]),
        // To Ravi with no team, and an old entry for his team, issued to him.
        issue('i2', quantity: 1, teamId: '', teamName: ''),
        // To Kiran for Ravi's team: Kiran's, not Ravi's.
        issue(
          'i3',
          quantity: 4,
          teamName: 'Kiran site',
          supervisorPhone: kiran.phone,
          supervisorName: 'Kiran',
        ),
      ]);
      await openPage(tester);
      expect(find.text('Machinery'), findsOneWidget);
      expect(find.text('3 machines with you now'), findsOneWidget);
      expect(find.text('3 × Drill machine · M-0001'), findsOneWidget);
      expect(find.text('1 × Drill machine · M-0001'), findsOneWidget);
      expect(find.textContaining('Kiran'), findsNothing);
      expect(find.textContaining('To you · Sector 122'), findsOneWidget);
      expect(find.byTooltip('More for this issue entry'), findsNothing);
      expect(find.byTooltip('Share as Excel'), findsNothing);
    });
  });

  group('who gets the wrench', () {
    Future<void> startAs(WidgetTester tester, AppUser user) async {
      await tester.pumpWidget(
        DailyAttendanceApp(
          auth: FakeAuthService(initial: SignedIn(user)),
          openCompany: (_) => FakeCompanyRepository(),
          openEmployees: (_) => repo,
        ),
      );
      await tester.pumpAndSettle();
    }

    AppUser custom(Set<Perm> perms) => AppUser(
      phone: '+919000000021',
      companyId: 'company-1',
      role: UserRole.accountant,
      name: 'Meena',
      perms: perms,
    );

    testWidgets('Custom access with the register: the wrench opens it', (
      tester,
    ) async {
      await startAs(tester, custom(Perm.accountant));
      await tester.tap(find.byTooltip('Machinery register'));
      await tester.pumpAndSettle();
      expect(find.text('No machines yet'), findsOneWidget);
    });

    testWidgets('Custom access without it: no wrench', (tester) async {
      repo.perms = Perm.viewOnly;
      await startAs(tester, custom(Perm.viewOnly));
      expect(find.byTooltip('Machinery register'), findsNothing);
    });

    testWidgets('supervisors get it too', (tester) async {
      repo
        ..isAccountant = false
        ..myTeamIds = ['team-1'];
      await startAs(tester, ravi);
      await tester.tap(find.byTooltip('Machinery register'));
      await tester.pumpAndSettle();
      expect(find.text('No machines issued'), findsOneWidget);
    });
  });
}

typedef ShareCall = void Function(String fileName, Uint8List bytes);
