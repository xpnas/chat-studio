import 'package:flutter/foundation.dart';
import '../../data/models.dart';

/// Domain store for conversation list, search, pagination, and categories.
class ConversationListStore extends ChangeNotifier {
  List<Conversation> conversations = [];
  final pinnedConversationIds = <String>{};
  final archivedConversationIds = <String>{};
  final conversationCategories = <String, String>{};
  final conversationCategoryNames = <String>{};
  final conversationCategoryById = <int, ConversationCategory>{};
  bool includeArchivedSessions = false;
  String search = '';
  bool loadingSessions = false;
  bool hasMoreSessions = false;

  bool _disposed = false;

  void notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
