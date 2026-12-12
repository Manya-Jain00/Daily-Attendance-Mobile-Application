import 'dart:convert';
import 'dart:typed_data';

import 'package:daily_attendance/app.dart';
import 'package:daily_attendance/core/models/access.dart';
import 'package:daily_attendance/core/models/app_user.dart';
import 'package:daily_attendance/core/models/chat.dart';
import 'package:daily_attendance/core/models/company.dart';
import 'package:daily_attendance/core/models/day.dart';
import 'package:daily_attendance/core/models/machine.dart';
import 'package:daily_attendance/core/notifications/chat_opener.dart';
import 'package:daily_attendance/core/photos/photo_picker.dart';
import 'package:daily_attendance/features/auth/auth_service.dart';
import 'package:daily_attendance/features/chat/chat_page.dart';
import 'package:daily_attendance/features/machinery/machinery_page.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'fake_auth_service.dart';
import 'fake_company_repository.dart';
import 'fake_employee_repository.dart';

class _FakePicker extends PhotoPicker {
  Uint8List? next;

  @override
  Future<Uint8List?> pick(PhotoFrom from) async => next;
}

/// A 1x1 PNG.
final png = Uint8List.fromList(
  base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNkYAAAAAYAAjCB0C8AAAAASUVORK5CYII=',
  ),
);

void main() {
  const ravi = AppUser(
    phone: '+919000000011',
    companyId: 'company-1',
    role: UserRole.supervisor,
    name: 'Ravi',
    teamIds: ['team-1'],
  );
  const suresh = AppUser(
    phone: '+919000000012',
    companyId: 'company-1',
    role: UserRole.supervisor,
    name: 'Suresh',
    teamIds: ['team-2'],
  );
  const meena = AppUser(
    phone: '+919000000021',
    companyId: 'company-1',
    role: UserRole.accountant,
    name: 'Meena',
    perms: Perm.accountant,
  );

  ChatMessage request({
    String id = 'r1',
    int quantity = 3,
    int issued = 0,
    bool open = true,
    String cancelledByName = '',
    DateTime? at,
  }) => ChatMessage(
    id: id,
    kind: ChatKind.request,
    byPhone: ravi.phone,
    byName: 'Ravi',
    at: at ?? DateTime(2026, 12, 13, 9),
    machineId: 'M-0001',
    machineName: 'Drill',
    quantity: quantity,
    teamName: 'Team B',
    issued: issued,
    open: open,
    cancelledByName: cancelledByName,
  );

  group('a request', () {
    test('says where it has got to', () {
      expect(request().statusText, 'Waiting');
      expect(request(issued: 2).statusText, '2 of 3 issued · 1 more needed');
      expect(request(issued: 3, open: false).statusText, 'Issued');
      expect(
        request(open: false, cancelledByName: 'Ravi').statusText,
        'Cancelled by Ravi',
      );
      expect(ChatMessage.whoText('Ravi', 'Team B'), 'Ravi (Team B)');
      expect(request().machinesText, '3 × Drill');
    });

    test('reads back as stored; a broken one is left out', () {
      final m = ChatMessage.fromMap('r1', {
        'kind': 'request',
        'machineId': 'M-0001',
        'machineName': 'Drill',
        'quantity': 3,
        'teamId': 't1',
        'teamName': 'Team B',
        'note': 'needed by Monday',
        'open': true,
        'issued': 0,
        'byPhone': ravi.phone,
        'byName': 'Ravi',
        'byTitle': 'Supervisor',
      })!;
      expect(m.text, 'needed by Monday');
      expect(m.open, isTrue);
      expect(
        ChatMessage.fromMap('x', {'kind': 'text', 'byPhone': 'a'}),
        isNull,
      );
      expect(
        ChatMessage.fromMap('x', {'kind': 'nope', 'byPhone': 'a'}),
        isNull,
      );
    });

    test('unread: from others, since last opened', () {
      final messages = [
        request(at: DateTime(2026, 12, 13, 9)),
        ChatMessage(
          id: 'm2',
          kind: ChatKind.text,
          byPhone: suresh.phone,
          byName: 'Suresh',
          text: 'hi',
          at: DateTime(2026, 12, 13, 10),
        ),
      ];
      expect(ChatMessage.unread(messages, null, meena.phone), 2);
      expect(ChatMessage.unread(messages, null, ravi.phone), 1);
      expect(
        ChatMessage.unread(
          messages,
          DateTime(2026, 12, 13, 9, 30),
          meena.phone,
        ),
        1,
      );
    });

    test("an issue answers the oldest open request of whoever it's for", () {
      final older = request(id: 'a', at: DateTime(2026, 12, 13, 8));
      final newer = request(id: 'b', at: DateTime(2026, 12, 13, 9));
      final open = [newer, older, request(id: 'c', open: false)];
      expect(ChatMessage.answeredBy(open, ravi.phone, ['M-0001'])!.id, 'a');
      expect(ChatMessage.answeredBy(open, ravi.phone, ['M-0002']), isNull);
      expect(ChatMessage.answeredBy(open, suresh.phone, ['M-0001']), isNull);
      final groups = ChatMessage.openBySupervisor(open);
      expect(groups.single.name, 'Ravi');
      expect([for (final r in groups.single.requests) r.id], ['a', 'b']);
    });
  });

  group('the chat', () {
    late FakeEmployeeRepository repo;
    late _FakePicker picker;

    setUp(() {
      repo = FakeEmployeeRepository()
        ..myTeamIds = ['team-1']
        ..phone = ravi.phone
        ..name = 'Ravi'
        ..machineNames = {'M-0001': 'Drill', 'M-0002': 'Mixer'};
      repo.teams.addAll(const [
        Team(id: 'team-1', name: 'Team B'),
        Team(id: 'team-2', name: 'Site 2'),
      ]);
      repo.supervisors.addAll([ravi, suresh]);
      picker = _FakePicker();
      PhotoPicker.instance = picker;
      ChatOpener.pending = false;
    });
    tearDown(() => PhotoPicker.instance = const DevicePhotoPicker());

    Future<void> startAs(WidgetTester tester, AppUser user) async {
      tester.view
        ..physicalSize = const Size(420, 1400)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        DailyAttendanceApp(
          auth: FakeAuthService(initial: SignedIn(user)),
          openCompany: (_) => FakeCompanyRepository(),
          openEmployees: (_) => repo,
        ),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    /// The chat icon, whatever its unread count.
    Future<void> openChat(WidgetTester tester) => tap(
      tester,
      find.byWidgetPredicate(
        (w) =>
            w is IconButton && (w.tooltip ?? '').startsWith('Machinery chat'),
      ),
    );

    testWidgets('everyone has the chat icon; unread messages show on it', (
      tester,
    ) async {
      repo.addRequest(
        byPhone: suresh.phone,
        byName: 'Suresh',
        machineId: 'M-0001',
        machineName: 'Drill',
      );
      await startAs(tester, ravi);
      expect(find.byTooltip('Machinery chat, 1 unread'), findsOneWidget);
      expect(find.byTooltip('Machinery register'), findsOneWidget);

      await tap(tester, find.byTooltip('Machinery chat, 1 unread'));
      expect(find.text('Suresh asks for 1 × Drill'), findsOneWidget);
      expect(repo.markedSeen, 1);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byTooltip('Machinery chat'), findsOneWidget);
    });

    testWidgets('a supervisor asks for a machine from the list', (
      tester,
    ) async {
      await startAs(tester, ravi);
      await openChat(tester);
      expect(find.text('No messages yet'), findsOneWidget);
      await tap(tester, find.text('Ask'));

      await tap(tester, find.text('Send request'));
      expect(find.text('Pick a machine'), findsOneWidget);
      await tap(tester, find.text('Machine'));
      // Names only, in order.
      expect(find.text('Drill').last, findsOneWidget);
      await tap(tester, find.text('Drill').last);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'How many'),
        '3',
      );
      // Ravi's only team is picked.
      expect(find.text('Team B'), findsOneWidget);
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Note (optional)'),
        'needed by Monday',
      );
      await tap(tester, find.text('Send request'));

      final asked = repo.chat.single;
      expect(asked.kind, ChatKind.request);
      expect(asked.machineId, 'M-0001');
      expect(asked.quantity, 3);
      expect(asked.teamId, 'team-1');
      expect(asked.text, 'needed by Monday');
      expect(find.text('Ravi (Team B) asks for 3 × Drill'), findsOneWidget);
      expect(find.text('"needed by Monday"'), findsOneWidget);

      await tap(tester, find.text('Requests only'));
      expect(find.text('Ravi · 1 waiting'), findsOneWidget);
    });

    testWidgets('the director and accountant have no Ask', (tester) async {
      repo.isAccountant = true;
      repo.perms = Perm.accountant;
      await startAs(tester, meena);
      await openChat(tester);
      expect(find.text('Ask'), findsNothing);
      expect(find.byKey(const ValueKey('chat-text')), findsOneWidget);
    });

    testWidgets('anyone writes or sends a photo', (tester) async {
      await startAs(tester, ravi);
      await openChat(tester);
      await tester.enterText(
        find.byKey(const ValueKey('chat-text')),
        'I have 2 spare drills',
      );
      await tap(tester, find.byTooltip('Send'));
      expect(repo.chat.single.text, 'I have 2 spare drills');
      expect(find.text('I have 2 spare drills'), findsOneWidget);

      picker.next = png;
      await tap(tester, find.byTooltip('Send a photo'));
      await tap(tester, find.text('Gallery'));
      expect(repo.chat.last.hasPhoto, isTrue);
      expect(repo.chatPhotos[repo.chat.last.id], png);
      expect(find.byType(Image), findsOneWidget);
    });

    testWidgets('the supervisor who asked cancels; others cannot', (
      tester,
    ) async {
      repo.addRequest(
        byPhone: suresh.phone,
        byName: 'Suresh',
        machineId: 'M-0002',
        machineName: 'Mixer',
      );
      final mine = repo.addRequest(
        byPhone: ravi.phone,
        byName: 'Ravi',
        machineId: 'M-0001',
        machineName: 'Drill',
        quantity: 2,
      );
      await startAs(tester, ravi);
      await openChat(tester);
      // Only on Ravi's own.
      expect(find.widgetWithText(TextButton, 'Cancel'), findsOneWidget);
      await tap(tester, find.widgetWithText(TextButton, 'Cancel'));
      await tap(tester, find.text('Cancel request'));
      final cancelled = repo.chat.firstWhere((m) => m.id == mine.id);
      expect(cancelled.open, isFalse);
      expect(find.text('Cancelled by Ravi'), findsOneWidget);

      await tap(tester, find.text('Requests only'));
      expect(find.text('Suresh · 1 waiting'), findsOneWidget);
      expect(find.text('Ravi · 1 waiting'), findsNothing);
    });

    testWidgets('with no names list yet, Ask says why', (tester) async {
      repo.machineNames = {};
      await startAs(tester, ravi);
      await openChat(tester);
      await tap(tester, find.text('Ask'));
      expect(find.text('No machines in the list yet'), findsOneWidget);
    });

    testWidgets('tapping a chat notification opens it', (tester) async {
      await startAs(tester, ravi);
      ChatOpener.open();
      await tester.pumpAndSettle();
      expect(find.text('Machinery chat'), findsOneWidget);
      expect(find.text('View all'), findsOneWidget);
    });
  });

  group('issuing answers a request', () {
    late FakeEmployeeRepository repo;

    setUp(() {
      repo = FakeEmployeeRepository()
        ..isAccountant = true
        ..perms = Perm.accountant
        ..phone = meena.phone
        ..name = 'Meena'
        ..title = 'Accountant';
      repo.teams.addAll(const [
        Team(id: 'team-1', name: 'Team B'),
        Team(id: 'team-2', name: 'Site 2'),
      ]);
      repo.supervisors.addAll([ravi, suresh]);
      repo.machines.add(
        Machine(
          id: 'M-0001',
          name: 'Drill',
          quantity: 5,
          purchaseDate: Day(2026, 11, 2),
          totalPrice: 5000,
          byPhone: meena.phone,
          byName: 'Meena',
        ),
      );
    });

    Future<void> openRegister(WidgetTester tester) async {
      tester.view
        ..physicalSize = const Size(400, 1600)
        ..devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(
        MaterialApp(home: MachineryPage(repository: repo)),
      );
      await tester.pumpAndSettle();
    }

    Future<void> tap(WidgetTester tester, Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    testWidgets('opening the register fills the names list', (tester) async {
      await openRegister(tester);
      expect(repo.machineNames, {'M-0001': 'Drill'});
    });

    testWidgets('pick a request: it fills who and how many; issuing marks '
        'it, with a line in the chat', (tester) async {
      repo.addRequest(
        byPhone: ravi.phone,
        byName: 'Ravi',
        machineId: 'M-0001',
        machineName: 'Drill',
        quantity: 3,
        teamId: 'team-1',
        teamName: 'Team B',
        note: 'needed by Monday',
      );
      await openRegister(tester);
      await tap(tester, find.text('Drill · M-0001'));
      await tap(tester, find.text('Issue to a supervisor'));
      expect(find.text('Asked for in the chat'), findsOneWidget);
      await tap(tester, find.text('Ravi (Team B): 3 needed'));
      expect(
        tester
            .widget<TextFormField>(
              find.widgetWithText(TextFormField, 'Quantity'),
            )
            .controller!
            .text,
        '3',
      );
      // Two now: one more will still be needed.
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'),
        '2',
      );
      await tap(tester, find.text('Issue'));
      expect(
        find.textContaining("It answers Ravi's request for 3 in the chat"),
        findsOneWidget,
      );
      expect(
        find.textContaining('1 more will still be needed'),
        findsOneWidget,
      );
      await tap(tester, find.text('Save'));

      final r = repo.chat.firstWhere((m) => m.id == 'm1');
      expect(r.issued, 2);
      expect(r.open, isTrue);
      final line = repo.chat.last;
      expect(line.kind, ChatKind.issued);
      expect(line.quantity, 2);
      expect(line.toName, 'Ravi');
      expect(line.teamName, 'Team B');
      expect(repo.machineIssues.last.supervisorName, 'Ravi');
      expect(repo.machineIssues.last.teamId, 'team-1');
      expect(repo.issueRequests[repo.machineIssues.last.id], 'm1');
    });

    testWidgets('issuing to someone who asked answers their request without '
        'picking it; to someone else, nothing changes', (tester) async {
      repo.addRequest(
        byPhone: ravi.phone,
        byName: 'Ravi',
        machineId: 'M-0001',
        machineName: 'Drill',
        quantity: 1,
      );
      await openRegister(tester);
      await tap(tester, find.text('Drill · M-0001'));
      await tap(tester, find.text('Issue to a supervisor'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'),
        '1',
      );
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Suresh').last);
      await tap(tester, find.text('Issue'));
      expect(find.textContaining('It answers'), findsNothing);
      await tap(tester, find.text('Save'));
      expect(repo.chat.single.open, isTrue);

      await tap(tester, find.text('Issue to a supervisor'));
      await tester.enterText(
        find.widgetWithText(TextFormField, 'Quantity'),
        '1',
      );
      await tap(tester, find.byType(DropdownButtonFormField<AppUser>));
      await tap(tester, find.text('Ravi').last);
      await tap(tester, find.text('Issue'));
      expect(
        find.textContaining("It answers Ravi's request for 1"),
        findsOneWidget,
      );
      await tap(tester, find.text('Save'));
      expect(repo.chat.first.open, isFalse);
      expect(repo.chat.first.statusText, 'Issued');
    });
  });

  test('ChatPage is exported for the home screens', () {
    expect(ChatButton, isNotNull);
  });
}
