import 'dart:typed_data';

import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/added_note.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/expense.dart';
import 'package:daily_attendance/core/models/rental.dart';
import 'package:daily_attendance/core/photos/photo_picker.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/expenses/expenses_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';
import 'fake_expense_repository.dart';
import 'machinery_test.dart' show png;

class _FakeBillPicker extends PhotoPicker {
  @override
  Future<Uint8List?> pick(PhotoFrom from) async => png;
}

void main() {
  const raviPhone = '+919000000011';
  const kiranPhone = '+919000000012';
  final today = Day.today();

  late FakeEmployeeRepository people;
  late FakeExpenseRepository repo;
  late List<String> shared;

  /// As Ravi, the supervisor of [teams].
  void asSupervisor([List<String> teams = const ['team-1']]) => people
    ..isAccountant = false
    ..phone = raviPhone
    ..name = 'Ravi'
    ..myTeamIds = teams;

  void asDirector() => people
    ..isAccountant = false
    ..isDirector = true;

  setUp(() {
    people = FakeEmployeeRepository()
      ..isAccountant = true
      ..perms = Perm.accountant
      ..phone = '+919000000021'
      ..name = 'Meena';
    people.teams.addAll(const [
      Team(id: 'team-1', name: 'Sector 122'),
      Team(id: 'team-2', name: 'Noida site'),
    ]);
    people.supervisors.addAll(const [
      AppUser(
        phone: raviPhone,
        companyId: 'company-1',
        role: UserRole.supervisor,
        name: 'Ravi',
        teamIds: ['team-1'],
      ),
      AppUser(
        phone: kiranPhone,
        companyId: 'company-1',
        role: UserRole.supervisor,
        name: 'Kiran',
        teamIds: ['team-2'],
      ),
    ]);
    repo = people.expenses;
    repo.categories.add(const ExpenseCategory(id: 'mat', name: 'Material'));
    shared = [];
    PhotoPicker.instance = _FakeBillPicker();
  });
  tearDown(() => PhotoPicker.instance = const DevicePhotoPicker());

  Expense expense(
    String item,
    double amount, {
    String teamId = 'team-1',
    String category = 'mat',
    String paidBy = '',
    String rentalId = '',
    Day? period,
  }) => Expense(
    id: item,
    teamId: teamId,
    teamName: 'Old $teamId',
    date: today,
    item: item,
    categoryId: category,
    categoryName: 'Material',
    amount: amount,
    paidByPhone: paidBy,
    paidByName: paidBy.isEmpty ? '' : 'Ravi',
    rentalId: rentalId,
    rentalPeriod: period,
    byPhone: raviPhone,
    byName: 'Ravi',
  );

  /// Started [days] ago, by the week from its start date.
  Rental rental({int days = 8, String teamId = 'team-1'}) => Rental(
    id: 'r1',
    teamId: teamId,
    teamName: 'Sector 122',
    item: 'Mixer',
    firstRent: 700,
    terms: const RentTerms.weekly(part: PartRent.days),
    start: today.addDays(-days),
    categoryId: 'mat',
    categoryName: 'Material',
    byPhone: raviPhone,
    byName: 'Ravi',
  );

  /// Tall, so forms fit without scrolling.
  Future<void> open(WidgetTester tester, {Size? size}) async {
    tester.view.physicalSize = size ?? const Size(800, 2600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: ExpensesPage(
          repository: repo,
          share: ({
            required fileName,
            required bytes,
            required mimeType,
            required subject,
            origin,
          }) async => shared.add(fileName),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  Future<void> tap(WidgetTester tester, Finder finder) async {
    await tester.ensureVisible(finder);
    await tester.pumpAndSettle();
    await tester.tap(finder);
    await tester.pumpAndSettle();
  }

  Future<void> tapText(WidgetTester tester, String text) =>
      tap(tester, find.text(text).last);

  Future<void> fill(WidgetTester tester, String label, String text) async {
    await tester.enterText(find.widgetWithText(TextFormField, label), text);
    await tester.pump();
  }

  Future<void> choose(WidgetTester tester, String label, String option) async {
    await tap(
      tester,
      find.ancestor(
        of: find.text(label),
        matching: find.byWidgetPredicate((w) => w is DropdownButtonFormField),
      ),
    );
    await tapText(tester, option);
  }

  group('team cards', () {
    testWidgets('each team’s bills today and month, and all teams', (
      tester,
    ) async {
      repo.expenses.addAll([
        expense('Cement', 3200),
        expense('Lunch', 600),
        expense('Paint', 50, teamId: 'team-2'),
      ]);
      await open(tester);
      expect(find.text('All teams'), findsOneWidget);
      expect(find.textContaining('Today ₹3,850 · 3 bills'), findsOneWidget);
      expect(find.textContaining('Today ₹3,800 · 2 bills'), findsOneWidget);
      expect(find.textContaining('Today ₹50 · 1 bill\n'), findsOneWidget);

      await tapText(tester, 'All teams');
      expect(find.text('₹3,850'), findsNWidgets(2)); // total and the day's
      expect(find.textContaining('Noida site · Material'), findsOneWidget);
    });

    testWidgets('a supervisor sees only their own teams', (tester) async {
      people.teams.add(const Team(id: 'team-3', name: 'Office'));
      asSupervisor(['team-1', 'team-3']);
      repo.expenses.addAll([
        expense('Cement', 3200),
        expense('Paint', 50, teamId: 'team-2'),
      ]);
      await open(tester);
      expect(find.text('Noida site'), findsNothing);
      expect(find.text('All my teams'), findsOneWidget);
      expect(find.textContaining('Today ₹3,200 · 1 bill\n'), findsNWidgets(2));
      expect(find.byTooltip('Expense categories'), findsNothing);
    });

    testWidgets('with one team, straight to its page, with their money', (
      tester,
    ) async {
      asSupervisor();
      repo.expenses.add(expense('Cement', 3200, paidBy: raviPhone));
      await open(tester);
      expect(find.text('Sector 122'), findsOneWidget);
      expect(find.text('My money'), findsOneWidget);
      expect(find.text('₹3,200 to be paid to you'), findsOneWidget);
    });
  });

  group('adding an expense', () {
    testWidgets('a supervisor, with the first category and a bill', (
      tester,
    ) async {
      asSupervisor();
      repo.categories.clear();
      await open(tester);
      await tapText(tester, 'Add expense');
      await fill(tester, 'What was bought', 'Cement');
      await fill(tester, 'Total amount', '3200');
      await tapText(tester, 'Save expense');
      expect(find.text('Pick or create a category'), findsOneWidget);

      await tapText(tester, 'New category');
      await tester.enterText(
        find.widgetWithText(TextField, 'Category name'),
        'Material',
      );
      await tester.pump();
      await tapText(tester, 'Save');
      await fill(tester, 'Quantity (optional)', '5');
      await fill(tester, 'Unit (optional)', 'bags');
      await tapText(tester, 'Bank transfer');
      await tapText(tester, 'Add photo');
      await tapText(tester, 'Gallery');
      await tapText(tester, 'Save expense');
      // What will be saved, and that it can't be changed.
      expect(find.text('Save ₹3,200 for Sector 122?'), findsOneWidget);
      expect(find.textContaining('Cement · 5 bags · Material'), findsOneWidget);
      expect(find.textContaining("can't be changed"), findsOneWidget);
      expect(repo.expenses, isEmpty);
      await tapText(tester, 'Save');

      final e = repo.expenses.single;
      expect((e.teamId, e.amount, e.date), ('team-1', 3200, today));
      expect(e.paidByPhone, raviPhone);
      expect(e.quantityText, '5 bags');
      expect(e.method, PaymentMethod.bank);
      expect(e.hasBill, isTrue);
      expect(find.text('Expense saved.'), findsOneWidget);
    });

    testWidgets('the accountant picks the team, and the firm paid', (
      tester,
    ) async {
      await open(tester);
      await tapText(tester, 'Add expense');
      await fill(tester, 'What was bought', 'Paint');
      await fill(tester, 'Total amount', '50.5');
      await tapText(tester, 'Save expense');
      expect(find.text('Pick the team'), findsOneWidget);
      expect(find.text('Who paid?'), findsNothing);
      await choose(tester, 'Team', 'Noida site');
      await choose(tester, 'Category', 'Material');
      await tapText(tester, 'Save expense');
      expect(find.textContaining('No bill photo'), findsOneWidget);
      await tapText(tester, 'Save');
      final e = repo.expenses.single;
      expect((e.teamId, e.paidByPhone, e.hasBill), ('team-2', '', false));
    });

    testWidgets('a category already there is picked, not added again', (
      tester,
    ) async {
      asSupervisor();
      repo.categories.add(
        const ExpenseCategory(id: 'old', name: 'Tea', hidden: true),
      );
      await open(tester);
      await tapText(tester, 'Add expense');
      Future<void> create(String name) async {
        await tapText(tester, 'New category');
        await tester.enterText(
          find.widgetWithText(TextField, 'Category name'),
          name,
        );
        await tester.pump();
        await tapText(tester, 'Save');
      }

      await create(' material ');
      expect(repo.categories, hasLength(2));
      expect(find.text('Material'), findsOneWidget);
      await create('tea');
      expect(find.textContaining('hidden'), findsOneWidget);
      expect(repo.categories, hasLength(2));
    });
  });

  group('pending payments', () {
    PendingExpense sand({String teamId = 'team-1', int days = 3}) =>
        PendingExpense(
          id: 'p1',
          teamId: teamId,
          teamName: 'Sector 122',
          date: today.addDays(-days),
          item: 'Sand',
          categoryId: 'mat',
          categoryName: 'Material',
          amount: 9000,
          supplier: 'Sharma',
          byPhone: raviPhone,
          byName: 'Ravi',
          notes: [
            AddedNote(
              id: 'n0',
              text: 'pay Friday',
              byPhone: raviPhone,
              byName: 'Ravi',
              at: DateTime(2026, 12, 20),
            ),
          ],
        );

    testWidgets('pay later: pending, in no total and no money', (tester) async {
      asSupervisor();
      await open(tester);
      expect(find.text('Nothing to pay'), findsOneWidget);
      await tapText(tester, 'Add expense');
      await tapText(tester, 'Pay later');
      expect(find.text('Date the goods came'), findsOneWidget);
      expect(find.text('Cash'), findsNothing);
      expect(find.text('Add photo'), findsNothing);
      await fill(tester, 'What was bought', 'Sand');
      await fill(tester, 'Amount to pay', '9000');
      await fill(tester, 'Shop or supplier (optional)', 'Sharma');
      await choose(tester, 'Category', 'Material');
      await tapText(tester, 'Save to pay later');
      expect(
        find.text('Save ₹9,000 to pay later, for Sector 122?'),
        findsOneWidget,
      );
      expect(find.textContaining('from Sharma'), findsOneWidget);
      await tapText(tester, 'Save');

      expect(repo.expenses, isEmpty);
      final p = repo.pending.single;
      expect(
        (p.teamId, p.amount, p.date, p.byPhone),
        ('team-1', 9000, today, raviPhone),
      );
      expect(find.textContaining('Saved as pending'), findsOneWidget);
      expect(find.text('1 to pay · ₹9,000'), findsOneWidget);
      expect(find.text('0 expenses'), findsOneWidget);
      expect(find.text('₹0 with you'), findsNothing);
    });

    testWidgets('a supervisor marks it as paid: an expense from that day', (
      tester,
    ) async {
      asSupervisor();
      repo.pending.add(sand());
      await open(tester);
      await tapText(tester, 'Pending payments');
      expect(find.textContaining('came 3 days ago'), findsOneWidget);
      await tapText(tester, 'Sand');
      expect(find.textContaining('pay Friday'), findsOneWidget);
      await tapText(tester, 'Mark as paid');
      await fill(tester, 'Amount paid', '8800');
      await tapText(tester, 'Cash');
      await tap(tester, find.widgetWithText(FilledButton, 'Mark as paid'));
      expect(find.text('Mark ₹8,800 as paid?'), findsOneWidget);
      expect(
        find.textContaining('It was ₹9,000 when the goods came'),
        findsOneWidget,
      );
      await tapText(tester, 'Save');

      expect(repo.pending, isEmpty);
      final e = repo.expenses.single;
      expect(
        (e.id, e.date, e.received, e.amount),
        ('p1', today, today.addDays(-3), 8800),
      );
      expect(
        (e.paidByPhone, e.method, e.supplier),
        (raviPhone, PaymentMethod.cash, 'Sharma'),
      );
      expect(e.notes.single.text, 'pay Friday');
      expect(find.textContaining('Marked as paid'), findsOneWidget);
      expect(find.text('Nothing to pay'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Nothing to pay'), findsOneWidget);
      expect(find.text('₹8,800 to be paid to you'), findsOneWidget);
      expect(find.text('1 expense'), findsOneWidget);
      await tapText(tester, 'Sand');
      expect(find.text('Date paid'), findsOneWidget);
      expect(
        find.text('${today.addDays(-3).longLabel}, entered by you'),
        findsOneWidget,
      );
    });

    testWidgets('the accountant pays it for the firm', (tester) async {
      repo.pending.add(sand(teamId: 'team-2'));
      await open(tester);
      expect(find.text('1 to pay · ₹9,000'), findsOneWidget);
      await tapText(tester, 'Pending payments');
      expect(find.textContaining('Noida site · Material'), findsOneWidget);
      await tapText(tester, 'Sand');
      await tapText(tester, 'Mark as paid');
      expect(find.text('Paid by the firm.'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'Mark as paid'));
      expect(find.text('Mark ₹9,000 as paid?'), findsOneWidget);
      expect(find.textContaining('It was'), findsNothing);
      await tapText(tester, 'Save');
      final e = repo.expenses.single;
      expect((e.teamId, e.paidByPhone, e.amount), ('team-2', '', 9000));
    });

    testWidgets('see only can’t pay; the director deletes one', (tester) async {
      repo.pending.add(sand());
      people.perms = Perm.seeOnly;
      await open(tester);
      await tapText(tester, 'Pending payments');
      expect(find.text('Pay later'), findsNothing);
      await tapText(tester, 'Sand');
      expect(find.text('Mark as paid'), findsNothing);
      expect(find.byTooltip('Delete this pending payment'), findsNothing);

      asDirector();
      people.perms = Perm.accountant;
      await tester.pumpWidget(const SizedBox());
      await open(tester);
      await tapText(tester, 'Pending payments');
      await tapText(tester, 'Sand');
      await tap(tester, find.byTooltip('Delete this pending payment'));
      await tapText(tester, 'Delete');
      expect(repo.pending, isEmpty);
      expect(repo.expenses, isEmpty);
      expect(find.text('Pending payment deleted.'), findsOneWidget);
    });

    testWidgets('in the Excel file, on a sheet of its own', (tester) async {
      asSupervisor();
      repo.pending.add(sand());
      await open(tester);
      await tap(tester, find.byTooltip('Share as Excel'));
      expect(shared.single, startsWith('Sector 122 expenses '));
    });
  });

  testWidgets('a team’s page: filter by category, and share', (tester) async {
    asSupervisor();
    repo.categories.add(const ExpenseCategory(id: 'food', name: 'Food'));
    repo.expenses.addAll([
      expense('Cement', 3200),
      expense('Lunch', 600, category: 'food'),
    ]);
    await open(tester);
    await tapText(tester, 'Food ₹600');
    expect(find.text('Lunch'), findsOneWidget);
    expect(find.text('Cement'), findsNothing);
    await tapText(tester, 'Day');
    expect(find.text(today.longLabel), findsWidgets);
    await tap(tester, find.byTooltip('Earlier'));
    expect(find.text('No expenses here.'), findsOneWidget);
    await tap(tester, find.byTooltip('Later'));
    await tap(tester, find.byTooltip('Share as Excel'));
    expect(shared.single, startsWith('Sector 122 expenses '));
  });

  group('one expense', () {
    testWidgets('add the bill and a note; a supervisor can’t delete', (
      tester,
    ) async {
      asSupervisor();
      repo.expenses.add(expense('Cement', 3200));
      await open(tester);
      await tapText(tester, 'Cement');
      expect(find.text('No bill'), findsOneWidget);
      expect(find.byTooltip('Delete this expense'), findsNothing);
      await tapText(tester, "Add the bill's photo");
      await tapText(tester, 'Take photo');
      expect(find.text('See the bill'), findsOneWidget);
      expect(find.text("Add the bill's photo"), findsNothing);
      await tapText(tester, 'Add a note');
      await tester.enterText(find.byType(TextField), 'should be 3,000');
      await tester.pump();
      await tapText(tester, 'Add note');
      expect(repo.expenses.single.notes.single.text, 'should be 3,000');
      expect(find.textContaining('should be 3,000'), findsOneWidget);
    });

    testWidgets('the director deletes one', (tester) async {
      asDirector();
      repo.expenses.add(expense('Cement', 3200));
      await open(tester);
      await tapText(tester, 'Sector 122');
      await tapText(tester, 'Cement');
      await tap(tester, find.byTooltip('Delete this expense'));
      await tapText(tester, 'Delete');
      expect(repo.expenses, isEmpty);
      expect(find.text('No expenses here.'), findsOneWidget);
    });

    testWidgets('see only: nothing to add', (tester) async {
      people.perms = Perm.seeOnly;
      repo.expenses.add(expense('Cement', 3200));
      await open(tester);
      expect(find.text('Add expense'), findsNothing);
      await tapText(tester, 'Sector 122');
      await tapText(tester, 'Cement');
      expect(find.text('Add a note'), findsNothing);
      expect(find.text("Add the bill's photo"), findsNothing);
    });
  });

  testWidgets('categories: rename and hide; only the director deletes', (
    tester,
  ) async {
    repo.expenses.add(expense('Cement', 3200));
    await open(tester);
    await tap(tester, find.byTooltip('Expense categories'));
    await tap(tester, find.byTooltip('More for Material'));
    expect(find.text('Delete'), findsNothing);
    await tapText(tester, 'Rename');
    await tester.enterText(find.byType(TextField), 'Building');
    await tester.pump();
    await tapText(tester, 'Save');
    expect(repo.categories.single.name, 'Building');
    await tap(tester, find.byTooltip('More for Building'));
    await tapText(tester, 'Hide');
    expect(repo.categories.single.hidden, isTrue);

    asDirector();
    await tester.pumpWidget(const SizedBox());
    await open(tester);
    await tap(tester, find.byTooltip('Expense categories'));
    await tap(tester, find.byTooltip('More for Building'));
    await tapText(tester, 'Delete');
    expect(find.textContaining('1 expense uses it'), findsOneWidget);
    await tapText(tester, 'Delete');
    expect(repo.categories.single.deleted, isTrue);
    expect(find.text('No categories yet'), findsOneWidget);
  });

  group('rentals', () {
    testWidgets('added with its terms, none picked beforehand', (tester) async {
      asSupervisor();
      await open(tester);
      await tapText(tester, 'Rentals');
      await tapText(tester, 'Add rental');
      await fill(tester, 'What is rented', 'Mixer');
      await fill(tester, 'Rent (for all of them together)', '8000');
      await choose(tester, 'Category', 'Material');
      await tapText(tester, 'Save rental');
      expect(find.text('Pick one'), findsOneWidget);
      await tapText(tester, 'By the month');
      expect(find.text('Pick one'), findsNWidgets(2));
      await tapText(tester, 'On a fixed day');
      await choose(tester, 'Day of the month', '1st');
      await tapText(tester, 'Only the days used');
      await tapText(tester, 'Save rental');
      expect(find.textContaining('First rent: '), findsOneWidget);
      expect(find.textContaining('due on the 1st'), findsOneWidget);
      await tapText(tester, 'Save');
      final r = repo.rentals.single;
      expect(r.terms.dueDay, 1);
      expect(r.terms.part, PartRent.days);
      expect(r.start, today);
      expect(find.text('Running now'), findsOneWidget);
    });

    testWidgets('a payment is an expense, for the oldest unpaid week', (
      tester,
    ) async {
      asSupervisor();
      repo.rentals.add(rental());
      await open(tester);
      expect(find.text('1 running · ₹1,400 unpaid'), findsOneWidget);
      await tapText(tester, 'Rentals');
      await tapText(tester, 'Mixer');
      // Ending and changing rent aren't for supervisors.
      expect(find.text('End rental'), findsNothing);
      expect(find.text('Change rent'), findsNothing);
      await tapText(tester, 'Record payment');
      expect(find.text('700'), findsOneWidget);
      await fill(tester, 'Amount', '500');
      await tapText(tester, 'Save payment');
      await tapText(tester, 'Save');
      final e = repo.expenses.single;
      expect(e.rentalId, 'r1');
      expect(e.paidByPhone, raviPhone); // whoever entered it
      expect(e.rentalPeriod, today.addDays(-8));
      expect((e.amount, e.categoryId, e.item), (500, 'mat', 'Rent: Mixer'));
      expect(find.text('Part paid (₹500 of ₹700)'), findsOneWidget);
      expect(find.text('₹900 unpaid'), findsOneWidget);
    });

    testWidgets('paying more than is due asks first', (tester) async {
      asSupervisor();
      repo.rentals.add(rental(days: 0));
      await open(tester);
      await tapText(tester, 'Rentals');
      await tapText(tester, 'Mixer');
      await tapText(tester, 'Record payment');
      await fill(tester, 'Amount', '701');
      await tapText(tester, 'Save payment');
      expect(find.text('More than is due'), findsOneWidget);
      await tapText(tester, 'Go back');
      expect(repo.expenses, isEmpty);
    });

    testWidgets('the accountant changes the rent and ends it', (tester) async {
      repo.rentals.add(rental());
      await open(tester);
      await tapText(tester, 'Sector 122');
      await tapText(tester, 'Rentals');
      await tapText(tester, 'Mixer');
      await tapText(tester, 'Change rent');
      await fill(tester, 'New rent a week', '1400');
      final from = rental().periodAt(today).label;
      await choose(tester, 'From which week?', from);
      await tapText(tester, 'Save');
      await tapText(tester, 'Save'); // the confirmation
      expect(repo.rentals.single.rentOn(today), 1400);
      expect(repo.rentals.single.rentOn(today.addDays(-2)), 700);

      await tapText(tester, 'End rental');
      // Two of its seven days: 1,400 × 2 ÷ 7.
      expect(find.textContaining('2 days: ₹400 of ₹1,400'), findsOneWidget);
      await tap(tester, find.widgetWithText(FilledButton, 'End rental'));
      await tapText(tester, 'Save');
      expect(repo.rentals.single.end, today);
      expect(find.text('₹1,100 unpaid'), findsOneWidget);
      expect(find.text('End rental'), findsNothing);
      expect(find.textContaining('Not due yet'), findsNothing);
    });

    testWidgets('one with payments is not deleted', (tester) async {
      asDirector();
      repo.rentals.add(rental());
      repo.expenses.add(
        expense('p', 100, rentalId: 'r1', period: today.addDays(-8)),
      );
      await open(tester);
      await tapText(tester, 'Sector 122');
      await tapText(tester, 'Rentals');
      await tapText(tester, 'Mixer');
      await tap(tester, find.byTooltip('Delete this rental'));
      expect(find.textContaining('It has payments'), findsOneWidget);
      expect(repo.rentals, hasLength(1));
    });
  });

  group('supervisors’ money', () {
    testWidgets('opening balance once, money given and returned', (
      tester,
    ) async {
      repo.expenses.add(expense('Cement', 3200, paidBy: raviPhone));
      await open(tester);
      await tapText(tester, 'Supervisor balance');
      expect(find.text('₹3,200 to be paid to them'), findsOneWidget);
      expect(find.text('₹0, settled'), findsOneWidget); // Kiran
      await tapText(tester, 'Ravi');

      await tapText(tester, 'Opening balance');
      await fill(tester, 'Amount', '800');
      await tapText(tester, 'Save');
      expect(find.text('Pick one'), findsOneWidget);
      await tapText(tester, 'To be paid to them');
      await tapText(tester, 'Save');
      expect(find.textContaining('₹4,000 to be paid to them'), findsOneWidget);
      await tapText(tester, 'Save');
      expect(repo.money.single.amount, -800);
      expect(find.text('Opening balance'), findsNothing); // only its line

      await tapText(tester, 'Give money');
      await fill(tester, 'Amount', '5000');
      await tapText(tester, 'Save');
      await tapText(tester, 'Save');
      await tapText(tester, 'Money returned');
      await fill(tester, 'Amount', '400');
      await tapText(tester, 'Save');
      await tapText(tester, 'Save');
      expect(find.text('₹600 with them'), findsOneWidget);
      expect(find.byTooltip('More for this entry'), findsNWidgets(3));
      // Not an expense of the team.
      expect(repo.expenses, hasLength(1));
      await tap(tester, find.byTooltip('Share as Excel'));
      expect(shared.single, 'Money with Ravi.xlsx');
    });

    testWidgets('a supervisor sees only their own, and records none', (
      tester,
    ) async {
      asSupervisor();
      for (final phone in [raviPhone, kiranPhone]) {
        await repo.addMoney(
          supervisorPhone: phone,
          supervisorName: 'X',
          kind: MoneyKind.given,
          date: today,
          amount: phone == raviPhone ? 5000 : 777,
        );
      }
      // Paid for a team that isn't theirs any more: still in their balance.
      repo.expenses.add(
        expense('Paint', 50, teamId: 'team-2', paidBy: raviPhone),
      );
      await open(tester);
      await tapText(tester, 'My money');
      expect(find.text('₹4,950 with you'), findsOneWidget);
      expect(find.text('Give money'), findsNothing);
      expect(find.textContaining('₹777'), findsNothing);
      expect(find.byTooltip('More for this entry'), findsNothing);
    });
  });

  testWidgets('every page fits a small phone', (tester) async {
    asDirector();
    repo.rentals.add(rental());
    repo.pending.add(
      PendingExpense(
        id: 'p1',
        teamId: 'team-1',
        teamName: 'Sector 122',
        date: today.addDays(-40),
        item: 'Sand',
        categoryId: 'mat',
        categoryName: 'Material',
        amount: 1234567.89,
        supplier: 'A supplier with a long name, Sector 63',
        byPhone: raviPhone,
        byName: 'Ravi',
      ),
    );
    repo.expenses.add(
      expense(
        'Cement and a very long description of what was bought for it',
        1234567.89,
        paidBy: raviPhone,
      ),
    );
    const phone = Size(340, 640);
    await open(tester, size: phone);
    for (final path in const [
      ['Sector 122', 'Add expense'],
      ['Sector 122', 'Rentals', 'Mixer', 'Record payment'],
      ['Sector 122', 'Rentals', 'Mixer', 'Change rent'],
      ['Sector 122', 'Rentals', 'Mixer', 'End rental'],
      ['Sector 122', 'Rentals', 'Add rental'],
      ['Supervisor balance', 'Ravi', 'Give money'],
      ['Pending payments', 'Sand', 'Mark as paid'],
      ['Sector 122', 'Add expense', 'Pay later'],
    ]) {
      await tester.pumpWidget(const SizedBox());
      await open(tester, size: phone);
      for (final step in path) {
        await tapText(tester, step);
        expect(tester.takeException(), isNull, reason: '$path at $step');
      }
    }
  });

  group('the button in the top bar', () {
    Future<void> startAs(WidgetTester tester, AppUser user) async {
      await tester.pumpWidget(
        DailyAttendanceApp(
          auth: FakeAuthService(initial: SignedIn(user)),
          openCompany: (_) => FakeCompanyRepository(),
          openEmployees: (_) => people,
        ),
      );
      await tester.pumpAndSettle();
    }

    AppUser user(UserRole role, [Set<Perm> perms = const {}]) => AppUser(
      phone: people.phone,
      companyId: 'company-1',
      role: role,
      name: people.name,
      teamIds: role == UserRole.supervisor ? const ['team-1'] : const [],
      perms: perms,
    );

    testWidgets('for a supervisor', (tester) async {
      asSupervisor();
      await startAs(tester, user(UserRole.supervisor));
      await tap(tester, find.byTooltip('Team expenses'));
      expect(find.text('My money'), findsOneWidget);
    });

    testWidgets('for the accountant, not without the rights', (tester) async {
      await startAs(tester, user(UserRole.accountant, Perm.accountant));
      expect(find.byTooltip('Team expenses'), findsOneWidget);
      people.perms = const {Perm.employeesSee};
      await tester.pumpWidget(const SizedBox());
      await startAs(tester, user(UserRole.accountant, people.perms));
      expect(find.byTooltip('Team expenses'), findsNothing);
    });
  });
}
