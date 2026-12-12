/// The machinery chat (Phase 21): one chat for the whole firm, mainly for
/// asking for machines. Stored in `companies/{companyId}/chat/{messageId}`,
/// oldest to newest by [ChatMessage.at]. Nothing is ever changed or
/// deleted, except a request's progress: issued from the machinery
/// register, or cancelled.
library;

/// What a message is.
enum ChatKind {
  /// Typed text, a photo, or both.
  text,

  /// A supervisor asking for a machine ("Ravi (Team B) asks for 3 × Drill").
  request,

  /// Written with an issue from the machinery register that answers a
  /// request ("Issued: 3 × Drill to Ravi (Team B)").
  issued;

  static ChatKind? tryParse(Object? value) {
    for (final k in values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

class ChatMessage {
  const ChatMessage({
    required this.id,
    required this.kind,
    required this.byPhone,
    required this.byName,
    this.byTitle = '',
    this.at,
    this.text = '',
    this.hasPhoto = false,
    this.machineId = '',
    this.machineName = '',
    this.quantity = 0,
    this.teamId = '',
    this.teamName = '',
    this.open = false,
    this.issued = 0,
    this.cancelledByName = '',
    this.cancelledAt,
    this.requestId = '',
    this.issueId = '',
    this.toPhone = '',
    this.toName = '',
  });

  final String id;
  final ChatKind kind;
  final String byPhone;
  final String byName;

  /// Their designation when they sent it ("Supervisor", "Accountant").
  final String byTitle;

  /// The server's time; null while it is still being sent.
  final DateTime? at;

  /// A message's text, or a request's note ("needed by Monday"). May be
  /// empty.
  final String text;

  /// A message's photo is kept apart, in `chatPhotos/{id}`, and read when
  /// it is shown.
  final bool hasPhoto;

  /// A request's machine: the kind's ID in the register and its name.
  /// Also on an [ChatKind.issued] line.
  final String machineId;
  final String machineName;

  /// How many are asked for, or were issued.
  final int quantity;

  /// The team a request is for; empty for none. On an issued line, the
  /// team it was issued for.
  final String teamId;
  final String teamName;

  /// A request still waiting: not cancelled and not all issued.
  final bool open;

  /// How many have been issued for a request so far. May be more than
  /// asked for.
  final int issued;

  /// Who cancelled a request, and when.
  final String cancelledByName;
  final DateTime? cancelledAt;

  /// An issued line's request and issue entry, and who the machines went
  /// to.
  final String requestId;
  final String issueId;
  final String toPhone;
  final String toName;

  static const maxText = 1000;
  static const maxNote = 200;
  static const maxQuantity = 1000;
  static const maxTitle = 40;

  /// How many messages are loaded at first, and each time older ones are
  /// asked for.
  static const pageSize = 50;

  bool get isRequest => kind == ChatKind.request;
  bool get cancelled => cancelledAt != null || cancelledByName.isNotEmpty;

  /// How many are still needed for an open request.
  int get stillNeeded => quantity - issued < 0 ? 0 : quantity - issued;

  /// "3 × Drill".
  String get machinesText => '$quantity × $machineName';

  /// "Ravi (Team B)", or "Ravi" with no team.
  static String whoText(String name, String teamName) =>
      teamName.isEmpty ? name : '$name ($teamName)';

  /// Where a request has got to: "Waiting", "2 of 3 issued · 1 more
  /// needed", "Issued", "Cancelled by Ravi".
  String get statusText {
    if (cancelled) {
      final by = cancelledByName.isEmpty ? '' : ' by $cancelledByName';
      return issued == 0 ? 'Cancelled$by' : '$issued issued · cancelled$by';
    }
    if (issued == 0) return 'Waiting';
    if (open) return '$issued of $quantity issued · $stillNeeded more needed';
    return issued == quantity ? 'Issued' : 'Issued ($issued)';
  }

  static ChatMessage? fromMap(String id, Map<String, dynamic> data) {
    final kind = ChatKind.tryParse(data['kind']);
    final byPhone = data['byPhone'];
    if (kind == null || byPhone is! String) return null;
    String str(String key) => data[key] is String ? data[key] as String : '';
    int number(String key) => data[key] is num ? (data[key] as num).toInt() : 0;
    DateTime? time(String key) =>
        data[key] is DateTime ? data[key] as DateTime : null;
    final message = ChatMessage(
      id: id,
      kind: kind,
      byPhone: byPhone,
      byName: str('byName'),
      byTitle: str('byTitle'),
      at: time('at'),
      text: kind == ChatKind.request ? str('note') : str('text'),
      hasPhoto: data['photo'] == true,
      machineId: str('machineId'),
      machineName: str('machineName'),
      quantity: number('quantity'),
      teamId: str('teamId'),
      teamName: str('teamName'),
      open: data['open'] == true,
      issued: number('issued'),
      cancelledByName: str('cancelledByName'),
      cancelledAt: time('cancelledAt'),
      requestId: str('requestId'),
      issueId: str('issueId'),
      toPhone: str('toPhone'),
      toName: str('toName'),
    );
    return switch (kind) {
      ChatKind.text when message.text.isEmpty && !message.hasPhoto => null,
      ChatKind.request || ChatKind.issued
          when message.quantity < 1 || message.machineName.isEmpty =>
        null,
      _ => message,
    };
  }

  /// Oldest first; one still being sent goes last.
  static int oldestFirst(ChatMessage a, ChatMessage b) {
    final x = a.at;
    final y = b.at;
    if (x == null && y == null) return a.id.compareTo(b.id);
    if (x == null) return 1;
    if (y == null) return -1;
    final c = x.compareTo(y);
    return c != 0 ? c : a.id.compareTo(b.id);
  }

  /// Messages from others since [seenAt] (all of them when never opened),
  /// for the badge.
  static int unread(
    Iterable<ChatMessage> messages,
    DateTime? seenAt,
    String myPhone,
  ) => messages
      .where(
        (m) =>
            m.byPhone != myPhone &&
            m.at != null &&
            (seenAt == null || m.at!.isAfter(seenAt)),
      )
      .length;

  /// Open requests by who asked, each oldest first; the people in order of
  /// their oldest request.
  static List<({String phone, String name, List<ChatMessage> requests})>
  openBySupervisor(Iterable<ChatMessage> messages) {
    final open = [
      for (final m in messages)
        if (m.isRequest && m.open) m,
    ]..sort(oldestFirst);
    final groups = <String, List<ChatMessage>>{};
    for (final m in open) {
      (groups[m.byPhone] ??= []).add(m);
    }
    return [
      for (final e in groups.entries)
        (phone: e.key, name: e.value.first.byName, requests: e.value),
    ];
  }

  /// The oldest open request by [supervisorPhone] for one of [machineIds],
  /// which an issue to them answers.
  static ChatMessage? answeredBy(
    Iterable<ChatMessage> openRequests,
    String supervisorPhone,
    Iterable<String> machineIds,
  ) {
    final ids = machineIds.toSet();
    final matching = [
      for (final m in openRequests)
        if (m.isRequest &&
            m.open &&
            m.byPhone == supervisorPhone &&
            ids.contains(m.machineId))
          m,
    ]..sort(oldestFirst);
    return matching.firstOrNull;
  }
}
