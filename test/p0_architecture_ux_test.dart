import 'package:chatstudio/data/mobile_media.dart';
import 'package:chatstudio/data/person_models.dart';
import 'package:chatstudio/l10n.dart';
import 'package:chatstudio/main.dart';
import 'package:chatstudio/state/group_chat_controller.dart';
import 'package:chatstudio/ui/group_chat_screen.dart';
import 'package:chatstudio/ui/theme.dart';
import 'package:chatstudio/ui/widgets/chat_composer.dart';
import 'package:chatstudio/ui/widgets/chat_reading_view.dart';
import 'package:chatstudio/ui/widgets/composer_context_info.dart';
import 'package:chatstudio/ui/widgets/conversation_drawer.dart';
import 'package:chatstudio/ui/widgets/message_bubble.dart';
import 'package:chatstudio/ui/widgets/text_prompt_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'group_chat_unification_test.dart'
    show FakeGroupTransport, agents, message, room;
import 'person_protocol_test.dart' show personPage;
import 'person_widgets_test.dart' show widgetPerson;
import 'session_tasks_test.dart' show jsonResponse;
import 'support.dart';

class _FakeMediaAccess extends MediaAccess {
  bool started = false;
  bool canceled = false;

  @override
  Future<void> cancelRecording() async {
    canceled = true;
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<List<LocalAttachment>> pick({required bool images}) async => const [];

  @override
  Future<void> startRecording() async {
    started = true;
  }

  @override
  Future<String?> stopRecording() async => null;
}

void main() {
  testWidgets(
    'ChatComposer enum phase cancels recording on pause in English locale',
    (tester) async {
      final h = TestHarness();
      addTearDown(h.dispose);
      h.override = (r) async {
        if (r.url.path == '/api/studio/stt/profile-status') {
          return jsonResponse({
            'configured': true,
            'activeProvider': 'whisper',
          });
        }
        return h.response(r);
      };
      await h.login();
      h.controller.language = 'en';
      h.controller.sttProvider = 'whisper';
      final media = _FakeMediaAccess();
      final input = TextEditingController();
      addTearDown(input.dispose);

      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('en'),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: const [
            AppLocalizations.delegate,
            DefaultMaterialLocalizations.delegate,
            DefaultWidgetsLocalizations.delegate,
          ],
          home: Scaffold(
            body: ChatComposer(
              controller: h.controller,
              input: input,
              media: media,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const Key('voice-button')));
      await tester.pump();
      await tester.pump();
      expect(media.started, isTrue);

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pumpAndSettle();
      expect(media.canceled, isTrue);
      expect(find.byKey(const Key('voice-level')), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ComposerContextInfo does not subscribe to text input and PersonController caches displayRows',
    (tester) async {
      final h = TestHarness();
      // ChatStudioApp disposes h.controller in State.dispose(); do not double-dispose.
      await h.login();
      h.controller.sessionId = 's1';
      final input = TextEditingController();
      addTearDown(input.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ComposerContextInfo(controller: h.controller, input: input),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.descendant(
          of: find.byType(ComposerContextInfo),
          matching: find.byType(ValueListenableBuilder<TextEditingValue>),
        ),
        findsNothing,
      );

      final infoElement =
          tester.element(find.byType(ComposerContextInfo)) as StatefulElement;
      input.text = 'typing without triggering context info rebuild';
      await tester.pump();
      expect(infoElement.dirty, isFalse);

      final bot = widgetPerson(cards: false);
      addTearDown(bot.dispose);
      bot.timeline.applyLatest(
        PersonTimelinePage.fromJson(
          personPage(
            messages: [
              {'id': 1, 'role': 'user', 'content': 'Cached row'},
            ],
          ),
        ),
      );
      final first = bot.displayRows;
      final second = bot.displayRows;
      expect(identical(first, second), isTrue);
      expect(first.length, 1);

      bot.live.apply('message.delta', {
        'session_id': bot.sessionId,
        'run_id': 'r-next',
        'delta': 'streaming',
      });
      final third = bot.displayRows;
      expect(identical(first, third), isFalse);
      expect(third.length, 2);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'GroupChatScreen plain typing does not rebuild MessageBubble while @ opens mentions',
    (tester) async {
      final h = TestHarness();
      // ChatStudioApp disposes h.controller in State.dispose(); do not double-dispose.
      await h.login();
      h.override = (r) async {
        if (r.url.path == '/api/studio/group-chat/rooms/${room.id}') {
          return jsonResponse({
            'room': {'id': room.id, 'name': room.name, 'canMentionAll': true},
            'agents': agents,
            'messages': [message('1', 'a', 'Hello group')],
            'hasMore': false,
          });
        }
        return h.response(r);
      };
      final transport = FakeGroupTransport();
      final group = GroupChatController(
        api: h.controller.api!,
        room: room,
        transport: transport,
      );
      addTearDown(group.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: GroupChatScreen(
            api: h.controller.api!,
            room: room,
            appController: h.controller,
            controller: group,
          ),
        ),
      );
      await tester.pumpAndSettle();
      transport.receive('connected', {});
      await tester.pumpAndSettle();

      // Focus first so typing tests only text-change rebuilds (not initial focus change).
      await tester.tap(find.byKey(const Key('message-input')));
      await tester.pump();
      final bubbleBefore = tester.widget<MessageBubble>(
        find.byType(MessageBubble).first,
      );
      await tester.enterText(
        find.byKey(const Key('message-input')),
        'plain text only',
      );
      await tester.pump();
      final bubbleAfter = tester.widget<MessageBubble>(
        find.byType(MessageBubble).first,
      );
      expect(identical(bubbleBefore, bubbleAfter), isTrue);
      expect(find.text('@all'), findsNothing);

      await tester.enterText(find.byKey(const Key('message-input')), '@');
      await tester.pump();
      expect(find.text('@all'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'showTextPromptDialog manages TextEditingController lifecycle safely on confirm and cancel',
    (tester) async {
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Column(
                children: [
                  TextButton(
                    onPressed: () async {
                      result = await showTextPromptDialog(
                        context,
                        title: '重命名对话',
                        labelText: '对话名称',
                        initialValue: 'old',
                        confirmLabel: '保存',
                      );
                    },
                    child: const Text('Open'),
                  ),
                ],
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'renamed');
      await tester.tap(find.text('保存'));
      await tester.pumpAndSettle();
      expect(result, 'renamed');
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('取消'));
      await tester.pumpAndSettle();
      expect(result, isNull);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'responsiveDrawerWidth caps drawers at 420dp on wide screens and GroupChatScreen uses ErrorNotice',
    (tester) async {
      final h = TestHarness();
      // ChatStudioApp disposes h.controller in State.dispose(); do not double-dispose.
      await h.login();

      tester.view.physicalSize = const Size(900, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: ConversationDrawer(
              controller: h.controller,
              onNewChat: () {},
              onOpenConversation: (_) {},
              onOpenGroup: (_) {},
            ),
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Scaffold.of(context).openDrawer(),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(
        tester
            .getSize(find.byKey(const Key('conversation-history-drawer')))
            .width,
        420,
      );

      h.override = (r) async {
        if (r.url.path == '/api/studio/group-chat/rooms/${room.id}') {
          return http.Response('fail', 500);
        }
        return h.response(r);
      };
      final transport = FakeGroupTransport();
      final group = GroupChatController(
        api: h.controller.api!,
        room: room,
        transport: transport,
      );
      addTearDown(group.dispose);

      await tester.pumpWidget(
        MaterialApp(
          home: GroupChatScreen(
            api: h.controller.api!,
            room: room,
            appController: h.controller,
            controller: group,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(MaterialBanner), findsNothing);
      expect(find.byType(ErrorNotice), findsOneWidget);
      expect(find.text('重试'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ChatReconnectBanner >=48dp, welcome prompt focuses input, and narrow English composer has no overflow',
    (tester) async {
      var reconnected = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ChatReconnectBanner(
              connected: false,
              syncing: false,
              onReconnect: () => reconnected++,
            ),
          ),
        ),
      );
      final bannerFinder = find.byKey(const Key('reconnect-banner'));
      expect(bannerFinder, findsOneWidget);
      expect(tester.getSize(bannerFinder).height, greaterThanOrEqualTo(48));
      await tester.tap(bannerFinder);
      await tester.pump();
      expect(reconnected, 1);

      tester.view.physicalSize = const Size(360, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final h = TestHarness();
      // ChatStudioApp disposes h.controller in State.dispose(); do not double-dispose.
      await h.login();
      h.controller.language = 'en';

      await tester.pumpWidget(
        MediaQuery(
          data: const MediaQueryData(
            size: Size(360, 800),
            textScaler: TextScaler.linear(1.3),
          ),
          child: ChatStudioApp(controller: h.controller, initialize: false),
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);

      await tester.tap(find.byType(ActionChip).first);
      await tester.pumpAndSettle();
      final inputField = tester.widget<TextField>(
        find.byKey(const Key('message-input')),
      );
      expect(inputField.controller!.text, isNotEmpty);
      expect(inputField.focusNode!.hasFocus, isTrue);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'ConversationDrawer filters group rooms locally, shows active filter bar, and auto-paginates',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final h = TestHarness();
      addTearDown(h.dispose);
      var pageCalls = 0;
      h.override = (r) async {
        if (r.url.path == '/api/studio/group-chat/rooms') {
          return jsonResponse({
            'rooms': [
              {'id': 'r1', 'name': 'Alpha Team', 'agents': []},
              {'id': 'r2', 'name': 'Design Guild', 'agents': []},
            ],
          });
        }
        if (r.url.path == '/api/studio/sessions') {
          pageCalls++;
          final offset =
              int.tryParse(r.url.queryParameters['offset'] ?? '0') ?? 0;
          if (offset == 0) {
            return jsonResponse({
              'sessions': [
                for (var i = 0; i < 20; i++)
                  {
                    'id': 's-$i',
                    'title': 'Chat $i',
                    'profile': 'default',
                    'agent': 'ekko-agent',
                    'model': 'model-a',
                    'provider': 'test',
                    'preview': 'Preview $i',
                  },
              ],
              'hasMore': true,
            });
          }
          return jsonResponse({
            'sessions': [
              {
                'id': 's-20',
                'title': 'Chat 20',
                'profile': 'default',
                'agent': 'ekko-agent',
                'model': 'model-a',
                'provider': 'test',
                'preview': 'Preview 20',
              },
            ],
            'hasMore': false,
          });
        }
        return h.response(r);
      };
      await h.login();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            drawer: ConversationDrawer(
              controller: h.controller,
              onNewChat: () {},
              onOpenConversation: (_) {},
              onOpenGroup: (_) {},
            ),
            body: Builder(
              builder: (context) => TextButton(
                onPressed: () => Scaffold.of(context).openDrawer(),
                child: const Text('Open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      // Auto-pagination when scrolling near bottom
      final beforePages = pageCalls;
      await tester.drag(find.byType(ListView).first, const Offset(0, -1500));
      await tester.pumpAndSettle();
      expect(pageCalls, greaterThan(beforePages));
      expect(find.text('Chat 20'), findsOneWidget);

      // Active filter bar & clear button
      await tester.tap(find.byTooltip('筛选历史'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('置顶对话'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active-history-filter')), findsOneWidget);
      await tester.tap(find.byKey(const Key('clear-history-filter')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('active-history-filter')), findsNothing);

      // Group chat local filtering & stable TabBar Y
      final tabTop0 = tester.getRect(find.byType(TabBar)).top;
      await tester.tap(find.text('群聊'));
      await tester.pumpAndSettle();
      expect(tester.getRect(find.byType(TabBar)).top, closeTo(tabTop0, 0.5));
      expect(find.text('Alpha Team'), findsOneWidget);
      expect(find.text('Design Guild'), findsOneWidget);

      await tester.enterText(
        find.byKey(const ValueKey('conversation-search:1')),
        'Design',
      );
      await tester.pump();
      expect(find.text('Alpha Team'), findsNothing);
      expect(find.text('Design Guild'), findsOneWidget);

      await tester.pumpWidget(const SizedBox());
    },
  );
}
