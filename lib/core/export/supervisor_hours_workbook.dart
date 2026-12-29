import 'dart:typed_data';

import '../models/attendance_report.dart';
import '../models/supervisor_day.dart';
import 'xlsx.dart';

/// One supervisor and their own attendance, for [supervisorHoursWorkbook].
typedef SupervisorHours = ({String name, List<SupervisorDay> days});

/// Supervisors' hours as an Excel workbook. No Dihadi or pay:
/// supervisors aren't paid by the day. No overtime either, as it differs
/// from supervisor to supervisor (director, 2026-12-29).
///
/// A sheet for each supervisor, with a row for every date (Date, Sites, In,
/// Out, Time in hr, Hours, Note) and a yellow total. Time in hr is
/// 08:30, Hours the same as a number (8.5) for formulas. On a day with
/// visits it is the time at the sites added up, as in the app. No lunch is
/// taken off.
///
/// With more than one supervisor there is a Summary sheet first, with a line
/// for each.
Uint8List supervisorHoursWorkbook(
  ReportPeriod period,
  List<SupervisorHours> supervisors,
) {
  if (supervisors.length == 1) {
    return buildXlsx([_hoursSheet(period, supervisors.single).sheet]);
  }
  final sheets = [for (final s in supervisors) _hoursSheet(period, s)];
  // The names the tabs will get, for the Summary's formulas.
  final tabs = uniqueSheetNames([
    _summaryName,
    for (final s in sheets) s.sheet.name,
  ]);
  final summary = XlsxSheet(
    _summaryName,
    columnWidths: const {0: 28, 1: 14, 2: 14, 3: 14},
  );
  _addTitle(summary, 'Hours worked   ${period.label}', 4);
  summary.freezeRows = summary.addRow([
    for (final h in ['Name', 'Days present', 'Time in hr', 'Hours'])
      _cell(h, XlsxStyle.header),
  ]);
  final first = summary.nextRow;
  for (final (i, s) in sheets.indexed) {
    final tab = "'${tabs[i + 1].replaceAll("'", "''")}'";
    summary.addRow([
      _cell(supervisors[i].name),
      XlsxCell(s.present, style: XlsxStyle.count),
      _cell(hoursAndMinutes(s.minutes), XlsxStyle.textRight),
      XlsxCell(
        s.minutes / 60,
        style: XlsxStyle.decimal,
        formula: '$tab!F${s.totalRow}',
      ),
    ]);
  }
  final last = summary.nextRow - 1;
  final minutes = sheets.fold(0, (sum, s) => sum + s.minutes);
  summary.addRow([
    _cell('Total', XlsxStyle.totalLabel),
    XlsxCell(
      sheets.fold<int>(0, (sum, s) => sum + s.present),
      style: XlsxStyle.totalCount,
      formula: 'SUM(B$first:B$last)',
    ),
    _cell(hoursAndMinutes(minutes), XlsxStyle.totalLabel),
    XlsxCell(
      minutes / 60,
      style: XlsxStyle.totalDecimal,
      formula: 'SUM(D$first:D$last)',
    ),
  ]);
  return buildXlsx([summary, for (final s in sheets) s.sheet]);
}

const _summaryName = 'Summary';
const _headings = ['Date', 'Sites', 'In', 'Out', 'Time in hr', 'Hours', 'Note'];

void _addTitle(XlsxSheet sheet, String title, int width) {
  final row = sheet.addRow([
    _cell(title, XlsxStyle.title),
    for (var i = 1; i < width; i++) _cell(null, XlsxStyle.title),
  ], height: 28);
  sheet.merge(row, 0, width - 1);
}

({XlsxSheet sheet, int totalRow, int present, int minutes}) _hoursSheet(
  ReportPeriod period,
  SupervisorHours supervisor,
) {
  final sheet = XlsxSheet(
    supervisor.name,
    columnWidths: const {0: 12, 1: 28, 2: 10, 3: 10, 4: 12, 5: 10, 6: 24},
  );
  _addTitle(sheet, '${supervisor.name}   ${period.label}', _headings.length);
  sheet.freezeRows = sheet.addRow([
    for (final h in _headings) _cell(h, XlsxStyle.header),
  ]);

  final byDate = {for (final d in supervisor.days) d.date: d};
  final first = sheet.nextRow;
  var present = 0;
  var total = 0;
  for (var date = period.from; !(date > period.to); date = date.next) {
    final day = byDate[date];
    final r = sheet.nextRow;
    if (day == null || !day.entry.status.worked) {
      sheet
        ..addRow([
          _cell(sheetDate(date)),
          _cell(null),
          _cell(
            day == null ? 'Not marked' : day.entry.status.label,
            XlsxStyle.textCenter,
          ),
          _cell(null, XlsxStyle.textCenter),
          _cell(null, XlsxStyle.textCenter),
          const XlsxCell(0, style: XlsxStyle.decimal),
          _cell(null),
        ])
        ..merge(r, 2, 4);
      continue;
    }
    present++;
    final minutes = day.minutesWorked;
    total += minutes ?? 0;
    sheet.addRow([
      _cell(sheetDate(date)),
      _cell({for (final v in day.visits) v.teamName}.join(', ')),
      _cell(day.entry.inTime, XlsxStyle.textRight),
      _cell(day.entry.outTime, XlsxStyle.textRight),
      _cell(
        minutes == null ? null : hoursAndMinutes(minutes),
        XlsxStyle.textRight,
      ),
      XlsxCell((minutes ?? 0) / 60, style: XlsxStyle.decimal),
      _cell(
        [
          if (day.entry.late) 'Late',
          if (day.entry.inTime == null)
            'In time missing'
          else if (day.entry.outTime == null)
            'Out time missing',
        ].join(', '),
      ),
    ]);
  }
  final last = sheet.nextRow - 1;
  final totalRow = sheet.addRow([
    _cell('Total', XlsxStyle.totalLabel),
    _cell(
      '$present ${present == 1 ? 'day' : 'days'} present',
      XlsxStyle.totalLabel,
    ),
    _cell(null, XlsxStyle.totalBlank),
    _cell(null, XlsxStyle.totalBlank),
    _cell(hoursAndMinutes(total), XlsxStyle.totalLabel),
    XlsxCell(
      total / 60,
      style: XlsxStyle.totalDecimal,
      formula: 'SUM(F$first:F$last)',
    ),
    _cell(null, XlsxStyle.totalBlank),
  ]);
  return (sheet: sheet, totalRow: totalRow, present: present, minutes: total);
}

XlsxCell _cell(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);
