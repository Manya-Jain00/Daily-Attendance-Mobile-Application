import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/export/attendance_workbook.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/advance.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/features/director/advances_page.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/director/reports_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';
import 'reports_test.dart' show unzip;

void main() {
  const rules = CompanySettings.defaults;
  // Reports open on last month.
  final month = Month.now().previous;
  Day day(int d) => Day(month.year, month.month, d);

  AttendanceEntry worked(String inTime, String out) => AttendanceEntry.mark(
    AttendanceStatus.present,
    inTime: inTime,
    outTime: out,
    settings: rules,
  );

  Advance advance(
    String empId,
    Day date,
    double amount, {
    String id = '',
    String note = '',
    List<AdvanceNote> notes = const [],
  }) => Advance(
    id: id.isEmpty ? '$empId-${date.key}-$amount' : id,
    empId: empId,
    empName: empId,
    date: date,
    amount: amount,
    note: note,
    byPhone: '+919800000009',
    byName: 'Meena',
    notes: notes,
  );

  late FakeEmployeeRepository repo;

  setUp(() {
    repo = FakeEmployeeRepository()..isDirector = true;
    repo.teams
      ..add(const Team(id: 'team-1', name: 'Sector 122'))
      ..add(const Team(id: 'team-2', name: 'Accounts'));
    repo.employees.addAll(const [
      Employee(empId: 'E1', name: 'Asha'),
      Employee(empId: 'E2', name: 'Bala'),
      Employee(empId: 'E3', name: 'Chitra'),
      Employee(empId: 'E9', name: 'Gone'),
    ]);
    repo.rosters
      ..add(Roster(teamId: 'team-1', month: month, empIds: ['E1', 'E2']))
      ..add(Roster(teamId: 'team-2', month: month, empIds: ['E3']));
    repo.sheets.addAll([
      for (final d in [3, 7, 20])
        AttendanceSheet(
          teamId: 'team-1',
          date: day(d),
          // 8 h each (lunch off): 1 Dihadi
          entries: {
            'E1': worked('09:00', '18:00'),
            'E2': worked('09:00', '18:00'),
          },
        ),
      AttendanceSheet(
        teamId: 'team-2',
        date: day(4),
        entries: {'E3': worked('09:00', '18:00')},
      ),
    ]);
    repo.rates.addAll({'E1': 600, 'E3': 500});
  });

  AttendanceReport report(ReportPeriod period) => AttendanceReport(
    period: period,
    employees: repo.employees,
    rosters: repo.rosters,
    teamIds: repo.teams.map((t) => t.id),
    sheets: repo.sheets,
    rates: repo.rates,
    advances: repo.advances,
  );

  ReportRow rowOf(AttendanceReport r, String empId) =>
      r.rows.firstWhere((row) => row.employee.empId == empId);

  group('pay periods', () {
    test('the 1st to the 15th, and the 16th to the end of the month', () {
      expect(
        payPeriodOf(Day(2026, 11, 7)),
        ReportPeriod(Day(2026, 11, 1), Day(2026, 11, 15)),
      );
      expect(payPeriodOf(Day(2026, 11, 15)).to, Day(2026, 11, 15));
      expect(
        payPeriodOf(Day(2026, 11, 16)),
        ReportPeriod(Day(2026, 11, 16), Day(2026, 11, 30)),
      );
      expect(payPeriodOf(Day(2028, 2, 20)).to, Day(2028, 2, 29));
      expect(payPeriodOf(Day(2026, 12, 31)).from, Day(2026, 12, 16));
    });

    test('step back and forward, across months and years', () {
      final first = payPeriodOf(Day(2027, 1, 3));
      expect(previousPayPeriod(first), payPeriodOf(Day(2026, 12, 20)));
      expect(nextPayPeriod(previousPayPeriod(first)), first);
      expect(nextPayPeriod(first).from, Day(2027, 1, 16));
      expect(isPayPeriod(first), isTrue);
      expect(isPayPeriod(ReportPeriod.month(Month(2027, 1))), isFalse);
    });
  });

  group('the report', () {
    test("an advance comes off the pay of the period it's dated in", () {
      repo.advances.addAll([
        advance('E1', day(7), 1000),
        advance('E1', day(10), 250.5),
        advance('E1', day(18), 300),
        advance('E3', day(4), 200),
      ]);
      final first = report(ReportPeriod(day(1), day(15)));
      final asha = rowOf(first, 'E1');
      expect(asha.pay, 1200); // 2 days × 600
      expect(asha.advance, 1250.5);
      expect(asha.balance, -50.5);
      expect(asha.advances.map((a) => a.date), [day(7), day(10)]);
      expect(rowOf(first, 'E3').balance, 300);
      // Bala has no rate: no balance, but his row is there.
      expect(rowOf(first, 'E2').balance, isNull);
      expect(first.advance, 1450.5);
      expect(first.balance, roundMoney(1200 + 500 - 1450.5));
      expect(first.hasAdvances, isTrue);

      final second = report(
        ReportPeriod(day(16), ReportPeriod.month(month).to),
      );
      expect(rowOf(second, 'E1').advance, 300);
      expect(rowOf(second, 'E1').balance, 300);

      // The whole month takes all of them.
      expect(rowOf(report(ReportPeriod.month(month)), 'E1').advance, 1550.5);
    });

    test('without advances nothing changes', () {
      final r = report(ReportPeriod.month(month));
      expect(r.hasAdvances, isFalse);
      expect(rowOf(r, 'E1').advance, 0);
      expect(rowOf(r, 'E1').balance, rowOf(r, 'E1').pay);
      expect(r.balance, r.pay);
    });

    test('points out advances to someone not in the report', () {
      repo.advances.add(advance('E9', day(5), 700));
      final r = report(ReportPeriod.month(month));
      expect(r.rows.map((row) => row.employee.empId), isNot(contains('E9')));
      expect(r.advancesLeftOut.map((a) => a.amount), [700]);
      expect(r.hasAdvances, isFalse);
    });

    test("advances per worker, rounded to the paisa", () {
      expect(
        Advance.totalsByWorker([
          advance('E1', day(1), 0.1),
          advance('E1', day(2), 0.2),
          advance('E2', day(2), 5),
        ]),
        {'E1': 0.3, 'E2': 5},
      );
    });
  });

  group('the Excel file', () {
    test("each advance and the balance follow the worker's total", () {
      repo.advances.addAll([
        advance(
          'E1',
          day(7),
          1000,
          note: 'Wedding',
          notes: const [
            AdvanceNote(
              id: 'n1',
              text: 'should be 500',
              byPhone: '+919000000001',
              byName: 'Ravi',
            ),
          ],
        ),
        advance(
          'E1',
          day(10),
          200,
          notes: const [
            AdvanceNote(
              id: 'n1',
              text: 'cash',
              byPhone: '+919000000001',
              byName: '',
            ),
          ],
        ),
      ]);
      final sheet = unzip(
        attendanceWorkbook(report(ReportPeriod(day(1), day(15))), {}),
      )['xl/worksheets/sheet1.xml']!;
      String text(String s) => '<t xml:space="preserve">$s</t>';
      expect(sheet, contains(text('Advance')));
      // The note typed with it, then the notes added later.
      expect(sheet, contains(text('Wedding; Note by Ravi: should be 500')));
      expect(sheet, contains(text('Note: cash')));
      expect(sheet, contains(text('Balance to pay')));

      // Asha's block (the first): title, heading, 15 days, total, then
      // the two advances and the balance.
      const total = 18;
      expect(sheet, contains('<c r="H19" s="6"><v>1000</v></c>'));
      expect(sheet, contains('<c r="H20" s="6"><v>200</v></c>'));
      expect(sheet, contains('<f>H$total-SUM(H19:H20)</f><v>0</v>'));
      expect(sheet, contains('<mergeCell ref="A21:E21"/>'));

      // The summary: Advance and Balance to pay columns, with formulas.
      expect(sheet, contains('<f>SUM(H19:H20)</f><v>1200</v>'));
      final summaryRow = RegExp(r'<f>D(\d+)-E\1</f>')
          .allMatches(sheet)
          .map((m) => m.group(1))
          .toList();
      expect(summaryRow, hasLength(3)); // Asha, Bala, Chitra
      final asha = summaryRow.first;
      expect(sheet, contains('<f>D$asha-E$asha</f><v>0</v>'));
      expect(sheet, contains('SUM(E'));
      expect(sheet, contains('SUM(F'));
    });

    test('no advances: no extra rows or columns', () {
      final sheet = unzip(
        attendanceWorkbook(report(ReportPeriod(day(1), day(15))), {}),
      )['xl/worksheets/sheet1.xml']!;
      expect(sheet, isNot(contains('Balance to pay')));
      expect(sheet, isNot(contains('>Advance<')));
    });
  });

  group('the reports page', () {
    Future<void> openReports(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 2400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(body: ReportsPage(repository: repo)),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows each advance and the balance to pay', (tester) async {
      repo.advances.addAll([
        advance('E1', day(7), 1000),
        advance('E3', day(4), 200),
      ]);
      await openReports(tester);
      // Asha: 3 days × 600 = 1,800, less 1,000.
      expect(find.text('Advance ₹1,000 · Balance to pay ₹800'), findsOneWidget);
      expect(
        find.text('₹1,000 on 7 ${month.name.substring(0, 3)}'),
        findsOneWidget,
      );
      expect(find.text('Advance ₹200 · Balance to pay ₹300'), findsOneWidget);
      // Totals: advances and what is still to pay.
      expect(find.text('Advances'), findsOneWidget);
      expect(find.text('₹1,200'), findsOneWidget);
      expect(find.text('₹1,100'), findsOneWidget); // 2,300 − 1,200
      expect(find.text('Advance payments'), findsOneWidget);
    });

    testWidgets('1–15 and 16–end pick a pay period', (tester) async {
      repo.advances.add(advance('E1', day(18), 400));
      await openReports(tester);
      await tester.tap(find.text('1–15'));
      await tester.pumpAndSettle();
      expect(find.text(ReportPeriod(day(1), day(15)).label), findsOneWidget);
      expect(find.textContaining('Advance ₹'), findsNothing);

      await tester.tap(find.text('Back to months'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('16–end'));
      await tester.pumpAndSettle();
      // Asha: 1 day (the 20th) × 600, less 400.
      expect(find.text('Advance ₹400 · Balance to pay ₹200'), findsOneWidget);
    });

    testWidgets("a supervisor sees their own teams' advances, not the list", (
      tester,
    ) async {
      repo
        ..isDirector = false
        ..myTeamIds = ['team-1'];
      final asha = advance('E1', day(7), 1000, note: 'for a wedding');
      repo.advances.addAll([
        Advance(
          id: asha.id,
          empId: asha.empId,
          empName: asha.empName,
          date: asha.date,
          amount: asha.amount,
          note: asha.note,
          byPhone: asha.byPhone,
          byName: asha.byName,
          notes: const [
            AdvanceNote(
              id: 'n1',
              text: 'paid in cash',
              byPhone: '+919800000009',
              byName: 'Meena',
            ),
          ],
        ),
        advance('E3', day(4), 200),
      ]);
      await openReports(tester);
      expect(find.text('Advance ₹1,000 · Balance to pay ₹800'), findsOneWidget);
      // They see the note typed with it and the notes added later.
      expect(
        find.text(
          '₹1,000 on 7 ${month.name.substring(0, 3)}: for a wedding\n'
          '  Note by Meena: paid in cash',
        ),
        findsOneWidget,
      );
      // Chitra is on Accounts, not theirs.
      expect(find.textContaining('₹200'), findsNothing);
      expect(find.text('Advance payments'), findsNothing);
    });
  });

  group('the advance payments page', () {
    Future<void> openPage(WidgetTester tester, {ReportPeriod? period}) async {
      tester.view
        ..physicalSize = const Size(400, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(
          home: AdvancesPage(repository: repo, period: period),
        ),
      );
      await tester.pumpAndSettle();
    }

    final firstHalf = ReportPeriod(day(1), day(15));

    testWidgets('lists the period per worker, with the total', (tester) async {
      repo.advances.addAll([
        advance('E1', day(7), 1000, note: 'Wedding'),
        advance('E1', day(10), 250),
        advance('E3', day(4), 200),
        advance('E3', day(20), 999),
      ]);
      await openPage(tester, period: firstHalf);
      expect(find.text('3 advances to 2 employees'), findsOneWidget);
      expect(find.text('₹1,450'), findsOneWidget);
      expect(find.text('Asha (E1)'), findsOneWidget);
      expect(find.text('₹1,250'), findsOneWidget);
      expect(find.text('Wedding'), findsOneWidget);
      expect(find.textContaining('Entered by Meena'), findsNWidgets(3));
      expect(find.textContaining('₹999'), findsNothing);

      // The next pay period has the 20th's.
      await tester.tap(find.byTooltip('Next pay period'));
      await tester.pumpAndSettle();
      expect(find.text('1 advance to 1 employee'), findsOneWidget);
    });

    testWidgets('See only access sees them, changes nothing', (tester) async {
      repo
        ..isDirector = false
        ..isAccountant = true;
      repo.advances.add(advance('E1', day(7), 1000));
      await openPage(tester, period: firstHalf);
      expect(find.text('Asha (E1)'), findsOneWidget);
      expect(find.text('Add advance'), findsNothing);
      expect(find.byTooltip('More for this advance'), findsNothing);
    });

    testWidgets('the accountant adds a note; only the director deletes', (
      tester,
    ) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = Perm.accountant;
      repo.advances.add(advance('E1', day(7), 5000, id: 'a1'));
      await openPage(tester, period: firstHalf);
      await tester.tap(find.byTooltip('More for this advance'));
      await tester.pumpAndSettle();
      expect(find.text('Delete'), findsNothing);
      await tester.tap(find.text('Add a note'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Should be ₹500');
      await tester.pump();
      await tester.tap(find.text('Add note'));
      await tester.pumpAndSettle();
      expect(repo.advances.single.notes.single.text, 'Should be ₹500');
      expect(find.textContaining('Should be ₹500'), findsOneWidget);
      // The amount itself is unchanged.
      expect(repo.advances.single.amount, 5000);
    });

    testWidgets('the director deletes a wrong advance', (tester) async {
      repo.advances.add(advance('E1', day(7), 5000, id: 'a1'));
      await openPage(tester, period: firstHalf);
      await tester.tap(find.byTooltip('More for this advance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      expect(find.text('Delete this ₹5,000 advance?'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(repo.advances, isEmpty);
      expect(find.text('No advances on these dates'), findsOneWidget);
    });

    testWidgets('adding one warns when it is more than earned so far', (
      tester,
    ) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = Perm.accountant;
      final today = Day.today();
      // Asha worked today, 8 h at ₹600.
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-1',
          date: today,
          entries: {'E1': worked('09:00', '18:00')},
        ),
      );
      await openPage(tester);
      expect(find.text(payPeriodOf(today).label), findsOneWidget);
      await tester.tap(find.text('Add advance'));
      await tester.pumpAndSettle();

      // Nothing picked yet.
      await tester.tap(find.text('Save advance'));
      await tester.pumpAndSettle();
      expect(find.text('Pick an employee'), findsOneWidget);
      expect(find.text('Type the amount in rupees'), findsOneWidget);

      await tester.tap(find.byType(DropdownMenu<Employee>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Asha (E1)').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '800',
      );
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Note (optional)'),
        'Medicine',
      );
      await tester.tap(find.text('Save advance'));
      await tester.pumpAndSettle();

      expect(find.text('Save a ₹800 advance?'), findsOneWidget);
      expect(
        find.textContaining('more than they earned: ₹600'),
        findsOneWidget,
      );
      expect(find.textContaining('₹200 over'), findsOneWidget);
      // Going back saves nothing.
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(repo.advances, isEmpty);

      await tester.tap(find.text('Save advance'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save anyway'));
      await tester.pumpAndSettle();
      final saved = repo.advances.single;
      expect(saved.empId, 'E1');
      expect(saved.amount, 800);
      expect(saved.date, today);
      expect(saved.note, 'Medicine');
      expect(find.text('Asha (E1)'), findsOneWidget);
      expect(find.text('Advance saved.'), findsOneWidget);
    });

    testWidgets('within what was earned, no warning', (tester) async {
      final today = Day.today();
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'team-1',
          date: today,
          entries: {'E1': worked('09:00', '18:00')},
        ),
      );
      await openPage(tester);
      await tester.tap(find.text('Add advance'));
      await tester.pumpAndSettle();
      await tester.tap(find.byType(DropdownMenu<Employee>));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Asha (E1)').last);
      await tester.pumpAndSettle();
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Amount'),
        '500',
      );
      await tester.tap(find.text('Save advance'));
      await tester.pumpAndSettle();
      expect(find.textContaining('more than they earned'), findsNothing);
      expect(find.textContaining('₹600'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(repo.advances.single.amount, 500);
    });
  });

  group('who gets to advances', () {
    Future<void> startAs(WidgetTester tester, Set<Perm> perms) async {
      final user = AppUser(
        phone: '+919000000021',
        companyId: 'company-1',
        role: UserRole.accountant,
        name: 'Meena',
        perms: perms,
      );
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = perms;
      await tester.pumpWidget(
        DailyAttendanceApp(
          auth: FakeAuthService(initial: SignedIn(user)),
          openCompany: (_) => FakeCompanyRepository(),
          openEmployees: (_) => repo,
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('only "Advance payments: Add" ticked: an Advances tab', (
      tester,
    ) async {
      await startAs(tester, {Perm.advancesAdd});
      expect(find.text('Advances'), findsWidgets);
      expect(find.text('Add advance'), findsOneWidget);
      expect(find.text('Reports'), findsNothing);
    });

    testWidgets('with Reports, advances open from there instead', (
      tester,
    ) async {
      await startAs(tester, Perm.accountant);
      expect(find.text('Advances'), findsNothing);
      expect(find.text('Reports'), findsWidgets);
    });
  });
}
