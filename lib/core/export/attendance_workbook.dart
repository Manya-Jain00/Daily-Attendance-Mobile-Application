import 'dart:typed_data';

import '../models/attendance.dart';
import '../models/attendance_report.dart';
import '../models/day.dart';
import '../models/pay_period.dart';
import '../models/role_names.dart';
import 'xlsx.dart';

/// The report as an Excel workbook with one sheet, laid out like the firm's
/// paper sheet:
///
/// 1. A yellow title with the dates and the teams.
/// 2. Each employee's block one after another: headings, one row for every
///    date (a date nobody marked them on says "Not marked")
///    (Date, Name (rate), In, Out, Time in hr, Dihadi, Amount, D*A, Note)
///    and a yellow total. A day they worked in two or more teams (Phase 16)
///    has a row per team, earliest first, each with its own times, Dihadi
///    and Amount and the team in the Note. Someone given an advance in the period (Phase 12)
///    then has a row for each advance (its date, amount and note) and a
///    yellow Balance to pay: their total less the advances, as a formula.
/// 3. Below the blocks, the team summary: each employee's Dihadi and Amount
///    (and, when anyone had an advance, Advance and Balance to pay), and the
///    grand total. Someone who worked in more than one team has a line per
///    team ("Name · Team B") with that team's Dihadi and Amount; their
///    advances come off on the first line.
///
/// Each employee's rate comes from the app ([ReportRow.rate]), or is left
/// empty for the director to type. It sits in the Amount cell of their first
/// day; the other days, D*A and every total are formulas, so changing it
/// there changes the whole block and the summary.
///
/// Someone paid at two rates in the dates (Phase 25: a locked pay period
/// keeps its rate) has a rate cell for each: on the first row of each part.
/// When anyone was paid for the pay period, the summary also has Paid and
/// Left to pay.
///
/// Without [withPay] (for someone whose designation doesn't show pay) the
/// rate, Amount, D*A and pay columns are left out.
///
/// When someone's advance comes off in another team's report, a line under
/// their total and one under the summary say so.
///
/// One team's report ([AttendanceReport.forTeam]) has no row for a date they
/// worked in another team; someone lent to the team has only the dates it
/// marked them.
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
/// copy of all the attendance before the company is deleted. Advances to
/// people in no team that month are on a sheet of their own after it (e.g.
/// "November 2026 No team").
Uint8List attendanceArchive(
  List<AttendanceReport> reports,
  Map<String, String> teamNames, {
  RoleNames names = RoleNames.defaults,
  bool withPay = true,
}) => buildXlsx([
  for (final report in reports) ...[
    // A month with nothing but advances to people in no team has only the
    // second sheet.
    if (report.rows.isNotEmpty || report.advancesLeftOut.isEmpty || !withPay)
      attendanceSheet(
        report,
        teamNames,
        names: names,
        withPay: withPay,
        sheetName: report.period.label,
      ),
    if (withPay && report.advancesLeftOut.isNotEmpty)
      attendanceSheet(
        report.noTeam(advancesOnly: true),
        teamNames,
        names: names,
        sheetName: '${report.period.label} No team',
      ),
  ],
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
  final teams = report.isNoTeam
      ? report.teamName!
      : [for (final t in teamIds) teamNames[t] ?? 'A deleted team'].join(', ');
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

  final blocks = <_Block>[];
  for (final row in report.rows) {
    blocks.add(_addBlock(sheet, report.period, row, withPay, teamNames));
  }
  _addSummary(
    sheet,
    blocks,
    withPay: withPay,
    // Paid follows Balance to pay, so that is there too.
    withAdvances: withPay && (report.hasAdvances || report.hasPayments),
    withPaid: withPay && report.hasPayments,
  );
  return sheet;
}

/// Where one employee's block ended up, for the summary.
class _Block {
  const _Block(
    this.name,
    this.nameStyle,
    this.total,
    this.advances,
    this.teamRows, {
    this.paid = 0,
    this.advanceNote,
  });

  final String name;
  final XlsxStyle nameStyle;

  /// The yellow total row.
  final int total;

  /// Team name -> its day rows, when they worked in more than one team.
  final Map<String, List<int>> teamRows;

  /// The first and last advance rows, when they had any.
  final (int, int)? advances;

  /// What they were paid for the pay period (their share of it here).
  final double paid;

  /// Says their advance comes off in another team's report, when it does.
  final String? advanceNote;
}

/// Bold, or bold red for someone deleted.
XlsxStyle _nameStyle(ReportRow row) =>
    row.employee.deleted ? XlsxStyle.boldRed : XlsxStyle.bold;

/// "Labour Akhilesh (550)": designation, name and, with pay, the rate.
String _name(ReportRow row, bool withPay) {
  final e = row.employee;
  final rates = [for (final p in row.rateParts) ?p.rate];
  return [
    if (e.designation.trim().isNotEmpty) e.designation.trim(),
    e.shownName,
    if (withPay && rates.isNotEmpty) '(${rates.map(_plain).join(', ')})',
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
/// earns nothing. With pay, their advances and the balance follow.
_Block _addBlock(
  XlsxSheet sheet,
  ReportPeriod period,
  ReportRow row,
  bool withPay,
  Map<String, String> teamNames,
) {
  String teamName(String id) => teamNames[id] ?? 'A deleted team';
  final teamRows = <String, List<int>>{};
  // Rows of days marked by one team only, with that team.
  final singleRows = <(int, String)>[];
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
  // Each rate is typed once, in the Amount cell of its first row.
  final rateRows = <int, int>{};
  List<XlsxCell> payCells(Day date, int r, double dihadi) {
    final part = row.ratePartOf(date);
    return _payCells(
      row.rateParts[part].rate,
      r,
      rateRows.putIfAbsent(part, () => r),
      dihadi,
    );
  }

  final marked = {for (final day in row.days) day.date: day};
  for (var date = period.from; !(date > period.to); date = date.next) {
    final r = sheet.nextRow;
    final day = marked[date];
    if (day == null) {
      // One team's report: they were in another team, or only lent here.
      if (!row.showsUnmarked(date)) continue;
      sheet
        ..addRow([
          _text(sheetDate(date)),
          _text(name, nameStyle),
          _text('Not marked', XlsxStyle.textCenter),
          _text(null),
          _text(null),
          const XlsxCell(0, style: XlsxStyle.decimal),
          if (withPay) ...payCells(date, r, 0),
          _text(null),
        ])
        ..merge(r, 2, 4);
      continue;
    }
    if (day.split) {
      // A row per team, earliest first.
      final parts = [...day.day.entries]
        ..sort(
          (a, b) => (minutesOf(a.entry.inTime) ?? 0).compareTo(
            minutesOf(b.entry.inTime) ?? 0,
          ),
        );
      for (final part in parts) {
        final r = sheet.nextRow;
        final entry = part.entry;
        final dihadi = ReportDay.dihadiOf(part);
        (teamRows[teamName(part.teamId)] ??= []).add(r);
        sheet.addRow([
          _text(sheetDate(day.date)),
          _text(name, nameStyle),
          if (entry.status.worked) ...[
            _text(entry.inTime, XlsxStyle.textRight),
            _text(entry.outTime, XlsxStyle.textRight),
            _text(
              entry.minutes == null ? null : hoursAndMinutes(entry.minutes!),
              XlsxStyle.textRight,
            ),
          ] else ...[
            _text(entry.status.label, XlsxStyle.textCenter),
            _text(null),
            _text(null),
          ],
          XlsxCell(dihadi, style: XlsxStyle.decimal),
          if (withPay) ...payCells(date, r, dihadi),
          _text(
            [
              teamName(part.teamId),
              if (entry.late) 'Late',
              if (entry.status.worked && entry.minutes == null) 'Time missing',
            ].join(', '),
          ),
        ]);
        if (!entry.status.worked) sheet.merge(r, 2, 4);
      }
      continue;
    }
    singleRows.add((r, teamName(day.day.entries.first.teamId)));
    final worked = day.status.worked;
    final notes = [if (day.late) 'Late', if (day.timeMissing) 'Time missing'];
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
      if (withPay) ...payCells(date, r, day.dihadi),
      _text(notes.join(', ')),
    ]);
    if (!worked) sheet.merge(r, 2, 4);
  }
  if (sheet.nextRow == first) {
    // In no team: one row, which also holds the rate.
    sheet
      ..addRow([
        _text(null),
        _text(name, nameStyle),
        _text('Not in any team', XlsxStyle.textCenter),
        _text(null),
        _text(null),
        const XlsxCell(0, style: XlsxStyle.decimal),
        if (withPay) ...payCells(period.from, first, 0),
        _text(null),
      ])
      ..merge(first, 2, 4);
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
  // The summary splits them by team only when they worked in more than one.
  if (teamRows.isNotEmpty) {
    for (final (r, team) in singleRows) {
      (teamRows[team] ??= []).add(r);
    }
  }
  // Their own (list) team first, so advances come off there.
  final order = [for (final t in row.teamIds) teamName(t)];
  int rank(String team) {
    final i = order.indexOf(team);
    return i < 0 ? order.length : i;
  }

  final byTeam = {
    for (final team
        in teamRows.keys.toList()..sort((a, b) => rank(a).compareTo(rank(b))))
      team: (teamRows[team]!..sort()),
  };
  if (!withPay || row.advances.isEmpty) {
    final team = row.advancesInTeam;
    if (!withPay || team == null) {
      return _Block(name, nameStyle, total, null, byTeam, paid: row.paidHere);
    }
    // So nobody paying from this file alone misses it.
    final note =
        'Had an advance of ₹${_plain(row.advanceElsewhere)}: it comes off in '
        'the report of ${teamNames[team] ?? 'a deleted team'}';
    final r = sheet.addRow([
      _text(note, XlsxStyle.bold),
      for (var i = 1; i < 9; i++) _text(null),
    ]);
    sheet.merge(r, 0, 8);
    return _Block(
      name,
      nameStyle,
      total,
      null,
      byTeam,
      paid: row.paidHere,
      advanceNote: note,
    );
  }

  // Each advance: its date, "Advance", the amount under D*A, and its note
  // followed by any notes added later ("…; Note by Meena: should be ₹500").
  final firstAdvance = sheet.nextRow;
  for (final a in row.advances) {
    final notes = [if (a.note.isNotEmpty) a.note, ...a.addedNotesText];
    sheet.addRow([
      _text(sheetDate(a.date)),
      _text('Advance'),
      for (var i = 2; i < 7; i++) _text(null),
      XlsxCell(a.amount, style: XlsxStyle.money),
      _text(notes.isEmpty ? null : notes.join('; ')),
    ]);
  }
  final lastAdvance = sheet.nextRow - 1;
  final balance = sheet.addRow([
    _text('Balance to pay', XlsxStyle.totalLabel),
    for (var i = 1; i < 7; i++) _text(null, XlsxStyle.totalBlank),
    XlsxCell(
      roundMoney((row.pay ?? 0) - row.advance),
      style: XlsxStyle.totalMoney,
      formula:
          '${cellRef(7, total)}-SUM(${cellRef(7, firstAdvance)}:'
          '${cellRef(7, lastAdvance)})',
    ),
    _text(null, XlsxStyle.totalBlank),
  ]);
  sheet.merge(balance, 0, 4);
  return _Block(
    name,
    nameStyle,
    total,
    (firstAdvance, lastAdvance),
    byTeam,
    paid: row.paidHere,
  );
}

/// Amount and D*A for row [r]: the [rate] itself on the [first] row it's
/// used on, then a formula following it there.
List<XlsxCell> _payCells(double? rate, int r, int first, double dihadi) {
  final rateCell = '\$${columnName(6)}\$$first';
  final amount = cellRef(6, r);
  return [
    if (r == first)
      XlsxCell(rate, style: XlsxStyle.money)
    else
      XlsxCell(
        rate,
        style: XlsxStyle.money,
        formula: _ifRate(rateCell, rateCell),
      ),
    XlsxCell(
      rate == null ? null : roundMoney(dihadi * rate),
      style: XlsxStyle.money,
      formula: _ifRate(amount, '${cellRef(5, r)}*$amount'),
    ),
  ];
}

/// The team summary below the blocks, in columns B to D: Name, Dihadi and
/// Amount, each picked up from the employee's total row, then the grand
/// total. [withAdvances] adds Advance (their advance rows added up) and
/// Balance to pay (Amount − Advance) in E and F, and [withPaid] Paid and
/// Left to pay (Balance − Paid) in G and H.
void _addSummary(
  XlsxSheet sheet,
  List<_Block> blocks, {
  required bool withPay,
  required bool withAdvances,
  required bool withPaid,
}) {
  sheet
    ..addRow([])
    ..addRow([]);
  sheet.addRow([
    null,
    _text('Name', XlsxStyle.header),
    _text('Dihadi', XlsxStyle.header),
    if (withPay) _text('Amount', XlsxStyle.header),
    if (withAdvances) ...[
      _text('Advance', XlsxStyle.header),
      _text('Balance to pay', XlsxStyle.header),
    ],
    if (withPaid) ...[
      _text('Paid', XlsxStyle.header),
      _text('Left to pay', XlsxStyle.header),
    ],
  ]);
  final first = sheet.nextRow;
  for (final _Block(:name, :nameStyle, :total, :advances, :teamRows, :paid)
      in blocks) {
    // One line, or a line per team: (label, Dihadi, Amount) with formulas.
    final lines = <(String, XlsxCell, XlsxCell)>[
      if (teamRows.isEmpty)
        (
          name,
          XlsxCell(
            _cached(sheet, 5, total),
            style: XlsxStyle.decimal,
            formula: cellRef(5, total),
          ),
          XlsxCell(
            _cached(sheet, 7, total),
            style: XlsxStyle.money,
            formula: cellRef(7, total),
          ),
        )
      else
        for (final MapEntry(key: team, value: rows) in teamRows.entries)
          (
            '$name · $team',
            XlsxCell(
              _sumRows(sheet, 5, rows),
              style: XlsxStyle.decimal,
              formula: rows.map((r) => cellRef(5, r)).join('+'),
            ),
            XlsxCell(
              roundMoney(_sumRows(sheet, 7, rows)),
              style: XlsxStyle.money,
              formula: rows.map((r) => cellRef(7, r)).join('+'),
            ),
          ),
    ];
    final allAdvances = advances == null
        ? 0.0
        : _sumCached(sheet, 7, advances.$1, advances.$2);
    // What they were paid, shared between their lines.
    final paidParts = splitPaid(paid, [
      for (final (i, (_, _, amount)) in lines.indexed)
        roundMoney(((amount.value as num?) ?? 0) - (i == 0 ? allAdvances : 0)),
    ]);
    for (final (i, (label, dihadi, amount)) in lines.indexed) {
      final r = sheet.nextRow;
      // Advances come off once, on their first line.
      final theirAdvances = i == 0 ? advances : null;
      final advance = theirAdvances == null ? 0.0 : allAdvances;
      final balance = roundMoney(((amount.value as num?) ?? 0) - advance);
      sheet.addRow([
        null,
        _text(label, nameStyle),
        dihadi,
        if (withPay) amount,
        if (withAdvances) ...[
          XlsxCell(
            roundMoney(advance),
            style: XlsxStyle.money,
            formula: theirAdvances == null
                ? null
                : 'SUM(${cellRef(7, theirAdvances.$1)}:'
                      '${cellRef(7, theirAdvances.$2)})',
          ),
          XlsxCell(
            balance,
            style: XlsxStyle.money,
            formula: '${cellRef(3, r)}-${cellRef(4, r)}',
          ),
        ],
        if (withPaid) ...[
          XlsxCell(paidParts[i], style: XlsxStyle.money),
          XlsxCell(
            roundMoney(balance - paidParts[i]),
            style: XlsxStyle.money,
            formula: '${cellRef(5, r)}-${cellRef(6, r)}',
          ),
        ],
      ]);
    }
  }
  final last = sheet.nextRow - 1;
  sheet.addRow([]);
  String sum(int col) =>
      last < first ? '0' : 'SUM(${cellRef(col, first)}:${cellRef(col, last)})';
  double add(int col) => _sumCached(sheet, col, first, last);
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
    if (withAdvances) ...[
      XlsxCell(
        roundMoney(add(4)),
        style: XlsxStyle.totalMoney,
        formula: sum(4),
      ),
      XlsxCell(
        roundMoney(add(5)),
        style: XlsxStyle.totalMoney,
        formula: sum(5),
      ),
    ],
    if (withPaid)
      for (final col in [6, 7])
        XlsxCell(
          roundMoney(add(col)),
          style: XlsxStyle.totalMoney,
          formula: sum(col),
        ),
  ]);
  // Advances taken off in another team's report, not in this total.
  for (final _Block(:name, :advanceNote) in blocks) {
    if (advanceNote == null) continue;
    final r = sheet.addRow([
      null,
      _text('$name: $advanceNote', XlsxStyle.bold),
      for (var i = 2; i < 9; i++) _text(null),
    ]);
    sheet.merge(r, 1, 8);
  }
}

/// The number already in [column] of [row] (1-based), shown until Excel
/// works the formula out.
double? _cached(XlsxSheet sheet, int column, int row) {
  final cells = sheet.rows[row - 1];
  final value = column < cells.length ? cells[column]?.value : null;
  return value is num ? value.toDouble() : null;
}

/// The numbers already in [column] of [rows], added up.
double _sumRows(XlsxSheet sheet, int column, List<int> rows) =>
    rows.fold(0.0, (sum, r) => sum + (_cached(sheet, column, r) ?? 0));

/// The numbers already in [column] of rows [from] to [to], added up.
double _sumCached(XlsxSheet sheet, int column, int from, int to) =>
    [for (var r = from; r <= to; r++) _cached(sheet, column, r) ?? 0]
        .fold(0.0, (a, b) => a + b);
