import 'dart:async';
import 'package:flutter/material.dart';
import '../data/models.dart';
import '../data/person_models.dart';
import '../state/app_controller.dart';
import 'chat_target.dart';
import 'group_chat_screen.dart';
import 'home_screen.dart';
import 'person_screens.dart';
import 'widgets/conversation_drawer.dart';

export 'chat_target.dart';

/// Unified authenticated navigation shell coordinating single chat, group chat,
/// and BOT views without accumulating modal route replacement stacks.
class ChatShell extends StatefulWidget {
  const ChatShell({
    super.key,
    required this.controller,
    this.initialTarget = const SingleChatTarget(),
    this.wideBreakpoint = 960,
  });

  final AppController controller;
  final ChatTarget initialTarget;
  final double wideBreakpoint;

  @override
  State<ChatShell> createState() => ChatShellState();
}

class ChatShellState extends State<ChatShell> {
  late ChatTarget _target = widget.initialTarget;
  Object? _api;
  String _profile = '';

  AppController get c => widget.controller;
  ChatTarget get target => _target;

  @override
  void initState() {
    super.initState();
    _api = c.api;
    _profile = c.profile;
    c.authStore.addListener(_authChanged);
    c.addListener(_controllerChanged);
  }

  @override
  void didUpdateWidget(covariant ChatShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.authStore.removeListener(_authChanged);
      oldWidget.controller.removeListener(_controllerChanged);
      _api = c.api;
      _profile = c.profile;
      c.authStore.addListener(_authChanged);
      c.addListener(_controllerChanged);
    }
  }

  void _authChanged() {
    if (!mounted) return;
    if (_api != c.api || _profile != c.profile) {
      _api = c.api;
      _profile = c.profile;
      if (_target is! SingleChatTarget) {
        setState(() => _target = const SingleChatTarget());
      }
    }
  }

  void _controllerChanged() {
    final person = c.personToOpen;
    if (person == null) return;
    c.personToOpen = null;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) selectTarget(BotChatTarget(person));
    });
  }

  /// Switches the active workspace pane to [next] without pushing routes.
  void selectTarget(ChatTarget next) {
    if (!mounted || _target == next) return;
    setState(() => _target = next);
  }

  void _openConversationFromSidebar(Conversation conversation) {
    if (isPersonMain(conversation.id) && AppController.botsEnabled) {
      selectTarget(BotChatTarget(conversation.id));
      return;
    }
    unawaited(c.openConversation(conversation));
    selectTarget(SingleChatTarget(sessionId: conversation.id));
  }

  @override
  void dispose() {
    c.authStore.removeListener(_authChanged);
    c.removeListener(_controllerChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= widget.wideBreakpoint;
    final showDrawerButton = !wide;
    final active = _target;
    final Widget pane = switch (active) {
      GroupChatTarget(:final room) when c.api != null => GroupChatScreen(
        key: ValueKey('shell-group:${room.id}'),
        api: c.api!,
        room: room,
        appController: c,
        onSelectTarget: selectTarget,
        showDrawerButton: showDrawerButton,
      ),
      BotChatTarget(:final sessionId) when AppController.botsEnabled =>
        PersonScreen(
          key: ValueKey('shell-bot:$sessionId'),
          app: c,
          sessionId: sessionId,
          onSelectTarget: selectTarget,
          showDrawerButton: showDrawerButton,
        ),
      _ => HomeScreen(
        key: const ValueKey('shell-single'),
        controller: c,
        onSelectTarget: selectTarget,
        showDrawerButton: showDrawerButton,
      ),
    };

    if (!wide) return pane;

    return Row(
      children: [
        SizedBox(
          width: 320,
          child: ConversationDrawer(
            key: const Key('shell-persistent-drawer'),
            controller: c,
            embedded: true,
            initialTab: switch (active) {
              GroupChatTarget() => 1,
              BotChatTarget() => 2,
              _ => 0,
            },
            selectedBotSessionId: active is BotChatTarget
                ? active.sessionId
                : null,
            onNewChat: () {
              c.newChat();
              selectTarget(const SingleChatTarget());
            },
            onOpenConversation: _openConversationFromSidebar,
            onOpenGroup: (room) => selectTarget(GroupChatTarget(room)),
          ),
        ),
        const VerticalDivider(width: 1),
        Expanded(child: pane),
      ],
    );
  }
}
