import 'package:material_ui/material_ui.dart';

import '../../core/data/employee_repository.dart';
import '../../core/models/worker_note.dart';
import '../../core/phone_number.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../supervisor/attendance_page.dart' show markedTimeText;

/// Director access: every worker deactivated (or deleted while active), who
/// did it and when, newest first. Notes since the last visit ([seenBefore])
/// are marked New; opening the page counts them all as seen.
class NotesPage extends StatefulWidget {
  const NotesPage({
    super.key,
    required this.repository,
    required this.myPhone,
    this.seenBefore,
  });

  final EmployeeRepository repository;

  /// The signed-in person, whose own changes are never New.
  final String myPhone;

  /// When they last opened Notes; null when never.
  final DateTime? seenBefore;

  @override
  State<NotesPage> createState() => _NotesPageState();
}

class _NotesPageState extends State<NotesPage> {
  late final _notes = widget.repository.watchNotes();

  @override
  void initState() {
    super.initState();
    // If it fails (e.g. offline) the badge just stays until next time.
    widget.repository.markNotesSeen().ignore();
  }

  bool _isNew(WorkerNote n) =>
      n.byPhone != widget.myPhone &&
      (widget.seenBefore == null ||
          n.at == null ||
          n.at!.isAfter(widget.seenBefore!));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final names = namesOf(context);
    return Scaffold(
      appBar: const BrandAppBar(title: 'Alerts'),
      body: StreamBuilder<List<WorkerNote>>(
        stream: _notes,
        builder: (context, snap) {
          final loading = loadStateFor([snap]);
          if (loading != null) return loading;
          final notes = snap.data!;
          if (notes.isEmpty) {
            return EmptyState(
              icon: Icons.notifications_none_outlined,
              title: 'No alerts yet',
              message:
                  'Each time ${names.employee.aWord} is deactivated, an alert '
                  'shows here: who, by whom and when.',
            );
          }
          return ListView.separated(
            padding: const EdgeInsets.all(16),
            itemCount: notes.length,
            separatorBuilder: (_, _) => const SizedBox(height: 8),
            itemBuilder: (context, i) {
              final n = notes[i];
              final deleted = n.kind == WorkerNoteKind.deleted;
              final by = n.byPhone == widget.myPhone
                  ? 'you'
                  : n.byName.isEmpty
                  ? PhoneNumber.format(n.byPhone)
                  : n.byName;
              return Card(
                child: ListTile(
                  leading: Icon(
                    deleted ? Icons.delete_outline : Icons.person_off_outlined,
                    color: deleted ? theme.colorScheme.error : null,
                  ),
                  title: Text(
                    '${n.empName} (${n.empId}) '
                    '${deleted ? 'deleted' : 'deactivated'}',
                  ),
                  subtitle: Text(
                    [
                      'By $by',
                      if (n.at case final at?) markedTimeText(at),
                    ].join(' · '),
                    style: TextStyle(color: muted),
                  ),
                  trailing: _isNew(n)
                      ? const Chip(
                          label: Text('New'),
                          visualDensity: VisualDensity.compact,
                        )
                      : null,
                ),
              );
            },
          );
        },
      ),
    );
  }
}
