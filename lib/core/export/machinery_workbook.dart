import 'dart:typed_data';

import '../models/added_note.dart';
import '../models/attendance_report.dart' show roundMoney, sheetDate;
import '../models/machine.dart';
import 'xlsx.dart';

/// The machinery register (Phase 13) as an Excel workbook, for the director
/// and the accountant:
///
/// 1. **Machines**: each machine entry (ID, name, quantity, purchase date,
///    total price, price per machine as a formula (total ÷ quantity, to
///    value a lost or broken one), supplier), where its machines are now
///    (in store, out, lost, broken) and its notes, with yellow totals.
/// 2. **Issues**: every issue entry, newest first: the supervisor it was
///    issued to and the team or site noted (Phase 18), the machine, how
///    many, when, what came back or was lost or broken (and when), what is
///    still out, and its notes.
Uint8List machineryWorkbook(
  List<Machine> machines,
  List<MachineIssue> issues,
) => buildXlsx([machinesSheet(machines, issues), issuesSheet(issues)]);

XlsxCell _text(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);

XlsxCell _count(int value) => XlsxCell(value, style: XlsxStyle.count);

/// "Note by Meena: …; Note by Ravi: …".
String _notesText(List<AddedNote> notes) =>
    notes.map((n) => n.shownText).join('; ');

const _machineHeadings = [
  'Machine ID',
  'Name',
  'Quantity',
  'Purchase date',
  'Total price',
  'Price per machine',
  'Supplier',
  'In store',
  'Out',
  'Lost',
  'Broken',
  'Entered by',
  'Notes',
];

/// The Machines sheet of [machineryWorkbook].
XlsxSheet machinesSheet(List<Machine> machines, List<MachineIssue> issues) {
  final sheet = XlsxSheet('Machines', columnWidths: const {1: 28, 12: 45})
    ..freezeRows = 1;
  sheet.addRow([for (final h in _machineHeadings) _text(h, XlsxStyle.header)]);
  sheet.filterRow = 1;
  final first = sheet.nextRow;
  for (final m in [...machines]..sort(Machine.byId)) {
    final stock = MachineStock.of(m, issues);
    final row = sheet.nextRow;
    sheet.addRow([
      _text(m.id),
      _text(m.name),
      _count(m.quantity),
      _text(sheetDate(m.purchaseDate)),
      XlsxCell(m.totalPrice, style: XlsxStyle.money),
      XlsxCell(
        m.pricePerMachine,
        style: XlsxStyle.money,
        formula:
            'IF(${cellRef(2, row)}=0,0,'
            '${cellRef(4, row)}/${cellRef(2, row)})',
      ),
      _text(m.supplier),
      _count(stock.inStore),
      _count(stock.out),
      _count(stock.lost),
      _count(stock.broken),
      _text(m.byName),
      _text(_notesText(m.notes)),
    ]);
  }
  final last = sheet.nextRow - 1;
  if (last >= first) {
    XlsxCell total(int column, XlsxStyle style, num value) => XlsxCell(
      value,
      style: style,
      formula: 'SUM(${cellRef(column, first)}:${cellRef(column, last)})',
    );
    int sumOf(int Function(MachineStock) pick) =>
        machines.fold(0, (s, m) => s + pick(MachineStock.of(m, issues)));
    sheet.addRow([
      _text('Total', XlsxStyle.totalLabel),
      _text(null, XlsxStyle.totalBlank),
      total(2, XlsxStyle.totalCount, sumOf((s) => s.bought)),
      _text(null, XlsxStyle.totalBlank),
      total(
        4,
        XlsxStyle.totalMoney,
        roundMoney(machines.fold(0.0, (s, m) => s + m.totalPrice)),
      ),
      _text(null, XlsxStyle.totalBlank),
      _text(null, XlsxStyle.totalBlank),
      total(7, XlsxStyle.totalCount, sumOf((s) => s.inStore)),
      total(8, XlsxStyle.totalCount, sumOf((s) => s.out)),
      total(9, XlsxStyle.totalCount, sumOf((s) => s.lost)),
      total(10, XlsxStyle.totalCount, sumOf((s) => s.broken)),
      _text(null, XlsxStyle.totalBlank),
      _text(null, XlsxStyle.totalBlank),
    ]);
  }
  return sheet;
}

const _issueHeadings = [
  'Supervisor',
  'Team or site',
  'Machine ID',
  'Machine',
  'Quantity',
  'Date issued',
  'Returned',
  'Lost',
  'Broken',
  'Still out',
  'What happened',
  'Entered by',
  'Notes',
];

/// The Issues sheet of [machineryWorkbook]. Still out is a formula:
/// Quantity − Returned − Lost − Broken.
XlsxSheet issuesSheet(List<MachineIssue> issues) {
  final sheet = XlsxSheet(
    'Issues',
    columnWidths: const {0: 20, 1: 20, 3: 28, 10: 45, 12: 45},
  )..freezeRows = 1;
  sheet.addRow([for (final h in _issueHeadings) _text(h, XlsxStyle.header)]);
  sheet.filterRow = 1;
  for (final i in [...issues]..sort(MachineIssue.newestFirst)) {
    final row = sheet.nextRow;
    sheet.addRow([
      _text(i.supervisorName.isEmpty ? i.supervisorPhone : i.supervisorName),
      _text(i.teamName),
      _text(i.machineId),
      _text(i.machineName),
      _count(i.quantity),
      _text(sheetDate(i.date)),
      _count(i.returned),
      _count(i.lost),
      _count(i.broken),
      XlsxCell(
        i.out,
        style: XlsxStyle.count,
        formula:
            '${cellRef(4, row)}-${cellRef(6, row)}-'
            '${cellRef(7, row)}-${cellRef(8, row)}',
      ),
      _text(
        [
          for (final e in i.events)
            '${e.quantity} ${e.kind.word} ${sheetDate(e.date)}'
                '${e.note.isEmpty ? '' : ' (${e.note})'}',
        ].join('; '),
      ),
      _text(i.byName),
      _text(_notesText(i.notes)),
    ]);
  }
  return sheet;
}
