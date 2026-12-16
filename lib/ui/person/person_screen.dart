import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../data/person_models.dart';
import '../../l10n.dart';
import '../../state/app_controller.dart';
import '../../state/person_controller.dart';
import '../chat_target.dart';
import '../group_chat_screen.dart';
import '../theme.dart';
import '../widgets/chat_composer.dart';
import '../widgets/chat_history_list.dart';
import '../widgets/chat_reading_view.dart';
import '../widgets/chat_swipe_region.dart';
import '../widgets/conversation_drawer.dart';
import '../widgets/message_bubble.dart';
import 'person_activity_drawer.dart';
import 'person_flow_form.dart';
import 'person_flow_screen.dart';
import 'person_shared.dart';

class PersonScreen extends StatefulWidget {
  const PersonScreen({
    super.key,
    required this.app,
    required this.sessionId,
    this.controller,
    this.onSelectTarget,
    this.showDrawerButton = true,
  });
  final AppController app;
  final String sessionId;
  final PersonController? controller;
  final ValueChanged<ChatTarget>? onSelectTarget;
  final bool showDrawerButton;
  @override
  State<PersonScreen> createState() => _PersonScreenState();
}

class _PersonScreenState extends State<PersonScreen>
    with WidgetsBindingObserver, ChatReadingState<PersonScreen> {
  PersonController? c;
  String? error;
  final input = TextEditingController();
  final _scaffold = GlobalKey<ScaffoldState>();
  final _historyViewport = GlobalKey();
  final _messageKeys = <String, GlobalKey>{};
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.app.addListener(scopeChanged);
    unawaited(start());
  }

  Future<void> start() async {
    try {
      final controller =
          widget.controller ??
          await widget.app.personController(widget.sessionId);
      if (!mounted) return;
      c = controller;
      initReading(restoreInitial: true);
      input.text = controller.draft.text;
      controller.addListener(changed);
      if (!controller.transport.isStarted) controller.onForeground();
      changed();
    } catch (e) {
      if (mounted) setState(() => error = '$e');
    }
  }

  void scopeChanged() {
    final controller = c;
    if (controller == null ||
        controller.valid ||
        widget.onSelectTarget != null) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route != null) Navigator.of(context).removeRoute(route);
    });
  }

  @override
  ChatReadingSnapshot get readingSnapshot => ChatReadingSnapshot(
    id: c!.sessionId,
    draft: c!.draft,
    messageCount: c!.timeline.items.length + c!.live.messages.length,
    liveRevision: c!.live.liveRevision,
    readingOlder: c!.timeline.readingOlder,
    hasNewer: c!.timeline.hasNewer,
    // The BOT projection keeps old pages in a separate bounded window. Do not
    // replace that window from an automatic latest-edge prefetch.
    canLoadEarlier:
        c!.connected &&
        !c!.syncing &&
        !c!.loadingOlder &&
        c!.error == null &&
        c!.timeline.hasMore &&
        readingScroll.hasClients &&
        readingScroll.offset > 120,
  );
  @override
  bool get readingRouteVisible =>
      ModalRoute.of(context)?.isCurrent == true &&
      _scaffold.currentState?.isDrawerOpen != true &&
      _scaffold.currentState?.isEndDrawerOpen != true;
  @override
  bool get readingHintSeen => widget.app.readingHintSeen;
  @override
  Future<void> markReadingHintSeen() => widget.app.markReadingHintSeen();
  @override
  void beginHistoryReading() => c!.timeline.beginReading();
  @override
  Future<void> showLatestHistory() async {
    c!.showLatest();
  }

  @override
  Future<void> loadEarlierHistory() => c!.loadOlder();

  void changed() {
    if (!mounted) return;
    setState(() {});
    readingChanged();
  }

  @override
  Future<void> confirmLatestVisible() async {
    final controller = c!;
    int? visibleCursor;
    final viewport = _historyViewport.currentContext?.findRenderObject();
    if (viewport is RenderBox && viewport.hasSize) {
      final bounds = viewport.localToGlobal(Offset.zero) & viewport.size;
      String? anchor;
      for (final item in controller.timeline.items) {
        final box = _messageKeys[item.key]?.currentContext?.findRenderObject();
        if (box is! RenderBox ||
            !box.hasSize ||
            !(box.localToGlobal(Offset.zero) & box.size).overlaps(bounds)) {
          continue;
        }
        anchor ??= item.key;
        if (item.kind != 'message' ||
            controller.timeline.messages[item.id]?.role != 'assistant') {
          continue;
        }
        final id = int.tryParse(item.id);
        if (id != null && (visibleCursor == null || id > visibleCursor)) {
          visibleCursor = id;
        }
      }
      controller.timeline.anchorKey = anchor ?? controller.timeline.anchorKey;
    }
    await controller.confirmVisibleRead(
      latest: true,
      routeVisible: readingRouteVisible,
      visibleMessageId: visibleCursor,
    );
  }

  Widget _swipeReading(Widget child) => ChatSwipeRegion(
    onSwipe: (right) {
      FocusManager.instance.primaryFocus?.unfocus();
      if (right) {
        if (widget.showDrawerButton) _scaffold.currentState?.openDrawer();
      } else {
        _scaffold.currentState?.openEndDrawer();
      }
    },
    child: child,
  );

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) c?.onForeground();
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      c?.onBackground();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.app.removeListener(scopeChanged);
    c?.draft.text = input.text;
    c?.removeListener(changed);
    c?.onBackground();
    input.dispose();
    disposeReading();
    super.dispose();
  }

  void openConversation(Conversation conversation) {
    if (isPersonMain(conversation.id)) {
      if (conversation.id == widget.sessionId) return;
      if (widget.onSelectTarget != null) {
        widget.onSelectTarget!(BotChatTarget(conversation.id));
        return;
      }
      Navigator.of(context).pushReplacement(
        MaterialPageRoute<void>(
          builder: (_) =>
              PersonScreen(app: widget.app, sessionId: conversation.id),
        ),
      );
      return;
    }
    unawaited(widget.app.openConversation(conversation));
    if (widget.onSelectTarget != null) {
      widget.onSelectTarget!(SingleChatTarget(sessionId: conversation.id));
      return;
    }
    Navigator.of(context).pop();
  }

  Future<void> details(PersonFlow flow) async {
    final controller = c;
    if (controller == null) return;
    await Navigator.push<void>(
      context,
      MaterialPageRoute(
        builder: (_) => PersonFlowScreen(person: controller, flow: flow),
      ),
    );
    if (mounted) controller.scheduleRefresh();
  }

  @override
  Widget build(BuildContext context) {
    final controller = c;
    if (controller == null) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('BOT 对话'))),
        body: Center(
          child: error == null
              ? const CircularProgressIndicator()
              : Text(error!),
        ),
      );
    }
    final live = controller.live, history = controller.timeline;
    final rows = controller.displayRows;
    _messageKeys.clear();
    for (final row in rows) {
      final anchor = readingAnchors.keys.putIfAbsent(
        row.key,
        () => GlobalKey(),
      );
      for (final sourceKey in row.sourceKeys) {
        _messageKeys[sourceKey] = anchor;
      }
    }
    final retained = rows.map((row) => row.key).toSet();
    readingAnchors.prune(retained);
    final indices = {
      for (var i = 0; i < rows.length; i++)
        ValueKey(rows[i].key): rows.length - i - 1,
    };
    return Scaffold(
      key: _scaffold,
      drawerEnableOpenDragGesture: false,
      endDrawerEnableOpenDragGesture: false,
      onDrawerChanged: (open) {
        if (!open) scheduleReadReceipt();
      },
      onEndDrawerChanged: (open) {
        if (!open) scheduleReadReceipt();
      },
      endDrawer: PersonActivityDrawer(
        person: controller,
        onOpenFlow: (flow) {
          Navigator.pop(context);
          details(flow);
        },
      ),
      drawer: widget.showDrawerButton && widget.app.authenticated
          ? ConversationDrawer(
              controller: widget.app,
              initialTab: 2,
              selectedBotSessionId: widget.sessionId,
              onNewChat: () {
                widget.app.newChat();
                if (widget.onSelectTarget != null) {
                  widget.onSelectTarget!(const SingleChatTarget());
                } else {
                  Navigator.of(context).pop();
                }
              },
              onOpenConversation: openConversation,
              onOpenGroup: (room) {
                if (widget.onSelectTarget != null) {
                  widget.onSelectTarget!(GroupChatTarget(room));
                  return;
                }
                final api = widget.app.api;
                if (api == null) return;
                Navigator.of(context).pushReplacement(
                  MaterialPageRoute<void>(
                    builder: (_) => GroupChatScreen(
                      api: api,
                      room: room,
                      appController: widget.app,
                    ),
                  ),
                );
              },
            )
          : null,
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: widget.showDrawerButton
            ? IconButton(
                tooltip: context.tr('BOT 对话'),
                icon: const Icon(Icons.menu_rounded),
                onPressed: () => _scaffold.currentState?.openDrawer(),
              )
            : null,
        titleSpacing: widget.showDrawerButton ? 0 : null,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(2),
          child: ChatConnectionLine(
            connected: controller.connected,
            syncing: controller.syncing,
            onReconnect: controller.reconnect,
          ),
        ),
        title: Row(
          children: [
            Icon(
              Icons.smart_toy_outlined,
              size: 22,
              color: Theme.of(context).colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    controller.snapshot?.session.title ?? context.tr('BOT 对话'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  Text(
                    '${context.tr(controller.working ? '主会话运行中' : '主会话空闲')} · ${context.l10n.format('后台任务 {0}', {'0': controller.backgroundPending})}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 11,
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            tooltip: context.tr('活动协作'),
            onPressed: () => _scaffold.currentState?.openEndDrawer(),
            icon: const Icon(Icons.groups_outlined),
          ),
          IconButton(
            tooltip: context.tr('刷新'),
            onPressed: () {
              controller.scheduleRefresh();
              controller.sync.refresh();
            },
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: context.tr('发起协作'),
            onPressed:
                controller.snapshot == null ||
                    controller.operation.pending ||
                    controller.operation.uncertain
                ? null
                : () => Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) => PersonFlowForm(person: controller),
                    ),
                  ),
            icon: const Icon(Icons.route_outlined),
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: ChatBody(
        notices: [
          ChatReconnectBanner(
            connected: controller.connected,
            syncing: controller.syncing,
            onReconnect: controller.reconnect,
          ),
          if (controller.snapshot != null && !controller.configurationReady)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                context.tr('请先在 Studio 配置 BOT 模型和执行 Agent'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ),
          if (controller.snapshot != null && controller.resourceAllowed != true)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Text(
                context.tr('BOT 执行资源不可用，请在 Studio 核对访问权限'),
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          if (error ?? controller.error case final String message)
            ErrorNotice(
              message: context.tr(message),
              onDismiss: () {
                if (error != null) {
                  setState(() => error = null);
                } else {
                  controller.error = null;
                  controller.changed();
                }
              },
            ),
          PersonOperationNotice(person: controller),
        ],
        child: ChatComposer(
          controller: widget.app,
          person: controller,
          input: input,
          collapsed: composerCollapsed,
          onExpand: expandReadingComposer,
          readingProgress: readingProgress,
          layoutBuilder: (editor, handle, stop) => readingLayout(
            history: Stack(
              children: [
                ChatHistoryList(
                  listKey: _historyViewport,
                  controller: readingScroll,
                  itemCount: rows.length + (history.hasMore ? 1 : 0),
                  findChildIndexCallback: (key) => indices[key],
                  itemBuilder: (context, index) {
                    if (index == rows.length) {
                      return Center(
                        child: TextButton(
                          onPressed: controller.loadingOlder
                              ? null
                              : controller.loadOlder,
                          child: Text(context.tr('加载更早消息')),
                        ),
                      );
                    }
                    final row = rows[rows.length - index - 1];
                    final anchor = readingAnchors.keys[row.key];
                    return Container(
                      key: ValueKey(row.key),
                      child: row.flow != null
                          ? PersonFlowCard(
                              key: anchor,
                              flow: row.flow!,
                              onOpen: () => details(row.flow!),
                            )
                          : MessageBubble(
                              key: anchor,
                              message: row.message!,
                              controller: controller,
                              anchorKey: (block) =>
                                  readingAnchors.keyFor('${row.key}:$block'),
                            ),
                    );
                  },
                ),
                if (rows.isEmpty && !controller.syncing && !history.hasMore)
                  Center(
                    child: Text(
                      context.tr('开始 BOT 对话'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
              ],
            ),
            editor: editor,
            handle: handle,
            stop: stop,
            wrapReading: _swipeReading,
            footer: [
              ChatSpeechStatus(speech: controller.speech),
              if (live.interaction != null ||
                  controller.interactions.isNotEmpty)
                ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(context).height * .48,
                  ),
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      if (live.interaction != null)
                        PersonQuestion(
                          key: ValueKey(controller.liveInteractionKey),
                          event: live.interaction!,
                          enabled:
                              controller.connected &&
                              !live.interactionSubmitting,
                          submitting: live.interactionSubmitting,
                          onAnswer: controller.answerLive,
                        ),
                      for (final interaction in controller.interactions.where(
                        (i) => i.key != controller.liveInteractionKey,
                      ))
                        PersonQuestion(
                          key: ValueKey(interaction.key),
                          event: interaction.event,
                          enabled: !controller.answering.contains(
                            interaction.key,
                          ),
                          submitting: controller.answering.contains(
                            interaction.key,
                          ),
                          onAnswer: (answer) =>
                              controller.answer(interaction, answer),
                        ),
                    ],
                  ),
                ),
              ChatActivityStatus(
                working: controller.working,
                activity: live.activity,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
