/// A note added to a saved record after the fact, e.g. "should be ₹500":
/// on advance payments (Phase 12) and on machines and their issue entries
/// (Phase 13). Notes are only ever added, never changed or removed, and
/// each keeps who wrote it and when.
class AddedNote {
  const AddedNote({
    required this.id,
    required this.text,
    required this.byPhone,
    required this.byName,
    this.at,
  });

  final String id;
  final String text;
  final String byPhone;
  final String byName;

  /// Null for a moment after saving, until the server time arrives.
  final DateTime? at;

  /// Longest note.
  static const maxLength = 200;

  static AddedNote? fromMap(String id, Object? raw) {
    if (raw is! Map) return null;
    final text = raw['text'];
    final byPhone = raw['byPhone'];
    if (text is! String || byPhone is! String) return null;
    final at = raw['at'];
    return AddedNote(
      id: id,
      text: text,
      byPhone: byPhone,
      byName: raw['byName'] is String ? raw['byName'] as String : '',
      at: at is DateTime ? at : null,
    );
  }

  /// The notes as stored (a map keyed by id), oldest first.
  static List<AddedNote> listFrom(Object? raw) => [
    if (raw is Map)
      for (final MapEntry(:key, :value) in raw.entries)
        ?AddedNote.fromMap('$key', value),
  ]..sort((a, b) => oldestFirst(a.at, b.at));

  /// "Note by Meena: should be ₹500".
  String get shownText => 'Note${byName.isEmpty ? '' : ' by $byName'}: $text';
}

/// Orders server times oldest first; one still waiting for its time is last.
int oldestFirst(DateTime? a, DateTime? b) {
  if (a == null || b == null) return (a == null ? 1 : 0) - (b == null ? 1 : 0);
  return a.compareTo(b);
}
