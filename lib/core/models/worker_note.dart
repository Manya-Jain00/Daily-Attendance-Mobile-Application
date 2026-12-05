import 'app_user.dart';

enum WorkerNoteKind {
  deactivated,

  /// Deleted while still active (which also takes them off the lists).
  deleted;

  static WorkerNoteKind? tryParse(Object? value) {
    for (final k in values) {
      if (k.name == value) return k;
    }
    return null;
  }
}

/// A note for the director (Phase 10): a worker was deactivated (or deleted
/// while active), by whom and when. Kept in `companies/{id}/notes`, written
/// in the same batch as the change itself (the rules insist on it), and read
/// by director access only.
class WorkerNote {
  const WorkerNote({
    required this.id,
    required this.kind,
    required this.empId,
    required this.empName,
    required this.byPhone,
    required this.byName,
    this.at,
  });

  final String id;
  final WorkerNoteKind kind;
  final String empId;
  final String empName;

  /// Who did it (E.164) and their name at the time.
  final String byPhone;
  final String byName;

  /// Null for a moment after saving, until the server time arrives.
  final DateTime? at;

  static WorkerNote? fromMap(String id, Map<String, dynamic> data) {
    final kind = WorkerNoteKind.tryParse(data['kind']);
    final empId = data['empId'];
    final byPhone = data['byPhone'];
    if (kind == null || empId is! String || byPhone is! String) return null;
    final at = data['at'];
    return WorkerNote(
      id: id,
      kind: kind,
      empId: empId,
      empName: data['empName'] is String ? data['empName'] as String : empId,
      byPhone: byPhone,
      byName: data['byName'] is String ? data['byName'] as String : '',
      at: at is DateTime ? at : null,
    );
  }

  /// Newest first; one still waiting for its server time is newest.
  static int newestFirst(WorkerNote a, WorkerNote b) {
    if (a.at == null || b.at == null) {
      return (a.at == null ? 0 : 1) - (b.at == null ? 0 : 1);
    }
    return b.at!.compareTo(a.at!);
  }

  /// Notes [user] hasn't seen: newer than when they last opened Notes, and
  /// not their own.
  static int unseenBy(List<WorkerNote> notes, AppUser user) => notes
      .where(
        (n) =>
            n.byPhone != user.phone &&
            (user.notesSeenAt == null ||
                n.at == null ||
                n.at!.isAfter(user.notesSeenAt!)),
      )
      .length;
}
