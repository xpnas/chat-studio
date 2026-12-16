import 'package:flutter/foundation.dart';
import '../data/models.dart';

/// Unified active conversation target managed by [ChatShell].
@immutable
sealed class ChatTarget {
  const ChatTarget();
}

/// Active single-agent conversation (or blank new chat when [sessionId] is null).
final class SingleChatTarget extends ChatTarget {
  const SingleChatTarget({this.sessionId});

  final String? sessionId;

  @override
  bool operator ==(Object other) =>
      other is SingleChatTarget && other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(SingleChatTarget, sessionId);
}

/// Active multi-agent group chat room.
final class GroupChatTarget extends ChatTarget {
  const GroupChatTarget(this.room);

  final GroupRoom room;

  @override
  bool operator ==(Object other) =>
      other is GroupChatTarget && other.room.id == room.id;

  @override
  int get hashCode => Object.hash(GroupChatTarget, room.id);
}

/// Active autonomous BOT (Person) main conversation.
final class BotChatTarget extends ChatTarget {
  const BotChatTarget(this.sessionId);

  final String sessionId;

  @override
  bool operator ==(Object other) =>
      other is BotChatTarget && other.sessionId == sessionId;

  @override
  int get hashCode => Object.hash(BotChatTarget, sessionId);
}
