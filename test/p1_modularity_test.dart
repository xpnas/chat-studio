import 'dart:convert';
import 'package:chatstudio/data/mobile_media.dart';
import 'package:chatstudio/data/models.dart';
import 'package:chatstudio/state/conversation_state.dart';
import 'package:chatstudio/state/group_chat_controller.dart';
import 'package:chatstudio/ui/management_screen.dart';
import 'package:chatstudio/ui/theme.dart';
import 'package:chatstudio/ui/widgets/chat_composer.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'person_widgets_test.dart' show widgetPerson;
import 'support.dart';

class _FakeMedia extends MediaAccess {
  _FakeMedia({this.picked = const []});
  List<LocalAttachment> picked;
  bool canceled = false;
  bool disposed = false;

  @override
  Future<List<LocalAttachment>> pick({required bool images}) async => picked;

  @override
  Future<void> startRecording() async {}

  @override
  Future<String?> stopRecording() async => null;

  @override
  Future<void> cancelRecording() async {
    canceled = true;
  }

  @override
  Future<void> dispose() async {
    disposed = true;
  }
}

class _CustomAdapter extends ComposerAdapter {
  _CustomAdapter({required this.draft});
  @override
  final ConversationDraft draft;
  String? lastSentText;
  bool stopped = false;

  @override
  bool get working => false;
  @override
  bool get connected => true;
  @override
  bool get hasPendingInteraction => false;
  @override
  bool get canStop => true;
  @override
  bool get canCompose => true;
  @override
  bool canSubmit(String inputText) => inputText.trim().isNotEmpty;
  @override
  get api => null;
  @override
  String inputHint(BuildContext context) => 'Custom Hint';
  @override
  Future<bool> send(
    String text, {
    required List<Map<String, dynamic>> attachments,
  }) async {
    lastSentText = text;
    return true;
  }

  @override
  void stop(String? expectedSession) {
    stopped = true;
  }
}

http.Response _json(Object data, [int status = 200]) => http.Response(
  jsonEncode(data),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  testWidgets(
    'ManagementScreen lazy-loads per tab and caches previously loaded tabs',
    (tester) async {
      final h = TestHarness();
      addTearDown(h.dispose);
      await h.login();
      h.requests.clear();
      h.override = (r) async {
        if (r.url.path == '/api/hermes/config') {
          return _json({
            'agent': {'max_turns': 40},
          });
        }
        if (r.url.path == '/api/coding-agents') {
          return _json({
            'tools': [
              {
                'id': 'codex',
                'installed': true,
                'version': '1.0',
                'source': 'user-cli',
              },
            ],
          });
        }
        if (r.url.path == '/api/agents/availability') {
          return _json({
            'agents': [
              {'id': 'ekko-agent', 'installed': true, 'source': 'built-in'},
            ],
          });
        }
        if (r.url.path == '/api/studio/logs') {
          return _json({
            'files': [
              {'name': 'server.log'},
            ],
          });
        }
        if (r.url.path.startsWith('/api/studio/logs/')) {
          return _json({
            'entries': [
              {'level': 'INFO', 'message': 'ok', 'timestamp': '2026-12-16'},
            ],
          });
        }
        return h.response(r);
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: chatstudioTheme(Brightness.light),
          home: ManagementScreen(controller: h.controller),
        ),
      );
      await tester.pumpAndSettle();

      // Initial Tab 0 only fetches agent/runtime endpoints, not diagnostics/settings.
      final initialPaths = h.requests.map((r) => r.url.path).toSet();
      expect(initialPaths, contains('/api/coding-agents'));
      expect(initialPaths, contains('/api/agents/availability'));
      expect(initialPaths, isNot(contains('/api/studio/logs')));
      expect(initialPaths, isNot(contains('/api/hermes/config')));

      h.requests.clear();
      await tester.tap(find.text('诊断'));
      await tester.pumpAndSettle();
      final diagPaths = h.requests.map((r) => r.url.path).toSet();
      expect(diagPaths, contains('/api/studio/logs'));
      expect(diagPaths, isNot(contains('/api/hermes/config')));

      h.requests.clear();
      await tester.tap(find.text('设置'));
      await tester.pumpAndSettle();
      final settingsPaths = h.requests.map((r) => r.url.path).toSet();
      expect(settingsPaths, contains('/api/hermes/config'));

      // Switching back to a loaded tab reuses cached data without extra requests.
      h.requests.clear();
      await tester.tap(find.text('Agent'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('诊断'));
      await tester.pumpAndSettle();
      expect(h.requests, isEmpty);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ComposerAdapter distinguishes single, group, and BOT modes and custom adapter works',
    (tester) async {
      final h = TestHarness();
      addTearDown(h.dispose);
      await h.login();

      final room = GroupRoom.fromJson({
        'id': 'room-1',
        'name': 'Test Room',
        'agents': const [],
        'session': const {'id': 'gs-1'},
      });
      final group = GroupChatController(api: h.controller.api!, room: room);
      addTearDown(group.dispose);

      final person = widgetPerson();
      addTearDown(person.dispose);

      final singleAdapter = SingleChatComposerAdapter(h.controller);
      final groupAdapter = GroupChatComposerAdapter(group, app: h.controller);
      final personAdapter = PersonChatComposerAdapter(
        person,
        app: h.controller,
      );

      expect(singleAdapter.isOrdinary, isTrue);
      expect(singleAdapter.supportsSlashCommands, isTrue);
      expect(singleAdapter.supportsReasoning, isTrue);
      expect(singleAdapter.supportsVoiceInput, isTrue);
      expect(singleAdapter.supportsModelSelection, isTrue);

      expect(groupAdapter.isOrdinary, isFalse);
      expect(groupAdapter.supportsSlashCommands, isFalse);
      expect(groupAdapter.supportsReasoning, isFalse);
      expect(groupAdapter.supportsVoiceInput, isTrue);
      expect(groupAdapter.supportsModelSelection, isFalse);
      expect(groupAdapter.showSpacerInToolbar, isTrue);
      expect(groupAdapter.groupRoomId, 'room-1');

      expect(personAdapter.isOrdinary, isFalse);
      expect(personAdapter.supportsSlashCommands, isFalse);
      expect(personAdapter.supportsReasoning, isFalse);
      expect(personAdapter.supportsVoiceInput, isFalse);
      expect(personAdapter.supportsModelSelection, isTrue);

      final draft = ConversationDraft();
      final customAdapter = _CustomAdapter(draft: draft);
      final input = TextEditingController();
      addTearDown(input.dispose);

      await tester.pumpWidget(
        MaterialApp(
          theme: chatstudioTheme(Brightness.light),
          home: Scaffold(
            body: ChatComposer(
              controller: h.controller,
              input: input,
              adapter: customAdapter,
            ),
          ),
        ),
      );
      expect(find.text('Custom Hint'), findsOneWidget);
      expect(find.byKey(const Key('voice-button')), findsNothing);
      expect(find.byKey(const Key('reasoning-button')), findsNothing);
      expect(find.byKey(const Key('model-button')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('message-input')),
        'hello adapter',
      );
      await tester.pump();
      await tester.tap(find.byKey(const Key('send-button')));
      await tester.pump();
      expect(customAdapter.lastSentText, 'hello adapter');

      await tester.pumpWidget(const SizedBox());
    },
  );

  test(
    'ComposerMediaController validates attachment limits and handles abort',
    () async {
      final media = _FakeMedia(
        picked: const [
          LocalAttachment(
            name: 'huge.bin',
            path: '/tmp/huge.bin',
            mimeType: 'application/octet-stream',
            size: LocalAttachment.maxBytes + 1,
          ),
        ],
      );
      final controller = ComposerMediaController(media: media);
      addTearDown(controller.dispose);
      final draft = ConversationDraft();

      final phases = <ComposerPhase>[];
      controller.addListener(() => phases.add(controller.phase));

      await controller.pickAttachments(
        chooseSource: () async => false,
        draft: draft,
        attachmentLimitError: 'too large',
      );
      expect(phases, contains(ComposerPhase.picking));
      expect(controller.phase, ComposerPhase.idle);
      expect(controller.inlineError, contains('too large'));
      expect(draft.files, isEmpty);

      await controller.startVoice(
        prepareCapability: () async {},
        getSttProvider: () => 'openai',
        getVoiceHint: () => 'hint',
        onMaxDurationReached: () {},
      );
      expect(controller.phase, ComposerPhase.recording);

      controller.abort();
      await Future<void>.delayed(Duration.zero);
      expect(media.canceled, isTrue);
      expect(controller.phase, ComposerPhase.idle);
    },
  );
}
