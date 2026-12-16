import '../models.dart';
import '../studio_http_client.dart';
import '../task_plan.dart';

/// Auth, profile, session listing/categories, and single-chat message endpoints.
mixin SessionApiMixin on StudioApiHost {
  Future<Map<String, dynamic>> login(String username, String password) =>
      request(
        '/api/auth/login',
        method: 'POST',
        public: true,
        body: {'username': username.trim(), 'password': password},
      );

  Future<Account> me() async =>
      Account.fromJson(asMap((await request('/api/auth/me'))['user']));

  Future<List<String>> profiles() async =>
      asList((await request('/api/app/profiles'))['profiles'])
          .map((p) => p is String ? p : text(asMap(p)['name']))
          .where((p) => p.isNotEmpty)
          .toList();

  Future<Map<String, dynamic>> models() =>
      request('/api/hermes/available-models', query: {'profile': profile});

  Future<Conversation> sessionMetadata(String id) async {
    final response = await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}',
    );
    final session = asMap(response['session']);
    if (session['id'] != id) {
      throw const FormatException('Invalid session metadata');
    }
    return Conversation.fromJson(session);
  }

  Future<Map<String, dynamic>> sessions({
    int offset = 0,
    String search = '',
    bool includeArchived = false,
  }) => search.isNotEmpty
      ? request(
          '/api/studio/search/sessions',
          query: {
            'profile': profile,
            'q': search,
            'limit': '100',
            if (includeArchived) 'includeArchived': 'true',
          },
        )
      : request(
          '/api/studio/sessions',
          query: {
            'profile': profile,
            'offset': '$offset',
            'limit': '40',
            if (includeArchived) 'includeArchived': 'true',
          },
        );

  Future<List<ConversationCategory>> conversationCategories() async {
    final data = await request('/api/studio/session-categories');
    return asList(data['categories'])
        .map((item) => ConversationCategory.fromJson(asMap(item)))
        .where((category) => category.id > 0 && category.name.isNotEmpty)
        .toList();
  }

  Future<ConversationCategory> createConversationCategory(String name) async {
    final data = await request(
      '/api/studio/session-categories',
      method: 'POST',
      body: {'name': name},
    );
    return ConversationCategory.fromJson(asMap(data['category']));
  }

  Future<void> deleteConversationCategory(int id) async {
    await request(
      '/api/studio/session-categories/${Uri.encodeComponent('$id')}',
      method: 'DELETE',
    );
  }

  Future<void> setConversationPinned(String id, bool value) async {
    // The current Studio API uses one /pin endpoint for both operations and
    // requires an actual JSON boolean in the request body.
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/pin',
      method: 'POST',
      body: {'is_pinned': value},
    );
  }

  Future<void> setConversationArchived(String id, bool value) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/${value ? 'archive' : 'unarchive'}',
      method: 'POST',
    );
  }

  Future<void> setConversationCategory(String id, int? categoryId) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/category',
      method: 'POST',
      body: {'categoryId': categoryId},
    );
  }

  Future<int> contextLength({String? provider, String? model}) async {
    final data = await request(
      '/api/studio/sessions/context-length',
      query: {
        'profile': profile,
        if (provider != null && provider.isNotEmpty) 'provider': provider,
        if (model != null && model.isNotEmpty) 'model': model,
      },
    );
    final value = integer(data['context_length']);
    if (value <= 0) throw const ApiException('无效的上下文上限');
    return value;
  }

  Future<MessagePage> messages(String id, {int offset = 0}) async {
    final data = await request(
      '/api/studio/sessions/conversations/${Uri.encodeComponent(id)}/messages/paginated',
      query: {'profile': profile, 'offset': '$offset', 'limit': '60'},
    );
    final rows = asList(data['messages']);
    return MessagePage(
      rows.map((m) => ChatMessage.fromJson(asMap(m))).toList(),
      integer(data['offset']) + rows.length,
      integer(data['total']),
      flag(data['hasMore']),
      taskPlans: TaskPlan.parseList(data['taskPlans'], sessionId: id),
      authoritativeTotal: data['messages'] is List && data['total'] is num,
    );
  }

  Future<void> rename(String id, String title) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/rename',
      method: 'POST',
      body: {'title': title},
    );
  }

  Future<void> delete(String id) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}',
      method: 'DELETE',
    );
  }

  Future<void> setReasoningEffort(String id, String effort) async {
    if (!reasoningEffortLabels.containsKey(effort)) {
      throw const ApiException('无效的思考深度');
    }
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/reasoning-effort',
      method: 'POST',
      body: {'reasoningEffort': effort},
    );
  }

  Future<void> setModel(String id, ModelChoice model) async {
    await request(
      '/api/studio/sessions/${Uri.encodeComponent(id)}/model',
      method: 'POST',
      body: {
        'model': model.id,
        if (!model.native) 'provider': model.provider,
        if (model.apiMode.isNotEmpty) 'api_mode': model.apiMode,
      },
    );
  }

  Future<void> changePassword(String current, String replacement) async {
    await request(
      '/api/auth/change-password',
      method: 'POST',
      body: {'currentPassword': current, 'newPassword': replacement},
    );
  }

  Future<void> changeUsername(String password, String username) async {
    await request(
      '/api/auth/change-username',
      method: 'POST',
      body: {'currentPassword': password, 'newUsername': username},
    );
  }
}
