// Phase 25: locking a pay period and marking workers paid.
import 'package:daily_attendance/core/export/attendance_workbook.dart';
import 'package:daily_attendance/core/export/worker_workbook.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/advance.dart';
import 'package:daily_attendance/core/models/attendance.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/employee.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/pay_period.dart';
import 'package:daily_attendance/core/models/roster.dart';
import 'package:daily_attendance/core/notifications/pay_period_opener.dart';
import 'package:daily_attendance/features/director/advances_page.dart';
import 'package:daily_attendance/features/director/lock_reminder.dart';
import 'package:daily_attendance/features/director/pay_periods_page.dart';
import 'package:daily_attendance/features/director/reports_page.dart';
import 'package:daily_attendance/features/supervisor/attendance_page.dart';
import 'package:daily_attendance/features/supervisor/employee_form_page.dart';
import 'package:daily_attendance/features/supervisor/employees_page.dart';
import 'package:daily_attendance/features/supervisor/past_days_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_employee_repository.dart';
import 'reports_test.dart' show unzip;

void main() {
  const rules = CompanySettings.defaults;
  // January 2027: the 1st to the 15th is over, the 16th on isn't.
  Day jan(int d) => Day(2027, 1, d);
  final first = payPeriodOf(jan(1));
  final second = payPeriodOf(jan(16));
  final month = ReportPeriod.month(Month(2027, 1));
  const teams = {'a': 'Team A', 'b': 'Team B'};

  AttendanceEntry worked(String inTime, String out, {bool hours = false}) =>
      AttendanceEntry.mark(
        AttendanceStatus.present,
        inTime: inTime,
        outTime: out,
        settings: rules,
        guest: hours,
        forHours: hours,
      );
  final full = worked('09:00', '18:00'); // 1 Dihadi

  late FakeEmployeeRepository repo;

  void setToday(Day day) =>
      Day.now = () => DateTime(day.year, day.month, day.day, 11);

  setUp(() {
    setToday(jan(18));
    repo = FakeEmployeeRepository()
      ..isDirector = true
      ..name = 'Meena';
    repo.teams.addAll(const [
      Team(id: 'a', name: 'Team A'),
      Team(id: 'b', name: 'Team B'),
    ]);
    repo.employees.addAll(const [
      Employee(empId: 'E1', name: 'Asha'),
      Employee(empId: 'E2', name: 'Bala'),
      Employee(empId: 'E3', name: 'Chitra'),
    ]);
    repo.rosters.addAll([
      Roster(teamId: 'a', month: month.from.monthOf, empIds: ['E1', 'E2']),
      Roster(teamId: 'b', month: month.from.monthOf, empIds: ['E3']),
    ]);
    // Asha and Bala: 2 days in each half of the month. Chitra has no rate.
    repo.sheets.addAll([
      for (final d in [4, 5, 17, 18])
        AttendanceSheet(
          teamId: 'a',
          date: jan(d),
          entries: {'E1': full, 'E2': full},
        ),
      AttendanceSheet(teamId: 'b', date: jan(4), entries: {'E3': full}),
    ]);
    repo.rates.addAll({'E1': 550, 'E2': 500});
  });
  tearDown(() => Day.now = DateTime.now);

  AttendanceReport report(ReportPeriod period) => AttendanceReport(
    period: period,
    employees: repo.employees,
    rosters: repo.rosters,
    teamIds: teams.keys,
    sheets: repo.sheets,
    rates: repo.rates,
    advances: repo.advances,
    payPeriods: repo.payPeriods,
    payments: repo.wagePayments,
  );
  ReportRow rowOf(AttendanceReport r, String empId) =>
      r.rows.firstWhere((row) => row.employee.empId == empId);
  String sheetOf(AttendanceReport r) =>
      unzip(attendanceWorkbook(r, teams))['xl/worksheets/sheet1.xml']!;
  String cell(String sheet, String ref) =>
      RegExp('<c r="$ref"[^>]*?(/>|>.*?</c>)').firstMatch(sheet)?[0] ?? '';

  Future<void> pay(String empId, double amount, {ReportPeriod? period}) =>
      repo.addWagePayments(
        period: period ?? first,
        workers: [(empId: empId, empName: empId, amount: amount)],
        date: jan(16),
        method: WageMethod.cash,
      );
  Future<void> advance(String empId, Day date, double amount) =>
      repo.addAdvance(empId: empId, empName: empId, date: date, amount: amount);

  Future<void> show(WidgetTester tester, Widget page) async {
    tester.view
      ..physicalSize = const Size(400, 3000)
      ..devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(home: page));
    await tester.pumpAndSettle();
  }

  group('periods', () {
    test('keys and names, with months of every length', () {
      expect(payPeriodKey(jan(15)), '2027-01-1');
      expect(payPeriodKey(jan(16)), '2027-01-2');
      expect(payPeriodFromKey('2027-01-1'), first);
      expect(payPeriodFromKey('2027-01-2'), second);
      expect(payPeriodFromKey('2027-01-3'), isNull);
      String last(int year, int m) =>
          payPeriodName(payPeriodOf(Day(year, m, 20)), withYear: true);
      expect(last(2027, 2), '16–28 February 2027');
      expect(last(2028, 2), '16–29 February 2028');
      expect(last(2027, 4), '16–30 April 2027');
      expect(last(2026, 12), '16–31 December 2026');
      expect(payPeriodName(first), '1–15 January');
    });

    test('over from the day after', () {
      expect(payPeriodEnded(first, jan(15)), isFalse);
      expect(payPeriodEnded(first, jan(16)), isTrue);
      expect(lastEndedPeriod(Day(2027, 1, 1)), payPeriodOf(Day(2026, 12, 20)));
    });

    test('to lock: from the first tracked one, until locked', () {
      List<String> open(
        Day today, [
        Map<String, PayPeriod> saved = const {},
        Day? since,
      ]) => [
        for (final p in periodsToLock(saved, today: today, companySince: since))
          payPeriodKey(p.from),
      ];
      expect(open(Day(2026, 12, 31)), isEmpty);
      expect(open(jan(1)), ['2026-12-2']);
      expect(open(jan(16)), ['2027-01-1', '2026-12-2']);
      expect(open(jan(16), {}, jan(3)), ['2027-01-1']);
      const locked = PayPeriod(key: '2027-01-1', locked: true);
      expect(open(jan(16), {'2027-01-1': locked}), ['2026-12-2']);
      const half = PayPeriod(key: '2027-01-1', locked: true, saving: true);
      expect(open(jan(16), {'2027-01-1': half}), ['2027-01-1', '2026-12-2']);
    });
  });

  group('paid so far', () {
    test('worked out from the balance and the payments', () {
      PayState state(double? balance, double paid) =>
          PayStatus(balance: balance, paid: paid).state;
      expect(state(1000, 0), PayState.unpaid);
      expect(state(1000, 400), PayState.part);
      expect(state(1000, 1000), PayState.paid);
      expect(state(1000, 1300), PayState.extra);
      expect(state(0, 0), PayState.nothing);
      expect(state(-200, 0), PayState.nothing);
      expect(state(null, 0), PayState.noRate);
      const s = PayStatus(balance: 5000, paid: 2000);
      expect(payStatusText(s), 'Part paid (₹2,000 of ₹5,000)');
      expect(
        payStatusText(const PayStatus(balance: 1000, paid: 1300)),
        '₹300 paid extra',
      );
    });

    test('a correction after paying shows the difference', () async {
      await pay('E1', 1100);
      expect(rowOf(report(first), 'E1').payStatus!.state, PayState.paid);
      repo.rates['E1'] = 700;
      expect(rowOf(report(first), 'E1').payStatus!.left, 300);
      repo.rates['E1'] = 400;
      expect(rowOf(report(first), 'E1').payStatus!.extra, 300);
    });

    test('only for a whole pay period that is over', () async {
      await pay('E1', 1100);
      expect(rowOf(report(month), 'E1').payStatus, isNull);
      expect(rowOf(report(second), 'E1').payStatus, isNull);
      expect(rowOf(report(first), 'E2').payStatus!.state, PayState.unpaid);
    });

    test('shares between teams add up', () {
      expect(splitPaid(1500, [1000, 500]), [1000, 500]);
      expect(splitPaid(1200, [1000, 500]), [1000, 200]);
      expect(splitPaid(1700, [1000, 500]), [1200, 500]);
      expect(splitPaid(500, [-200, 700]), [0, 500]);
    });
  });

  group('a locked period', () {
    test('a raise after it leaves its report and Excel as they were', () async {
      await repo.lockPayPeriod(first);
      final before = sheetOf(report(first));
      expect(rowOf(report(first), 'E1').pay, 1100);
      repo.rates.addAll({'E1': 600, 'E3': 400});
      expect(rowOf(report(first), 'E1').pay, 1100);
      // Chitra had no rate when it was locked.
      expect(rowOf(report(first), 'E3').pay, isNull);
      expect(sheetOf(report(first)), before);
      expect(rowOf(report(second), 'E1').pay, 1200);
    });

    test('unlock, correct a day, lock again', () async {
      await repo.lockPayPeriod(first);
      repo.rates['E1'] = 600;
      await repo.unlockPayPeriod(first, 'A day was missed');
      // The saved rate stays in use.
      expect(rowOf(report(first), 'E1').rate, 550);
      await repo.saveAttendance('a', jan(6), {'E1': full});
      expect(rowOf(report(first), 'E1').pay, 1650);
      // Chitra's was never set, so today's is used.
      repo.rates['E3'] = 400;
      expect(rowOf(report(first), 'E3').pay, 400);
      await repo.setPeriodRate(first, empId: 'E1', empName: 'Asha', rate: 560);
      await repo.lockPayPeriod(first);
      final saved = repo.payPeriods['2027-01-1']!;
      expect(saved.workers['E1']!.earned, 1680);
      expect(saved.history.map((e) => e.kind.name), [
        'locked',
        'unlocked',
        'locked',
      ]);
    });

    test('reads what it saved', () {
      const w = PeriodWorker(
        empId: 'E1',
        name: 'Asha',
        rate: 550,
        dihadi: 2,
        earned: 1100,
        advance: 100,
      );
      final period = PayPeriod.fromMap('2027-01-1', {
        'locked': true,
        'saving': false,
        'workers': {'E1': w.toMap()},
        'history': {
          'h1': {
            'kind': 'locked',
            'byPhone': '+91',
            'byName': 'Meena',
            'at': DateTime(2027, 1, 18),
          },
        },
      })!;
      expect(period.workers['E1']!.balance, 1000);
      expect(period.lockedText, 'Locked by Meena on 18 Jan');
    });
  });

  group('across a locked and an open period', () {
    setUp(() async {
      await repo.lockPayPeriod(first);
      repo.rates['E1'] = 600;
    });

    test('each day is paid at its own rate', () {
      final asha = rowOf(report(month), 'E1');
      expect(asha.rateParts, [
        (from: jan(1), rate: 550.0),
        (from: jan(16), rate: 600.0),
      ]);
      expect(asha.pay, 2 * 550 + 2 * 600);
      expect(rowOf(report(month), 'E2').hasRates, isFalse);
    });

    test('the Excel file has a rate cell for each', () {
      final sheet = sheetOf(report(month));
      // Asha's rows: the 1st is row 3, the 16th row 18.
      expect(cell(sheet, 'B3'), contains('Asha (550, 600)'));
      expect(cell(sheet, 'G3'), contains('<v>550</v>'));
      expect(cell(sheet, 'G3'), isNot(contains('<f>')));
      expect(cell(sheet, 'G7'), contains(r'$G$3'));
      expect(cell(sheet, 'G18'), contains('<v>600</v>'));
      expect(cell(sheet, 'G18'), isNot(contains('<f>')));
      expect(cell(sheet, 'G19'), contains(r'$G$18'));
      expect(cell(sheet, 'H19'), contains('<v>600</v>'));
      expect(cell(sheet, 'H34'), contains('<v>2300</v>'));
    });

    test("one worker's Excel file too", () {
      final sheet = unzip(
        workerWorkbook(month, rowOf(report(month), 'E1'), teams),
      )['xl/worksheets/sheet1.xml']!;
      expect(cell(sheet, 'B3'), contains('<v>550</v>'));
      expect(cell(sheet, 'C3'), contains('01-01-2027 to 15-01-2027'));
      expect(cell(sheet, 'B4'), contains('<v>600</v>'));
      expect(cell(sheet, 'C4'), contains('16-01-2027 to 31-01-2027'));
      // The 4th is row 11 and the 17th row 24, now headings start one lower.
      expect(cell(sheet, 'F11'), contains(r'E11*$B$3'));
      expect(cell(sheet, 'F24'), contains(r'E24*$B$4'));
      expect(sheet, contains('<v>2300</v>'));
    });
  });

  group('Paid and Left to pay in Excel', () {
    test('no payments: exactly the file it was', () {
      final plain = AttendanceReport(
        period: first,
        employees: repo.employees,
        rosters: repo.rosters,
        teamIds: teams.keys,
        sheets: repo.sheets,
        rates: repo.rates,
      );
      expect(sheetOf(report(first)), sheetOf(plain));
      expect(sheetOf(plain), isNot(contains('Left to pay')));
    });

    test('after Balance to pay, with totals', () async {
      await advance('E1', jan(5), 100);
      await pay('E1', 600);
      await pay('E2', 1000);
      final sheet = sheetOf(report(first));
      final r = int.parse(
        RegExp(r'<c r="H(\d+)"[^>]*><is><t[^>]*>Left to pay')
            .firstMatch(sheet)![1]!,
      );
      expect(cell(sheet, 'F$r'), contains('Balance to pay'));
      expect(cell(sheet, 'G$r'), contains('Paid'));
      expect(cell(sheet, 'G${r + 1}'), contains('<v>600</v>')); // Asha
      expect(cell(sheet, 'H${r + 1}'), contains('<f>F${r + 1}-G${r + 1}</f>'));
      expect(cell(sheet, 'H${r + 1}'), contains('<v>400</v>'));
      expect(cell(sheet, 'H${r + 2}'), contains('<v>0</v>')); // Bala
      expect(cell(sheet, 'G${r + 5}'), contains('<v>1600</v>'));
      expect(cell(sheet, 'H${r + 5}'), contains('<v>400</v>'));
    });

    test('the teams of someone in two add up to what they were paid', () async {
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'b',
          date: jan(6),
          entries: {'E1': worked('09:00', '18:00', hours: true)},
        ),
      );
      await pay('E1', 1300); // 1100 in A, 550 in B
      final all = report(first);
      final a = all.forTeam('a', 'Team A');
      final b = all.forTeam('b', 'Team B');
      expect(rowOf(a, 'E1').paidHere, 1100);
      expect(rowOf(b, 'E1').paidHere, 200);
      expect(rowOf(b, 'E1').payStatus!.left, 350);
      expect(a.paid + b.paid, all.paid);
    });
  });

  group('the pay periods page', () {
    testWidgets('lists those that are over, newest first', (tester) async {
      await pay('E2', 1000);
      await show(tester, PayPeriodsPage(repository: repo));
      expect(find.text('1–15 January 2027'), findsOneWidget);
      expect(find.text('16–31 January 2027'), findsNothing); // not over
      expect(find.text('16–31 December 2026'), findsNothing); // nothing in it
      expect(find.text('Open'), findsOneWidget);
      expect(find.text('₹2,100'), findsOneWidget); // to pay
      expect(find.text('1 worker still to be paid'), findsNothing);
      expect(find.textContaining('still to be paid'), findsOneWidget);
      await tester.tap(find.text('1–15 January 2027'));
      await tester.pumpAndSettle();
      expect(find.text('Lock period'), findsOneWidget);
    });

    testWidgets('records what one worker was paid', (tester) async {
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Record payment').first);
      await tester.pumpAndSettle();
      // Filled in with what is left.
      expect(find.widgetWithText(TextFormField, '1100'), findsOneWidget);
      await tester.enterText(find.byType(TextFormField).first, '400');
      await tester.tap(find.text('UPI'));
      await tester.enterText(find.byType(TextFormField).last, 'Ref 42');
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      expect(find.textContaining("can't be changed"), findsOneWidget);
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      final p = repo.wagePayments.single;
      expect((p.empId, p.amount, p.method), ('E1', 400, WageMethod.upi));
      expect((p.period, p.date, p.note), ('2027-01-1', jan(18), 'Ref 42'));
      expect(find.text('Part paid (₹400 of ₹1,100)'), findsOneWidget);
    });

    testWidgets('more than is left asks first', (tester) async {
      await pay('E1', 1100);
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Record payment').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextFormField).first, '1100');
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Were they already paid?'), findsOneWidget);
      await tester.tap(find.text('Go back'));
      await tester.pumpAndSettle();
      expect(repo.wagePayments, hasLength(1));
    });

    testWidgets('someone paid meanwhile: nothing is saved', (tester) async {
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Record payment').first);
      await tester.pumpAndSettle();
      await pay('E1', 1100);
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Nothing was saved'), findsOneWidget);
      expect(repo.wagePayments, hasLength(1));
    });

    testWidgets('pays everyone unpaid at once, each what is left', (
      tester,
    ) async {
      await pay('E1', 300);
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Pay several'));
      await tester.pumpAndSettle();
      // Chitra has no daily rate, so can't be ticked.
      expect(find.byType(CheckboxListTile), findsNWidgets(2));
      await tester.tap(find.text('Tick everyone unpaid'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Record 2 · ₹1,800'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      await tester.pumpAndSettle();
      expect(repo.wagePayments.map((p) => (p.empId, p.amount)), [
        ('E1', 300),
        ('E1', 800),
        ('E2', 1000),
      ]);
      expect(find.text('Paid'), findsWidgets);
      expect(find.text('Pay several'), findsNothing);
    });

    testWidgets('locks after a warning, and shows it to everyone', (
      tester,
    ) async {
      await pay('E2', 1000);
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Lock period'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Not fully paid (₹1,100 left): Asha'),
        findsOneWidget,
      );
      expect(
        find.textContaining('No daily rate, so no pay: Chitra'),
        findsOneWidget,
      );
      // Not from before Phase 25.
      expect(find.textContaining("today's rates"), findsNothing);
      await tester.tap(find.text('Lock anyway'));
      await tester.pumpAndSettle();
      expect(repo.payPeriods['2027-01-1']!.finished, isTrue);
      expect(find.text('Unlock'), findsOneWidget);
      expect(find.textContaining('Locked by Meena'), findsOneWidget);
      // Asha can still be paid.
      expect(find.text('Record payment'), findsWidgets);
    });

    testWidgets('a lock that stopped halfway can be finished', (tester) async {
      repo.stopNextLock = true;
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.text('Lock period'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lock anyway'));
      await tester.pumpAndSettle();
      expect(find.text('Lock not finished'), findsOneWidget);
      await tester.tap(find.text('Finish the lock'));
      await tester.pumpAndSettle();
      final saved = repo.payPeriods['2027-01-1']!;
      expect(saved.finished, isTrue);
      expect(saved.history, hasLength(1));
      expect(saved.workers['E1']!.earned, 1100);
    });

    testWidgets('unlocks with a reason; then a rate can be corrected', (
      tester,
    ) async {
      await repo.lockPayPeriod(first);
      await show(tester, PayPeriodPage(repository: repo, period: first));
      expect(find.text('Rate for this period'), findsNothing);
      await tester.tap(find.text('Unlock'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Wrong rate');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Unlock'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Wrong rate'), findsOneWidget); // history
      await tester.tap(find.text('Rate for this period').first);
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '560');
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Save'));
      await tester.pumpAndSettle();
      expect(rowOf(report(first), 'E1').rate, 560);
      expect(repo.rates['E1'], 550);
    });

    testWidgets('a period from before Phase 25 asks about the rates', (
      tester,
    ) async {
      final old = payPeriodOf(Day(2026, 11, 3));
      repo.sheets.add(
        AttendanceSheet(teamId: 'a', date: old.from, entries: {'E1': full}),
      );
      await show(tester, PayPeriodPage(repository: repo, period: old));
      await tester.tap(find.text('Lock period'));
      await tester.pumpAndSettle();
      expect(find.textContaining("This saves today's rates"), findsOneWidget);
      expect(find.text('Yes, lock'), findsOneWidget);
    });

    testWidgets(
      'the accountant records and notes, but never locks or deletes',
      (tester) async {
        await pay('E1', 1100);
        repo
          ..isDirector = false
          ..isAccountant = true
          ..perms = Perm.accountant;
        await show(tester, PayPeriodPage(repository: repo, period: first));
        expect(find.text('Lock period'), findsNothing);
        expect(find.text('Record payment'), findsWidgets);
        await tester.tap(find.byTooltip('More for this payment'));
        await tester.pumpAndSettle();
        expect(find.text('Delete'), findsNothing);
        await tester.tap(find.text('Add a note'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), 'By UPI');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Add note'));
        await tester.pumpAndSettle();
        expect(find.text('Note by Meena: By UPI'), findsOneWidget);
      },
    );

    testWidgets('without the right nothing can be recorded', (tester) async {
      repo
        ..isDirector = false
        ..isAccountant = true
        ..perms = Perm.seeOnly;
      await show(tester, PayPeriodPage(repository: repo, period: first));
      expect(find.text('Unpaid'), findsNWidgets(2));
      expect(find.text('Record payment'), findsNothing);
      expect(find.text('Pay several'), findsNothing);
    });

    testWidgets('director access deletes a wrong payment', (tester) async {
      await pay('E1', 1100);
      await show(tester, PayPeriodPage(repository: repo, period: first));
      await tester.tap(find.byTooltip('More for this payment'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Delete'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Delete'));
      await tester.pumpAndSettle();
      expect(repo.wagePayments, isEmpty);
    });
  });

  group('elsewhere in the app', () {
    testWidgets("a locked day can't be marked, by the director either", (
      tester,
    ) async {
      await repo.lockPayPeriod(first);
      await show(
        tester,
        AttendancePage(repository: repo, date: jan(5), teamId: 'a'),
      );
      expect(find.textContaining('Locked by Meena on 18 Dec'), findsOneWidget);
      expect(find.text('Add someone from another team'), findsNothing);
      await show(
        tester,
        AttendancePage(
          key: UniqueKey(),
          repository: repo,
          date: jan(17),
          teamId: 'a',
        ),
      );
      expect(find.textContaining('Locked by'), findsNothing);
      expect(find.text('Add someone from another team'), findsOneWidget);
    });

    testWidgets('Past days says which are locked', (tester) async {
      await repo.lockPayPeriod(first);
      repo
        ..isDirector = false
        ..myTeamIds = ['a']
        ..settings = rules.copyWith(supervisorEditDays: 5);
      await show(tester, Scaffold(body: PastDaysPage(repository: repo)));
      // The 17th to the 13th: the last three are locked.
      expect(find.textContaining('Locked by Meena'), findsNWidgets(3));
    });

    testWidgets("a locked period's advances can't be added or deleted", (
      tester,
    ) async {
      await advance('E1', jan(5), 100);
      await repo.lockPayPeriod(first);
      await show(tester, AdvancesPage(repository: repo, period: first));
      expect(find.textContaining('Locked by Meena'), findsOneWidget);
      await tester.tap(find.byTooltip('More for this advance'));
      await tester.pumpAndSettle();
      expect(find.text('Add a note'), findsOneWidget);
      expect(find.text('Delete'), findsNothing);
      setToday(jan(15));
      await show(tester, AddAdvancePage(key: UniqueKey(), repository: repo));
      expect(find.textContaining('No advance can be added'), findsOneWidget);
      expect(find.text('Save advance'), findsNothing);
    });

    testWidgets('changing a rate warns about a period not locked', (
      tester,
    ) async {
      repo.companySince = jan(2);
      Future<void> change(String rate) async {
        await show(
          tester,
          EmployeeFormPage(
            key: UniqueKey(),
            repository: repo,
            list: TeamList(
              team: repo.teams.first,
              month: Month(2027, 1),
              empIds: const ['E1'],
              editable: true,
            ),
            allEmployees: repo.employees,
            employee: repo.employees.first,
          ),
        );
        await tester.enterText(
          find.widgetWithText(TextFormField, 'Daily rate (₹) (optional)'),
          rate,
        );
        await tester.tap(find.text('Save changes'));
        await tester.pumpAndSettle();
      }

      await change('600');
      expect(
        find.textContaining("1–15 January isn't locked. Its pay will change"),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(repo.rates['E1'], 550);
      await repo.lockPayPeriod(first);
      await change('600');
      expect(repo.rates['E1'], 600);
    });

    testWidgets('the Dashboard reminds from the day after, until locked', (
      tester,
    ) async {
      repo.companySince = jan(2);
      setToday(jan(15));
      await show(tester, Scaffold(body: LockReminder(repository: repo)));
      expect(find.textContaining('locked'), findsNothing);
      setToday(jan(16));
      await show(
        tester,
        Scaffold(
          body: LockReminder(key: UniqueKey(), repository: repo),
        ),
      );
      expect(find.text("1–15 January isn't locked"), findsOneWidget);
      await repo.lockPayPeriod(first);
      await tester.pumpAndSettle();
      expect(find.textContaining('locked'), findsNothing);
    });

    testWidgets('a tapped phone reminder opens its period', (tester) async {
      await show(tester, Scaffold(body: LockReminder(repository: repo)));
      PayPeriodOpener.open('2027-01-1');
      await tester.pumpAndSettle();
      expect(find.byType(PayPeriodPage), findsOneWidget);
      expect(find.text('1–15 January 2027'), findsOneWidget);
    });

    testWidgets("Reports: a supervisor sees who's paid, read only", (
      tester,
    ) async {
      // Asha also worked a day in Team B, which isn't theirs.
      repo.sheets.add(
        AttendanceSheet(
          teamId: 'b',
          date: jan(6),
          entries: {'E1': worked('09:00', '18:00', hours: true)},
        ),
      );
      await pay('E1', 1100);
      repo
        ..isDirector = false
        ..myTeamIds = ['a'];
      // Reports open on last month by the real clock, so go there by dates.
      await show(
        tester,
        Scaffold(
          body: ReportsPage(repository: repo, initialPeriod: first),
        ),
      );
      expect(find.text('Paid ₹1,100 · Left to pay ₹550'), findsOneWidget);
      expect(find.text('For all their teams together'), findsOneWidget);
      expect(
        find.textContaining('₹1,100 paid on 16 Jan, Cash'),
        findsOneWidget,
      );
      expect(find.text('Paid ₹0 · Left to pay ₹1,000'), findsOneWidget);
      expect(find.text('Chitra'), findsNothing);
      expect(find.text('Pay periods'), findsNothing);
    });
  });
}
