import 'dart:typed_data';

import '../models/attendance_report.dart';
import '../models/role_names.dart';
import 'xlsx.dart';

/// The report as an Excel workbook with one sheet, laid out like the firm's
/// paper sheet:
///
/// 1. A yellow title with the dates and the teams.
/// 2. Each employee's block one after another: headings, one row for every
///    date (a date nobody marked them on says "Not marked")
///    (Date, Name (rate), In, Out, Time in hr, Dihadi, Amount, D*A, Note)
///    and a yellow total.
/// 3. Below the blocks, the team summary: each employee's Dihadi and Amount,
///    and the grand total.
///
/// Each employee's rate comes from the app ([ReportRow.rate]), or is left
/// empty for the director to type. It sits in the Amount cell of their first
/// day; the other days, D*A and every total are formulas, so changing it
/// there changes the whole block and the summary.
///
/// Without [withPay] (for someone whose designation doesn't show pay) the
/// rate, Amount, D*A and pay columns are left out.
///
/// Someone deleted shows as "Name (deleted)", in red.
Uint8List attendanceWorkbook(
  AttendanceReport report,
  Map<String, String> teamNames, {
  RoleNames names = RoleNames.defaults,
  bool withPay = true,
}) => buildXlsx([
  attendanceSheet(report, teamNames, names: names, withPay: withPay),
]);

/// Every report in one workbook, a sheet each named after its period (e.g.
/// "November 2026"), laid out as in [attendanceWorkbook]. Used to keep a
/// copy of all the attendance before the company is deleted.
Uint8List attendanceArchive(
  List<AttendanceReport> reports,
  Map<String, String> teamNames, {
  RoleNames names = RoleNames.defaults,
  bool withPay = true,
}) => buildXlsx([
  for (final report in reports)
    attendanceSheet(
      report,
      teamNames,
      names: names,
      withPay: withPay,
      sheetName: report.period.label,
    ),
]);

/// One sheet of [attendanceWorkbook].
XlsxSheet attendanceSheet(
  AttendanceReport report,
  Map<String, String> teamNames, {
  RoleNames names = RoleNames.defaults,
  bool withPay = true,
  String sheetName = 'Attendance',
}) {
  final teamIds = <String>{for (final row in report.rows) ...row.teamIds};
  final teams = [for (final t in teamIds) teamNames[t] ?? 'A deleted team']
      .join(', ');
  final width = withPay ? 9 : 7;

  final sheet = XlsxSheet(
    sheetName,
    columnWidths: withPay ? _widths : _widthsNoPay,
  );
  final title = sheet.addRow([
    _text(
      [report.period.label, if (teams.isNotEmpty) teams].join('   '),
      XlsxStyle.title,
    ),
    for (var i = 1; i < width; i++) _text(null, XlsxStyle.title),
  ], height: 28);
  sheet.merge(title, 0, width - 1);

  final totals = <(String, XlsxStyle, int)>[];
  for (final row in report.rows) {
    totals.add((
      _name(row, withPay),
      _nameStyle(row),
      _addBlock(sheet, report.period, row, withPay),
    ));
  }
  _addSummary(sheet, totals, withPay);
  return sheet;
}

/// Bold, or bold red for someone deleted.
XlsxStyle _nameStyle(ReportRow row) =>
    row.employee.deleted ? XlsxStyle.boldRed : XlsxStyle.bold;

/// "Labour Akhilesh (550)": designation, name and, with pay, the rate.
String _name(ReportRow row, bool withPay) {
  final e = row.employee;
  final rate = row.rate;
  return [
    if (e.designation.trim().isNotEmpty) e.designation.trim(),
    e.shownName,
    if (withPay && rate != null) '(${_plain(rate)})',
  ].join(' ');
}

String _plain(double n) =>
    n == n.roundToDouble() ? n.round().toString() : n.toString();

XlsxCell _text(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);

/// `IF(cell="","",formula)`: stays empty until a rate is typed.
String _ifRate(String rate, String formula) => 'IF($rate="","",$formula)';

// Date, Name, In, Out, Time in hr, Dihadi, Amount, D*A, Note.
const _widths = <int, double>{
  0: 12,
  1: 30,
  2: 11,
  3: 11,
  4: 11,
  5: 9,
  6: 10,
  7: 11,
  8: 26,
};

/// Without the Amount and D*A columns.
const _widthsNoPay = <int, double>{
  0: 12,
  1: 30,
  2: 11,
  3: 11,
  4: 11,
  5: 9,
  6: 26,
};

/// One employee's block: headings, a row for every date of [period] and
/// the yellow total. A date nobody marked them on shows "Not marked" and
/// earns nothing. Returns the total row's number.
int _addBlock(
  XlsxSheet sheet,
  ReportPeriod period,
  ReportRow row,
  bool withPay,
) {
  final name = _name(row, withPay);
  final nameStyle = _nameStyle(row);
  sheet.addRow([
    for (final h in [
      'Date',
      'Name',
      'In',
      'Out',
      'Time in hr',
      'Dihadi',
      if (withPay) ...['Amount', 'D*A'],
      'Note',
    ])
      _text(h, XlsxStyle.header),
  ]);

  final first = sheet.nextRow;
  // The rate is typed once, in the first day's Amount cell.
  final rateCell = '\$${columnName(6)}\$$first';
  final marked = {for (final day in row.days) day.date: day};
  for (var date = period.from; !(date > period.to); date = date.next) {
    final r = sheet.nextRow;
    final day = marked[date];
    if (day == null) {
      sheet
        ..addRow([
          _text(sheetDate(date)),
          _text(name, nameStyle),
          _text('Not marked', XlsxStyle.textCenter),
          _text(null),
          _text(null),
          const XlsxCell(0, style: XlsxStyle.decimal),
          if (withPay) ..._payCells(row, r, first, rateCell, 0),
          _text(null),
        ])
        ..merge(r, 2, 4);
      continue;
    }
    final worked = day.status.worked;
    final notes = [
      if (day.late) 'Late',
      if (day.timeMissing) 'Time missing',
      if (day.day.entries.length > 1) 'Worked in two teams',
    ];
    sheet.addRow([
      _text(sheetDate(day.date)),
      _text(name, nameStyle),
      if (worked) ...[
        _text(day.inTime, XlsxStyle.textRight),
        _text(day.outTime, XlsxStyle.textRight),
        _text(
          day.minutes > 0 ? hoursAndMinutes(day.minutes) : null,
          XlsxStyle.textRight,
        ),
      ] else ...[
        _text(day.status.label, XlsxStyle.textCenter),
        _text(null),
        _text(null),
      ],
      XlsxCell(day.dihadi, style: XlsxStyle.decimal),
      if (withPay) ..._payCells(row, r, first, rateCell, day.dihadi),
      _text(notes.join(', ')),
    ]);
    if (!worked) sheet.merge(r, 2, 4);
  }
  final last = sheet.nextRow - 1;
  String sum(int col) =>
      last < first ? '0' : 'SUM(${cellRef(col, first)}:${cellRef(col, last)})';
  final total = sheet.addRow([
    _text('Total', XlsxStyle.totalLabel),
    for (var i = 1; i < 5; i++) _text(null, XlsxStyle.totalBlank),
    XlsxCell(row.dihadi, style: XlsxStyle.totalDecimal, formula: sum(5)),
    if (withPay) ...[
      _text(null, XlsxStyle.totalBlank),
      XlsxCell(row.pay ?? 0, style: XlsxStyle.totalMoney, formula: sum(7)),
    ],
    _text(null, XlsxStyle.totalBlank),
  ]);
  sheet.merge(total, 0, 4);
  return total;
}

/// Amount and D*A for row [r]: the rate itself on the [first] day, then a
/// formula following it at [rateCell].
List<XlsxCell> _payCells(
  ReportRow row,
  int r,
  int first,
  String rateCell,
  double dihadi,
) {
  final amount = cellRef(6, r);
  return [
    if (r == first)
      XlsxCell(row.rate, style: XlsxStyle.money)
    else
      XlsxCell(
        row.rate,
        style: XlsxStyle.money,
        formula: _ifRate(rateCell, rateCell),
      ),
    XlsxCell(
      row.rate == null ? null : roundMoney(dihadi * row.rate!),
      style: XlsxStyle.money,
      formula: _ifRate(amount, '${cellRef(5, r)}*$amount'),
    ),
  ];
}

/// The team summary below the blocks, in columns B to D: Name, Dihadi and
/// Amount, each picked up from the employee's total row, then the grand
/// total.
void _addSummary(
  XlsxSheet sheet,
  List<(String, XlsxStyle, int)> totals,
  bool withPay,
) {
  sheet
    ..addRow([])
    ..addRow([]);
  sheet.addRow([
    null,
    _text('Name', XlsxStyle.header),
    _text('Dihadi', XlsxStyle.header),
    if (withPay) _text('Amount', XlsxStyle.header),
  ]);
  final first = sheet.nextRow;
  for (final (name, nameStyle, total) in totals) {
    sheet.addRow([
      null,
      _text(name, nameStyle),
      XlsxCell(
        _cached(sheet, 5, total),
        style: XlsxStyle.decimal,
        formula: cellRef(5, total),
      ),
      if (withPay)
        XlsxCell(
          _cached(sheet, 7, total),
          style: XlsxStyle.money,
          formula: cellRef(7, total),
        ),
    ]);
  }
  final last = sheet.nextRow - 1;
  sheet.addRow([]);
  String sum(int col) =>
      last < first ? '0' : 'SUM(${cellRef(col, first)}:${cellRef(col, last)})';
  double add(int col) =>
      [for (var r = first; r <= last; r++) _cached(sheet, col, r) ?? 0]
          .fold(0.0, (a, b) => a + b);
  sheet.addRow([
    null,
    _text('Total', XlsxStyle.totalLabel),
    XlsxCell(add(2), style: XlsxStyle.totalDecimal, formula: sum(2)),
    if (withPay)
      XlsxCell(
        roundMoney(add(3)),
        style: XlsxStyle.totalMoney,
        formula: sum(3),
      ),
  ]);
}

/// The number already in [column] of [row] (1-based), shown until Excel
/// works the formula out.
double? _cached(XlsxSheet sheet, int column, int row) {
  final cells = sheet.rows[row - 1];
  final value = column < cells.length ? cells[column]?.value : null;
  return value is num ? value.toDouble() : null;
}
