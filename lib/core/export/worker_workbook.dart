import 'dart:typed_data';

import '../models/attendance.dart';
import '../models/attendance_report.dart';
import '../models/day.dart';
import 'xlsx.dart';

/// One worker's attendance as an Excel workbook, shared from their history:
///
/// 1. A yellow title with their name and the dates, then their Emp ID and
///    daily rate.
/// 2. A table for each team they worked in, side by side, with the same
///    date on the same row in all of them. Each has Date, In, Out, Time in
///    hr, Dihadi, Amount and Note, and a yellow total. A date a team has
///    nothing for shows dashes; one no team marked says "Not marked" in the
///    team they belonged to then.
/// 3. A summary: each team's Dihadi and Amount, the total, and (when there
///    are any) their advances and the balance to pay.
///
/// The rate is in one cell (B3), empty when it isn't set. Amounts and
/// totals are formulas, so typing or changing it there changes them all.
/// With two rates (Phase 25: a locked pay period keeps its rate) there is a
/// cell for each, with its dates next to it.
///
/// [row] is their row in a report of every team, so the figures are the
/// same as in Reports.
Uint8List workerWorkbook(
  ReportPeriod period,
  ReportRow row,
  Map<String, String> teamNames,
) => buildXlsx([workerSheet(period, row, teamNames)]);

/// `attendance-2026-12-0042 Ramesh.xlsx`.
String workerFileName(ReportPeriod period, ReportRow row) {
  final who = safeFileName('${row.employee.empId} ${row.employee.name}');
  return 'attendance-${period.key}-$who.xlsx';
}

/// Columns of one team's table; the next starts after an empty one.
const _tableWidth = 7;
const _step = _tableWidth + 1;
const _widths = [12.0, 9.0, 9.0, 11.0, 10.0, 12.0, 14.0];
const _headings = [
  'Date',
  'In',
  'Out',
  'Time in hr',
  'Dihadi',
  'Amount',
  'Note',
];

/// The cell of the rate for [day]: B3, or the ones below it when they were
/// paid at more than one.
String _rateRef(ReportRow row, Day day) => '\$B\$${3 + row.ratePartOf(day)}';

/// The sheet of [workerWorkbook].
XlsxSheet workerSheet(
  ReportPeriod period,
  ReportRow row,
  Map<String, String> teamNames,
) {
  final e = row.employee;
  final (teams, unmarkedIn) = _tables(period, row);
  final tables = teams.isEmpty ? 1 : teams.length;
  final width = tables * _step - 1;
  final sheet = XlsxSheet(
    'Attendance',
    columnWidths: {
      for (var t = 0; t < tables; t++) ...{
        for (final (i, w) in _widths.indexed) t * _step + i: w,
        if (t < tables - 1) t * _step + _tableWidth: 3.0,
      },
    },
  );

  final title = sheet.addRow([
    XlsxCell(
      [
        if (e.designation.trim().isNotEmpty) e.designation.trim(),
        '${e.shownName}   ${period.label}',
      ].join(' '),
      style: XlsxStyle.title,
    ),
    for (var i = 1; i < width; i++) _blank(XlsxStyle.title),
  ], height: 28);
  sheet
    ..merge(title, 0, width - 1)
    ..addRow([_cell('Emp ID', XlsxStyle.bold), _cell(e.empId)]);
  for (final (i, part) in row.rateParts.indexed) {
    final from = i == 0 ? period.from : part.from;
    final to = i + 1 < row.rateParts.length
        ? row.rateParts[i + 1].from.previous
        : period.to;
    sheet.addRow([
      _cell('Daily rate', XlsxStyle.bold),
      XlsxCell(part.rate, style: XlsxStyle.money),
      if (row.hasRates)
        _cell('${sheetDate(from)} to ${sheetDate(to)}', XlsxStyle.plain),
    ]);
  }
  sheet.addRow([]);

  final totals = <_TeamTotal>[];
  if (teams.isNotEmpty) {
    final names = [for (final t in teams) teamNames[t] ?? 'A deleted team'];
    final heading = sheet.addRow(
      _sideBySide([
        for (final name in names)
          [
            _cell(name, XlsxStyle.tableTitle),
            for (var i = 1; i < _tableWidth; i++) _blank(XlsxStyle.tableTitle),
          ],
      ]),
      height: 22,
    );
    for (var t = 0; t < teams.length; t++) {
      sheet.merge(heading, t * _step, t * _step + _tableWidth - 1);
    }
    sheet.freezeRows = sheet.addRow(
      _sideBySide([
        for (var t = 0; t < teams.length; t++)
          [for (final h in _headings) _cell(h, XlsxStyle.header)],
      ]),
    );

    final first = sheet.nextRow;
    final marked = {for (final day in row.days) day.date: day};
    for (var date = period.from; !(date > period.to); date = date.next) {
      final r = sheet.nextRow;
      final rate = row.rateParts[row.ratePartOf(date)].rate;
      final rateRef = _rateRef(row, date);
      final cells = <List<XlsxCell>>[];
      for (final (t, team) in teams.indexed) {
        final part = marked[date]?.day.entries
            .where((e) => e.teamId == team)
            .firstOrNull;
        final column = t * _step;
        final dihadiRef = cellRef(column + 4, r);
        final unmarked = part == null && unmarkedIn[date] == team;
        if (unmarked || (part != null && !part.entry.status.worked)) {
          sheet.merge(r, column + 1, column + 3);
        }
        cells.add([
          _cell(sheetDate(date)),
          if (part != null)
            ..._dayCells(
              part.entry,
              ReportDay.dihadiOf(part),
              rate,
              dihadiRef,
              rateRef,
            )
          else if (unmarked)
            ..._notWorked('Not marked', rate, dihadiRef, rateRef)
          else ...[
            for (var i = 1; i < _tableWidth - 1; i++)
              _cell('–', XlsxStyle.textCenter),
            _blank(),
          ],
        ]);
      }
      sheet.addRow(_sideBySide(cells));
    }
    final last = sheet.nextRow - 1;

    final byTeam = row.dihadiByTeam;
    final payByTeam = row.payByTeam;
    String sum(int column) =>
        'SUM(${cellRef(column, first)}:${cellRef(column, last)})';
    final total = sheet.addRow(
      _sideBySide([
        for (final (t, team) in teams.indexed)
          [
            _cell('Total', XlsxStyle.totalLabel),
            for (var i = 1; i < 4; i++) _blank(XlsxStyle.totalBlank),
            XlsxCell(
              byTeam[team] ?? 0,
              style: XlsxStyle.totalDecimal,
              formula: sum(t * _step + 4),
            ),
            XlsxCell(
              payByTeam[team] ?? 0,
              style: XlsxStyle.totalMoney,
              formula: sum(t * _step + 5),
            ),
            _blank(XlsxStyle.totalBlank),
          ],
      ]),
    );
    for (var t = 0; t < teams.length; t++) {
      sheet.merge(total, t * _step, t * _step + 3);
      totals.add((name: names[t], column: t * _step + 4, row: total));
    }
    sheet.addRow([]);
  }
  _addSummary(sheet, row, totals);
  return sheet;
}

/// Where a team's total Dihadi is; its Amount is in the next column.
typedef _TeamTotal = ({String name, int column, int row});

/// The teams to show a table for (the worker's own first), and which of
/// them says "Not marked" on each date no team marked: the team they
/// belonged to when last marked before it.
(List<String>, Map<Day, String>) _tables(ReportPeriod period, ReportRow row) {
  // The team that marked them as its own, not as someone borrowed.
  String? ownTeam(ReportDay day) =>
      day.day.entries.where((e) => !e.entry.guest).firstOrNull?.teamId;
  var home =
      row.days.map(ownTeam).nonNulls.firstOrNull ?? row.teamIds.firstOrNull;
  if (home == null) return (const [], const {});

  final marked = {for (final day in row.days) day.date: day};
  final unmarkedIn = <Day, String>{};
  for (var date = period.from; !(date > period.to); date = date.next) {
    final day = marked[date];
    if (day == null) {
      unmarkedIn[date] = home!;
    } else {
      home = ownTeam(day) ?? home;
    }
  }
  final shown = {...row.dihadiByTeam.keys, ...unmarkedIn.values};
  return (
    [
      for (final t in row.teamIds)
        if (shown.contains(t)) t,
    ],
    unmarkedIn,
  );
}

/// In to Note for a date a team marked them.
List<XlsxCell> _dayCells(
  AttendanceEntry entry,
  double dihadi,
  double? rate,
  String dihadiRef,
  String rateRef,
) {
  if (!entry.status.worked) {
    return _notWorked(entry.status.label, rate, dihadiRef, rateRef);
  }
  final minutes = entry.minutes;
  return [
    _cell(entry.inTime, XlsxStyle.textRight),
    _cell(entry.outTime, XlsxStyle.textRight),
    _cell(
      minutes == null ? null : hoursAndMinutes(minutes),
      XlsxStyle.textRight,
    ),
    XlsxCell(dihadi, style: XlsxStyle.decimal),
    _amount(dihadi, rate, dihadiRef, rateRef),
    _cell(
      [if (entry.late) 'Late', if (minutes == null) 'Time missing'].join(', '),
    ),
  ];
}

/// In to Note for a date that earns nothing: [label] across the times.
List<XlsxCell> _notWorked(
  String label,
  double? rate,
  String dihadiRef,
  String rateRef,
) => [
  _cell(label, XlsxStyle.textCenter),
  _blank(XlsxStyle.textCenter),
  _blank(XlsxStyle.textCenter),
  const XlsxCell(0, style: XlsxStyle.decimal),
  _amount(0, rate, dihadiRef, rateRef),
  _blank(),
];

/// Dihadi × the rate cell; empty until there is a rate.
XlsxCell _amount(
  double dihadi,
  double? rate,
  String dihadiRef,
  String rateRef,
) => XlsxCell(
  rate == null ? null : roundMoney(dihadi * rate),
  style: XlsxStyle.money,
  formula: 'IF($rateRef="","",$dihadiRef*$rateRef)',
);

/// Each team's [totals], the grand total, then advances and the balance.
/// Label in A to C, Dihadi in D, Amount in E; an advance's notes follow it
/// from F, without borders, so a long one isn't cut off.
void _addSummary(XlsxSheet sheet, ReportRow row, List<_TeamTotal> totals) {
  int add(
    String label,
    XlsxStyle style,
    XlsxCell dihadi,
    XlsxCell amount, [
    String? note,
  ]) {
    final r = sheet.addRow([
      _cell(label, style),
      _blank(style),
      _blank(style),
      dihadi,
      amount,
      if (note != null) _cell(note, XlsxStyle.plain),
    ]);
    sheet.merge(r, 0, 2);
    return r;
  }

  final heading = add(
    'Summary',
    XlsxStyle.header,
    _cell('Dihadi', XlsxStyle.header),
    _cell('Amount', XlsxStyle.header),
  );
  for (final t in totals) {
    final cells = sheet.rows[t.row - 1];
    add(
      t.name,
      XlsxStyle.text,
      XlsxCell(
        cells[t.column]!.value,
        style: XlsxStyle.decimal,
        formula: cellRef(t.column, t.row),
      ),
      XlsxCell(
        cells[t.column + 1]!.value,
        style: XlsxStyle.money,
        formula: cellRef(t.column + 1, t.row),
      ),
    );
  }
  final lastTeam = sheet.nextRow - 1;
  String sum(String column) =>
      totals.isEmpty ? '0' : 'SUM($column${heading + 1}:$column$lastTeam)';
  final total = add(
    'Total',
    XlsxStyle.totalLabel,
    XlsxCell(row.dihadi, style: XlsxStyle.totalDecimal, formula: sum('D')),
    XlsxCell(row.pay ?? 0, style: XlsxStyle.totalMoney, formula: sum('E')),
  );
  if (row.advances.isEmpty) return;

  for (final a in row.advances) {
    final notes = [if (a.note.isNotEmpty) a.note, ...a.addedNotesText];
    add(
      'Advance ${sheetDate(a.date)}',
      XlsxStyle.text,
      _blank(),
      XlsxCell(a.amount, style: XlsxStyle.money),
      notes.isEmpty ? null : notes.join('; '),
    );
  }
  add(
    'Balance to pay',
    XlsxStyle.totalLabel,
    _blank(XlsxStyle.totalBlank),
    XlsxCell(
      roundMoney((row.pay ?? 0) - row.advance),
      style: XlsxStyle.totalMoney,
      formula: 'E$total-SUM(E${total + 1}:E${sheet.nextRow - 1})',
    ),
  );
}

/// The [tables]' cells for one row, with an empty column between them.
List<XlsxCell?> _sideBySide(List<List<XlsxCell>> tables) => [
  for (final (i, cells) in tables.indexed) ...[if (i > 0) null, ...cells],
];

XlsxCell _cell(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);

XlsxCell _blank([XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(null, style: style);
