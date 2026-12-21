import 'package:daily_attendance/core/export/expenses_workbook.dart';
import 'package:daily_attendance/core/models/attendance_report.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/expense.dart';
import 'package:daily_attendance/core/models/month.dart';
import 'package:daily_attendance/core/models/rental.dart';
import 'package:daily_attendance/features/expenses/rentals_page.dart'
    show paidText, periodRentText;
import 'package:flutter_test/flutter_test.dart';

import 'reports_test.dart' show unzip;

void main() {
  const ravi = '+919000000011';
  const kiran = '+919000000012';

  Expense expense(
    String id, {
    double amount = 100,
    Day? date,
    String teamId = 't1',
    String category = 'mat',
    String paidBy = '',
    String rentalId = '',
    Day? period,
    int minute = 0,
  }) => Expense(
    id: id,
    teamId: teamId,
    teamName: 'Saved $teamId',
    date: date ?? Day(2026, 12, 10),
    item: 'Item $id',
    categoryId: category,
    categoryName: 'Saved $category',
    amount: amount,
    paidByPhone: paidBy,
    paidByName: paidBy.isEmpty ? '' : 'Ravi',
    rentalId: rentalId,
    rentalPeriod: period,
    byPhone: ravi,
    byName: 'Ravi',
    at: DateTime(2026, 12, 10, 9, minute),
  );

  Rental rental(
    RentTerms terms, {
    Day? start,
    Day? end,
    double rent = 8000,
    List<RentChange> changes = const [],
  }) => Rental(
    id: 'r1',
    teamId: 't1',
    teamName: 'Sector 122',
    item: 'Mixer',
    firstRent: rent,
    terms: terms,
    start: start ?? Day(2026, 12, 10),
    end: end,
    categoryId: 'mat',
    categoryName: 'Material',
    changes: changes,
    byPhone: ravi,
    byName: 'Ravi',
  );

  RentChange change(Day from, double rent, [int minute = 0]) => RentChange(
    id: 'c$minute',
    from: from,
    rent: rent,
    byPhone: ravi,
    byName: 'Ravi',
    at: DateTime(2026, 12, 1, 9, minute),
  );

  List<(String, String, double)> periods(Rental r, Day today) => [
    for (final p in r.periodsUntil(today)) (p.from.key, p.to.key, p.rent),
  ];

  const first = RentTerms.monthly(dueDay: 1, part: PartRent.days);

  group('rent by the month', () {
    test('due on the 1st, only the days used: the example in the plan', () {
      final r = rental(first);
      expect(
        periodRentText(r.periodAt(r.start)),
        '10 Dec 2026 – 31 Dec 2026, 22 days: ₹5,677 of ₹8,000',
      );
      expect(periods(r, Day(2027, 2, 3)), [
        ('2026-12-10', '2026-12-31', 5677),
        ('2027-01-01', '2027-01-31', 8000),
        ('2027-02-01', '2027-02-28', 8000),
      ]);
    });

    test('full rent for a part month, first and last', () {
      final r = rental(
        const RentTerms.monthly(dueDay: 1, part: PartRent.full),
        end: Day(2027, 1, 5),
      );
      expect(periods(r, Day(2027, 3, 1)), [
        ('2026-12-10', '2026-12-31', 8000),
        ('2027-01-01', '2027-01-05', 8000),
      ]);
    });

    test('counted from the start date: the 10th to the 9th', () {
      final r = rental(
        const RentTerms.monthly(part: PartRent.days),
        end: Day(2027, 1, 24),
      );
      expect(periods(r, Day(2027, 3, 1)), [
        ('2026-12-10', '2027-01-09', 8000),
        // 15 of the 31 days from 10 January to 9 February.
        ('2027-01-10', '2027-01-24', 3871),
      ]);
    });

    test('the 31st, in months of 28, 29, 30 and 31 days', () {
      final r = rental(
        const RentTerms.monthly(part: PartRent.days),
        start: Day(2027, 1, 31),
      );
      expect(
        [for (final p in r.periodsUntil(Day(2027, 6, 1))) p.from.key],
        ['2027-01-31', '2027-02-28', '2027-03-31', '2027-04-30', '2027-05-31'],
      );
      expect(r.periodsUntil(Day(2027, 6, 1)).every((p) => !p.isPart), isTrue);
      final leap = rental(
        const RentTerms.monthly(dueDay: 30, part: PartRent.days),
        start: Day(2028, 1, 30),
      );
      expect(
        [for (final p in leap.periodsUntil(Day(2028, 3, 30))) p.from.key],
        ['2028-01-30', '2028-02-29', '2028-03-30'],
      );
    });

    test('periods never leave a gap or overlap, whatever the due day', () {
      for (var due = 1; due <= 31; due++) {
        for (final start in [Day(2026, 12, 10), Day(2027, 1, 31)]) {
          final all = rental(
            RentTerms.monthly(dueDay: due, part: PartRent.days),
            start: start,
          ).periodsUntil(Day(2028, 4, 1));
          expect(all.first.from, start);
          for (var i = 1; i < all.length; i++) {
            expect(all[i].from, all[i - 1].to.next, reason: 'due $due');
          }
        }
      }
    });

    test('a changed rent counts from its month; earlier ones stay', () {
      final r = rental(
        first,
        changes: [
          change(Day(2027, 1, 1), 9000, 1),
          change(Day(2027, 1, 1), 9500, 2),
          change(Day(2027, 2, 1), 7000, 3),
        ],
      );
      expect(
        [for (final p in periods(r, Day(2027, 2, 1))) p.$3],
        [5677, 9500, 7000],
      );
    });

    test('the next month can be paid early, until it ends', () {
      expect(
        rental(first).nextPeriod(Day(2026, 12, 21))!.from,
        Day(2027, 1, 1),
      );
      expect(
        rental(first, end: Day(2026, 12, 20)).nextPeriod(Day(2026, 12, 21)),
        isNull,
      );
    });
  });

  group('rent by the week', () {
    test('every Monday, only the days used', () {
      // 10 December 2026 is a Thursday.
      final r = rental(
        const RentTerms.weekly(dueDay: 1, part: PartRent.days),
        rent: 700,
      );
      expect(periods(r, Day(2026, 12, 21)), [
        ('2026-12-10', '2026-12-13', 400),
        ('2026-12-14', '2026-12-20', 700),
        ('2026-12-21', '2026-12-27', 700),
      ]);
    });

    test('counted from the start date', () {
      final r = rental(const RentTerms.weekly(part: PartRent.full), rent: 700);
      expect(
        [for (final p in periods(r, Day(2026, 12, 24))) p.$1],
        ['2026-12-10', '2026-12-17', '2026-12-24'],
      );
    });
  });

  test('rent by the day: both days counted, less what was paid', () {
    final r = rental(
      const RentTerms.daily(),
      rent: 500,
      changes: [change(Day(2026, 12, 15), 600)],
    );
    // 10–14 at 500, 15–21 at 600.
    expect(r.dailyRentUntil(Day(2026, 12, 21)), 5 * 500 + 7 * 600);
    expect(
      r.copyWith(end: Day(2026, 12, 12)).dailyRentUntil(Day(2026, 12, 21)),
      1500,
    );
    final a = RentalAccount(r, [
      expense('p', amount: 2000, rentalId: 'r1'),
      expense('other', amount: 999, rentalId: 'r2'),
    ], Day(2026, 12, 21));
    expect(a.unpaid, 4700);
    expect(a.periods, isEmpty);
  });

  test('paid, part paid and unpaid; paying too much pays no other month', () {
    final a = RentalAccount(rental(first), [
      expense('a', amount: 9000, rentalId: 'r1', period: Day(2026, 12, 10)),
      expense('b', amount: 2000, rentalId: 'r1', period: Day(2027, 1, 1)),
      expense('c', amount: 1000, rentalId: 'r1', period: Day(2027, 1, 1)),
    ], Day(2027, 2, 2));
    expect(
      [for (final d in a.periods) paidText(d)],
      ['Paid', 'Part paid (₹3,000 of ₹8,000)', 'Unpaid'],
    );
    expect(a.unpaid, 5000 + 8000);
    expect(a.paid, 12000);
  });

  test('terms are saved and read back; bad ones are refused', () {
    for (final t in const [
      RentTerms.daily(),
      RentTerms.weekly(dueDay: 7, part: PartRent.full),
      RentTerms.monthly(part: PartRent.days),
      first,
    ]) {
      final back = RentTerms.fromMap(t.toMap())!;
      expect((back.per, back.dueDay, back.part), (t.per, t.dueDay, t.part));
    }
    expect(RentTerms.fromMap({'per': 'month'}), isNull);
    expect(
      RentTerms.fromMap({'per': 'week', 'dueDay': 8, 'part': 'full'}),
      isNull,
    );
    expect(
      first.describe(Day(2026, 12, 10)),
      'By the month, due on the 1st. Part month: only the days used.',
    );
  });

  group("supervisors' money", () {
    MoneyEntry money(
      MoneyKind kind,
      double amount,
      int day, {
      String phone = ravi,
    }) => MoneyEntry(
      id: '$kind$day',
      supervisorPhone: phone,
      supervisorName: 'Ravi',
      kind: kind,
      date: Day(2026, 12, day),
      amount: amount,
      byPhone: kiran,
      byName: 'Meena',
      at: DateTime(2026, 12, day),
    );

    test('the running balance: the example in the plan', () {
      final b = SupervisorBalance.of(
        ravi,
        'Ravi',
        [
          money(MoneyKind.given, 800, 5),
          money(MoneyKind.given, 5000, 1),
          money(MoneyKind.given, 777, 1, phone: kiran),
        ],
        [
          expense('1', amount: 3200, date: Day(2026, 12, 2), paidBy: ravi),
          expense('2', amount: 600, date: Day(2026, 12, 3), paidBy: ravi),
          expense('3', amount: 2000, date: Day(2026, 12, 4), paidBy: ravi),
          expense('firm', amount: 50000, date: Day(2026, 12, 4)),
        ],
      );
      expect([for (final l in b.lines) l.balance], [5000, 1800, 1200, -800, 0]);
      expect(b.balance, 0);
      expect(b.hasOpening, isFalse);
    });

    test('opening first on its day; returned comes off', () {
      final b = SupervisorBalance.of(ravi, 'Ravi', [
        money(MoneyKind.returned, 300, 1),
        money(MoneyKind.opening, -1000, 1),
        money(MoneyKind.given, 2000, 2),
      ], const []);
      expect([for (final l in b.lines) l.balance], [-1000, -1300, 700]);
      expect(b.hasOpening, isTrue);
    });
  });

  test('a category name is the same whatever its capitals or spaces', () {
    const list = [
      ExpenseCategory(id: 'a', name: 'Food'),
      ExpenseCategory(id: 'b', name: 'Tea', deleted: true),
      ExpenseCategory(id: 'c', name: 'Site  work', hidden: true),
    ];
    expect(ExpenseCategory.named(list, '  fOOD ')?.id, 'a');
    expect(ExpenseCategory.named(list, 'site work')?.id, 'c');
    // A deleted one's name can be used again.
    expect(ExpenseCategory.named(list, 'Tea'), isNull);
  });

  test('names follow a rename; deleted teams keep the saved one', () {
    final names = ExpenseNames(
      categories: const [ExpenseCategory(id: 'mat', name: 'Building')],
      teams: const {'t1': 'Sector 122'},
    );
    expect(names.category(expense('1')), 'Building');
    expect(names.team(expense('1')), 'Sector 122');
    expect(names.team(expense('2', teamId: 'gone')), 'Saved gone');
  });

  test('an expense draft leaves out what was not filled in', () {
    final map = ExpenseDraft(
      teamId: 't1',
      teamName: 'Sector 122',
      date: Day(2026, 12, 21),
      item: ' Cement ',
      categoryId: 'mat',
      categoryName: 'Material',
      amount: 99.999,
      unit: 'bags',
    ).toMap();
    expect(map, {
      'teamId': 't1',
      'teamName': 'Sector 122',
      'date': '2026-12-21',
      'item': 'Cement',
      'categoryId': 'mat',
      'categoryName': 'Material',
      'amount': 100.0,
    });
  });

  group('Excel', () {
    final names = ExpenseNames(
      categories: const [
        ExpenseCategory(id: 'mat', name: 'Material'),
        ExpenseCategory(id: 'food', name: 'Food'),
      ],
      teams: const {'t1': 'Sector 122', 't2': 'Noida site'},
    );
    final all = [
      expense('1', amount: 3200),
      expense('2', amount: 600, category: 'food', paidBy: ravi),
      expense('3', amount: 50, teamId: 't2'),
    ];
    Map<String, String> workbook(List<Expense> expenses, {String? team}) =>
        unzip(
          expensesWorkbook(
            period: ReportPeriod.month(const Month(2026, 12)),
            expenses: expenses,
            rentals: [rental(first)],
            payments: const [],
            names: names,
            today: Day(2026, 12, 21),
            team: team,
          ),
        );

    test('all teams: a summary, a sheet for each team, and rentals', () {
      final files = workbook(all);
      final book = files['xl/workbook.xml']!;
      expect(
        [
          for (final m in RegExp('<sheet name="([^"]*)"').allMatches(book))
            m[1],
        ],
        ['All teams', 'Noida site', 'Sector 122', 'Rentals'],
      );
      final summary = files['xl/worksheets/sheet1.xml']!;
      expect(summary, contains('Material'));
      expect(summary, contains('<v>3850'));
      expect(files['xl/worksheets/sheet3.xml'], contains('SUMIF('));
      // Unpaid rent so far.
      expect(files['xl/worksheets/sheet4.xml'], contains('<v>5677'));
    });

    test('one team: its expenses and rentals; an empty month is fine', () {
      final files = workbook(all.take(2).toList(), team: 'Sector 122');
      final sheet = files['xl/worksheets/sheet1.xml']!;
      expect(sheet, contains('Item 1'));
      expect(sheet, contains('No bill'));
      expect(sheet, contains('Firm'));
      expect(files.containsKey('xl/worksheets/sheet3.xml'), isFalse);
      expect(
        workbook(const [], team: 'Sector 122')['xl/worksheets/sheet1.xml'],
        contains('No expenses'),
      );
      expect(workbook(const [])['xl/worksheets/sheet1.xml'], isNotNull);
    });

    test('supervisors’ money: a sheet each, with the balance', () {
      final files = unzip(
        supervisorMoneyWorkbook([
          SupervisorBalance.of(ravi, 'Ravi', const [], all),
          SupervisorBalance.of(kiran, 'Kiran', const [], all),
        ], names),
      );
      expect(files['xl/worksheets/sheet1.xml'], contains('To be paid to them'));
      expect(files['xl/worksheets/sheet1.xml'], contains('<v>-600'));
      expect(files['xl/worksheets/sheet2.xml'], isNot(contains('Item 2')));
    });
  });
}
