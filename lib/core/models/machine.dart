import 'added_note.dart';
import 'attendance_report.dart' show roundMoney;
import '../phone_number.dart';
import 'day.dart';

/// One purchase of a kind of machine (Phase 19): the first one, saved with
/// the machine entry, or one added later with **Buy more**. Never changed.
class MachinePurchase {
  const MachinePurchase({
    required this.id,
    required this.machineId,
    required this.quantity,
    required this.date,
    required this.totalPrice,
    this.supplier = '',
    required this.byPhone,
    required this.byName,
    this.at,
  });

  /// Empty for the first purchase of [machineId]; the key in its
  /// `purchases` map for one added later.
  final String id;

  /// The machine entry it is saved on: the kind's own ID, or one joined
  /// into it.
  final String machineId;
  final int quantity;
  final Day date;

  /// ₹, for all of them together.
  final double totalPrice;

  /// May be empty.
  final String supplier;
  final String byPhone;
  final String byName;
  final DateTime? at;

  /// Whether it is the first purchase of its machine entry.
  bool get isFirst => id.isEmpty;

  /// The `machineBills` document with its bill's photo: the machine's ID
  /// for the first purchase, "M-0003~{id}" for a later one.
  String get billId => isFirst ? machineId : '$machineId~$id';

  /// What one of them cost, to value a lost or broken one.
  double get pricePerMachine =>
      quantity == 0 ? 0 : roundMoney(totalPrice / quantity);

  static MachinePurchase? _fromMap(String machineId, String id, Object? raw) {
    if (raw is! Map) return null;
    final quantity = raw['quantity'];
    final date = raw['date'] is String
        ? Day.tryParse(raw['date'] as String)
        : null;
    final price = raw['totalPrice'];
    if (quantity is! num || quantity < 1 || date == null || price is! num) {
      return null;
    }
    final at = raw['at'];
    return MachinePurchase(
      id: id,
      machineId: machineId,
      quantity: quantity.toInt(),
      date: date,
      totalPrice: price.toDouble(),
      supplier: raw['supplier'] is String ? raw['supplier'] as String : '',
      byPhone: raw['byPhone'] is String ? raw['byPhone'] as String : '',
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: at is DateTime ? at : null,
    );
  }

  /// Oldest date first, then the earliest entered.
  static int oldestFirstOf(MachinePurchase a, MachinePurchase b) {
    final byDate = a.date.compareTo(b.date);
    return byDate != 0 ? byDate : oldestFirst(a.at, b.at);
  }
}

/// A machine entry in the machinery register (Phase 13), kept in
/// `companies/{id}/machines/{id}`: one kind of machine. The app gives it
/// the next ID (M-0001, M-0002, …), never reused, even after a delete.
///
/// Its first purchase is saved with it ([quantity], [purchaseDate],
/// [totalPrice], [supplier]); **Buy more** adds others ([purchases],
/// Phase 19). Director access can join it into another entry
/// ([joinedInto]); it is then counted there ([MachineKind]).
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
    this.purchases = const [],
    this.joinedIds = const [],
    this.joinedInto,
    this.storedBought,
  });

  /// "M-0001".
  final String id;
  final String name;

  /// How many were bought in the first purchase.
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

  /// Purchases added with Buy more, oldest first (not the first one).
  final List<MachinePurchase> purchases;

  /// The entries joined into this one, in the order they were joined
  /// (with the ones they had taken in themselves).
  final List<String> joinedIds;

  /// The entry this one was joined into; null when it wasn't.
  final String? joinedInto;

  /// The entry's `bought` field: kept on it from its first Buy more or
  /// join (Phase 19), so the security rules can check an issue against it.
  final int? storedBought;

  /// How many this entry counts, with the entries joined into it.
  int get bought =>
      storedBought ?? quantity + purchases.fold(0, (s, p) => s + p.quantity);

  /// This entry's own purchases, the first one first.
  List<MachinePurchase> get ownPurchases => [
    MachinePurchase(
      id: '',
      machineId: id,
      quantity: quantity,
      date: purchaseDate,
      totalPrice: totalPrice,
      supplier: supplier,
      byPhone: byPhone,
      byName: byName,
      at: at,
    ),
    ...purchases,
  ];

  /// What one of the first purchase cost.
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
    final rawPurchases = data['purchases'];
    final purchases = [
      if (rawPurchases is Map)
        for (final MapEntry(:key, :value) in rawPurchases.entries)
          ?MachinePurchase._fromMap(id, '$key', value),
    ]..sort(MachinePurchase.oldestFirstOf);
    final joinedIds = data['joinedIds'];
    final joinedInto = data['joinedInto'];
    final bought = data['bought'];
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
      purchases: purchases,
      joinedIds: [
        if (joinedIds is List)
          for (final j in joinedIds)
            if (j is String) j,
      ],
      joinedInto: joinedInto is String && joinedInto.isNotEmpty
          ? joinedInto
          : null,
      storedBought: bought is num ? bought.toInt() : null,
    );
  }

  /// The same entry with some things changed; used by the test fakes.
  Machine copyWith({
    List<AddedNote>? notes,
    List<MachinePurchase>? purchases,
    List<String>? joinedIds,
    String? joinedInto,
    int? bought,
  }) => Machine(
    id: id,
    name: name,
    quantity: quantity,
    purchaseDate: purchaseDate,
    totalPrice: totalPrice,
    supplier: supplier,
    byPhone: byPhone,
    byName: byName,
    at: at,
    notes: notes ?? this.notes,
    purchases: purchases ?? this.purchases,
    joinedIds: joinedIds ?? this.joinedIds,
    joinedInto: joinedInto ?? this.joinedInto,
    storedBought: bought ?? storedBought,
  );

  /// The same entry with [notes]; used once a note is added.
  Machine withNotes(List<AddedNote> notes) => copyWith(notes: notes);

  /// M-0001 first.
  static int byId(Machine a, Machine b) => a.id.compareTo(b.id);
}

/// One kind of machine as the register shows it (Phase 19): a machine entry
/// with every purchase saved on it and on the entries joined into it.
/// Issues of any of [ids] count towards it.
class MachineKind {
  const MachineKind(this.main, [this.joined = const []]);

  /// The entry the kind is known by.
  final Machine main;

  /// The entries joined into [main], in the order they were joined.
  final List<Machine> joined;

  String get id => main.id;
  String get name => main.name;

  /// [main]'s ID first, then the joined ones'.
  List<String> get ids => [main.id, for (final m in joined) m.id];

  /// "(was M-0007)", or empty when nothing was joined into it.
  String get wasText =>
      joined.isEmpty ? '' : '(was ${joined.map((m) => m.id).join(', ')})';

  /// Every purchase, oldest first.
  List<MachinePurchase> get purchases => [
    for (final m in [main, ...joined]) ...m.ownPurchases,
  ]..sort(MachinePurchase.oldestFirstOf);

  /// How many were bought, in every purchase.
  int get bought => purchases.fold(0, (s, p) => s + p.quantity);

  /// ₹, for every purchase together.
  double get totalPrice =>
      roundMoney(purchases.fold(0.0, (s, p) => s + p.totalPrice));

  /// What one cost on average, over every purchase.
  double get averagePrice => bought == 0 ? 0 : roundMoney(totalPrice / bought);

  /// The first day issuing is allowed: [main]'s first purchase (the rules
  /// check it).
  Day get firstIssueDate => main.purchaseDate;

  /// The notes of [main] and the joined entries, oldest first.
  List<AddedNote> get notes => [
    for (final m in [main, ...joined]) ...m.notes,
  ]..sort((a, b) => oldestFirst(a.at, b.at));

  /// "12 bought: 7 on 1 Dec, 5 on 3 Dec"; just "7 bought" for one purchase.
  String get boughtText {
    final all = purchases;
    if (all.length == 1) return '$bought bought';
    return '$bought bought: '
        '${all.map((p) => '${p.quantity} on ${p.date.label}').join(', ')}';
  }

  /// The kinds in [machines]: an entry joined into another one there is
  /// counted under it. M-0001 first.
  static List<MachineKind> group(Iterable<Machine> machines) {
    final byId = {for (final m in machines) m.id: m};
    bool joinedAway(Machine m) {
      final into = m.joinedInto;
      return into != null && byId.containsKey(into);
    }

    return [
      for (final m in byId.values)
        if (!joinedAway(m))
          MachineKind(m, [for (final j in m.joinedIds) ?byId[j]]),
    ]..sort((a, b) => Machine.byId(a.main, b.main));
  }

  /// The kind [machineId] is counted under: its own, or the one it was
  /// joined into. Null when it isn't there (deleted).
  static MachineKind? find(Iterable<Machine> machines, String machineId) {
    for (final k in group(machines)) {
      if (k.ids.contains(machineId)) return k;
    }
    return null;
  }

  /// Whether the Machines tab's search (Phase 13, added 2026-12-23) finds
  /// this kind for [query]: part of its name ("drill"), its ID ("M-0012", "m-12",
  /// "m12") or just its number ("12" or "0012" for M-0012, not M-0112).
  /// The IDs of entries joined into it count too: "M-0007" finds M-0003
  /// once M-0007 was joined into it. An empty query finds all.
  bool matches(String query) {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return true;
    if (name.toLowerCase().contains(q)) return true;
    final asId = RegExp(r'^(?:m\s*-?\s*)?(\d+)$').firstMatch(q);
    if (asId == null) return false;
    final number = int.parse(asId.group(1)!);
    return ids.any((id) => int.tryParse(id.substring(2)) == number);
  }

  /// "stick" for "Sticks" or " STICK ": to spot a name already in the
  /// register, spelled a little differently.
  static String nameKey(String name) {
    var key = name.trim().toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    if (key.length > 3 && RegExp(r'(x|z|ch|sh|ss)es$').hasMatch(key)) {
      key = key.substring(0, key.length - 2); // boxes, benches
    } else if (key.length > 2 && key.endsWith('s') && !key.endsWith('ss')) {
      key = key.substring(0, key.length - 1); // sticks, machines
    }
    return key;
  }

  /// The kinds whose names look like [typed], to offer Buy more instead of
  /// a second entry for the same machine. Empty for under 2 letters.
  static List<MachineKind> like(List<MachineKind> kinds, String typed) {
    final key = nameKey(typed);
    if (key.length < 2) return const [];
    return [
      for (final k in kinds)
        if (nameKey(k.name).contains(key) || key.contains(nameKey(k.name))) k,
    ];
  }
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

  /// The teams or sites noted on [issues], each once: its ID and its name
  /// on its latest entry. A to Z; an empty ID (none noted) last, if any.
  static List<({String id, String name})> teamsOf(
    Iterable<MachineIssue> issues,
  ) {
    final names = <String, String>{};
    for (final i in [...issues]..sort(newestFirst)) {
      names.putIfAbsent(i.teamId, () => i.teamName);
    }
    final named = [
      for (final MapEntry(:key, :value) in names.entries)
        if (key.isNotEmpty) (id: key, name: value),
    ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return [...named, if (names.containsKey('')) (id: '', name: '')];
  }

  /// What [issues] still have out, for each team or site noted (Phase 13, added
  /// 2026-12-22):
  /// how many of each kind of machine and with which supervisors. A machine
  /// joined into another is counted under it ([machines]). Most out first;
  /// entries with no team noted last. Teams with nothing out are left out.
  static List<TeamMachines> outByTeam(
    Iterable<MachineIssue> issues,
    Iterable<Machine> machines,
  ) {
    final kinds = MachineKind.group(machines);
    final kindOf = {
      for (final k in kinds)
        for (final id in k.ids) id: k,
    };
    final teams = <String, TeamMachines>{};
    for (final i in [...issues]..sort(newestFirst)) {
      if (i.out <= 0) continue;
      final team = teams.putIfAbsent(
        i.teamId,
        () => TeamMachines(teamId: i.teamId, teamName: i.teamName),
      );
      final kind = kindOf[i.machineId];
      final id = kind?.id ?? i.machineId;
      final name = kind?.name ?? i.machineName;
      team._machines[id] = (
        id: id,
        name: name,
        out: (team._machines[id]?.out ?? 0) + i.out,
      );
      team._supervisors.putIfAbsent(
        i.supervisorPhone,
        () => i.supervisorName.isEmpty
            ? PhoneNumber.format(i.supervisorPhone)
            : i.supervisorName,
      );
    }
    return teams.values.toList()..sort((a, b) {
      if (a.hasTeam != b.hasTeam) return a.hasTeam ? -1 : 1;
      final most = b.out.compareTo(a.out);
      return most != 0
          ? most
          : a.teamName.toLowerCase().compareTo(b.teamName.toLowerCase());
    });
  }

  /// Newest date first, then the latest entered first.
  static int newestFirst(MachineIssue a, MachineIssue b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    return oldestFirst(b.at, a.at);
  }
}

/// What is still out for one team or site noted on issue entries (Phase
/// 13, added 2026-12-22), from [MachineIssue.outByTeam].
class TeamMachines {
  TeamMachines({required this.teamId, required this.teamName});

  /// Empty for the entries with no team noted.
  final String teamId;

  /// Its name on its latest entry with something out.
  final String teamName;

  final _machines = <String, ({String id, String name, int out})>{};
  final _supervisors = <String, String>{};

  bool get hasTeam => teamId.isNotEmpty;

  /// Each kind of machine out: most first, then by name.
  List<({String id, String name, int out})> get machines =>
      _machines.values.toList()..sort((a, b) {
        final most = b.out.compareTo(a.out);
        return most != 0 ? most : a.name.compareTo(b.name);
      });

  /// The names of the supervisors who have them, latest entry first.
  List<String> get supervisors => _supervisors.values.toList();

  /// How many machines are out, of every kind.
  int get out => _machines.values.fold(0, (s, m) => s + m.out);
}

/// Where a kind of machine is: bought = in store + out with supervisors +
/// lost + broken, across every purchase.
class MachineStock {
  const MachineStock({
    required this.bought,
    required this.inStore,
    required this.out,
    required this.lost,
    required this.broken,
  });

  /// [kind]'s machines, from its [issues] (others are ignored).
  factory MachineStock.of(MachineKind kind, Iterable<MachineIssue> issues) {
    final ids = kind.ids.toSet();
    var out = 0, lost = 0, broken = 0;
    for (final i in issues) {
      if (!ids.contains(i.machineId)) continue;
      out += i.out;
      lost += i.lost;
      broken += i.broken;
    }
    final bought = kind.bought;
    return MachineStock(
      bought: bought,
      inStore: bought - out - lost - broken,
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

  /// How many of [kind]'s are with each supervisor now, most first:
  /// their number, their name (from their latest entry) and how many.
  static List<({String phone, String name, int out})> bySupervisor(
    MachineKind kind,
    Iterable<MachineIssue> issues,
  ) {
    final ids = kind.ids.toSet();
    return MachineIssue.outBySupervisor(
      issues.where((i) => ids.contains(i.machineId)),
    );
  }

  /// "5 bought · 2 in store · 2 out · 1 broken".
  String get summary => [
    '$bought bought',
    '$inStore in store',
    if (out > 0) '$out out',
    if (lost > 0) '$lost lost',
    if (broken > 0) '$broken broken',
  ].join(' · ');
}
