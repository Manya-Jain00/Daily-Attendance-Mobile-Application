import 'added_note.dart';
import 'attendance_report.dart' show roundMoney;
import 'day.dart';

/// A machine entry in the machinery register (Phase 13), kept in
/// `companies/{id}/machines/{id}`: what the firm bought, all at once. The
/// app gives it the next ID (M-0001, M-0002, …), never reused, even after a
/// delete.
///
/// Never changed once saved: mistakes are written in [notes]. Director
/// access deletes a wrong one.
class Machine {
  const Machine({
    required this.id,
    required this.name,
    required this.quantity,
    required this.purchaseDate,
    required this.totalPrice,
    this.supplier = '',
    required this.byPhone,
    required this.byName,
    this.at,
    this.notes = const [],
  });

  /// "M-0001".
  final String id;
  final String name;

  /// How many were bought.
  final int quantity;
  final Day purchaseDate;

  /// ₹, for all of them together.
  final double totalPrice;

  /// May be empty.
  final String supplier;

  /// Who entered it (E.164) and their name at the time.
  final String byPhone;
  final String byName;

  /// When it was entered; null for a moment after saving.
  final DateTime? at;

  /// Oldest first.
  final List<AddedNote> notes;

  /// What one of them cost, to value a lost or broken one.
  double get pricePerMachine => roundMoney(totalPrice / quantity);

  static const maxName = 100;
  static const maxSupplier = 100;
  static const maxQuantity = 10000;

  /// ₹10 crore.
  static const maxPrice = 100000000.0;

  /// The ID of the [number]th machine entry: "M-0001".
  static String idFor(int number) => 'M-${number.toString().padLeft(4, '0')}';

  static Machine? fromMap(String id, Map<String, dynamic> data) {
    final name = data['name'];
    final quantity = data['quantity'];
    final date = data['purchaseDate'] is String
        ? Day.tryParse(data['purchaseDate'] as String)
        : null;
    final price = data['totalPrice'];
    if (name is! String ||
        quantity is! num ||
        quantity < 1 ||
        date == null ||
        price is! num) {
      return null;
    }
    final at = data['at'];
    return Machine(
      id: id,
      name: name,
      quantity: quantity.toInt(),
      purchaseDate: date,
      totalPrice: price.toDouble(),
      supplier: data['supplier'] is String ? data['supplier'] as String : '',
      byPhone: data['byPhone'] is String ? data['byPhone'] as String : '',
      byName: data['byName'] is String ? data['byName'] as String : '',
      at: at is DateTime ? at : null,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  /// The same entry with [notes]; used once a note is added.
  Machine withNotes(List<AddedNote> notes) => Machine(
    id: id,
    name: name,
    quantity: quantity,
    purchaseDate: purchaseDate,
    totalPrice: totalPrice,
    supplier: supplier,
    byPhone: byPhone,
    byName: byName,
    at: at,
    notes: notes,
  );

  /// M-0001 first.
  static int byId(Machine a, Machine b) => a.id.compareTo(b.id);
}

/// What happened to machines while they were out with a supervisor.
enum IssueEventKind {
  returned('Returned', 'returned'),
  lost('Lost', 'lost'),
  broken('Broken', 'broken');

  const IssueEventKind(this.label, this.word);

  /// "Returned".
  final String label;

  /// "returned", as in "2 returned".
  final String word;

  static IssueEventKind? tryParse(Object? value) {
    for (final k in values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

/// Machines coming back to the store, or lost or broken while out, recorded
/// on the issue entry they went out on. Never changed or removed.
class IssueEvent {
  const IssueEvent({
    required this.id,
    required this.kind,
    required this.quantity,
    required this.date,
    this.note = '',
    required this.byPhone,
    required this.byName,
    this.at,
  });

  final String id;
  final IssueEventKind kind;
  final int quantity;
  final Day date;

  /// What happened, e.g. "Fell from the scaffold". May be empty.
  final String note;
  final String byPhone;
  final String byName;
  final DateTime? at;

  static IssueEvent? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final kind = IssueEventKind.tryParse(raw['kind']);
    final quantity = raw['quantity'];
    final date = raw['date'] is String
        ? Day.tryParse(raw['date'] as String)
        : null;
    if (kind == null || quantity is! num || date == null) return null;
    final at = raw['at'];
    return IssueEvent(
      id: id,
      kind: kind,
      quantity: quantity.toInt(),
      date: date,
      note: raw['note'] is String ? raw['note'] as String : '',
      byPhone: raw['byPhone'] is String ? raw['byPhone'] as String : '',
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: at is DateTime ? at : null,
    );
  }
}

/// Machines lent to a supervisor, kept in `companies/{id}/machineIssues`:
/// which machine, how many, when, the supervisor they were issued to (who
/// is responsible for them wherever they go, Phase 18) and, for
/// information, the team or site they are for. Returns and losses are added
/// to it later ([events]); nothing else ever changes. Director access
/// deletes a wrong one.
///
/// Before Phase 18 they were issued to a team, always with a team; the
/// supervisor was saved too, so those entries show under that supervisor.
class MachineIssue {
  const MachineIssue({
    required this.id,
    required this.machineId,
    required this.machineName,
    required this.quantity,
    required this.date,
    required this.supervisorPhone,
    required this.supervisorName,
    required this.teamId,
    required this.teamName,
    required this.byPhone,
    required this.byName,
    this.at,
    this.events = const [],
    this.notes = const [],
  });

  final String id;
  final String machineId;

  /// The machine's name, so supervisors (who don't see the machines) see it.
  final String machineName;
  final int quantity;

  /// The day it was issued.
  final Day date;
  final String supervisorPhone;
  final String supervisorName;

  /// The team or site it's for, noted for information; empty when none was.
  final String teamId;

  /// The team's name when it was issued; empty when none was noted.
  final String teamName;
  final String byPhone;
  final String byName;
  final DateTime? at;

  /// Oldest first.
  final List<IssueEvent> events;

  /// Oldest first.
  final List<AddedNote> notes;

  int _count(IssueEventKind kind) =>
      events.where((e) => e.kind == kind).fold(0, (sum, e) => sum + e.quantity);

  int get returned => _count(IssueEventKind.returned);
  int get lost => _count(IssueEventKind.lost);
  int get broken => _count(IssueEventKind.broken);

  /// Whether a team or site was noted.
  bool get hasTeam => teamId.isNotEmpty;

  /// Still with the supervisor.
  int get out => quantity - returned - lost - broken;

  static MachineIssue? fromMap(String id, Map<String, dynamic> data) {
    final machineId = data['machineId'];
    final quantity = data['quantity'];
    final date = data['date'] is String
        ? Day.tryParse(data['date'] as String)
        : null;
    final supervisorPhone = data['supervisorPhone'];
    if (machineId is! String ||
        quantity is! num ||
        date == null ||
        supervisorPhone is! String) {
      return null;
    }
    String text(String key, [String or = '']) =>
        data[key] is String ? data[key] as String : or;
    final rawEvents = data['events'];
    final events = [
      if (rawEvents is Map)
        for (final MapEntry(:key, :value) in rawEvents.entries)
          ?IssueEvent.fromMap('$key', value),
    ]..sort((a, b) => oldestFirst(a.at, b.at));
    final at = data['at'];
    return MachineIssue(
      id: id,
      machineId: machineId,
      machineName: text('machineName', machineId),
      quantity: quantity.toInt(),
      date: date,
      supervisorPhone: supervisorPhone,
      supervisorName: text('supervisorName'),
      teamId: text('teamId'),
      teamName: text('teamName'),
      byPhone: text('byPhone'),
      byName: text('byName'),
      at: at is DateTime ? at : null,
      events: events,
      notes: AddedNote.listFrom(data['notes']),
    );
  }

  /// The same entry with other [events] or [notes]; used once one is added.
  MachineIssue copyWith({List<IssueEvent>? events, List<AddedNote>? notes}) =>
      MachineIssue(
        id: id,
        machineId: machineId,
        machineName: machineName,
        quantity: quantity,
        date: date,
        supervisorPhone: supervisorPhone,
        supervisorName: supervisorName,
        teamId: teamId,
        teamName: teamName,
        byPhone: byPhone,
        byName: byName,
        at: at,
        events: events ?? this.events,
        notes: notes ?? this.notes,
      );

  /// What [issues] still have out, added up for each supervisor, most
  /// first (then by name). Those with none out are left out.
  static List<({String phone, String name, int out})> outBySupervisor(
    Iterable<MachineIssue> issues,
  ) {
    final out = <String, int>{};
    final names = <String, String>{};
    for (final i in [...issues]..sort(newestFirst)) {
      if (i.out <= 0) continue;
      out[i.supervisorPhone] = (out[i.supervisorPhone] ?? 0) + i.out;
      names.putIfAbsent(i.supervisorPhone, () => i.supervisorName);
    }
    return [
      for (final MapEntry(:key, :value) in out.entries)
        (phone: key, name: names[key]!, out: value),
    ]..sort((a, b) {
      final most = b.out.compareTo(a.out);
      return most != 0 ? most : a.name.compareTo(b.name);
    });
  }

  /// Newest date first, then the latest entered first.
  static int newestFirst(MachineIssue a, MachineIssue b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    return oldestFirst(b.at, a.at);
  }
}

/// Where a machine entry's machines are: bought = in store + out with
/// supervisors + lost + broken.
class MachineStock {
  const MachineStock({
    required this.bought,
    required this.inStore,
    required this.out,
    required this.lost,
    required this.broken,
  });

  /// [machine]'s machines, from its [issues] (others are ignored).
  factory MachineStock.of(Machine machine, Iterable<MachineIssue> issues) {
    var out = 0, lost = 0, broken = 0;
    for (final i in issues) {
      if (i.machineId != machine.id) continue;
      out += i.out;
      lost += i.lost;
      broken += i.broken;
    }
    return MachineStock(
      bought: machine.quantity,
      inStore: machine.quantity - out - lost - broken,
      out: out,
      lost: lost,
      broken: broken,
    );
  }

  final int bought;
  final int inStore;
  final int out;
  final int lost;
  final int broken;

  /// How many of [machine]'s are with each supervisor now, most first:
  /// their number, their name (from their latest entry) and how many.
  static List<({String phone, String name, int out})> bySupervisor(
    Machine machine,
    Iterable<MachineIssue> issues,
  ) => MachineIssue.outBySupervisor(
    issues.where((i) => i.machineId == machine.id),
  );

  /// "5 bought · 2 in store · 2 out · 1 broken".
  String get summary => [
    '$bought bought',
    '$inStore in store',
    if (out > 0) '$out out',
    if (lost > 0) '$lost lost',
    if (broken > 0) '$broken broken',
  ].join(' · ');
}
