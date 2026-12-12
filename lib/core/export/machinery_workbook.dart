import 'dart:typed_data';

import '../models/added_note.dart';
import '../models/attendance_report.dart' show roundMoney, sheetDate;
import '../models/machine.dart';
import 'xlsx.dart';

/// The machinery register (Phase 13) as an Excel workbook, for the director
/// and the accountant:
///
/// 1. **Machines**: one line per kind of machine (Phase 19): ID, name, the
///    entries joined into it, how many were bought in all, what they cost
///    in all and on average per machine (a formula: total ÷ bought, to value
///    a lost or broken one), each purchase, where they are now (in store,
///    out, lost, broken) and its notes, with yellow totals.
/// 2. **Purchases**: every purchase, by machine and date: how many, the
///    price, the price per machine (a formula), the supplier and who
///    entered it.
/// 3. **Issues**: every issue entry, newest first: the supervisor it was
///    issued to and the team or site noted (Phase 18), the machine, how
///    many, when, what came back or was lost or broken (and when), what is
///    still out, and its notes.
Uint8List machineryWorkbook(List<Machine> machines, List<MachineIssue> issues) {
  final kinds = MachineKind.group(machines);
  return buildXlsx([
    machinesSheet(kinds, issues),
    purchasesSheet(kinds),
    issuesSheet(issues),
  ]);
}

XlsxCell _text(Object? value, [XlsxStyle style = XlsxStyle.text]) =>
    XlsxCell(value, style: style);

XlsxCell _count(int value) => XlsxCell(value, style: XlsxStyle.count);

XlsxCell _blank() => _text(null, XlsxStyle.totalBlank);

/// "Note by Meena: …; Note by Ravi: …".
String _notesText(List<AddedNote> notes) =>
    notes.map((n) => n.shownText).join('; ');

/// A yellow SUM of [column] from [first] to [last].
XlsxCell _total(int column, int first, int last, XlsxStyle style, num value) =>
    XlsxCell(
      value,
      style: style,
      formula: 'SUM(${cellRef(column, first)}:${cellRef(column, last)})',
    );

const _machineHeadings = [
  'Machine ID',
  'Name',
  'Joined from',
  'Bought',
  'Total price',
  'Average price per machine',
  'Purchases',
  'In store',
  'Out',
  'Lost',
  'Broken',
  'Notes',
];

/// The Machines sheet of [machineryWorkbook]: one line per kind.
XlsxSheet machinesSheet(List<MachineKind> kinds, List<MachineIssue> issues) {
  final sheet = XlsxSheet(
    'Machines',
    columnWidths: const {1: 28, 5: 16, 6: 36, 11: 45},
  )..freezeRows = 1;
  sheet.addRow([for (final h in _machineHeadings) _text(h, XlsxStyle.header)]);
  sheet.filterRow = 1;
  final first = sheet.nextRow;
  final stocks = [for (final k in kinds) MachineStock.of(k, issues)];
  for (final (n, k) in kinds.indexed) {
    final stock = stocks[n];
    final row = sheet.nextRow;
    sheet.addRow([
      _text(k.id),
      _text(k.name),
      _text(k.joined.map((m) => m.id).join(', ')),
      _count(k.bought),
      XlsxCell(k.totalPrice, style: XlsxStyle.money),
      XlsxCell(
        k.averagePrice,
        style: XlsxStyle.money,
        formula:
            'IF(${cellRef(3, row)}=0,0,'
            '${cellRef(4, row)}/${cellRef(3, row)})',
      ),
      _text(
        k.purchases
            .map((p) => '${p.quantity} on ${sheetDate(p.date)}')
            .join('; '),
      ),
      _count(stock.inStore),
      _count(stock.out),
      _count(stock.lost),
      _count(stock.broken),
      _text(_notesText(k.notes)),
    ]);
  }
  final last = sheet.nextRow - 1;
  if (last >= first) {
    int sumOf(int Function(MachineStock) pick) =>
        stocks.fold(0, (s, st) => s + pick(st));
    XlsxCell count(int column, int value) =>
        _total(column, first, last, XlsxStyle.totalCount, value);
    sheet.addRow([
      _text('Total', XlsxStyle.totalLabel),
      _blank(),
      _blank(),
      count(3, sumOf((s) => s.bought)),
      _total(
        4,
        first,
        last,
        XlsxStyle.totalMoney,
        roundMoney(kinds.fold(0.0, (s, k) => s + k.totalPrice)),
      ),
      _blank(),
      _blank(),
      count(7, sumOf((s) => s.inStore)),
      count(8, sumOf((s) => s.out)),
      count(9, sumOf((s) => s.lost)),
      count(10, sumOf((s) => s.broken)),
      _blank(),
    ]);
  }
  return sheet;
}

const _purchaseHeadings = [
  'Machine ID',
  'Name',
  'Entered as',
  'Purchase date',
  'Quantity',
  'Total price',
  'Price per machine',
  'Supplier',
  'Entered by',
];

/// The Purchases sheet of [machineryWorkbook]: every purchase, by machine
/// (M-0001 first) and date. "Entered as" is the entry it was saved on,
/// which differs from the machine's ID once one was joined into another.
XlsxSheet purchasesSheet(List<MachineKind> kinds) {
  final sheet = XlsxSheet(
    'Purchases',
    columnWidths: const {1: 28, 7: 28, 8: 20},
  )..freezeRows = 1;
  sheet.addRow([for (final h in _purchaseHeadings) _text(h, XlsxStyle.header)]);
  sheet.filterRow = 1;
  final first = sheet.nextRow;
  var quantity = 0;
  var price = 0.0;
  for (final k in kinds) {
    for (final p in k.purchases) {
      final row = sheet.nextRow;
      quantity += p.quantity;
      price += p.totalPrice;
      sheet.addRow([
        _text(k.id),
        _text(k.name),
        _text(p.machineId),
        _text(sheetDate(p.date)),
        _count(p.quantity),
        XlsxCell(p.totalPrice, style: XlsxStyle.money),
        XlsxCell(
          p.pricePerMachine,
          style: XlsxStyle.money,
          formula:
              'IF(${cellRef(4, row)}=0,0,'
              '${cellRef(5, row)}/${cellRef(4, row)})',
        ),
        _text(p.supplier),
        _text(p.byName),
      ]);
    }
  }
  final last = sheet.nextRow - 1;
  if (last >= first) {
    sheet.addRow([
      _text('Total', XlsxStyle.totalLabel),
      _blank(),
      _blank(),
      _blank(),
      _total(4, first, last, XlsxStyle.totalCount, quantity),
      _total(5, first, last, XlsxStyle.totalMoney, roundMoney(price)),
      _blank(),
      _blank(),
      _blank(),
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
