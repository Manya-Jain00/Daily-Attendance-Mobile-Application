import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';

import '../../core/data/company_repository.dart';
import '../../core/data/employee_repository.dart';
import '../../core/export/machinery_workbook.dart';
import '../../core/models/access.dart';
import '../../core/models/added_note.dart';
import '../../core/models/machine.dart';
import '../../core/phone_number.dart';
import '../../core/theme/app_colors.dart';
import '../../shared/widgets/brand_app_bar.dart';
import '../../shared/widgets/load_state.dart';
import '../../shared/widgets/role_names_scope.dart';
import '../director/reports_page.dart'
    show ShareFile, moneyText, shareWithPhone;
import '../supervisor/attendance_page.dart' show markedTimeText;
import 'machinery_forms.dart';

/// The machinery register (Phase 13), opened from the wrench in the top
/// bar. The firm buys machines and lends them to supervisors, like a
/// library lends books (to teams before Phase 18).
///
/// Director access and [Perm.machinerySee] see every machine entry, where
/// its machines are and every issue entry; [Perm.machineryAdd] adds
/// machines and issue, return, lost and broken entries and notes; only
/// director access deletes. A supervisor sees, read only, what is issued to
/// them.
class MachineryPage extends StatelessWidget {
  const MachineryPage({
    super.key,
    required this.repository,
    this.share = shareWithPhone,
  });

  final EmployeeRepository repository;
  final ShareFile share;

  /// Whether [repository]'s person gets the wrench: director access,
  /// Custom access that sees the register, and supervisors.
  static bool opensFor(EmployeeRepository repository) =>
      !repository.seesAllTeams ||
      repository.can(Perm.machinerySee) ||
      repository.can(Perm.machineryAdd);

  @override
  Widget build(BuildContext context) {
    if (!repository.seesAllTeams) {
      return _MyMachinesPage(repository: repository);
    }
    return _RegisterPage(repository: repository, share: share);
  }
}

/// The top-bar button that opens the register.
class MachineryButton extends StatelessWidget {
  const MachineryButton({super.key, required this.repository});

  final EmployeeRepository repository;

  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: 'Machinery register',
    icon: const Icon(Icons.construction_outlined),
    onPressed: () => Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => MachineryPage(repository: repository),
      ),
    ),
  );
}

// ---- Director and Custom access --------------------------------------------

class _RegisterPage extends StatefulWidget {
  const _RegisterPage({required this.repository, required this.share});

  final EmployeeRepository repository;
  final ShareFile share;

  @override
  State<_RegisterPage> createState() => _RegisterPageState();
}

class _RegisterPageState extends State<_RegisterPage> {
  EmployeeRepository get _repo => widget.repository;
  late final _machines = _repo.watchMachines();
  late final _issues = _repo.watchMachineIssues();
  final _shareKey = GlobalKey();

  bool get _canAdd => _repo.can(Perm.machineryAdd);

  /// The names last put in the list supervisors ask from.
  String? _syncedNames;

  /// Keeps the names-only list supervisors ask from in the machinery chat
  /// (Phase 21) in step with the register, once for each change.
  void _syncNames(List<Machine> machines) {
    if (!_canAdd) return;
    final kinds = MachineKind.group(machines);
    final key = [for (final k in kinds) '${k.id}=${k.name}'].join('|');
    if (key == _syncedNames) return;
    _syncedNames = key;
    _repo.syncMachineNames(kinds).catchError((Object _) {
      // Tried again next time the register opens.
      _syncedNames = null;
    });
  }

  Future<void> _add(List<Machine> machines) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AddMachinePage(
          repository: _repo,
          kinds: MachineKind.group(machines),
        ),
      ),
    );
    if (message != null && mounted) showMessage(context, message);
  }

  Future<void> _share(List<Machine> machines, List<MachineIssue> issues) async {
    final box = _shareKey.currentContext?.findRenderObject() as RenderBox?;
    final origin = box == null
        ? null
        : box.localToGlobal(Offset.zero) & box.size;
    try {
      await widget.share(
        fileName: 'Machinery register.xlsx',
        bytes: machineryWorkbook(machines, issues),
        mimeType:
            'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet',
        subject: 'Machinery register',
        origin: origin,
      );
    } on Exception catch (e) {
      if (mounted) showMessage(context, 'Could not share the register: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Machine>>(
      stream: _machines,
      builder: (context, machinesSnap) => StreamBuilder<List<MachineIssue>>(
        stream: _issues,
        builder: (context, issuesSnap) {
          final loading = loadStateFor([machinesSnap, issuesSnap]);
          final machines = machinesSnap.data ?? const [];
          final issues = issuesSnap.data ?? const [];
          if (machinesSnap.hasData) _syncNames(machines);
          return DefaultTabController(
            length: 2,
            child: Scaffold(
              appBar: BrandAppBar(
                title: 'Machinery register',
                actions: [
                  if (loading == null)
                    IconButton(
                      key: _shareKey,
                      tooltip: 'Share as Excel',
                      icon: const Icon(Icons.ios_share),
                      onPressed: () => _share(machines, issues),
                    ),
                ],
              ),
              floatingActionButton: _canAdd && loading == null
                  ? FloatingActionButton.extended(
                      onPressed: () => _add(machines),
                      icon: const Icon(Icons.add),
                      label: const Text('Add machine'),
                    )
                  : null,
              body:
                  loading ??
                  Column(
                    children: [
                      const TabBar(
                        tabs: [
                          Tab(text: 'Machines'),
                          Tab(text: 'Issued'),
                        ],
                      ),
                      Expanded(
                        child: TabBarView(
                          children: [
                            _MachineList(
                              repository: _repo,
                              machines: machines,
                              issues: issues,
                            ),
                            _IssueList(
                              repository: _repo,
                              machines: machines,
                              issues: issues,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
            ),
          );
        },
      ),
    );
  }
}

/// Every kind of machine; the search box (added 2026-12-23) finds one by name or
/// ID, and the In store button keeps only those with some in the store,
/// not issued to anyone. Both can be used together.
class _MachineList extends StatefulWidget {
  const _MachineList({
    required this.repository,
    required this.machines,
    required this.issues,
  });

  final EmployeeRepository repository;
  final List<Machine> machines;
  final List<MachineIssue> issues;

  @override
  State<_MachineList> createState() => _MachineListState();
}

class _MachineListState extends State<_MachineList>
    with AutomaticKeepAliveClientMixin {
  bool _inStoreOnly = false;
  final _search = TextEditingController();

  /// Keeps the button and the search as they were when going to the Issued
  /// tab and back.
  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final repository = widget.repository;
    final machines = widget.machines;
    if (machines.isEmpty) {
      return EmptyState(
        icon: Icons.construction_outlined,
        title: 'No machines yet',
        message: repository.can(Perm.machineryAdd)
            ? 'When the firm buys machinery, tap Add machine. Each kind of '
                  'machine gets its own ID (M-0001, M-0002, …); buying more '
                  'of one is added to it.'
            : 'Machines the firm buys show here, with where they are.',
      );
    }
    final all = [
      for (final k in MachineKind.group(machines))
        (kind: k, stock: MachineStock.of(k, widget.issues)),
    ];
    final query = _search.text.trim();
    final shown = [
      for (final e in all)
        if ((!_inStoreOnly || e.stock.inStore > 0) && e.kind.matches(query)) e,
    ];
    final inStore = shown.fold(0, (sum, e) => sum + e.stock.inStore);
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        TextField(
          controller: _search,
          textInputAction: TextInputAction.search,
          decoration: InputDecoration(
            hintText: 'Search by name or ID',
            prefixIcon: const Icon(Icons.search),
            suffixIcon: query.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Clear the search',
                    icon: const Icon(Icons.close),
                    onPressed: () => setState(_search.clear),
                  ),
          ),
          onChanged: (_) => setState(() {}),
          // Tapping a machine or a tab closes the keyboard, so it doesn't
          // come back over the list on the way back.
          onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 12,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            FilterChip(
              label: const Text('In store'),
              tooltip: 'Only machines in the store, not issued to anyone',
              selected: _inStoreOnly,
              onSelected: (on) => setState(() => _inStoreOnly = on),
            ),
            if (_inStoreOnly && shown.isNotEmpty)
              Text(
                '$inStore ${inStore == 1 ? 'machine' : 'machines'} in the store',
              ),
          ],
        ),
        if (shown.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 24),
            child: Text(
              query.isNotEmpty
                  ? 'No machine${_inStoreOnly ? ' in the store' : ''} '
                        'matches "$query".'
                  : 'Nothing in the store now.',
              textAlign: TextAlign.center,
            ),
          ),
        for (final (kind: k, :stock) in shown)
          Card(
            margin: const EdgeInsets.only(top: 8),
            child: ListTile(
              title: Text(
                [k.name, k.id, if (k.wasText.isNotEmpty) k.wasText].join(' · '),
              ),
              subtitle: Text(
                _inStoreOnly ? '${stock.inStore} in store' : stock.summary,
                style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => MachineDetailPage(
                    repository: repository,
                    machineId: k.id,
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Every issue entry, newest first; those with machines still out on top.
/// Team chips keep only one team's or site's entries; **By team** shows
/// what is still out with each team (added 2026-12-22).
class _IssueList extends StatefulWidget {
  const _IssueList({
    required this.repository,
    required this.machines,
    required this.issues,
  });

  final EmployeeRepository repository;
  final List<Machine> machines;
  final List<MachineIssue> issues;

  @override
  State<_IssueList> createState() => _IssueListState();
}

class _IssueListState extends State<_IssueList>
    with AutomaticKeepAliveClientMixin {
  bool _byTeam = false;

  /// The team picked; '' for entries with no team noted; null for all.
  String? _team;

  /// Keeps the view and the team picked when going to the Machines tab and
  /// back.
  @override
  bool get wantKeepAlive => true;

  static const _noTeam = 'No team';

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final names = namesOf(context);
    final issues = widget.issues;
    if (issues.isEmpty) {
      return EmptyState(
        icon: Icons.local_shipping_outlined,
        title: 'Nothing issued yet',
        message:
            'Machines issued to ${names.supervisor.words} show here, newest '
            'first.',
      );
    }
    final teams = MachineIssue.teamsOf(issues);
    // A team whose entries were all deleted: back to all.
    final team = teams.any((t) => t.id == _team) ? _team : null;
    final view = SegmentedButton<bool>(
      segments: const [
        ButtonSegment(
          value: false,
          label: Text('Entries'),
          icon: Icon(Icons.list),
        ),
        ButtonSegment(
          value: true,
          label: Text('By team'),
          icon: Icon(Icons.groups_outlined),
        ),
      ],
      selected: {_byTeam},
      onSelectionChanged: (v) => setState(() => _byTeam = v.first),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Center(child: view),
        if (_byTeam)
          ..._summary(context)
        else
          ..._entries(context, teams, team),
      ],
    );
  }

  List<Widget> _entries(
    BuildContext context,
    List<({String id, String name})> teams,
    String? team,
  ) {
    final names = namesOf(context);
    final theme = Theme.of(context);
    final shown = [
      for (final i in widget.issues)
        if (team == null || i.teamId == team) i,
    ];
    final out = [
      for (final i in shown)
        if (i.out > 0) i,
    ];
    final done = [
      for (final i in shown)
        if (i.out <= 0) i,
    ];
    final outCount = out.fold(0, (sum, i) => sum + i.out);
    Widget heading(String text) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Text(text, style: theme.textTheme.titleSmall),
    );
    Widget chip(String label, String? id) => ChoiceChip(
      label: Text(label),
      selected: team == id,
      onSelected: (_) => setState(() => _team = id),
    );
    return [
      if (teams.length > 1 || teams.any((t) => t.id.isNotEmpty))
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Wrap(
            spacing: 8,
            runSpacing: 4,
            children: [
              chip('All', null),
              for (final t in teams)
                chip(t.id.isEmpty ? _noTeam : t.name, t.id),
            ],
          ),
        ),
      if (team != null)
        Padding(
          padding: const EdgeInsets.only(top: 8),
          child: Text(
            outCount == 0
                ? 'Nothing out here now.'
                : '$outCount ${outCount == 1 ? 'machine' : 'machines'} out',
            style: TextStyle(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
      if (out.isNotEmpty) heading('Out with ${names.supervisor.words}'),
      for (final i in out)
        IssueCard(issue: i, repository: widget.repository, showMachine: true),
      if (done.isNotEmpty) heading('All back, lost or broken'),
      for (final i in done)
        IssueCard(issue: i, repository: widget.repository, showMachine: true),
    ];
  }

  List<Widget> _summary(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final teams = MachineIssue.outByTeam(widget.issues, widget.machines);
    if (teams.isEmpty) {
      return const [
        Padding(
          padding: EdgeInsets.only(top: 24),
          child: Text(
            'Nothing out with any team now.',
            textAlign: TextAlign.center,
          ),
        ),
      ];
    }
    return [
      Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Text(
          'What is still out, by the team or site noted when it was '
          'issued. Tap a team for its entries.',
          style: TextStyle(color: muted),
        ),
      ),
      for (final t in teams)
        Card(
          margin: const EdgeInsets.only(top: 8),
          child: ListTile(
            title: Text(t.hasTeam ? t.teamName : _noTeam),
            subtitle: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final m in t.machines)
                  Text('${m.out} × ${m.name} · ${m.id}'),
                Text(
                  'With ${t.supervisors.join(', ')}',
                  style: TextStyle(color: muted),
                ),
              ],
            ),
            trailing: Text(
              '${t.out} out',
              style: const TextStyle(
                color: AppColors.blue,
                fontWeight: FontWeight.w600,
              ),
            ),
            onTap: () => setState(() {
              _byTeam = false;
              _team = t.teamId;
            }),
          ),
        ),
    ];
  }
}

/// One kind of machine: every purchase (each with its bill), where its
/// machines are, its notes and its issue entries. Opened for an entry
/// joined into another, it shows that one.
class MachineDetailPage extends StatefulWidget {
  const MachineDetailPage({
    super.key,
    required this.repository,
    required this.machineId,
  });

  final EmployeeRepository repository;
  final String machineId;

  @override
  State<MachineDetailPage> createState() => _MachineDetailPageState();
}

class _MachineDetailPageState extends State<MachineDetailPage> {
  EmployeeRepository get _repo => widget.repository;
  late final _machines = _repo.watchMachines();
  late final _issues = _repo.watchMachineIssues();

  bool get _canAdd => _repo.can(Perm.machineryAdd);

  Future<void> _addNote(MachineKind k) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => NoteDialog(about: '${k.name} (${k.id}).'),
    );
    if (text == null || text.trim().isEmpty || !mounted) return;
    try {
      await _repo.addMachineNote(k.id, text);
      if (mounted) showMessage(context, 'Note added.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _buyMore(MachineKind k) async {
    final message = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        builder: (_) => AddMachinePage(repository: _repo, buyMoreOf: k),
      ),
    );
    if (message != null && mounted) showMessage(context, message);
  }

  Future<void> _issue(MachineKind k, MachineStock stock) async {
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => IssueMachinePage(
          repository: _repo,
          machine: k,
          inStore: stock.inStore,
        ),
      ),
    );
    if (saved == true && mounted) showMessage(context, 'Issued.');
  }

  Future<void> _join(MachineKind k, List<Machine> machines) async {
    final into = await showDialog<String>(
      context: context,
      builder: (_) => JoinMachineDialog(
        repository: _repo,
        kind: k,
        others: [
          for (final o in MachineKind.group(machines))
            if (o.id != k.id) o,
        ],
      ),
    );
    if (into != null && mounted) {
      showMessage(context, '${k.id} joined into $into.');
    }
  }

  Future<void> _delete(MachineKind k, int issueCount) async {
    final ids = k.ids.join(', ');
    final sure = await confirmDelete(
      context,
      title: 'Delete ${k.id}?',
      message: [
        '${k.name}, ${k.boughtText}.',
        if (k.joined.isNotEmpty)
          'The entries joined into it (${k.joined.map((m) => m.id).join(', ')}) '
              'go too.',
        if (issueCount > 0)
          'Its $issueCount issue ${issueCount == 1 ? 'entry goes' : 'entries go'} '
              'too.',
        '${k.ids.length == 1 ? 'The ID $ids is' : 'The IDs $ids are'} not used '
            'again. If something was wrong, add the machine again correctly '
            'afterwards.',
      ].join(' '),
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deleteMachine(k);
      if (!mounted) return;
      Navigator.pop(context);
      showMessage(context, '${k.id} deleted.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<List<Machine>>(
      stream: _machines,
      builder: (context, machinesSnap) => StreamBuilder<List<MachineIssue>>(
        stream: _issues,
        builder: (context, issuesSnap) {
          final loading = loadStateFor([machinesSnap, issuesSnap]);
          final machines = machinesSnap.data ?? const <Machine>[];
          final kind = MachineKind.find(machines, widget.machineId);
          final ids = kind?.ids.toSet() ?? const <String>{};
          final issues = [
            for (final i in issuesSnap.data ?? const <MachineIssue>[])
              if (ids.contains(i.machineId)) i,
          ];
          return Scaffold(
            appBar: BrandAppBar(
              title: kind?.id ?? widget.machineId,
              actions: [
                if (kind != null && _repo.isDirector) ...[
                  IconButton(
                    tooltip: 'Join into another machine',
                    icon: const Icon(Icons.merge_type),
                    onPressed: () => _join(kind, machines),
                  ),
                  IconButton(
                    tooltip: 'Delete this machine entry',
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _delete(kind, issues.length),
                  ),
                ],
              ],
            ),
            body:
                loading ??
                (kind == null
                    ? const EmptyState(
                        icon: Icons.construction_outlined,
                        title: 'Not found',
                        message: 'This machine entry was deleted.',
                      )
                    : _buildBody(kind, issues)),
          );
        },
      ),
    );
  }

  Widget _buildBody(MachineKind k, List<MachineIssue> issues) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final stock = MachineStock.of(k, issues);
    final names = namesOf(context);
    final withEach = MachineStock.bySupervisor(k, issues);
    final purchases = k.purchases;
    Widget fact(String label, String value) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 130,
            child: Text(label, style: TextStyle(color: muted)),
          ),
          Expanded(child: Text(value)),
        ],
      ),
    );
    Widget heading(String text, [Widget? action]) => Padding(
      padding: const EdgeInsets.only(top: 16, bottom: 4),
      child: Row(
        children: [
          Expanded(child: Text(text, style: theme.textTheme.titleSmall)),
          ?action,
        ],
      ),
    );
    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(k.name, style: theme.textTheme.titleLarge),
                if (k.wasText.isNotEmpty)
                  Text(k.wasText, style: TextStyle(color: muted)),
                const SizedBox(height: 8),
                fact(
                  'Quantity bought',
                  purchases.length == 1
                      ? '${k.bought}'
                      : '${k.bought} in ${purchases.length} purchases',
                ),
                fact('Total price', moneyText(k.totalPrice)),
                if (k.bought > 1)
                  fact(
                    purchases.length == 1
                        ? 'Price per machine'
                        : 'Average per machine',
                    moneyText(k.averagePrice),
                  ),
                NotesList(notes: k.notes, myPhone: _repo.myPhone),
                if (_canAdd)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _addNote(k),
                      icon: const Icon(Icons.sticky_note_2_outlined),
                      label: const Text('Add a note'),
                    ),
                  ),
              ],
            ),
          ),
        ),
        Card(
          margin: const EdgeInsets.only(top: 8),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('Where they are', style: theme.textTheme.titleMedium),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    _Count('In store', stock.inStore, AppColors.present),
                    _Count(
                      'Out with ${names.supervisor.words}',
                      stock.out,
                      AppColors.blue,
                    ),
                    _Count('Lost', stock.lost, AppColors.absent),
                    _Count('Broken', stock.broken, AppColors.pending),
                  ],
                ),
                if (withEach.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  for (final s in withEach)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        children: [
                          const Icon(
                            Icons.person_outline,
                            size: 18,
                            color: AppColors.blue,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              whoText(s.phone, s.name, _repo.myPhone),
                            ),
                          ),
                          Text(
                            '${s.out} with them',
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ],
                      ),
                    ),
                ],
                if (_canAdd) ...[
                  const SizedBox(height: 12),
                  FilledButton.icon(
                    onPressed: stock.inStore > 0
                        ? () => _issue(k, stock)
                        : null,
                    icon: const Icon(Icons.local_shipping_outlined),
                    label: Text(
                      stock.inStore > 0
                          ? 'Issue to ${names.supervisor.aWord}'
                          : 'None in store',
                    ),
                  ),
                ],
              ],
            ),
          ),
        ),
        heading(
          purchases.length == 1 ? 'Purchase' : 'Purchases',
          _canAdd
              ? TextButton.icon(
                  onPressed: () => _buyMore(k),
                  icon: const Icon(Icons.add_shopping_cart_outlined),
                  label: const Text('Buy more'),
                )
              : null,
        ),
        for (final p in purchases)
          _PurchaseCard(
            key: ValueKey(p.billId),
            purchase: p,
            kindId: k.id,
            machineName: k.name,
            boughtAfter: k.bought - p.quantity,
            inStore: stock.inStore,
            repository: _repo,
          ),
        heading('History'),
        if (issues.isEmpty)
          Text('Not issued yet.', style: TextStyle(color: muted))
        else
          for (final i in issues)
            IssueCard(issue: i, repository: _repo, showMachine: false),
      ],
    );
  }
}

/// One purchase: how many, when, the price, the supplier, who entered it
/// and its bill (added here when it has none). Director access deletes one
/// added with Buy more by mistake (added 2026-12-22).
class _PurchaseCard extends StatefulWidget {
  const _PurchaseCard({
    super.key,
    required this.purchase,
    required this.kindId,
    required this.machineName,
    required this.boughtAfter,
    required this.inStore,
    required this.repository,
  });

  final MachinePurchase purchase;

  /// The kind it is shown under; when it was saved on another entry
  /// (joined into it), that entry's ID is shown.
  final String kindId;
  final String machineName;

  /// How many the kind counts once this purchase is deleted.
  final int boughtAfter;

  /// How many of the kind are in the store now.
  final int inStore;
  final EmployeeRepository repository;

  /// Director access, for a Buy more purchase saved on the kind's own
  /// entry: the first purchase is the entry itself, and the rules refuse
  /// one saved on an entry joined into it.
  bool get canDelete =>
      repository.isDirector &&
      !purchase.isFirst &&
      purchase.machineId == kindId;

  @override
  State<_PurchaseCard> createState() => _PurchaseCardState();
}

class _PurchaseCardState extends State<_PurchaseCard> {
  EmployeeRepository get _repo => widget.repository;
  late Future<Uint8List?> _bill = _repo.readMachineBill(widget.purchase.billId);

  Future<void> _addBill() async {
    final bill = await pickBillPhoto(context);
    if (bill == null || !mounted) return;
    try {
      await _repo.addMachineBill(widget.purchase.billId, bill);
      if (!mounted) return;
      setState(() {
        _bill = Future.value(bill);
      });
      showMessage(context, 'Bill added.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  Future<void> _delete() async {
    final p = widget.purchase;
    final what = '${p.quantity} bought on ${p.date.longLabel}';
    if (widget.inStore < p.quantity) {
      await showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text("Can't delete this purchase yet"),
          content: Text(
            '$what, but only ${widget.inStore} '
            '${widget.inStore == 1 ? 'is' : 'are'} in the store: the others '
            'are out, lost or broken. Record ${p.quantity - widget.inStore} '
            'more as returned to the store first, or check whether the '
            'issue entries are right.',
          ),
          actions: [
            FilledButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('OK'),
            ),
          ],
        ),
      );
      return;
    }
    final hasBill = await _bill.catchError((Object _) => null) != null;
    if (!mounted) return;
    final sure = await confirmDelete(
      context,
      title: 'Delete this purchase?',
      message:
          '$what, ${moneyText(p.totalPrice)}'
          '${p.supplier.isEmpty ? '' : ' (${p.supplier})'}'
          '${hasBill ? ', with its bill' : ''}. '
          'For a purchase entered by mistake. ${widget.machineName} '
          '(${widget.kindId}) will count ${widget.boughtAfter} bought. '
          "This can't be undone.",
    );
    if (!sure || !mounted) return;
    try {
      await _repo.deleteMachinePurchase(p);
      if (mounted) showMessage(context, 'Purchase deleted.');
    } on DataFailure catch (e) {
      if (mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final p = widget.purchase;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${p.quantity} bought · ${p.date.longLabel}',
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                if (widget.canDelete)
                  IconButton(
                    tooltip: 'Delete this purchase',
                    visualDensity: VisualDensity.compact,
                    icon: const Icon(Icons.delete_outline),
                    onPressed: _delete,
                  ),
              ],
            ),
            Text(
              [
                moneyText(p.totalPrice),
                if (p.quantity > 1) '${moneyText(p.pricePerMachine)} each',
                if (p.supplier.isNotEmpty) p.supplier,
              ].join(' · '),
            ),
            if (p.machineId != widget.kindId)
              Text('Entered as ${p.machineId}', style: TextStyle(color: muted)),
            Text(
              enteredText(p.byPhone, p.byName, p.at, _repo.myPhone),
              style: theme.textTheme.bodySmall?.copyWith(color: muted),
            ),
            BillRow(
              bill: _bill,
              onAdd: _repo.can(Perm.machineryAdd) ? _addBill : null,
            ),
          ],
        ),
      ),
    );
  }
}

class _Count extends StatelessWidget {
  const _Count(this.label, this.count, this.color);

  final String label;
  final int count;
  final Color color;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    decoration: BoxDecoration(
      color: color.withValues(alpha: 0.08),
      borderRadius: BorderRadius.circular(12),
    ),
    child: Column(
      children: [
        Text(
          '$count',
          style: Theme.of(context).textTheme.titleLarge
              ?.copyWith(color: color, fontWeight: FontWeight.w700),
        ),
        Text(label, style: Theme.of(context).textTheme.bodySmall),
      ],
    ),
  );
}

/// "See the bill" (full screen), or "Add the bill's photo" when none was
/// added and [onAdd] is given.
class BillRow extends StatelessWidget {
  const BillRow({super.key, required this.bill, required this.onAdd});

  final Future<Uint8List?> bill;
  final VoidCallback? onAdd;

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List?>(
    future: bill,
    builder: (context, snap) {
      if (snap.connectionState != ConnectionState.done) {
        return const Padding(
          padding: EdgeInsets.symmetric(vertical: 8),
          child: LinearProgressIndicator(),
        );
      }
      final photo = snap.data;
      if (photo != null) {
        return Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => Scaffold(
                  backgroundColor: Colors.black,
                  appBar: const BrandAppBar(title: 'Bill'),
                  body: InteractiveViewer(
                    maxScale: 5,
                    child: Center(child: Image.memory(photo)),
                  ),
                ),
              ),
            ),
            icon: const Icon(Icons.receipt_long_outlined),
            label: const Text('See the bill'),
          ),
        );
      }
      return Align(
        alignment: Alignment.centerLeft,
        child: onAdd == null
            ? Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(
                  snap.hasError ? 'The bill could not be loaded.' : 'No bill.',
                ),
              )
            : TextButton.icon(
                onPressed: onAdd,
                icon: const Icon(Icons.add_a_photo_outlined),
                label: const Text("Add the bill's photo"),
              ),
      );
    },
  );
}

// ---- Supervisors -----------------------------------------------------------

/// What is issued to a supervisor, read only (Phase 18: to them, wherever
/// they go, not to their teams).
class _MyMachinesPage extends StatefulWidget {
  const _MyMachinesPage({required this.repository});

  final EmployeeRepository repository;

  @override
  State<_MyMachinesPage> createState() => _MyMachinesPageState();
}

class _MyMachinesPageState extends State<_MyMachinesPage> {
  late final _issues = widget.repository.watchMachineIssues();

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      appBar: const BrandAppBar(title: 'Machinery'),
      body: StreamBuilder<List<MachineIssue>>(
        stream: _issues,
        builder: (context, snap) {
          final loading = loadStateFor([snap]);
          if (loading != null) return loading;
          final issues = snap.data!;
          if (issues.isEmpty) {
            return const EmptyState(
              icon: Icons.construction_outlined,
              title: 'No machines issued',
              message: 'Machines the accountant issues to you show here.',
            );
          }
          final out = issues.fold(0, (s, i) => s + (i.out > 0 ? i.out : 0));
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              Text(
                '$out ${out == 1 ? 'machine' : 'machines'} with you now',
                style: theme.textTheme.titleMedium,
              ),
              for (final i in issues)
                IssueCard(
                  issue: i,
                  repository: widget.repository,
                  showMachine: true,
                ),
            ],
          );
        },
      ),
    );
  }
}

// ---- Shared ----------------------------------------------------------------

/// "Entered by you · 10:15 AM".
String enteredText(String phone, String name, DateTime? at, String myPhone) => [
  'Entered by ${whoText(phone, name, myPhone)}',
  if (at != null) markedTimeText(at),
].join(' · ');

/// "you", their name, or their number.
String whoText(String phone, String name, String myPhone) => phone == myPhone
    ? 'you'
    : name.isEmpty
    ? PhoneNumber.format(phone)
    : name;

/// Notes added later, oldest first, each with who and when.
class NotesList extends StatelessWidget {
  const NotesList({super.key, required this.notes, required this.myPhone});

  final List<AddedNote> notes;
  final String myPhone;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final n in notes)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Icon(
                  Icons.sticky_note_2_outlined,
                  size: 16,
                  color: AppColors.pending,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        TextSpan(text: n.text),
                        TextSpan(
                          text: [
                            '  ${whoText(n.byPhone, n.byName, myPhone)}',
                            if (n.at case final at?) markedTimeText(at),
                          ].join(' · '),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// One issue entry: how many of which machine, when, to whom, what came
/// back or was lost or broken, and its notes. Those with
/// [Perm.machineryAdd] record returns, losses and notes from its menu;
/// director access deletes it.
class IssueCard extends StatelessWidget {
  const IssueCard({
    super.key,
    required this.issue,
    required this.repository,
    required this.showMachine,
  });

  final MachineIssue issue;
  final EmployeeRepository repository;

  /// Shows the machine's name and ID (not needed on its own page).
  final bool showMachine;

  Future<void> _event(BuildContext context, IssueEventKind kind) async {
    final saved = await showDialog<bool>(
      context: context,
      builder: (_) =>
          IssueEventDialog(repository: repository, issue: issue, kind: kind),
    );
    if (saved == true && context.mounted) {
      showMessage(context, '${kind.label} recorded.');
    }
  }

  /// "Ravi (Sector 122)", or "Ravi" when no team was noted.
  String get _toText => [
    issue.supervisorName.isEmpty
        ? PhoneNumber.format(issue.supervisorPhone)
        : issue.supervisorName,
    if (issue.hasTeam) '(${issue.teamName})',
  ].join(' ');

  Future<void> _note(BuildContext context) async {
    final text = await showDialog<String>(
      context: context,
      builder: (_) => NoteDialog(
        about:
            '${issue.quantity} × ${issue.machineName} issued to $_toText on '
            '${issue.date.label}.',
      ),
    );
    if (text == null || text.trim().isEmpty || !context.mounted) return;
    try {
      await repository.addIssueNote(issue.id, text);
      if (context.mounted) showMessage(context, 'Note added.');
    } on DataFailure catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  Future<void> _delete(BuildContext context) async {
    final sure = await confirmDelete(
      context,
      title: 'Delete this issue entry?',
      message:
          '${issue.quantity} × ${issue.machineName} (${issue.machineId}) '
          'issued to $_toText on ${issue.date.longLabel}, with what '
          'came back or was lost or broken. If something was wrong, issue it '
          'again correctly afterwards.',
    );
    if (!sure || !context.mounted) return;
    try {
      await repository.deleteMachineIssue(issue.id);
      if (context.mounted) showMessage(context, 'Issue entry deleted.');
    } on DataFailure catch (e) {
      if (context.mounted) showMessage(context, e.message);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final muted = theme.colorScheme.onSurfaceVariant;
    final canAdd = repository.can(Perm.machineryAdd);
    final canDelete = repository.isDirector;
    final me = repository.myPhone;
    final i = issue;
    return Card(
      margin: const EdgeInsets.only(top: 8),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    showMachine
                        ? '${i.quantity} × ${i.machineName} · ${i.machineId}'
                        : '${i.quantity} issued · ${i.date.label}',
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    [
                      'To ${whoText(i.supervisorPhone, i.supervisorName, me)}',
                      if (i.hasTeam) i.teamName,
                      if (showMachine) i.date.label,
                    ].join(' · '),
                  ),
                  Text(
                    i.out > 0
                        ? '${i.out} still out'
                        : 'None out: ${[if (i.returned > 0) '${i.returned} returned', if (i.lost > 0) '${i.lost} lost', if (i.broken > 0) '${i.broken} broken'].join(', ')}',
                    style: TextStyle(
                      color: i.out > 0 ? AppColors.blue : AppColors.present,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  for (final e in i.events)
                    Padding(
                      padding: const EdgeInsets.only(top: 4),
                      child: Text(
                        [
                          '${e.quantity} ${e.kind.word} ${e.date.label}',
                          if (e.note.isNotEmpty) e.note,
                          whoText(e.byPhone, e.byName, me),
                        ].join(' · '),
                        style: TextStyle(
                          color: e.kind == IssueEventKind.returned
                              ? null
                              : AppColors.absent,
                        ),
                      ),
                    ),
                  Text(
                    enteredText(i.byPhone, i.byName, i.at, me),
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                  NotesList(notes: i.notes, myPhone: me),
                ],
              ),
            ),
            if (canAdd || canDelete)
              PopupMenuButton<String>(
                tooltip: 'More for this issue entry',
                onSelected: (v) => switch (v) {
                  'note' => _note(context),
                  'delete' => _delete(context),
                  _ => _event(context, IssueEventKind.tryParse(v)!),
                },
                itemBuilder: (_) => [
                  if (canAdd && i.out > 0) ...[
                    const PopupMenuItem(
                      value: 'returned',
                      child: Text('Returned to store'),
                    ),
                    const PopupMenuItem(value: 'lost', child: Text('Lost')),
                    const PopupMenuItem(value: 'broken', child: Text('Broken')),
                  ],
                  if (canAdd)
                    const PopupMenuItem(
                      value: 'note',
                      child: Text('Add a note'),
                    ),
                  if (canDelete)
                    const PopupMenuItem(value: 'delete', child: Text('Delete')),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// Asks before deleting; true when confirmed.
Future<bool> confirmDelete(
  BuildContext context, {
  required String title,
  required String message,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(message),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    ) ??
    false;
