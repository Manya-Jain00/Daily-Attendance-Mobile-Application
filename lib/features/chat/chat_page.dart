import 'dart:async';
import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/models/chat.dart';
import '../../core/models/company.dart';
import '../../core/notifications/chat_opener.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/person_avatar.dart' show initialOf;
import '../../shared/widgets/role_names_scope.dart';
import '../machinery/machinery_forms.dart' show pickBillPhoto;
import '../supervisor/attendance_page.dart' show markedTimeText;

/// The machinery chat (Phase 21): one chat for the whole firm, mainly for
/// asking for machines. Supervisors **Ask** for a machine from the
/// register's list; anyone can write or send a photo. Machines are still
/// issued from the machinery register: an issue to a supervisor who asked
/// marks their request issued, by itself.
class ChatPage extends StatefulWidget {
  const ChatPage({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<ChatPage> createState() => _ChatPageState();
}

enum _View { all, requests }

class _ChatPageState extends State<ChatPage> {
  EmployeeRepository get _repo => widget.repository;

  /// Supervisors ask; director and Custom access don't.
  bool get _asks => !_repo.seesAllTeams;

  int _limit = ChatMessage.pageSize;
  late Stream<List<ChatMessage>> _messages = _repo.watchChat(limit: _limit);
  late final _requests = _repo.watchOpenRequests();
  final _text = TextEditingController();
  _View _view = _View.all;
  bool _sending = false;

  @override
  void initState() {
    super.initState();
    _repo.markChatSeen().ignore();
  }

  @override
  void dispose() {
    // What arrived while it was open counts as seen too.
    _repo.markChatSeen().ignore();
    _text.dispose();
    super.dispose();
  }

  void _showOlder() => setState(() {
    _limit += ChatMessage.pageSize;
    _messages = _repo.watchChat(limit: _limit);
  });

  Future<void> _send({Uint8List? photo}) async {
    final text = _text.text.trim();
    if ((text.isEmpty && photo == null) || _sending) return;
    if (text.length > ChatMessage.maxText) {
      showMessage(
        context,
        'Keep a message under ${ChatMessage.maxText} characters.',
      );
      return;
    }
    setState(() => _sending = true);
    try {
      await _repo.sendChatMessage(text: text, photo: photo);
      _text.clear();
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  Future<void> _sendPhoto() async {
    final photo = await pickBillPhoto(context);
    if (photo != null && mounted) await _send(photo: photo);
  }

  Future<void> _ask() async {
    final sent = await Navigator.of(context).push<bool>(
      MaterialPageRoute(builder: (_) => AskMachinePage(repository: _repo)),
    );
    if (sent == true && mounted) {
      setState(() => _view = _View.all);
      showMessage(context, 'Your request is in the chat.');
    }
  }

  Future<void> _cancel(ChatMessage request) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('Cancel your request for ${request.machinesText}?'),
        content: const Text(
          'It stays in the chat, marked Cancelled, and leaves Requests only.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Keep it'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Cancel request'),
          ),
        ],
      ),
    );
    if (sure != true || !mounted) return;
    try {
      await _repo.cancelRequest(request.id);
      if (mounted) showMessage(context, 'Request cancelled');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const BrandAppBar(title: 'Machinery chat'),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: SegmentedButton<_View>(
              segments: const [
                ButtonSegment(
                  value: _View.all,
                  label: Text('View all'),
                  icon: Icon(Icons.forum_outlined),
                ),
                ButtonSegment(
                  value: _View.requests,
                  label: Text('Requests only'),
                  icon: Icon(Icons.pending_actions_outlined),
                ),
              ],
              selected: {_view},
              showSelectedIcon: false,
              onSelectionChanged: (v) => setState(() => _view = v.first),
            ),
          ),
          Expanded(child: _view == _View.all ? _allView() : _requestsView()),
          _composer(context),
        ],
      ),
    );
  }

  Widget _allView() => StreamBuilder<List<ChatMessage>>(
    stream: _messages,
    builder: (context, snap) {
      final loading = loadStateFor([snap]);
      if (loading != null) return loading;
      final messages = snap.data!;
      if (messages.isEmpty) {
        return EmptyState(
          icon: Icons.forum_outlined,
          title: 'No messages yet',
          message: _asks
              ? 'Need a machine? Tap Ask and pick it from the register. '
                    'Everyone sees what you asked for.'
              : '${namesOf(context).supervisor.titles} ask for machines '
                    'here. Issue them from the machinery register as '
                    'usual: their request is marked issued by itself.',
        );
      }
      final more = messages.length >= _limit;
      // Newest at the bottom, where the list starts.
      final items = messages.reversed.toList();
      return ListView.builder(
        reverse: true,
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
        itemCount: items.length + (more ? 1 : 0),
        itemBuilder: (context, i) {
          if (i == items.length) {
            return Center(
              child: TextButton.icon(
                onPressed: _showOlder,
                icon: const Icon(Icons.expand_less),
                label: const Text('Show older messages'),
              ),
            );
          }
          return _MessageTile(
            message: items[i],
            mine: items[i].byPhone == _repo.myPhone,
            repository: _repo,
            onCancel: _cancel,
          );
        },
      );
    },
  );

  Widget _requestsView() => StreamBuilder<List<ChatMessage>>(
    stream: _requests,
    builder: (context, snap) {
      final loading = loadStateFor([snap]);
      if (loading != null) return loading;
      final groups = ChatMessage.openBySupervisor(snap.data!);
      if (groups.isEmpty) {
        return const EmptyState(
          icon: Icons.task_alt,
          title: 'Nothing waiting',
          message:
              'Requests leave this list once they are issued or cancelled. '
              'They stay in View all.',
        );
      }
      return ListView(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 16),
        children: [
          for (final g in groups) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 12, 4, 6),
              child: Text(
                '${g.name} · ${g.requests.length} waiting',
                style: Theme.of(context).textTheme.titleSmall,
              ),
            ),
            for (final r in g.requests)
              _RequestCard(
                request: r,
                mine: r.byPhone == _repo.myPhone,
                onCancel: _cancel,
              ),
          ],
        ],
      );
    },
  );

  Widget _composer(BuildContext context) {
    final theme = Theme.of(context);
    return Material(
      color: theme.colorScheme.surfaceContainer,
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
          child: Row(
            children: [
              if (_asks) ...[
                FilledButton.tonalIcon(
                  onPressed: _sending ? null : _ask,
                  icon: const Icon(Icons.add_shopping_cart_outlined),
                  label: const Text('Ask'),
                ),
                const SizedBox(width: 4),
              ],
              IconButton(
                tooltip: 'Send a photo',
                onPressed: _sending ? null : _sendPhoto,
                icon: const Icon(Icons.photo_camera_outlined),
              ),
              Expanded(
                child: TextField(
                  key: const ValueKey('chat-text'),
                  controller: _text,
                  enabled: !_sending,
                  minLines: 1,
                  maxLines: 4,
                  maxLength: ChatMessage.maxText,
                  textCapitalization: TextCapitalization.sentences,
                  decoration: const InputDecoration(
                    hintText: 'Message',
                    counterText: '',
                    isDense: true,
                  ),
                  onSubmitted: (_) => _send(),
                ),
              ),
              IconButton(
                tooltip: 'Send',
                onPressed: _sending ? null : () => _send(),
                icon: _sending
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.send),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// "9:42 AM", "12 Dec, 9:42 AM", or "Sending…" until the server has it.
String _timeText(DateTime? at) => at == null ? 'Sending…' : markedTimeText(at);

/// One message in View all: a text or photo bubble, a request card, or an
/// "Issued" line.
class _MessageTile extends StatelessWidget {
  const _MessageTile({
    required this.message,
    required this.mine,
    required this.repository,
    required this.onCancel,
  });

  final ChatMessage message;
  final bool mine;
  final EmployeeRepository repository;
  final void Function(ChatMessage) onCancel;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final m = message;
    if (m.kind == ChatKind.issued) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 6),
        child: Center(
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: theme.colorScheme.secondaryContainer,
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: Text(
                'Issued: ${m.machinesText} to '
                '${ChatMessage.whoText(m.toName, m.teamName)} · by ${m.byName}'
                ' · ${_timeText(m.at)}',
                textAlign: TextAlign.center,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSecondaryContainer,
                ),
              ),
            ),
          ),
        ),
      );
    }
    final header = Text(
      [
        if (!mine) m.byName,
        if (!mine && m.byTitle.isNotEmpty) m.byTitle,
        _timeText(m.at),
      ].join(' · '),
      style: theme.textTheme.labelSmall?.copyWith(
        color: theme.colorScheme.onSurfaceVariant,
      ),
    );
    final Widget body = m.isRequest
        ? _RequestCard(request: m, mine: mine, onCancel: onCancel, inChat: true)
        : DecoratedBox(
            decoration: BoxDecoration(
              color: mine
                  ? theme.colorScheme.primaryContainer
                  : theme.colorScheme.surfaceContainerHighest,
              borderRadius: BorderRadius.circular(14),
            ),
            child: Padding(
              padding: const EdgeInsets.all(10),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (m.hasPhoto)
                    _ChatPhoto(repository: repository, messageId: m.id),
                  if (m.hasPhoto && m.text.isNotEmpty)
                    const SizedBox(height: 6),
                  if (m.text.isNotEmpty) Text(m.text),
                ],
              ),
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: mine
            ? MainAxisAlignment.end
            : MainAxisAlignment.start,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (!mine) ...[
            CircleAvatar(radius: 16, child: Text(initialOf(m.byName))),
            const SizedBox(width: 8),
          ],
          Flexible(
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 320),
              child: Column(
                crossAxisAlignment: mine
                    ? CrossAxisAlignment.end
                    : CrossAxisAlignment.start,
                children: [header, const SizedBox(height: 2), body],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A request: who asks for what, for which team, its note and where it has
/// got to. The supervisor who asked can cancel it while it's open.
class _RequestCard extends StatelessWidget {
  const _RequestCard({
    required this.request,
    required this.mine,
    required this.onCancel,
    this.inChat = false,
  });

  final ChatMessage request;
  final bool mine;
  final void Function(ChatMessage) onCancel;

  /// In View all, where the header already names who and when.
  final bool inChat;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final r = request;
    final done = !r.open;
    final statusColor = r.cancelled
        ? theme.colorScheme.onSurfaceVariant
        : done
        ? Colors.green.shade800
        : theme.colorScheme.tertiary;
    return Card(
      margin: const EdgeInsets.only(bottom: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.construction_outlined, color: statusColor),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    '${ChatMessage.whoText(r.byName, r.teamName)} asks for '
                    '${r.machinesText}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
              ],
            ),
            if (r.text.isNotEmpty) ...[
              const SizedBox(height: 4),
              Text('"${r.text}"'),
            ],
            const SizedBox(height: 6),
            Row(
              children: [
                Expanded(
                  child: Text(
                    [r.statusText, if (!inChat) _timeText(r.at)].join(' · '),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: statusColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                if (mine && r.open)
                  TextButton(
                    onPressed: () => onCancel(r),
                    child: const Text('Cancel'),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A message's photo, read when shown; tap to see it whole.
class _ChatPhoto extends StatefulWidget {
  const _ChatPhoto({required this.repository, required this.messageId});

  final EmployeeRepository repository;
  final String messageId;

  @override
  State<_ChatPhoto> createState() => _ChatPhotoState();
}

class _ChatPhotoState extends State<_ChatPhoto> {
  late final _photo = widget.repository.readChatPhoto(widget.messageId);

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: _photo,
    builder: (context, snap) {
      final bytes = snap.data;
      if (bytes == null) {
        return SizedBox(
          width: 200,
          height: 120,
          child: Center(
            child: snap.connectionState == ConnectionState.done
                ? const Text('Photo not available')
                : const CircularProgressIndicator(),
          ),
        );
      }
      return GestureDetector(
        onTap: () => Navigator.of(context).push(
          MaterialPageRoute<void>(
            builder: (_) => Scaffold(
              appBar: const BrandAppBar(title: 'Photo'),
              backgroundColor: Colors.black,
              body: Center(
                child: InteractiveViewer(child: Image.memory(bytes)),
              ),
            ),
          ),
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: Image.memory(bytes, width: 220, fit: BoxFit.cover),
        ),
      );
    },
  );
}

/// A supervisor asks for a machine: one from the register's list (names
/// only), how many, which of their teams it's for, and a note. Pops with
/// true once sent.
class AskMachinePage extends StatefulWidget {
  const AskMachinePage({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<AskMachinePage> createState() => _AskMachinePageState();
}

class _AskMachinePageState extends State<AskMachinePage> {
  EmployeeRepository get _repo => widget.repository;
  final _form = GlobalKey<FormState>();
  late final _names = _repo.watchMachineNames();
  late final _teams = _repo.watchTeams();
  final _quantity = TextEditingController(text: '1');
  final _note = TextEditingController();
  String? _machineId;
  String? _teamId;
  bool _teamPicked = false;
  bool _busy = false;

  @override
  void dispose() {
    _quantity.dispose();
    _note.dispose();
    super.dispose();
  }

  Future<void> _send(Map<String, String> names, List<Team> myTeams) async {
    if (!_form.currentState!.validate()) return;
    final id = _machineId!;
    setState(() => _busy = true);
    try {
      await _repo.askForMachine(
        machineId: id,
        machineName: names[id]!,
        quantity: int.parse(_quantity.text.trim()),
        team: myTeams.where((t) => t.id == _teamId).firstOrNull,
        note: _note.text,
      );
      if (mounted) Navigator.pop(context, true);
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const BrandAppBar(title: 'Ask for a machine'),
      body: StreamBuilder<Map<String, String>>(
        stream: _names,
        builder: (context, namesSnap) => StreamBuilder<List<Team>>(
          stream: _teams,
          builder: (context, teamsSnap) {
            final loading = loadStateFor([namesSnap, teamsSnap]);
            if (loading != null) return loading;
            final names = namesSnap.data!;
            final ids = names.keys.toList()
              ..sort(
                (a, b) =>
                    names[a]!.toLowerCase().compareTo(names[b]!.toLowerCase()),
              );
            final myTeams = [
              for (final t in teamsSnap.data!)
                if (_repo.myTeamIds.contains(t.id)) t,
            ];
            // One team: it's for that one, unless changed.
            if (!_teamPicked && myTeams.length == 1) {
              _teamId = myTeams.single.id;
            }
            if (ids.isEmpty) {
              return EmptyState(
                icon: Icons.construction_outlined,
                title: 'No machines in the list yet',
                message:
                    'The machinery register has no machines yet, or it '
                    'hasn\'t been opened since this chat started. Ask your '
                    '${namesOf(context).director.word} to open it once, or '
                    'write your request as a message.',
              );
            }
            return Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  DropdownButtonFormField<String>(
                    initialValue: _machineId,
                    isExpanded: true,
                    decoration: const InputDecoration(labelText: 'Machine'),
                    items: [
                      for (final id in ids)
                        DropdownMenuItem(value: id, child: Text(names[id]!)),
                    ],
                    validator: (v) => v == null ? 'Pick a machine' : null,
                    onChanged: _busy
                        ? null
                        : (v) => setState(() => _machineId = v),
                  ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _quantity,
                    enabled: !_busy,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'How many'),
                    validator: (v) {
                      final n = int.tryParse((v ?? '').trim());
                      if (n == null || n < 1) return 'How many: 1 or more';
                      if (n > ChatMessage.maxQuantity) {
                        return 'At most ${ChatMessage.maxQuantity}';
                      }
                      return null;
                    },
                  ),
                  const SizedBox(height: 12),
                  if (myTeams.isNotEmpty)
                    DropdownButtonFormField<String>(
                      initialValue: _teamId ?? '',
                      decoration: const InputDecoration(
                        labelText: 'For which team',
                      ),
                      items: [
                        const DropdownMenuItem(value: '', child: Text('None')),
                        for (final t in myTeams)
                          DropdownMenuItem(value: t.id, child: Text(t.name)),
                      ],
                      onChanged: _busy
                          ? null
                          : (v) => setState(() {
                              _teamPicked = true;
                              _teamId = v == '' ? null : v;
                            }),
                    ),
                  const SizedBox(height: 12),
                  TextFormField(
                    controller: _note,
                    enabled: !_busy,
                    maxLength: ChatMessage.maxNote,
                    textCapitalization: TextCapitalization.sentences,
                    decoration: const InputDecoration(
                      labelText: 'Note (optional)',
                      hintText: 'e.g. needed by Monday',
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _send(names, myTeams),
                    icon: const Icon(Icons.send),
                    label: const Text('Send request'),
                  ),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

/// The chat icon in the top bar, next to the machinery register's, with
/// how many messages are unread. Everyone who logs in has it. Also opens
/// the chat when a chat notification is tapped.
class ChatButton extends StatefulWidget {
  const ChatButton({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  State<ChatButton> createState() => _ChatButtonState();
}

class _ChatButtonState extends State<ChatButton> {
  late final _messages = widget.repository.watchChat();
  late final _seenAt = widget.repository.watchChatSeenAt();
  bool _open = false;

  @override
  void initState() {
    super.initState();
    ChatOpener.taps.addListener(_tapped);
    if (ChatOpener.pending) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tapped());
    }
  }

  @override
  void dispose() {
    ChatOpener.taps.removeListener(_tapped);
    super.dispose();
  }

  void _tapped() {
    if (ChatOpener.take() && mounted && !_open) _openChat();
  }

  Future<void> _openChat() async {
    _open = true;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ChatPage(repository: widget.repository),
      ),
    );
    _open = false;
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<ChatMessage>>(
    stream: _messages,
    builder: (context, messages) => StreamBuilder<DateTime?>(
      stream: _seenAt,
      builder: (context, seen) {
        final unread =
            messages.hasData && seen.connectionState != ConnectionState.waiting
            ? ChatMessage.unread(
                messages.data!,
                seen.data,
                widget.repository.myPhone,
              )
            : 0;
        return IconButton(
          tooltip: unread == 0
              ? 'Machinery chat'
              : 'Machinery chat, $unread unread',
          onPressed: _openChat,
          icon: Badge(
            isLabelVisible: unread > 0,
            label: Text(unread > 9 ? '9+' : '$unread'),
            child: const Icon(Icons.forum_outlined),
          ),
        );
      },
    ),
  );
}
