import 'dart:convert';
import 'package:chatstudio/core/server_address.dart';
import 'package:chatstudio/data/studio_api.dart';
import 'package:chatstudio/ui/chat_shell.dart';
import 'package:chatstudio/ui/group_chat_screen.dart';
import 'package:chatstudio/ui/home_screen.dart';
import 'package:chatstudio/ui/person_screens.dart';
import 'package:chatstudio/ui/theme.dart';
import 'package:chatstudio/ui/widgets/conversation_drawer.dart';
import 'package:chatstudio/ui/widgets/workspace_drawer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'support.dart';

http.Response _json(Object data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test('Studio DTOs normalize fallback keys safely', () {
    final entry1 = WorkspaceEntry.fromJson({
      'name': 'photo.jpg',
      'path': 'assets/photo.jpg',
      'isDir': false,
      'mime': 'image/jpeg',
      'size': 42,
    });
    expect(entry1.isDirectory, isFalse);
    expect(entry1.mimeType, 'image/jpeg');
    expect(entry1.isImage, isTrue);
    expect(entry1.isText, isFalse);

    final entry2 = WorkspaceEntry.fromJson({
      'name': 'notes',
      'path': 'docs',
      'isDirectory': true,
      'mimeType': 'text/plain',
    });
    expect(entry2.isDirectory, isTrue);
    expect(entry2.mimeType, 'text/plain');

    final contentTextFallback = WorkspaceFileContent.fromJson({
      'name': 'README.md',
      'path': 'README.md',
      'text': '# Hello',
    });
    expect(contentTextFallback.content, '# Hello');

    final bytesPayload = base64Encode([1, 2, 3]);
    final contentBinary = WorkspaceFileContent.fromJson({
      'name': 'a.png',
      'base64': bytesPayload,
    });
    expect(contentBinary.decodedBytes(), [1, 2, 3]);

    final usage = UsageSummary.fromJson({
      'totalSessions': '12',
      'total_input_tokens': 300,
      'totalOutputTokens': 150,
      'total_cost': 0.25,
    });
    expect(usage.totalSessions, 12);
    expect(usage.totalInputTokens, 300);
    expect(usage.totalOutputTokens, 150);
    expect(usage.totalCost, closeTo(0.25, 1e-6));

    final skillNested = SkillUsageSummary.fromJson({
      'summary': {
        'total_skill_actions': 9,
        'total_skill_loads': 4,
        'total_skill_edits': 2,
        'distinct_skills_used': 3,
      },
    });
    expect(skillNested.totalSkillActions, 9);
    expect(skillNested.totalSkillLoads, 4);
    expect(skillNested.totalSkillEdits, 2);
    expect(skillNested.distinctSkillsUsed, 3);

    final logRawFallback = LogEntry.fromJson({'level': 'WARN', 'raw': 'line'});
    expect(logRawFallback.displayMessage, 'line');

    final perf = RuntimePerformance.fromJson({
      'system': {'cpuPercent': 42.5, 'memory_percent': 61},
      'sessions': {'active': 4, 'running': 2},
    });
    expect(perf.cpuPercent, 42.5);
    expect(perf.memoryPercent, 61);
    expect(perf.activeSessions, 4);
    expect(perf.runningSessions, 2);

    final cap = CapabilityItem.fromJson({
      'name': 'pdf',
      'description': 'PDF tools',
      'pinned': 1,
    }, fallbackCategory: 'docs');
    expect(cap.category, 'docs');
    expect(cap.pinned, isTrue);
    expect(cap.enabled, isTrue);
  });

  test('StudioApi typed domain endpoints parse server payloads', () async {
    final client = MockClient((r) async {
      switch (r.url.path) {
        case '/api/studio/sessions/s1/workspace-files/list':
          return _json({
            'absolutePath': '/repo',
            'path': 'lib',
            'entries': [
              {'name': 'main.dart', 'path': 'lib/main.dart', 'isDir': false},
            ],
          });
        case '/api/studio/sessions/s1/workspace-file/read':
          return _json({'text': 'void main() {}', 'mimeType': 'text/plain'});
        case '/api/studio/usage/stats':
          return _json({'total_sessions': 5});
        case '/api/hermes/skills/usage/stats':
          return _json({
            'summary': {'total_skill_actions': 7},
          });
        case '/api/studio/logs':
          return _json({
            'files': [
              {'name': 'app.log', 'size': 100},
            ],
          });
        case '/api/studio/logs/app.log':
          return _json({
            'entries': [
              {'level': 'INFO', 'message': 'started', 'timestamp': '10:00'},
            ],
          });
        case '/api/studio/performance/runtime':
          return _json({
            'system': {'cpuPercent': 11.2, 'memoryPercent': 55.0},
            'sessions': {'active': 3, 'running': 1},
          });
        case '/api/hermes/skills':
          return _json({
            'categories': [
              {
                'name': 'core',
                'skills': [
                  {'name': 'git', 'enabled': true},
                  {'name': 'disabled-one', 'enabled': false},
                ],
              },
            ],
          });
        default:
          return _json({'error': 'not found'}, 404);
      }
    });

    final api = StudioApi(
      ServerAddress.parse('https://studio.example.com'),
      client: client,
    );
    addTearDown(api.close);

    final dir = await api.workspaceFilesTyped('s1', path: 'lib');
    expect(dir.absolutePath, '/repo');
    expect(dir.entries.single.name, 'main.dart');
    expect(dir.entries.single.isText, isTrue);

    final file = await api.readWorkspaceFileTyped('s1', 'lib/main.dart');
    expect(file.content, 'void main() {}');

    final usage = await api.usageStatsTyped();
    expect(usage.totalSessions, 5);

    final skillsUsage = await api.skillUsageStatsTyped();
    expect(skillsUsage.totalSkillActions, 7);

    final files = await api.logFilesTyped();
    expect(files.single.name, 'app.log');

    final entries = await api.logsTyped('app.log');
    expect(entries.single.displayMessage, 'started');

    final perf = await api.performanceRuntimeTyped();
    expect(perf.cpuPercent, 11.2);
    expect(perf.runningSessions, 1);

    final skills = await api.commandSkillsTyped();
    expect(skills.single.name, 'git');
    expect(skills.single.category, 'core');
  });

  testWidgets('Streaming deltas isolate notifications to activeChatStore only', (
    tester,
  ) async {
    final h = TestHarness();
    addTearDown(h.dispose);
    await h.login();
    h.controller.sessionId = 'sess-stream';
    h.controller.send('hi');
    await tester.pump();

    var activeNotifications = 0;
    var conversationNotifications = 0;
    var workspaceNotifications = 0;
    var catalogNotifications = 0;
    var authNotifications = 0;

    h.controller.activeChatStore.addListener(() => activeNotifications++);
    h.controller.conversationsStore.addListener(
      () => conversationNotifications++,
    );
    h.controller.workspaceStore.addListener(() => workspaceNotifications++);
    h.controller.catalogStore.addListener(() => catalogNotifications++);
    h.controller.authStore.addListener(() => authNotifications++);

    h.transport.receive('run.started', {'session_id': 'sess-stream'});
    activeNotifications = 0;
    conversationNotifications = 0;
    workspaceNotifications = 0;
    catalogNotifications = 0;
    authNotifications = 0;

    // Emit multiple streaming deltas.
    h.transport.receive('message.delta', {
      'session_id': 'sess-stream',
      'content': 'Hello ',
    });
    h.transport.receive('reasoning.delta', {
      'session_id': 'sess-stream',
      'content': 'thinking',
    });
    await tester.pump(const Duration(milliseconds: 60));

    expect(activeNotifications, greaterThan(0));
    expect(conversationNotifications, 0);
    expect(workspaceNotifications, 0);
    expect(catalogNotifications, 0);
    expect(authNotifications, 0);

    // Mount drawers alongside and verify streaming deltas trigger zero drawer refreshes
    // via unrelated stores while drawers still render cleanly.
    await tester.pumpWidget(
      MaterialApp(
        theme: chatstudioTheme(Brightness.light),
        home: Row(
          children: [
            SizedBox(
              width: 360,
              child: ConversationDrawer(
                controller: h.controller,
                onNewChat: h.controller.newChat,
                onOpenConversation: h.controller.openConversation,
                onOpenGroup: (_) {},
              ),
            ),
            SizedBox(
              width: 360,
              child: WorkspaceDrawer(controller: h.controller),
            ),
          ],
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    conversationNotifications = 0;
    workspaceNotifications = 0;
    h.transport.receive('message.delta', {
      'session_id': 'sess-stream',
      'content': 'world',
    });
    await tester.pump(const Duration(milliseconds: 60));
    expect(conversationNotifications, 0);
    expect(workspaceNotifications, 0);

    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'ChatShell switches between single, group, and BOT targets cleanly and resets on profile change',
    (tester) async {
      final h = TestHarness();
      addTearDown(h.dispose);
      await h.login();
      h.controller.profiles = ['default', 'work'];
      h.override = (r) async {
        if (r.url.path == '/api/studio/group-chat/rooms') {
          return _json({
            'rooms': [
              {
                'id': 'room-1',
                'name': 'Engineering Room',
                'agents': const [],
                'session': const {'id': 'gs-1'},
              },
            ],
          });
        }
        if (r.url.path.startsWith('/api/studio/group-chat/rooms/room-1')) {
          return _json({
            'room': {
              'id': 'room-1',
              'name': 'Engineering Room',
              'agents': const [],
              'session': const {'id': 'gs-1'},
            },
            'agents': const [],
            'messages': const [],
            'total': 0,
            'hasMore': false,
          });
        }
        return h.response(r);
      };

      final shellKey = GlobalKey<ChatShellState>();
      await tester.pumpWidget(
        MaterialApp(
          theme: chatstudioTheme(Brightness.light),
          home: ChatShell(key: shellKey, controller: h.controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(HomeScreen), findsOneWidget);

      // Compact viewport uses modal drawer; tapping group room switches shell target.
      await tester.tap(find.byTooltip('对话记录'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('群聊'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Engineering Room'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 50));

      expect(find.byType(GroupChatScreen), findsOneWidget);
      expect(find.byType(HomeScreen), findsNothing);
      expect(shellKey.currentState!.target, isA<GroupChatTarget>());

      // Switching to BOT target replaces active pane without route stacking.
      shellKey.currentState!.selectTarget(const BotChatTarget('person-main-a'));
      await tester.pump();
      expect(find.byType(PersonScreen), findsOneWidget);
      expect(find.byType(GroupChatScreen), findsNothing);

      // Switching profile on authStore automatically resets target to single chat.
      h.controller.api!.profile = 'work';
      h.controller.authStore.notify();
      await tester.pump();
      expect(find.byType(HomeScreen), findsOneWidget);
      expect(find.byType(PersonScreen), findsNothing);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ChatShell adapts between persistent wide sidebar and compact modal drawer',
    (tester) async {
      final h = TestHarness();
      addTearDown(h.dispose);
      await h.login();

      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      tester.view.physicalSize = const Size(1200, 800);
      await tester.pumpWidget(
        MaterialApp(
          theme: chatstudioTheme(Brightness.light),
          home: ChatShell(controller: h.controller),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shell-persistent-drawer')), findsOneWidget);
      expect(find.byTooltip('对话记录'), findsNothing);

      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('shell-persistent-drawer')), findsNothing);
      expect(find.byTooltip('对话记录'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
