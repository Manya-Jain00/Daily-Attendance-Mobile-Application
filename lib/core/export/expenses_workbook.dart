import 'dart:typed_data';

import '../models/added_note.dart';
import '../models/attendance_report.dart' show ReportPeriod, sheetDate;
import '../models/day.dart';
import '../models/expense.dart';
import '../models/rental.dart';
import 'xlsx.dart';

XlsxCell _text(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);

XlsxCell _money(num? value, {String? formula}) =>
    XlsxCell(value, style: XlsxStyle.money, formula: formula);

XlsxCell _blank() => _text(null, XlsxStyle.totalBlank);

List<XlsxCell> _headings(List<String> titles) => [
  for (final t in titles) _text(t, XlsxStyle.header),
];

String _notes(String typed, List<AddedNote> added) => [
  if (typed.isNotEmpty) typed,
  for (final n in added) n.shownText,
].join('; ');

/// Team expenses (Phase 24) of [period] as an Excel workbook. With [team]
/// (one team's name): its expenses and its rentals. Without: a summary
/// comparing the teams, a sheet for each team, and every rental. Then what
/// is [pending] now, if anything is (it isn't in the expenses).
Uint8List expensesWorkbook({
  required ReportPeriod period,
  required List<Expense> expenses,
  required List<Rental> rentals,
  required List<Expense> payments,
  required ExpenseNames names,
  required Day today,
  String? team,
  List<PendingExpense> pending = const [],
}) {
  if (team != null) {
    return buildXlsx([
      expensesSheet(team, period, expenses, names),
      rentalsSheet(rentals, payments, names, today),
      if (pending.isNotEmpty) pendingSheet(pending, names, today),
    ]);
  }
  // By ID, as two teams can have the same name.
  final byTeam = <String, List<Expense>>{};
  for (final e in expenses) {
    (byTeam[e.teamId] ??= []).add(e);
  }
  String nameOf(String id) => names.team(byTeam[id]!.first);
  final ids = byTeam.keys.toList()
    ..sort(
      (a, b) => nameOf(a).toLowerCase().compareTo(nameOf(b).toLowerCase()),
    );
  return buildXlsx([
    _summarySheet(period, [
      for (final id in ids) (nameOf(id), byTeam[id]!),
    ], names),
    for (final id in ids) expensesSheet(nameOf(id), period, byTeam[id]!, names),
    rentalsSheet(rentals, payments, names, today),
    if (pending.isNotEmpty) pendingSheet(pending, names, today),
  ]);
}

const _pendingHeadings = [
  'Team',
  'Goods came',
  'Days waiting',
  'What was bought',
  'Category',
  'Quantity',
  'Shop or supplier',
  'Bill number',
  'To pay',
  'Entered by',
  'Notes',
];

/// Goods got and not paid for yet, as of [today], the longest waiting first,
/// with the total.
XlsxSheet pendingSheet(
  List<PendingExpense> pending,
  ExpenseNames names,
  Day today,
) {
  final sheet = XlsxSheet(
    'Pending payments',
    columnWidths: const {0: 22, 3: 32, 4: 18, 6: 22, 9: 18, 10: 45},
  )..freezeRows = 1;
  sheet.addRow(_headings(_pendingHeadings));
  final first = sheet.nextRow;
  final sorted = [...pending]..sort(PendingExpense.oldestFirst);
  for (final p in sorted) {
    sheet.addRow([
      _text(names.teamOf(p.teamId, p.teamName)),
      _text(sheetDate(p.date)),
      XlsxCell(p.daysWaiting(today), style: XlsxStyle.count),
      _text(p.item),
      _text(names.categoryOf(p.categoryId, p.categoryName)),
      _text(p.quantityText),
      _text(p.supplier),
      _text(p.billNo),
      _money(p.amount),
      _text(p.byName),
      _text(_notes(p.note, p.notes)),
    ]);
  }
  final last = sheet.nextRow - 1;
  sheet.addRow([
    _text('Total to pay', XlsxStyle.totalLabel),
    for (var i = 1; i < 8; i++) _blank(),
    XlsxCell(
      PendingExpense.total(sorted),
      style: XlsxStyle.totalMoney,
      formula: 'SUM(${cellRef(8, first)}:${cellRef(8, last)})',
    ),
    _blank(),
    _blank(),
  ]);
  return sheet;
}

/// Teams down, categories across, with totals both ways.
XlsxSheet _summarySheet(
  ReportPeriod period,
  List<(String, List<Expense>)> teams,
  ExpenseNames names,
) {
  final categories = [
    for (final c in totalsBy(teams.expand((t) => t.$2), names.category)) c.name,
  ];
  final sheet = XlsxSheet('All teams', columnWidths: const {0: 28});
  final width = categories.length + 2;
  sheet.addRow([
    _text('Team expenses, ${period.label}', XlsxStyle.title),
    for (var i = 1; i < width; i++) _text(null, XlsxStyle.title),
  ]);
  sheet.merge(1, 0, width - 1);
  sheet.addRow(_headings(['Team', ...categories, 'Total']));
  sheet.freezeRows = 2;
  final first = sheet.nextRow;
  for (final (name, expenses) in teams) {
    final by = {
      for (final c in totalsBy(expenses, names.category)) c.name: c.total,
    };
    final row = sheet.nextRow;
    sheet.addRow([
      _text(name),
      for (final c in categories) _money(by[c] ?? 0),
      _money(
        Expense.total(expenses),
        formula: categories.isEmpty
            ? null
            : 'SUM(${cellRef(1, row)}:${cellRef(categories.length, row)})',
      ),
    ]);
  }
  final last = sheet.nextRow - 1;
  if (last < first) return sheet;
  final all = [for (final t in teams) ...t.$2];
  final by = {for (final c in totalsBy(all, names.category)) c.name: c.total};
  XlsxCell total(int column, double value) => XlsxCell(
    value,
    style: XlsxStyle.totalMoney,
    formula: 'SUM(${cellRef(column, first)}:${cellRef(column, last)})',
  );
  sheet.addRow([
    _text('Total', XlsxStyle.totalLabel),
    for (final (i, c) in categories.indexed) total(i + 1, by[c]!),
    total(categories.length + 1, Expense.total(all)),
  ]);
  return sheet;
}

const _expenseHeadings = [
  'Date',
  'What was bought',
  'Category',
  'Quantity',
  'Shop or supplier',
  'Bill number',
  'Paid by',
  'Payment method',
  'Amount',
  'Bill photo',
  'Entered by',
  'Notes',
];

/// One team's expenses, oldest first, a total, and totals by category.
XlsxSheet expensesSheet(
  String team,
  ReportPeriod period,
  List<Expense> expenses,
  ExpenseNames names,
) {
  final sheet = XlsxSheet(
    team,
    columnWidths: const {1: 32, 2: 18, 4: 22, 6: 18, 10: 18, 11: 45},
  );
  final width = _expenseHeadings.length;
  sheet.addRow([
    _text('$team, ${period.label}', XlsxStyle.title),
    for (var i = 1; i < width; i++) _text(null, XlsxStyle.title),
  ]);
  sheet.merge(1, 0, width - 1);
  sheet.addRow(_headings(_expenseHeadings));
  sheet.freezeRows = 2;
  final first = sheet.nextRow;
  final sorted = [...expenses]..sort((a, b) => Expense.newestFirst(b, a));
  for (final e in sorted) {
    sheet.addRow([
      _text(sheetDate(e.date)),
      _text(
        e.rentalPeriod == null
            ? e.item
            : '${e.item} (from ${sheetDate(e.rentalPeriod!)})',
      ),
      _text(names.category(e)),
      _text(e.quantityText),
      _text(e.supplier),
      _text(e.billNo),
      _text(
        [
          e.paidByFirm ? 'Firm' : e.paidByName,
          if (e.received case final r?) '(goods came ${sheetDate(r)})',
        ].join(' '),
      ),
      _text(e.method?.label),
      _money(e.amount),
      _text(e.hasBill ? 'Yes' : 'No bill'),
      _text(e.byName),
      _text(_notes(e.note, e.notes)),
    ]);
  }
  final last = sheet.nextRow - 1;
  if (last < first) {
    sheet.addRow([_text('No expenses')]);
    return sheet;
  }
  sheet.addRow([
    _text('Total', XlsxStyle.totalLabel),
    for (var i = 1; i < 8; i++) _blank(),
    XlsxCell(
      Expense.total(sorted),
      style: XlsxStyle.totalMoney,
      formula: 'SUM(${cellRef(8, first)}:${cellRef(8, last)})',
    ),
    for (var i = 9; i < width; i++) _blank(),
  ]);
  sheet.addRow(const []);
  sheet.addRow([
    null,
    ..._headings(['By category', 'Total']),
  ]);
  for (final c in totalsBy(sorted, names.category)) {
    final row = sheet.nextRow;
    sheet.addRow([
      null,
      _text(c.name),
      _money(
        c.total,
        formula:
            'SUMIF(${cellRef(2, first)}:${cellRef(2, last)},'
            '${cellRef(1, row)},'
            '${cellRef(8, first)}:${cellRef(8, last)})',
      ),
    ]);
  }
  return sheet;
}

const _rentalHeadings = [
  'Team',
  'What is rented',
  'Quantity',
  'Rent',
  'By the',
  'Terms',
  'Started',
  'Ended',
  'Rent so far',
  'Paid',
  'Unpaid',
  'Rented from',
  'Phone',
  'Deposit',
  'Rent changes',
  'Notes',
];

/// Every rental, with its rent so far, what was paid and what is unpaid as
/// of [today].
XlsxSheet rentalsSheet(
  List<Rental> rentals,
  List<Expense> payments,
  ExpenseNames names,
  Day today,
) {
  final sheet = XlsxSheet(
    'Rentals',
    columnWidths: const {0: 22, 1: 28, 5: 45, 11: 20, 14: 30, 15: 40},
  )..freezeRows = 1;
  sheet.addRow(_headings(_rentalHeadings));
  sheet.filterRow = 1;
  for (final r in rentals) {
    final account = RentalAccount(r, payments, today);
    sheet.addRow([
      _text(names.teamOf(r.teamId, r.teamName)),
      _text(r.item),
      XlsxCell(r.quantity, style: XlsxStyle.count),
      _money(r.rentOn(r.end ?? today)),
      _text(r.terms.per.name),
      _text(r.terms.describe(r.start)),
      _text(sheetDate(r.start)),
      _text(r.end == null ? 'Running' : sheetDate(r.end!)),
      _money(account.due),
      _money(account.paid),
      _money(account.unpaid),
      _text(r.supplier),
      _text(r.supplierPhone),
      r.deposit == null ? _text(null) : _money(r.deposit),
      _text(
        r.changes
            .map((c) => '${numberText(c.rent)} from ${sheetDate(c.from)}')
            .join('; '),
      ),
      _text(_notes(r.note, r.notes)),
    ]);
  }
  return sheet;
}

const _balanceHeadings = [
  'Date',
  'What happened',
  'Team',
  'Money in',
  'Money out',
  'Balance',
  'Entered by',
  'Notes',
];

/// Supervisors' money: a sheet for each supervisor, every entry with the
/// balance after it (a formula). Below 0 is to be paid to them.
Uint8List supervisorMoneyWorkbook(
  List<SupervisorBalance> balances,
  ExpenseNames names,
) => buildXlsx([for (final b in balances) _balanceSheet(b, names)]);

XlsxSheet _balanceSheet(SupervisorBalance b, ExpenseNames names) {
  final sheet = XlsxSheet(
    b.name,
    columnWidths: const {1: 36, 2: 22, 6: 18, 7: 45},
  )..freezeRows = 1;
  sheet.addRow(_headings(_balanceHeadings));
  for (final (i, l) in b.lines.indexed) {
    final row = sheet.nextRow;
    final e = l.expense;
    final m = l.money;
    final change = '${cellRef(3, row)}-${cellRef(4, row)}';
    sheet.addRow([
      _text(sheetDate(l.date)),
      _text(e?.item ?? m!.kind.label),
      _text(e == null ? null : names.team(e)),
      l.change >= 0 ? _money(l.change) : _text(null),
      l.change < 0 ? _money(-l.change) : _text(null),
      _money(
        l.balance,
        formula: i == 0 ? change : '${cellRef(5, row - 1)}+$change',
      ),
      _text(e?.byName ?? m!.byName),
      _text(_notes(e?.note ?? m!.note, e?.notes ?? m!.notes)),
    ]);
  }
  sheet.addRow([
    _text(
      b.balance < 0 ? 'To be paid to them' : 'With them',
      XlsxStyle.totalLabel,
    ),
    for (var i = 1; i < 5; i++) _blank(),
    XlsxCell(b.balance.abs(), style: XlsxStyle.totalMoney),
    _blank(),
    _blank(),
  ]);
  return sheet;
}
