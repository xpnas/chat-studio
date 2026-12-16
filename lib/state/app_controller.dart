import '../data/server_workspace.dart';
import '../data/agent_catalog.dart';
import '../data/native_models.dart';
import '../data/studio_protocol.dart';
import 'dart:async';
import 'dart:io';
import 'package:path_provider/path_provider.dart';
import '../data/person_models.dart';
import '../data/mobile_features.dart';
import '../data/person_history_cache.dart';
import 'person_controller.dart';
import 'message_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';
import '../core/server_address.dart';
import '../data/app_storage.dart';
import '../data/chat_transport.dart';
import '../data/session_sync_transport.dart';
import '../data/models.dart';
import '../data/slash_commands.dart';
import '../data/queued_message.dart';
import '../data/speech_playback.dart';
import '../data/audio_transcription.dart';
import '../data/studio_api.dart';
import 'chat_timeline.dart';
import 'conversation_state.dart';
import 'session_sync_controller.dart';
import 'stores/active_chat_store.dart';
import 'stores/agent_catalog_store.dart';
import 'stores/auth_session_store.dart';
import 'stores/conversation_list_store.dart';
import 'stores/workspace_store.dart';

typedef ApiFactory = StudioApi Function(ServerAddress address);

class AppController extends ChangeNotifier implements MessageController {
  static const botsEnabled = MobileFeatures.bots;
  @override
  bool get messageScopeValid => !_disposed && authenticated;
  @override
  String get messageAgentId => current?.agent ?? engine;
  @override
  String? get messageSenderName => null;
  String? personToOpen;
  final _personControllers = <String, PersonController>{};
  final _personRequests = <String, Future<PersonController>>{};
  Future<PersonController> personController(String id) => _personRequests
      .putIfAbsent(id, () async {
        if (!authenticated || api == null || !isPersonMain(id)) {
          throw const ApiException('BOT 不可用');
        }
        final server = api!.address.value,
            token = api!.token,
            owner = account!.id;
        bool valid() =>
            !_disposed &&
            api?.address.value == server &&
            api?.token == token &&
            account?.id == owner;
        final root = await getApplicationSupportDirectory();
        if (!valid()) throw const ApiException('账号已变化');
        final existing = _personControllers[id];
        if (existing != null) return existing;
        final client = StudioApi(api!.address)
          ..token = token
          ..profile = profile;
        client.onUnauthorized = () {
          if (valid()) unawaited(logout(expired: true));
        };
        final controller = PersonController(
          api: client,
          account: owner,
          sessionId: id,
          cache: PersonHistoryCache(
            Directory('${root.path}/bot-history'),
            server,
            '$owner',
            id,
          ),
          identityValid: valid,
        );
        _personControllers[id] = controller;
        await controller.initialize();
        return controller;
      })
      .whenComplete(() => _personRequests.remove(id));
  void _disposePersons() {
    personToOpen = null;
    _personRequests.clear();
    for (final controller in _personControllers.values) {
      controller.dispose();
    }
    _personControllers.clear();
  }

  AppController({
    required this.storage,
    ChatTransport? transport,
    SessionSyncTransport? sessionSyncTransport,
    ApiFactory? apiFactory,
    SpeechPlayback? speech,
    AudioTranscription? transcription,
  }) : transcription = transcription ?? AudioTranscription(),
       speech = speech ?? SpeechPlayback(),
       transport = transport ?? SocketChatTransport(),
       sessionSync = SessionSyncController(
         sessionSyncTransport ?? SocketSessionSyncTransport(),
       ),
       _apiFactory = apiFactory ?? ((address) => StudioApi(address)) {
    sessionSync.addListener(_onSessionSyncChanged);
    sessionSync.onRemoval = _queueRemoteRemoval;
  }
  final authStore = AuthSessionStore();
  final catalogStore = AgentCatalogStore();
  final conversationsStore = ConversationListStore();
  final workspaceStore = WorkspaceStore();
  final activeChatStore = ActiveChatStore();
  final SessionSyncController sessionSync;
  @override
  final SpeechPlayback speech;
  final AudioTranscription transcription;
  StudioApi createAccountClient() {
    final current = api;
    if (!authenticated || current == null) throw const ApiException('账号已变化');
    return _apiFactory(current.address)
      ..token = current.token
      ..profile = current.profile;
  }

  bool foreground = true;
  void onBackground() {
    foreground = false;
    sessionSync.disconnect();
    transcription.cancel();
    unawaited(speech.stop());
  }

  @override
  String audioAttachmentId(MessageAttachment file) =>
      'audio:$profile:$sessionId:${file.path}';
  @override
  void playAudioAttachment(MessageAttachment file) {
    if (!authenticated || api == null || !foreground || !file.isAudio) return;
    final id = audioAttachmentId(file);
    if (speech.activeId == id) {
      unawaited(speech.stop());
      return;
    }
    unawaited(speech.playAttachment(api!, id, file));
  }

  final AppStorage storage;
  final ChatTransport transport;
  final ApiFactory _apiFactory;
  @override
  StudioApi? api;
  ConversationState _view = ConversationState('default');
  final _states = <String, ConversationState>{};
  final _profileDrafts = <String, ConversationState>{};
  final _recoveredDrafts = <(String, String), RecoveredConversationDraft>{};
  final _invalidatedSessions = <String>{};
  final _verifiedMetadata = <String, (int, Conversation)>{};
  final _pendingRemovals = <String>{};
  final _verifyingSessions = <String>{};
  Timer? _removalTimer;
  List<RecoveredConversationDraft> get recoverableDrafts => authenticated
      ? _recoveredDrafts.entries
            .where((entry) => entry.key.$1 == _choiceScope)
            .map((entry) => entry.value)
            .toList()
      : const [];
  void _queueRemoteRemoval(String id) {
    if (!authenticated || api == null || id.length > 512) return;
    _pendingRemovals.add(id);
    if (_removalTimer?.isActive == true) return;
    final epoch = _epoch, activeProfile = profile;
    _removalTimer = Timer(const Duration(milliseconds: 150), () async {
      final ids = _pendingRemovals.toList();
      _pendingRemovals.clear();
      if (!_valid(epoch) || profile != activeProfile) return;
      await Future.wait([
        refreshSessions(),
        for (final id in ids.where(
          (id) =>
              _findState(id) != null ||
              conversations.any(
                (conversation) =>
                    conversation.id == id &&
                    conversation.profile == activeProfile,
              ),
        ))
          verifyRemoteSession(id),
      ]);
    });
  }

  Future<void> verifyRemoteSession(String id) async {
    final client = api;
    if (client == null || !authenticated || !_verifyingSessions.add(id)) return;
    final epoch = _epoch, activeProfile = profile;
    try {
      final metadata = await client.sessionMetadata(id);
      if (!_valid(epoch) || client != api || profile != activeProfile) return;
      if (metadata.profile != activeProfile) {
        _detachRemoteSession(id, permissionDenied: true);
        return;
      }
      _invalidatedSessions.remove(id);
      _verifiedMetadata[id] = (_searchEpoch, metadata);
      _setConversationOrganization(
        id,
        pinned: metadata.isPinned,
        archived: metadata.isArchived,
      );
      conversations = conversations
          .map(
            (conversation) =>
                conversation.id == id && conversation.profile == activeProfile
                ? metadata
                : conversation,
          )
          .toList();
      final state = _findState(id);
      if (state != null) state.conversation = metadata;
      _notify();
    } on ApiException catch (error) {
      if (!_valid(epoch) || client != api || profile != activeProfile) return;
      if (error.status == 403) {
        _detachRemoteSession(id, permissionDenied: true);
      } else if (error.status == 404 && error.message == 'Session not found') {
        _detachRemoteSession(id, permissionDenied: false);
      } else if (sessionId == id) {
        workspaceNotice = '暂时无法核实远端会话，历史与草稿已保留，请稍后重试。';
        _notify();
      }
    } catch (_) {
      if (_valid(epoch) && client == api && sessionId == id) {
        workspaceNotice = '暂时无法核实远端会话，历史与草稿已保留，请稍后重试。';
        _notify();
      }
    } finally {
      if (_valid(epoch)) _verifyingSessions.remove(id);
    }
  }

  void _detachRemoteSession(String id, {required bool permissionDenied}) {
    final state = _findState(id);
    if (state != null) {
      if (!state.draft.isEmpty) {
        _recoveredDrafts[(_choiceScope, id)] = RecoveredConversationDraft(
          id,
          state.conversation?.title ?? id,
          state.draft,
        );
      }
      state.loadRequest++;
      state.cancelTimers();
      state.timeline.clear();
    }
    final key = _stateKey(profile, id);
    _invalidatedSessions.add(id);
    _states.remove(key);
    _tasks.remove(key);
    _activityTimes.remove(key);
    sessionSync.projection.sessions.remove(id);
    conversations = conversations
        .where(
          (conversation) =>
              conversation.id != id || conversation.profile != profile,
        )
        .toList();
    if (sessionId == id) {
      _resetChat(preserve: false);
      engine = _newChatEngine;
      _view.agentMode = _newChatMode;
      selectedModel = _newChatModel;
      reasoningEffort = _newChatReasoning;
    }
    workspaceNotice = permissionDenied
        ? '会话访问权限已变化，未发送草稿已保留。'
        : '远端会话已删除，未发送草稿已保留。';
    _notify();
  }

  bool recoverConversationDraft(String id) {
    if (!authenticated) return false;
    final key = (_choiceScope, id), recovered = _recoveredDrafts[key];
    if (recovered == null) return false;
    if (!draft.isEmpty || busy || working) {
      reportError('请先处理当前草稿或运行，再恢复保留的草稿。');
      return false;
    }
    _resetChat();
    selectedModel = _newChatModel;
    engine = _newChatEngine;
    _view.agentMode = agentModes.contains(_newChatMode)
        ? _newChatMode
        : agentModes.firstOrNull ?? 'scoped';
    reasoningEffort = _newChatReasoning;
    draft.text = recovered.draft.text;
    draft.files.addAll(recovered.draft.files);
    draft.uploaded.addAll(recovered.draft.uploaded);
    _recoveredDrafts.remove(key);
    workspaceNotice = '草稿已恢复到新对话，发送前请检查内容。';
    _notify();
    unawaited(refreshAgents());
    return true;
  }

  final _tasks = <String, ConversationTaskStatus>{};
  final _activityTimes = <String, int>{};
  int _navigationRevision = 0, _sessionOffset = 0;
  ChatTimeline get timeline => _view.timeline;
  List<ChatMessage> get displayMessages =>
      (_view.readingTimeline ?? timeline).displayMessages;
  bool get readingOlderWindow => _view.readingTimeline != null;
  bool get hasNewerMessages => _view.hasNewerMessages;
  void beginReadingWindow() {
    if (_view.readingTimeline != null || sessionId == null) return;
    _view.readingTimeline = ChatTimeline()
      ..sessionId = sessionId
      ..messages = List.of(timeline.messages)
      ..mergeTaskPlans(timeline.taskPlans);
  }

  void _invalidateReadingWindow(
    ConversationState state, {
    bool clearTimeline = true,
  }) {
    state.readingTimeline = null;
    state.returningLatest = false;
    state.hasNewerMessages = false;
    state.offset = 0;
    state.hasMore = false;
    state.draft.scrollOffset = 0;
    if (clearTimeline) state.timeline.clearHistory();
  }

  Future<void> showLatestHistory() async {
    final state = _view, epoch = _epoch;
    if (state.readingTimeline == null) return;
    if (working || state.syncing) {
      state.returningLatest = true;
      if (connected && !state.syncing) _resumeState(state);
      return;
    }
    if (state.loading) return;
    final request = state.loadRequest + 1;
    await _loadHistoryState(state);
    if (!_valid(epoch) ||
        _view != state ||
        state.loadRequest != request ||
        !state.lastHistoryLoadSucceeded) {
      return;
    }
    state.readingTimeline = null;
    state.hasNewerMessages = false;
    state.draft.scrollOffset = 0;
    _notify();
  }

  ConversationDraft get draft => _view.draft;
  String _stateKey(String profile, String id) => '$profile::$id';
  String _key(ConversationState state) => _stateKey(state.profile, state.id!);
  ConversationState? _findState(String id) =>
      sessionId == id ? _view : _states[_stateKey(profile, id)];
  void _cacheView() {
    if (_view.id == null) {
      _profileDrafts[_view.profile] = _view;
      return;
    }
    _states.remove(_key(_view));
    _states[_key(_view)] = _view;
    final evictable = _states.entries
        .where(
          (entry) =>
              entry.value != _view &&
              !entry.value.timeline.working &&
              entry.value.timeline.interaction == null &&
              !(_tasks[entry.key]?.active ?? false) &&
              entry.value.draft.isEmpty,
        )
        .map((e) => e.key)
        .toList();
    for (final key in evictable) {
      if (_states.length <= 16) break;
      _states.remove(key)?.cancelTimers();
    }
  }

  ConversationTaskStatus taskStatus(Conversation conversation) {
    final key = _stateKey(conversation.profile, conversation.id);
    final state =
        conversation.id == sessionId && conversation.profile == profile
        ? _view
        : _states[key];
    var status = _tasks[key] ?? ConversationTaskStatus.idle;
    final observed = sessionSync.confirmed && conversation.profile == profile
        ? sessionSync.projection.sessions[conversation.id]
        : null;
    if (observed?.working == true) {
      return state?.timeline.interaction != null
          ? ConversationTaskStatus.waiting
          : ConversationTaskStatus.running;
    }
    if (observed?.working == false &&
        state?.timeline.interaction == null &&
        (status.active || state?.timeline.working == true)) {
      return ConversationTaskStatus.idle;
    }
    if (state?.timeline.interaction != null) {
      status = ConversationTaskStatus.waiting;
    } else if (state?.timeline.working == true &&
        status != ConversationTaskStatus.checking) {
      status = ConversationTaskStatus.running;
    }
    if (status.active &&
        (!connected ||
            conversation.profile != profile ||
            state?.syncing == true)) {
      return ConversationTaskStatus.checking;
    }
    return status;
  }

  bool get canConfigure =>
      authenticated &&
      !_choiceLoading &&
      !busy &&
      !working &&
      !syncing &&
      !loadingMessages &&
      !workspaceSaving;
  Future<bool> confirmVisibleRead({required bool atLatest}) async {
    final id = sessionId;
    if (id == null ||
        readingOlderWindow ||
        syncing ||
        loadingMessages ||
        !sessionSync.confirmed) {
      return false;
    }
    final row = sessionSync.projection.sessions[id];
    if (row == null || row.unread != true) return false;
    var cursor = 0;
    for (final message in timeline.messages) {
      final candidate = int.tryParse(message.id);
      if (message.role == 'assistant' &&
          !message.pending &&
          candidate != null &&
          candidate > cursor) {
        cursor = candidate;
      }
    }
    if (cursor < row.lastMessageId) return false;
    return sessionSync.readVisible(
      id: id,
      messageId: cursor,
      attentionId: row.readAttentionId,
      foreground: foreground,
      atLatest: atLatest,
      working: working,
      hasUnseenAttention:
          timeline.interaction != null ||
          row.lastAttentionId > row.readAttentionId,
    );
  }

  void _disposeStates() {
    sessionSync.disconnect();
    _removalTimer?.cancel();
    _pendingRemovals.clear();
    _verifyingSessions.clear();
    _recoveredDrafts.clear();
    _invalidatedSessions.clear();
    _verifiedMetadata.clear();
    transcription.clear();
    unawaited(speech.stop());
    for (final state in {..._states.values, _view}) {
      state.cancelTimers();
    }
    _states.clear();
    _nativeLoading.clear();
    _nativeResults.clear();
    _nativeErrors.clear();
    _selectionGeneration++;
    _profileDrafts.clear();
    _tasks.clear();
    _activityTimes.clear();
  }

  Account? get account => authStore.account;
  set account(Account? value) => authStore.account = value;

  List<String> get profiles => authStore.profiles;
  set profiles(List<String> value) => authStore.profiles = value;

  List<ModelChoice> get models => catalogStore.models;
  set models(List<ModelChoice> value) => catalogStore.models = value;

  List<Conversation> get conversations => conversationsStore.conversations;
  set conversations(List<Conversation> value) =>
      conversationsStore.conversations = value;

  // Conversation organization is server-backed. The sets are an in-memory
  // index for fast filtering; the server is authoritative and is refreshed
  // whenever the session list is synchronized.
  Set<String> get pinnedConversationIds =>
      conversationsStore.pinnedConversationIds;
  Set<String> get archivedConversationIds =>
      conversationsStore.archivedConversationIds;
  Map<String, String> get conversationCategories =>
      conversationsStore.conversationCategories;
  Set<String> get conversationCategoryNames =>
      conversationsStore.conversationCategoryNames;
  Map<int, ConversationCategory> get conversationCategoryById =>
      conversationsStore.conversationCategoryById;
  bool get _includeArchivedSessions =>
      conversationsStore.includeArchivedSessions;
  set _includeArchivedSessions(bool value) =>
      conversationsStore.includeArchivedSessions = value;
  ModelChoice? get selectedModel => _view.model;
  set selectedModel(ModelChoice? value) => _view.model = value;
  Conversation? get current => _view.conversation;
  set current(Conversation? value) => _view.conversation = value;
  String? get sessionId => _view.id;
  set sessionId(String? value) {
    _view.id = value;
    if (value != null) _cacheView();
  }

  String get engine => _view.engine;
  set engine(String value) => _view.engine = value;
  String get agentMode =>
      _view.agentMode ??
      current?.agentMode ??
      (agentModes.contains('scoped') ? 'scoped' : 'global');
  List<String> get agentModes =>
      agents.where((agent) => agent.id == engine).firstOrNull?.modes ??
      AgentChoice.metadata(engine).modes;
  NativeModelCatalog? get nativeCatalog => api?.cachedNativeModels(engine);
  final _nativeResults = <String, NativeModelCatalog>{};
  final _nativeLoading = <String, int>{};
  int _nativeRequestGeneration = 0;
  bool get _choiceLoading => _view.selectionLoading;
  set _choiceLoading(bool value) => _view.selectionLoading = value;
  final _nativeErrors = <String, String>{};
  int _selectionGeneration = 0;
  String get _nativeKey => '${authenticated ? _choiceScope : ''}|$engine';
  bool get nativeModelsLoading => _nativeLoading.containsKey(_nativeKey);
  String? get nativeModelsError => _nativeErrors[_nativeKey];
  NativeModelStatus? get nativeModelStatus =>
      _nativeResults[_nativeKey]?.status;
  List<ModelChoice> get selectableModels => agentMode == 'global'
      ? nativeCatalog?.choices ??
            [
              const ModelChoice(
                id: '',
                provider: '',
                label: 'Agent 默认模型',
                native: true,
                providerLabel: '原生模型',
                reasoningEfforts: [],
              ),
            ]
      : models;
  Map<String, String> get availableReasoningEfforts {
    final selected = agentMode == 'global'
        ? nativeCatalog?.models
              .where((model) => model.id == selectedModel?.id)
              .firstOrNull
              ?.choice
        : selectedModel;
    final declared = selected?.reasoningEfforts;
    if (agentMode == 'global' && declared == null) return const {'': '默认'};
    if (declared == null) return reasoningEffortLabels;
    return {
      '': '默认',
      for (final effort in declared)
        effort: reasoningEffortLabels[effort] ?? effort,
    };
  }

  Future<void> refreshNativeModels() async {
    final client = api;
    if (client == null || !authenticated || agentMode != 'global') return;
    final id = engine, key = _nativeKey, epoch = _epoch;
    if (_nativeLoading.containsKey(key)) return;
    final request = ++_nativeRequestGeneration;
    _nativeLoading[key] = request;
    _nativeErrors.remove(key);
    _notify();
    try {
      final result = await client.nativeModels(id, refresh: true);
      if (!_valid(epoch) || client != api || key != _nativeKey) return;
      _nativeResults[key] = result;
      final selected = selectedModel;
      if (result.usable && selected != null && selected.native) {
        final match = result.models
            .where((model) => model.id == selected.id)
            .firstOrNull;
        if (match != null) selectedModel = match.choice;
      }
    } catch (error) {
      if (_valid(epoch) && client == api && key == _nativeKey) {
        _nativeErrors[key] = '$error';
      }
    } finally {
      if (_nativeLoading[key] == request) _nativeLoading.remove(key);
      if (_valid(epoch) && client == api && key == _nativeKey) _notify();
    }
  }

  Future<void> chooseAgentMode(String mode) async {
    if (!canConfigure || !agentModes.contains(mode)) return;
    if (sessionId != null) {
      workspaceNotice = '已有会话的模式不可修改，请新建会话选择另一模式。';
      _notify();
      return;
    }
    if (mode == agentMode) return;
    final state = _view,
        agent = engine,
        epoch = _epoch,
        selection = ++_selectionGeneration;
    await _rememberChoice();
    if (!_valid(epoch) ||
        state != _view ||
        agent != engine ||
        selection != _selectionGeneration ||
        sessionId != null ||
        !canConfigure) {
      return;
    }
    _view.agentMode = mode;
    selectedModel = mode == 'global' ? null : models.firstOrNull;
    reasoningEffort = '';
    _notify();
    _choiceLoading = true;
    try {
      await _restoreAgentChoice();
      await _rememberChoice();
    } finally {
      state.selectionLoading = false;
      _notify();
    }
    if (agentMode == 'global') unawaited(refreshNativeModels());
  }

  Future<void> _restoreAgentChoice() async {
    if (!authenticated || api == null) return;
    final epoch = _epoch,
        scope = _choiceScope,
        agent = engine,
        mode = agentMode,
        state = _view,
        request = ++_selectionGeneration;
    final saved = await storage.readAgentChoice(scope, agent, mode);
    if (!_valid(epoch) ||
        state != _view ||
        agent != engine ||
        mode != agentMode ||
        request != _selectionGeneration ||
        sessionId != null) {
      return;
    }
    if (saved != null) {
      final id = text(saved['model']),
          provider = mode == 'global' ? '' : text(saved['provider']);
      selectedModel =
          (mode == 'global' ? selectableModels : models)
              .where((model) => model.id == id && model.provider == provider)
              .firstOrNull ??
          ModelChoice(
            id: id,
            provider: provider,
            label: id,
            apiMode: mode == 'global' ? '' : text(saved['api_mode']),
            native: mode == 'global',
            reasoningEfforts: mode == 'global' ? const [] : null,
          );
      reasoningEffort = text(saved['reasoning_effort']);
      if (!selectableModels.any((model) => model.key == selectedModel?.key)) {
        workspaceNotice = '已保存的模型未重新验证，保留原选择。';
      }
      if (mode == 'scoped' && text(saved['api_mode']).isNotEmpty) {
        selectedModel = selectedModel?.withApiMode(text(saved['api_mode']));
      }
      _newChatModel = selectedModel;
      _newChatReasoning = reasoningEffort;
    }
    _notify();
  }

  String get reasoningEffort => _view.reasoningEffort;
  set reasoningEffort(String value) => _view.reasoningEffort = value;
  ModelChoice? _newChatModel;
  String _newChatEngine = StudioProtocol.builtInAgentId,
      _newChatReasoning = '',
      _newChatMode = 'scoped';
  String? get workspaceNotice => workspaceStore.notice;
  set workspaceNotice(String? value) => workspaceStore.notice = value;
  String get workspacePath => _view.workspacePath;
  String get workspaceRelativePath => _view.workspaceRelativePath;
  List<Map<String, dynamic>> get workspaceFiles => _view.workspaceFiles;
  bool get workspaceLoading => _view.workspaceLoading;
  bool get workspaceSaving => _view.workspaceSaving;
  String? get workspaceError => _view.workspaceError;
  bool get canChooseWorkspace =>
      sessionId != null &&
      canConfigure &&
      current?.canContinue != false &&
      !working &&
      !workspaceLoading &&
      !workspaceSaving &&
      !(current != null && taskStatus(current!).active);

  Future<void> refreshWorkspaceFiles({String? path}) async {
    final client = api, state = _view, id = sessionId;
    if (client == null || id == null || state.workspaceSaving) return;
    final epoch = _epoch, navigation = chatRevision;
    final request = ++state.workspaceRequest;
    bool valid() =>
        _valid(epoch) &&
        client == api &&
        state == _view &&
        state.id == id &&
        chatRevision == navigation &&
        request == state.workspaceRequest;
    state.workspaceLoading = true;
    state.workspaceError = null;
    _notifyWorkspace();
    try {
      final data = await client.workspaceFiles(
        id,
        path: path ?? state.workspaceRelativePath,
      );
      if (!valid()) return;
      // These paths are returned by the SERVER; never resolve them with the
      // phone's filesystem. The listing contract has no `current` field.
      state.workspacePath = text(data['absolutePath']);
      state.workspaceRelativePath = text(data['path']);
      state.workspaceFiles = asList(data['entries']).map(asMap).toList();
    } catch (e) {
      if (valid()) {
        state.workspaceFiles = const [];
        state.workspaceError = serverWorkspaceError(e);
      }
    } finally {
      if (request == state.workspaceRequest) state.workspaceLoading = false;
      if (valid()) _notifyWorkspace();
    }
  }

  Future<bool> chooseWorkspace(String serverPath) async {
    final client = api, state = _view, id = sessionId;
    if (client == null || id == null || !canChooseWorkspace) return false;
    final epoch = _epoch, navigation = chatRevision;
    bool valid() =>
        _valid(epoch) &&
        client == api &&
        state == _view &&
        state.id == id &&
        chatRevision == navigation;
    state.workspaceSaving = true;
    state.workspaceError = null;
    _notifyWorkspace();
    var saved = false;
    try {
      await client.setWorkspace(id, serverPath);
      if (!valid()) return false;
      state.workspacePath = serverPath;
      state.workspaceRelativePath = '';
      state.workspaceFiles = const [];
      saved = true;
    } catch (e) {
      if (valid()) state.workspaceError = serverWorkspaceError(e);
    } finally {
      state.workspaceSaving = false;
      if (valid()) _notifyWorkspace();
    }
    if (saved && valid()) await refreshWorkspaceFiles(path: '');
    return saved && valid();
  }

  bool get readingHintSeen => authStore.readingHintSeen;
  set readingHintSeen(bool value) => authStore.readingHintSeen = value;
  String? get retryInput => _view.retryInput;
  set retryInput(String? value) => _view.retryInput = value;
  List<Map<String, dynamic>> get retryAttachments => _view.retryAttachments;
  set retryAttachments(List<Map<String, dynamic>> value) =>
      _view.retryAttachments = value;
  int retryRevision = 0;
  String? get _lastSubmittedInput => _view.submittedInput;
  set _lastSubmittedInput(String? value) => _view.submittedInput = value;
  List<Map<String, dynamic>> get _lastSubmittedAttachments =>
      _view.submittedAttachments;
  set _lastSubmittedAttachments(List<Map<String, dynamic>> value) =>
      _view.submittedAttachments = value;
  Future<void> _choiceWrite = Future.value();
  String get _choiceScope => '${api!.address.value}|${account!.id}|$profile';

  Future<void> _rememberChoice() async {
    if (api == null || account == null) return;
    _newChatModel = selectedModel;
    _newChatEngine = engine;
    _newChatReasoning = reasoningEffort;
    _newChatMode = agentMode;
    final scope = _choiceScope;
    final agent = engine, mode = agentMode;
    final choice = {
      'model': selectedModel?.id,
      'provider': selectedModel?.provider,
      'engine': engine,
      'reasoning_effort': reasoningEffort,
      'api_mode': selectedModel?.apiMode ?? '',
      'agent_mode': mode,
    };
    _choiceWrite = _choiceWrite
        .then((_) => storage.saveAgentChoice(scope, agent, mode, choice))
        .catchError((Object _) {});
    await _choiceWrite;
  }

  Future<void> markReadingHintSeen() async {
    readingHintSeen = true;
    try {
      await storage.markReadingHintSeen();
    } catch (_) {
      /* Optional hint. */
    }
  }

  bool canRetryMessage(ChatMessage message) =>
      canSend &&
      _lastSubmittedInput != null &&
      message.delivery == 'failed' &&
      timeline.messages.where((m) => m.role == 'user').lastOrNull?.renderKey ==
          message.renderKey;

  void prepareRetry() {
    if (!canSend ||
        _lastSubmittedInput == null ||
        timeline.messages.where((m) => m.role == 'user').lastOrNull?.delivery !=
            'failed') {
      return;
    }
    retryInput = _lastSubmittedInput;
    retryAttachments = List.of(_lastSubmittedAttachments);
    retryRevision++;
    _notify();
  }

  List<AgentChoice> get agents => catalogStore.agents;
  set agents(List<AgentChoice> value) => catalogStore.agents = value;

  bool get agentsLoaded => catalogStore.agentsLoaded;
  set agentsLoaded(bool value) => catalogStore.agentsLoaded = value;

  bool get agentsLoading => catalogStore.agentsLoading;
  set agentsLoading(bool value) => catalogStore.agentsLoading = value;

  String? get agentsError => catalogStore.agentsError;
  set agentsError(String? value) => catalogStore.agentsError = value;

  String? get agentsErrorKind => catalogStore.agentsErrorKind;
  set agentsErrorKind(String? value) => catalogStore.agentsErrorKind = value;

  String? get agentsErrorDetail => catalogStore.agentsErrorDetail;
  set agentsErrorDetail(String? value) =>
      catalogStore.agentsErrorDetail = value;

  int? get agentsErrorStatus => catalogStore.agentsErrorStatus;
  set agentsErrorStatus(int? value) => catalogStore.agentsErrorStatus = value;
  int _agentsRequest = 0;
  List<AgentChoice> get availableAgents =>
      agents.where((a) => a.selectable).toList();
  bool? get codexInstalled =>
      agentsLoaded ? agents.any((a) => a.id == 'codex' && a.installed) : null;
  bool get newChatAgentAvailable =>
      agentsLoaded &&
      agentsError == null &&
      availableAgents.any((a) => a.id == engine);
  bool get currentAgentAvailable {
    if (AgentChoice.isPluginId(engine) && api?.enablePluginAgents != true) {
      return false;
    }
    if (!agentsLoaded) return !AgentChoice.isPluginId(engine);
    return availableAgents.any(
      (a) => a.id == engine && a.modes.contains(agentMode),
    );
  }

  void _clearAgents() {
    _agentsRequest++;
    agents = const [];
    agentsLoaded = false;
    agentsLoading = false;
    agentsError = null;
    agentsErrorKind = null;
    agentsErrorDetail = null;
    agentsErrorStatus = null;
  }

  String _agentErrorDetail(Object error) {
    final value = error is ApiException ? error.message : error.toString();
    final normalized = value
        .replaceFirst(RegExp(r'^(?:ApiException|Exception):\s*'), '')
        .replaceAll(RegExp(r'[\r\n\t]+'), ' ')
        .trim();
    if (normalized.isEmpty) return '未知错误';
    return normalized.length > 180
        ? '${normalized.substring(0, 177)}…'
        : normalized;
  }

  String _agentErrorKind(Object error) {
    final detail = _agentErrorDetail(error).toLowerCase();
    final status = error is ApiException ? error.status : 0;
    if (status == 401) return 'authentication';
    if (status == 403) return 'permission';
    if (status == 404) return 'not_found';
    if (status >= 500) return 'server';
    if (status == 408 || detail.contains('超时') || detail.contains('timeout')) {
      return 'timeout';
    }
    if (detail.contains('无法连接') ||
        detail.contains('网络') ||
        detail.contains('socket') ||
        detail.contains('证书') ||
        detail.contains('connection')) {
      return 'network';
    }
    if (error is FormatException || detail.contains('格式')) {
      return 'incompatible';
    }
    return 'unknown';
  }

  void _setAgentError(Object error) {
    agentsError = '无法读取服务端 Agent，请重试';
    agentsErrorKind = _agentErrorKind(error);
    agentsErrorDetail = _agentErrorDetail(error);
    final status = error is ApiException ? error.status : 0;
    agentsErrorStatus = status > 0 ? status : null;
  }

  Future<void> refreshAgents() async {
    final client = api;
    if (client == null || !authenticated) return;
    final epoch = _epoch, activeProfile = profile, request = ++_agentsRequest;
    bool valid() =>
        _valid(epoch) &&
        api == client &&
        profile == activeProfile &&
        request == _agentsRequest;
    agentsLoading = true;
    agentsError = null;
    agentsErrorKind = null;
    agentsErrorDetail = null;
    agentsErrorStatus = null;
    _notify();
    try {
      final discovered = await client.discoverAgents();
      if (!valid()) return;
      agents = discovered;
      client.retryAgentIcons();
      agentsLoaded = true;
      final choices = availableAgents;
      if (!choices.any((a) => a.id == _newChatEngine) && choices.isNotEmpty) {
        _newChatEngine =
            choices
                .where((a) => a.id == StudioProtocol.builtInAgentId)
                .firstOrNull
                ?.id ??
            choices.first.id;
      }
      if (sessionId == null &&
          !choices.any((a) => a.id == engine) &&
          choices.isNotEmpty) {
        engine = _newChatEngine;
        workspaceNotice =
            '原 Agent 已不可用，新对话已改用 ${AgentChoice.metadata(engine).name}。';
      }
      if (sessionId != null && !currentAgentAvailable) {
        workspaceNotice = '当前 Agent 已不可用，历史仍可阅读，请刷新 Agent 状态后重试。';
      }
    } catch (error) {
      if (valid()) _setAgentError(error);
    } finally {
      if (valid()) {
        agentsLoading = false;
        _notify();
      }
    }
  }

  String? get sttProvider => catalogStore.sttProvider;
  set sttProvider(String? value) => catalogStore.sttProvider = value;

  String get voiceHint => catalogStore.voiceHint;
  set voiceHint(String value) => catalogStore.voiceHint = value;

  int get chatRevision => _navigationRevision;

  String get language => authStore.language;
  set language(String value) => authStore.language = value;

  String get theme => authStore.theme;
  set theme(String value) => authStore.theme = value;

  String get serverInput => authStore.serverInput;
  set serverInput(String value) => authStore.serverInput = value;

  bool get savedLocalHttp => authStore.savedLocalHttp;
  set savedLocalHttp(bool value) => authStore.savedLocalHttp = value;

  List<Map<String, dynamic>> get servers => authStore.servers;
  set servers(List<Map<String, dynamic>> value) => authStore.servers = value;
  Future<void> _storageQueue = Future.value();
  Future<void> _writeStorage(Future<void> Function() action) {
    final next = _storageQueue.then((_) => action());
    _storageQueue = next.catchError((Object _) {});
    return next;
  }

  Future<void> _persistSession() {
    final saved = _saved();
    servers = [saved, ...servers.where((s) => s['server'] != saved['server'])];
    final records = List<Map<String, dynamic>>.of(servers);
    return _writeStorage(() async {
      await storage.saveServers(records);
      await storage.saveSession(saved);
    });
  }

  Future<void> removeServer(String server) async {
    if (busy || (authenticated && api?.address.value == server)) return;
    if (api?.address.value == server) {
      api?.close();
      api = null;
    }
    final previous = servers;
    servers = servers.where((s) => s['server'] != server).toList();
    final updated = servers;
    final records = List<Map<String, dynamic>>.of(servers);
    try {
      await _writeStorage(() => storage.saveServers(records));
    } catch (e) {
      if (identical(servers, updated)) servers = previous;
      reportError('删除服务器记录失败：$e');
    }
    _notify();
  }

  Future<void> addServer() async {
    if (busy) return;
    await logout(preserveServer: true);
    serverInput = '';
    busy = false;
    savedLocalHttp = false;
    _notify();
  }

  Future<void> switchServer(String server) async {
    if (busy || (authenticated && api?.address.value == server)) return;
    final saved = servers.where((s) => s['server'] == server).firstOrNull;
    if (saved == null) return;
    // Invalidate socket callbacks, drafts, timers and media before changing origin.
    await logout(preserveServer: true);
    if (_disposed) return;
    final epoch = ++_epoch;
    serverInput = server;
    savedLocalHttp = flag(saved['allowLocalHttp']);
    if (text(saved['token']).isEmpty) {
      busy = false;
      _notify();
      return;
    }
    busy = true;
    _notify();
    try {
      final client =
          _apiFactory(
              ServerAddress.parse(server, allowLocalHttp: savedLocalHttp),
            )
            ..token = text(saved['token'])
            ..profile = text(saved['profile']).isEmpty
                ? 'default'
                : text(saved['profile']);
      _bind(client);
      final user = await client.me();
      if (!_valid(epoch)) return;
      await _persistSession();
      if (!_valid(epoch)) return;
      account = user;
      await _loadWorkspace(epoch);
    } catch (e) {
      if (_valid(epoch)) reportError('连接未完成，可重试或重新登录。$e');
    } finally {
      if (_valid(epoch)) {
        busy = false;
        _notify();
      }
    }
  }

  String get search => conversationsStore.search;
  set search(String value) => conversationsStore.search = value;

  String? get error => authStore.error;
  set error(String? value) => authStore.error = value;

  bool get booting => authStore.booting;
  set booting(bool value) => authStore.booting = value;

  bool get busy => authStore.busy;
  set busy(bool value) => authStore.busy = value;

  bool get loadingSessions => conversationsStore.loadingSessions;
  set loadingSessions(bool value) => conversationsStore.loadingSessions = value;

  bool get connected => authStore.connected;
  set connected(bool value) => authStore.connected = value;

  bool get hasMoreSessions => conversationsStore.hasMoreSessions;
  set hasMoreSessions(bool value) => conversationsStore.hasMoreSessions = value;
  bool get loadingMessages => _view.loading;
  set loadingMessages(bool value) => _view.loading = value;
  bool get syncing => _view.syncing;
  set syncing(bool value) => _view.syncing = value;
  String? get historyPageError => _view.historyPageError;
  bool get canLoadEarlier =>
      authenticated &&
      connected &&
      !busy &&
      !syncing &&
      !loadingMessages &&
      sessionId != null &&
      hasMoreMessages &&
      historyPageError == null;
  bool get hasMoreMessages => _view.hasMore;
  set hasMoreMessages(bool value) => _view.hasMore = value;
  int _epoch = 0, _chatEpoch = 0, _searchEpoch = 0;
  bool _disposed = false;
  Timer? _paintTimer;
  bool get authenticated => authStore.authenticated;
  bool get working => timeline.working;
  bool get canSend =>
      authenticated &&
      !_choiceLoading &&
      profiles.isNotEmpty &&
      connected &&
      !syncing &&
      !loadingMessages &&
      !working &&
      !(_tasks[sessionId == null ? '' : _stateKey(profile, sessionId!)]
              ?.active ??
          false) &&
      !busy &&
      !workspaceSaving &&
      current?.canContinue != false &&
      currentAgentAvailable &&
      (sessionId != null || newChatAgentAvailable);
  @override
  String get profile => api?.profile ?? 'default';
  String get title => current?.title ?? '新对话';
  bool get allowLocalHttp => api?.address.allowLocalHttp ?? savedLocalHttp;

  bool _batchedActiveChat = false;
  bool _batchedConversations = false;
  bool _batchedWorkspace = false;
  bool _batchedCatalog = false;
  bool _batchedAuth = false;

  void _onSessionSyncChanged() => _notifyConversations();

  void _notifyDomains({
    bool activeChat = false,
    bool conversations = false,
    bool workspace = false,
    bool catalog = false,
    bool auth = false,
    bool batch = false,
  }) {
    if (_disposed) return;
    if (batch) {
      _batchedActiveChat |= activeChat;
      _batchedConversations |= conversations;
      _batchedWorkspace |= workspace;
      _batchedCatalog |= catalog;
      _batchedAuth |= auth;
      _paintTimer ??= Timer(const Duration(milliseconds: 40), () {
        _paintTimer = null;
        final c = _batchedActiveChat,
            l = _batchedConversations,
            w = _batchedWorkspace,
            g = _batchedCatalog,
            a = _batchedAuth;
        _batchedActiveChat = false;
        _batchedConversations = false;
        _batchedWorkspace = false;
        _batchedCatalog = false;
        _batchedAuth = false;
        _notifyDomains(
          activeChat: c,
          conversations: l,
          workspace: w,
          catalog: g,
          auth: a,
        );
      });
      return;
    }
    _paintTimer?.cancel();
    _paintTimer = null;
    if (activeChat) activeChatStore.notify();
    if (conversations) conversationsStore.notify();
    if (workspace) workspaceStore.notify();
    if (catalog) catalogStore.notify();
    if (auth) authStore.notify();
    notifyListeners();
  }

  void _notify({bool batch = false}) => _notifyDomains(
    activeChat: true,
    conversations: !batch,
    workspace: !batch,
    catalog: !batch,
    auth: !batch,
    batch: batch,
  );

  void _notifyActiveChat({bool batch = false}) =>
      _notifyDomains(activeChat: true, batch: batch);

  void _notifyWorkspace() => _notifyDomains(workspace: true, activeChat: true);

  void _notifyConversations() =>
      _notifyDomains(conversations: true, activeChat: true);

  void _notifyAuth() => _notifyDomains(auth: true, activeChat: true);

  void dismissError() {
    error = null;
    _notifyAuth();
  }

  void reportError(Object value) {
    error = value.toString().replaceFirst('FormatException: ', '');
    _notifyAuth();
  }

  bool _valid(int epoch) => !_disposed && epoch == _epoch;
  void _bind(StudioApi value) {
    _disposePersons();
    sessionSync.disconnect();
    _removalTimer?.cancel();
    _pendingRemovals.clear();
    _verifyingSessions.clear();
    _invalidatedSessions.clear();
    _verifiedMetadata.clear();
    api?.close();
    api = value;
    value.onUnauthorized = () {
      if (api != value) return;
      unawaited(logout(expired: true));
    };
  }

  Map<String, dynamic> _saved() => {
    'server': api!.address.value,
    'allowLocalHttp': api!.address.allowLocalHttp,
    'token': api!.token,
    'profile': profile,
  };

  Future<void> initialize() async {
    final epoch = ++_epoch;
    try {
      final savedLanguage = await storage.readLanguage();
      language = savedLanguage == 'en' ? 'en' : 'zh';
      theme = await storage.readTheme();
      servers = await storage.readServers();
      final saved = await storage.readSession();
      if (saved != null &&
          !servers.any((s) => s['server'] == saved['server'])) {
        servers = [saved, ...servers];
        await storage.saveServers(servers);
      }
      if (saved != null && _valid(epoch)) {
        serverInput = text(saved['server']);
        savedLocalHttp = flag(saved['allowLocalHttp']);
        final client =
            _apiFactory(
                ServerAddress.parse(
                  serverInput,
                  allowLocalHttp: flag(saved['allowLocalHttp']),
                ),
              )
              ..token = text(saved['token'])
              ..profile = text(saved['profile']).isEmpty
                  ? 'default'
                  : text(saved['profile']);
        _bind(client);
        final user = await client.me();
        if (!_valid(epoch)) return;
        account = user;
        await _loadWorkspace(epoch);
      }
    } catch (e) {
      if (_valid(epoch)) error = '自动连接未完成，可重新登录。${e.toString()}';
    } finally {
      if (!_disposed) {
        booting = false;
        _notify();
      }
    }
  }

  Future<bool> login(
    String server,
    String username,
    String password,
    bool localHttp,
  ) async {
    if (busy) return false;
    final epoch = ++_epoch;
    busy = true;
    error = null;
    _notify();
    try {
      final client = _apiFactory(
        ServerAddress.parse(server, allowLocalHttp: localHttp),
      );
      _bind(client);
      final result = await client.login(username, password);
      if (!_valid(epoch)) return false;
      client.token = text(result['token']);
      if (client.token.isEmpty) throw const ApiException('服务器没有返回登录令牌');
      final allowed = asList(result['profiles']).whereType<String>().toList();
      client.profile = allowed.isNotEmpty ? allowed.first : 'default';
      final user = await client.me();
      if (!_valid(epoch)) return false;
      serverInput = client.address.value;
      await _persistSession();
      if (!_valid(epoch)) return false;
      account = user;
      await _loadWorkspace(epoch);
      return true;
    } catch (e) {
      if (_valid(epoch)) reportError(e);
      return false;
    } finally {
      if (_valid(epoch)) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> _loadWorkspace(int epoch) async {
    try {
      final available = await api!.profiles();
      if (!_valid(epoch)) return;
      profiles = available;
      if (available.isEmpty) {
        throw const ApiException('账号没有可访问的 Profile，请联系服务管理员');
      }
      if (!available.contains(profile)) api!.profile = available.first;
      if (sessionId == null && _view.profile != profile) {
        _view = ConversationState(profile);
        _navigationRevision++;
      }
      final catalog = await api!.models();
      if (!_valid(epoch)) return;
      models = ModelChoice.parseGroups(catalog['groups']);
      final fallback =
          models
              .where(
                (m) =>
                    m.id == catalog['default'] &&
                    m.provider == catalog['default_provider'],
              )
              .firstOrNull ??
          models.firstOrNull;
      final remembered = await storage.readChoice(_choiceScope);
      final activeChoice =
          await storage.readActiveAgentChoice(_choiceScope) ?? remembered;
      if (!_valid(epoch)) return;
      readingHintSeen = await storage.readReadingHintSeen();
      if (!_valid(epoch)) return;
      final storedModel = models
          .where(
            (m) =>
                m.id == remembered?['model'] &&
                m.provider == remembered?['provider'],
          )
          .firstOrNull;
      _newChatModel = storedModel ?? fallback;
      _newChatReasoning = storedModel == null
          ? ''
          : normalizeReasoningEffort(remembered?['reasoning_effort']);
      final rememberedAgent = AgentChoice.canonicalId(
        text(activeChoice?['engine']),
      );
      _newChatEngine =
          (AgentChoice.supportedIds.contains(rememberedAgent) ||
              api!.enablePluginAgents &&
                  AgentChoice.isPluginId(rememberedAgent))
          ? rememberedAgent
          : StudioProtocol.builtInAgentId;
      workspaceNotice = remembered?['model'] != null && storedModel == null
          ? '上次使用的模型已不可用，新对话已改用服务端默认模型。'
          : null;
      if (sessionId == null) {
        selectedModel = _newChatModel;
        engine = _newChatEngine;
        reasoningEffort = _newChatReasoning;
      }
      await refreshCapabilities();
      if (!_valid(epoch)) return;
      if (sessionId == null) {
        final savedMode = text(activeChoice?['agent_mode']);
        _view.agentMode = agentModes.contains(savedMode)
            ? savedMode
            : agentModes.firstOrNull ?? 'scoped';
        if (agentMode == 'global') selectedModel = null;
        await _restoreAgentChoice();
        _newChatMode = agentMode;
        _newChatEngine = engine;
        if (agentMode == 'global') unawaited(refreshNativeModels());
      }
      await _loadConversationOrganization();
      if (!_valid(epoch)) return;
      await _persistSession();
      if (!_valid(epoch)) return;
      reconnect();
      await refreshSessions();
    } catch (e) {
      if (_valid(epoch)) reportError(e);
    }
  }

  Future<void> refreshCapabilities({bool includeAgents = true}) async {
    final client = api;
    if (client == null) return;
    final epoch = _epoch, activeProfile = profile;
    bool valid() => _valid(epoch) && api == client && profile == activeProfile;
    await Future.wait([
      if (includeAgents) refreshAgents(),
      (() async {
        try {
          final data = await client.request('/api/studio/stt/profile-status');
          if (!valid()) return;
          sttProvider =
              flag(data['configured']) &&
                  text(data['activeProvider']).isNotEmpty
              ? text(data['activeProvider'])
              : null;
          voiceHint = sttProvider == null
              ? '请在当前 Profile 配置语音识别（STT）；仅配置 TTS 不能语音输入'
              : '语音输入';
        } catch (_) {
          if (valid()) {
            sttProvider = null;
            voiceHint = '无法读取语音识别配置，请检查服务端权限后重试';
          }
        }
      })(),
    ]);
    if (valid()) _notify();
  }

  @override
  void reconnect() {
    if (!authenticated || api == null) return;
    connected = false;
    syncing = sessionId != null;
    error = null;
    final epoch = _epoch;
    final socketProfile = profile;
    for (final state in {..._states.values, _view}) {
      state.cancelTimers();
      state.syncing = false;
      if (state.timeline.working) state.timeline.markUncertain();
    }
    transport.connect(api!, (event, data) {
      if (_valid(epoch) && profile == socketProfile) _event(event, data);
    });
    if (foreground) sessionSync.connect(api!);
    _notify();
  }

  Future<void> refreshWorkspace() async {
    if (busy || working) return;
    busy = true;
    _notify();
    await _loadWorkspace(_epoch);
    busy = false;
    _notify();
  }

  Future<void> switchProfile(String value) async {
    if (busy || value == profile || !profiles.contains(value)) {
      return;
    }
    _cacheView();
    for (final state in _states.values) {
      state.cancelTimers();
      state.syncing = false;
      state.loading = false;
    }
    final epoch = ++_epoch;
    transport.dispose();
    sessionSync.disconnect();
    _removalTimer?.cancel();
    _pendingRemovals.clear();
    _verifyingSessions.clear();
    _invalidatedSessions.clear();
    _verifiedMetadata.clear();
    connected = false;
    syncing = false;
    busy = true;
    api!.profile = value;
    _view = _profileDrafts.remove(value) ?? ConversationState(value);
    _navigationRevision++;
    _chatEpoch++;
    _sessionOffset = 0;
    search = '';
    _searchEpoch++;
    conversations = [];
    models = [];
    selectedModel = null;
    sttProvider = null;
    _clearAgents();
    _notify();
    await _loadWorkspace(epoch);
    if (_valid(epoch)) {
      busy = false;
      _notify();
    }
  }

  String get _organizationScope =>
      '${api?.address.value ?? ''}|${account?.id ?? ''}|$profile';

  Future<void> _loadConversationOrganization() async {
    if (api == null || account == null) return;
    try {
      await storage.readConversationOrganization(_organizationScope);
      // Ignore the legacy local pin/archive snapshot. Pin and archive must
      // follow the server so Web and other devices see the same state.
      pinnedConversationIds.clear();
      archivedConversationIds.clear();
      // Categories are owned by the server. Ignore legacy local category
      // data so an old device cache cannot overwrite Web changes.
      conversationCategories.clear();
      conversationCategoryNames.clear();
      conversationCategoryById.clear();
    } catch (_) {}
  }

  Future<void> _loadServerConversationCategories({
    required int epoch,
    required StudioApi client,
  }) async {
    final activeProfile = client.profile;
    try {
      final categories = await client.conversationCategories();
      if (!_valid(epoch) || api != client || profile != activeProfile) return;
      conversationCategoryById
        ..clear()
        ..addEntries(
          categories.map((category) => MapEntry(category.id, category)),
        );
      conversationCategoryNames
        ..clear()
        ..addAll(categories.map((category) => category.name));
    } catch (_) {
      // Keep the last known server snapshot during a transient refresh error.
      // A profile switch clears it before starting the new load.
    }
  }

  bool isConversationPinned(Conversation conversation) =>
      pinnedConversationIds.contains(conversation.id);
  bool isConversationArchived(Conversation conversation) =>
      archivedConversationIds.contains(conversation.id);
  String conversationCategory(Conversation conversation) {
    final serverName = conversation.categoryId == null
        ? null
        : conversationCategoryById[conversation.categoryId!]?.name;
    return serverName ?? conversationCategories[conversation.id] ?? '';
  }

  void _sortConversations() {
    conversations.sort((a, b) {
      final pin =
          (isConversationPinned(b) ? 1 : 0) - (isConversationPinned(a) ? 1 : 0);
      if (pin != 0) return pin;
      return b.updatedAt.compareTo(a.updatedAt);
    });
  }

  Future<void> setConversationPinned(
    Conversation conversation,
    bool value,
  ) async {
    final previous = isConversationPinned(conversation);
    if (previous == value || api == null) return;
    _setConversationOrganization(conversation.id, pinned: value);
    _sortConversations();
    _notifyConversations();
    try {
      await api!.setConversationPinned(conversation.id, value);
      await refreshSessions();
    } catch (error) {
      _setConversationOrganization(conversation.id, pinned: previous);
      _sortConversations();
      if (!_disposed) reportError(error);
      _notifyConversations();
    }
  }

  Future<void> setConversationArchived(
    Conversation conversation,
    bool value,
  ) async {
    final previous = isConversationArchived(conversation);
    if (previous == value || api == null) return;
    _setConversationOrganization(conversation.id, archived: value);
    _notifyConversations();
    try {
      await api!.setConversationArchived(conversation.id, value);
      await refreshSessions();
    } catch (error) {
      _setConversationOrganization(conversation.id, archived: previous);
      if (!_disposed) reportError(error);
      _notifyConversations();
    }
  }

  void _setConversationOrganization(String id, {bool? pinned, bool? archived}) {
    if (pinned != null) {
      if (pinned) {
        pinnedConversationIds.add(id);
      } else {
        pinnedConversationIds.remove(id);
      }
    }
    if (archived != null) {
      if (archived) {
        archivedConversationIds.add(id);
      } else {
        archivedConversationIds.remove(id);
      }
    }
  }

  Future<void> moveConversationToCategory(
    Conversation conversation,
    String? category,
  ) async {
    final value = category?.trim() ?? '';
    final categoryId = value.isEmpty
        ? null
        : conversationCategoryById.values
              .where((item) => item.name == value)
              .firstOrNull
              ?.id;
    if (value.isNotEmpty && categoryId == null) {
      reportError(const ApiException('分类不存在，请刷新后重试'));
      return;
    }
    final previous = conversationCategories[conversation.id];
    if (value.isEmpty) {
      conversationCategories.remove(conversation.id);
    } else {
      conversationCategories[conversation.id] = value;
    }
    _notify();
    try {
      await api!.setConversationCategory(conversation.id, categoryId);
      await refreshSessions();
    } catch (error) {
      if (previous == null) {
        conversationCategories.remove(conversation.id);
      } else {
        conversationCategories[conversation.id] = previous;
      }
      if (!_disposed) reportError(error);
    }
  }

  Future<bool> createConversationCategory(String category) async {
    final value = category.trim();
    if (value.isEmpty) return false;
    try {
      final created = await api!.createConversationCategory(value);
      conversationCategoryById[created.id] = created;
      conversationCategoryNames.add(created.name);
      _notify();
      return true;
    } catch (error) {
      if (!_disposed) reportError(error);
      return false;
    }
  }

  Future<bool> removeConversationCategory(String category) async {
    final target = conversationCategoryById.values
        .where((item) => item.name == category)
        .firstOrNull;
    if (target == null) return false;
    try {
      await api!.deleteConversationCategory(target.id);
      conversationCategoryById.remove(target.id);
      conversationCategoryNames.remove(target.name);
      conversationCategories.removeWhere((_, value) => value == target.name);
      await refreshSessions();
      return true;
    } catch (error) {
      if (!_disposed) reportError(error);
      return false;
    }
  }

  Future<void> refreshSessions({
    String? query,
    bool more = false,
    bool? includeArchived,
  }) async {
    if (!authenticated || (more && loadingSessions)) return;
    final client = api!;
    final includeArchivedSessions = includeArchived ?? _includeArchivedSessions;
    _includeArchivedSessions = includeArchivedSessions;
    final epoch = _epoch, searchEpoch = ++_searchEpoch;
    if (query != null) search = query.trim();
    loadingSessions = true;
    _notifyConversations();
    try {
      if (!more) {
        await _loadServerConversationCategories(epoch: epoch, client: client);
      }
      final data = await client.sessions(
        offset: more ? _sessionOffset : 0,
        search: search,
        includeArchived: includeArchivedSessions,
      );
      if (!_valid(epoch) || searchEpoch != _searchEpoch) return;
      final serverRows = asList(
        data[search.isEmpty ? 'sessions' : 'results'],
      ).map((s) => Conversation.fromJson(asMap(s))).toList();
      final rows = serverRows
          .where(
            (row) =>
                !_invalidatedSessions.contains(row.id) &&
                !isPersonWorker(row.id),
          )
          .map((row) {
            final verified = _verifiedMetadata[row.id];
            if (verified != null && searchEpoch <= verified.$1) {
              return verified.$2;
            }
            _verifiedMetadata.remove(row.id);
            return row;
          })
          .toList();
      if (!more) {
        conversationCategories.clear();
        pinnedConversationIds.clear();
        archivedConversationIds.clear();
      }
      for (final row in rows) {
        _setConversationOrganization(
          row.id,
          pinned: row.isPinned,
          archived: row.isArchived,
        );
        final category = conversationCategory(row);
        if (category.isNotEmpty) {
          conversationCategories[row.id] = category;
        }
      }
      _sessionOffset = (more ? _sessionOffset : 0) + serverRows.length;
      if (!more) _sessionOffset = serverRows.length;
      final local = _states.values
          .where(
            (s) =>
                s.profile == profile &&
                s.conversation != null &&
                (_tasks[_key(s)]?.active ?? s.timeline.working) &&
                !rows.any((r) => r.id == s.id) &&
                (search.isEmpty ||
                    s.conversation!.title.toLowerCase().contains(
                      search.toLowerCase(),
                    )),
          )
          .map((s) => s.conversation!);
      // A normal refresh is authoritative: do not retain deleted server rows.
      // Only locally active runs are merged because they may not be indexed yet.
      final merged = [if (more) ...conversations, ...local, ...rows];
      conversations = {for (final s in merged) s.id: s}.values.toList();
      _sortConversations();
      for (final row in rows) {
        final state = _findState(row.id);
        if (state != null) state.conversation = row;
      }
      hasMoreSessions = search.isEmpty && flag(data['hasMore']);
    } catch (e) {
      if (_valid(epoch) && searchEpoch == _searchEpoch) reportError(e);
    } finally {
      if (_valid(epoch) && searchEpoch == _searchEpoch) {
        loadingSessions = false;
        _notifyConversations();
      }
    }
  }

  void _resetChat({bool preserve = true}) {
    transcription.cancel();
    unawaited(speech.stop());
    if (preserve) _cacheView();
    _chatEpoch++;
    _navigationRevision++;
    _view = ConversationState(profile);
  }

  void newChat() {
    if (busy) return;
    _resetChat();
    selectedModel = _newChatModel;
    engine = _newChatEngine;
    _view.agentMode = agentModes.contains(_newChatMode)
        ? _newChatMode
        : agentModes.firstOrNull ?? 'scoped';
    if (agentMode == 'global' && selectedModel?.native != true) {
      selectedModel = null;
    }
    reasoningEffort = _newChatReasoning;
    error = null;
    unawaited(refreshAgents());
    _notify();
  }

  Future<void> openConversation(Conversation conversation) async {
    if (isPersonWorker(conversation.id)) {
      reportError('私有 BOT 执行请从任务详情查看');
      return;
    }
    if (isPersonMain(conversation.id)) {
      if (!botsEnabled) {
        workspaceNotice = 'BOT 功能尚未通过此版本验收，请在 Studio 使用';
        _notify();
        return;
      }
      personToOpen = conversation.id;
      _notify();
      return;
    }
    if (busy) return;
    transcription.cancel();
    unawaited(speech.stop());
    if (conversation.profile != profile) {
      await switchProfile(conversation.profile);
      if (!authenticated || conversation.profile != profile) return;
    }
    if (_invalidatedSessions.contains(conversation.id)) {
      workspaceNotice = '会话已删除或不可访问，请刷新后重试。';
      _notify();
      return;
    }
    _cacheView();
    _chatEpoch++;
    _navigationRevision++;
    final state = _states.putIfAbsent(
      _stateKey(profile, conversation.id),
      () => ConversationState(profile)..id = conversation.id,
    );
    _view = state;
    current = conversation;
    state.agentMode = conversation.agentMode;
    if (state.timeline.messages.isEmpty) {
      state.timeline.contextUsage = conversation.contextUsage;
    }
    engine = conversation.agent.isEmpty
        ? 'hermes'
        : AgentChoice.canonicalId(conversation.agent);
    if (state.model == null) {
      selectedModel = agentMode == 'global'
          ? ModelChoice(
              id: conversation.model,
              provider: '',
              label: conversation.model,
              native: true,
              reasoningEfforts: const [],
            )
          : models
                    .where(
                      (m) =>
                          m.id == conversation.model &&
                          m.provider == conversation.provider,
                    )
                    .firstOrNull ??
                (conversation.model.isEmpty
                    ? _newChatModel
                    : ModelChoice(
                        id: conversation.model,
                        provider: conversation.provider,
                        label: conversation.model,
                        apiMode: conversation.apiMode,
                      ));
      if (agentMode == 'scoped' && conversation.apiMode.isNotEmpty) {
        selectedModel = selectedModel?.withApiMode(conversation.apiMode);
      }
      reasoningEffort = conversation.reasoningEffort;
    }
    if (state.draft.scrollOffset > 120 && state.timeline.messages.isNotEmpty) {
      beginReadingWindow();
    }
    error = null;
    _notify();
    // An active conversation must be hydrated by a single snapshot + replay,
    // not first painted from a partial DB page then immediately replaced.
    final active =
        state.timeline.working || (_tasks[_key(state)]?.active ?? false);
    if (state.timeline.messages.isEmpty && !(connected && active)) {
      await _loadHistoryState(state);
    }
    if (_view != state || !authenticated || state.profile != profile) return;
    if (connected) _resumeState(state);
  }

  Future<void> loadHistory({bool more = false}) =>
      _loadHistoryState(_view, more: more);

  Future<void> reconcileMessageDeletion(String id) async {
    final state = _findState(id), epoch = _epoch;
    if (state == null) return;
    state.loadRequest++;
    state.loading = false;
    _invalidateReadingWindow(state);
    _notify();
    await _loadHistoryState(state);
    if (!_valid(epoch)) return;
    if (connected && _findState(id) == state) _resumeState(state);
    await refreshSessions();
  }

  Future<void> retryEarlierHistory() async {
    if (!authenticated ||
        !connected ||
        syncing ||
        loadingMessages ||
        !hasMoreMessages) {
      return;
    }
    _view.historyPageError = null;
    await _loadHistoryState(_view, more: true);
  }

  Future<void> _loadHistoryState(
    ConversationState state, {
    bool more = false,
  }) async {
    final sid = state.id, client = api;
    if (sid == null ||
        state.loading ||
        client == null ||
        state.profile != profile ||
        state.syncing ||
        (more &&
            (!connected || !state.hasMore || state.historyPageError != null))) {
      return;
    }
    final epoch = _epoch,
        revision = state.revision,
        requestId = ++state.loadRequest;
    state.loading = true;
    state.lastHistoryLoadSucceeded = false;
    if (state == _view) _notify();
    try {
      final page = await client.messages(sid, offset: more ? state.offset : 0);
      if (!_valid(epoch) ||
          state.loadRequest != requestId ||
          (!more && state.revision != revision) ||
          client != api) {
        return;
      }
      if (!more && page.messages.isEmpty && !page.authoritativeTotal) {
        state.historyPageError = '历史响应缺少权威总数，请重试';
        return;
      }
      if (more && page.hasMore && page.offset <= state.offset) {
        // Malformed/non-advancing pages must not cause an automatic request loop.
        state.historyPageError = '历史分页未推进，请重试';
        return;
      }
      final target = more
          ? state.readingTimeline ?? state.timeline
          : state.timeline;
      if (!more &&
          page.authoritativeTotal &&
          page.total == 0 &&
          page.messages.isEmpty) {
        _invalidateReadingWindow(state);
      } else if (more) {
        state.historyPageError = null;
        target.prepend(page.messages);
        if (!identical(target, state.timeline)) {
          state.timeline.prepend(page.messages);
          state.timeline.mergeTaskPlans(page.taskPlans);
        }
      } else {
        target.replace(page.messages, keepOlder: page.hasMore);
      }
      target.mergeTaskPlans(page.taskPlans);
      state.lastHistoryLoadSucceeded = true;
      if (more ||
          state.offset <= page.offset ||
          state.timeline.messages.length <= page.messages.length) {
        state.offset = page.offset;
        state.hasMore = page.hasMore;
      }
    } catch (e) {
      if (_valid(epoch) && state.loadRequest == requestId && client == api) {
        if (more) {
          state.historyPageError = '较早消息加载失败，请重试';
        } else if (state == _view && state.revision == revision) {
          reportError(e);
        }
      }
    } finally {
      if (_valid(epoch) && state.loadRequest == requestId) {
        state.loading = false;
        if (state == _view) _notify();
      }
    }
  }

  Future<void> chooseReasoningEffort(String value) async {
    if (!canConfigure || !availableReasoningEfforts.containsKey(value)) return;
    // Native effort choices require the selected model's advertised catalog.
    // In particular, an existing global session keeps its saved effort read-only.
    if (agentMode == 'global' && sessionId != null) return;
    final state = _view, epoch = _epoch;
    busy = true;
    _notify();
    try {
      if (state.id != null) await api!.setReasoningEffort(state.id!, value);
      if (!_valid(epoch) || _view != state) return;
      reasoningEffort = value;
      await _rememberChoice();
    } catch (e) {
      if (_valid(epoch) && _view == state) reportError(e);
    } finally {
      if (_valid(epoch)) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> chooseApiMode(String mode) async {
    final model = selectedModel;
    if (model == null ||
        !model.canOverrideApiMode ||
        !const {
          'chat_completions',
          'codex_responses',
          'anthropic_messages',
          'bedrock_converse',
          'codex_app_server',
        }.contains(mode)) {
      return;
    }
    await chooseModel(model.withApiMode(mode));
  }

  Future<void> chooseModel(ModelChoice model) async {
    if (!canConfigure) return;
    _selectionGeneration++;
    if ((agentMode == 'global') != model.native) {
      reportError('原生模式需要使用 Agent 的模型目录');
      return;
    }
    final epoch = _epoch, chatEpoch = _chatEpoch;
    busy = true;
    _notify();
    try {
      if (current != null) await api!.setModel(current!.id, model);
      if (_valid(epoch) && chatEpoch == _chatEpoch) {
        selectedModel = model;
        reasoningEffort = '';
        await _rememberChoice();
      }
    } catch (e) {
      if (_valid(epoch)) reportError(e);
    } finally {
      if (_valid(epoch)) {
        busy = false;
        _notify();
      }
    }
  }

  Future<void> chooseEngine(String value) async {
    if (sessionId == null &&
        !working &&
        !agentsLoading &&
        agentsError == null &&
        availableAgents.any((a) => a.id == value)) {
      final state = _view, epoch = _epoch, selection = ++_selectionGeneration;
      await _rememberChoice();
      if (!_valid(epoch) ||
          _view != state ||
          sessionId != null ||
          selection != _selectionGeneration) {
        return;
      }
      engine = value;
      _view.agentMode = null;
      selectedModel = agentMode == 'global' ? null : models.firstOrNull;
      reasoningEffort = '';
      _choiceLoading = true;
      try {
        await _restoreAgentChoice();
        await _rememberChoice();
      } finally {
        state.selectionLoading = false;
        _notify();
      }
      if (agentMode == 'global') unawaited(refreshNativeModels());
      _notify();
    }
  }

  bool isBridgeCommand(String input) =>
      engine == 'hermes' && readCommandName(input) != null;

  bool get canQueue =>
      authenticated &&
      profiles.isNotEmpty &&
      connected &&
      !syncing &&
      !loadingMessages &&
      !busy &&
      current?.canContinue != false &&
      currentAgentAvailable &&
      working &&
      !_view.awaitingStart;

  bool canSubmit(String input) =>
      canSend ||
      canQueue ||
      (isBridgeCommand(input) &&
          authenticated &&
          profiles.isNotEmpty &&
          connected &&
          !syncing &&
          !loadingMessages &&
          !busy &&
          current?.canContinue != false &&
          currentAgentAvailable &&
          working);

  bool send(String input, {List<Map<String, dynamic>> attachments = const []}) {
    input = input.trim();
    if ((input.isEmpty && attachments.isEmpty) || !canSubmit(input)) {
      return false;
    }
    if (input.length > 64000) {
      reportError('消息过长，请拆分后发送（最多 64000 字符）');
      return false;
    }
    final queued = working && !isBridgeCommand(input);
    if (queued && !canQueue) return false;
    if (working && isBridgeCommand(input) && attachments.isNotEmpty) {
      return false;
    }
    final command = isBridgeCommand(input) && attachments.isEmpty;
    final sid = sessionId ?? const Uuid().v4();
    final queueId = const Uuid().v4();
    try {
      transport.emit('run', {
        'input': attachments.isEmpty
            ? input
            : [
                if (input.isNotEmpty) {'type': 'text', 'text': input},
                ...attachments,
              ],
        'session_id': sid,
        'profile': profile,
        'queue_id': queueId,
        if (engine != 'hermes') 'agent_id': engine,
        if (engine != 'hermes') 'source': 'coding_agent',
        if (engine != 'hermes' && engine != StudioProtocol.builtInAgentId)
          'mode': agentMode,
        'reasoning_effort': reasoningEffort,
        if (agentMode == 'global') 'model': selectedModel?.id ?? '',
        if (agentMode == 'scoped' && selectedModel != null)
          'model': selectedModel!.id,
        if (selectedModel != null && agentMode == 'scoped')
          'provider': selectedModel!.provider,
        if (agentMode == 'scoped' && selectedModel?.apiMode.isNotEmpty == true)
          'api_mode': selectedModel!.apiMode,
      });
      _chatEpoch++;
      _view.revision++;
      if (queued) {
        timeline.queue = [
          ...timeline.queue,
          QueuedMessage(
            queueId,
            input,
            status: 'sending',
            attachments: MessageAttachment.parse(attachments),
          ),
        ];
        final state = _view;
        state.queueTimer?.cancel();
        state.queueTimer = Timer(const Duration(seconds: 15), () {
          if (_disposed || state.profile != profile) return;
          state.timeline.queue = state.timeline.queue
              .map((q) => q.status == 'sending' ? q.withStatus('uncertain') : q)
              .toList();
          if (connected) _resumeState(state);
          _notify();
        });
        _notify();
        return true;
      }
      if (!command) {
        _lastSubmittedInput = input;
        _lastSubmittedAttachments = List.of(attachments);
      }
      sessionId = sid;
      if (command) {
        timeline.messages = [
          ...timeline.messages,
          ChatMessage(id: 'local:$queueId', role: 'command', content: input),
        ];
      } else {
        timeline.begin(
          [
            input,
            if (attachments.isNotEmpty) messageText(attachments),
          ].where((s) => s.isNotEmpty).join('\n'),
          'local:$queueId',
          attachments: MessageAttachment.parse(attachments),
        );
      }
      final state = _view;
      state.conversation ??= Conversation(
        id: sid,
        title: input.isEmpty
            ? '附件对话'
            : String.fromCharCodes(input.runes.take(48)),
        profile: profile,
        agent: engine,
        source: engine == 'hermes' ? '' : 'coding_agent',
        agentMode: agentMode,
        apiMode: agentMode == 'scoped' ? selectedModel?.apiMode ?? '' : '',
        model: selectedModel?.id ?? '',
        provider: selectedModel?.provider ?? '',
        reasoningEffort: reasoningEffort,
      );
      if (!conversations.any((c) => c.id == sid)) {
        conversations = [state.conversation!, ...conversations];
      }
      _tasks[_key(state)] = timeline.working
          ? ConversationTaskStatus.running
          : ConversationTaskStatus.idle;
      error = null;
      if (!command) {
        state.awaitingStart = true;
        state.submittedAt = DateTime.now();
        state.runTimer?.cancel();
        final epoch = _epoch;
        state.runTimer = Timer(const Duration(seconds: 25), () {
          if (!_valid(epoch) || !state.timeline.working) return;
          state.awaitingStart = false;
          state.timeline.markUncertain();
          _tasks[_key(state)] = ConversationTaskStatus.checking;
          if (connected && state.profile == profile) _resumeState(state);
          _notify();
        });
      }
      _notify();
      return true;
    } catch (e) {
      reportError(e);
      return false;
    }
  }

  void stop({String? expectedSession}) {
    if (!connected ||
        sessionId == null ||
        current?.canContinue == false ||
        (expectedSession != null && expectedSession != sessionId)) {
      return;
    }
    try {
      transport.emit('abort', {'session_id': sessionId});
      timeline.activity = '正在停止';
      _notify();
    } catch (e) {
      reportError(e);
    }
  }

  void _resumeState(ConversationState state) {
    if (state.id == null ||
        !connected ||
        state.profile != profile ||
        state.syncing ||
        state.awaitingStart) {
      return;
    }
    state.syncing = true;
    state.loadRequest++;
    state.loading = false;
    state.timeline.markUncertain();
    state.syncTimer?.cancel();
    final epoch = _epoch;
    state.syncTimer = Timer(const Duration(seconds: 20), () {
      if (!_valid(epoch)) return;
      state.syncing = false;
      state.timeline.markUncertain();
      _tasks[_key(state)] = ConversationTaskStatus.checking;
      if (state == _view) error = '同步超时，请重新连接；消息不会自动重发。';
      _notify();
    });
    try {
      transport.emit('resume', {'session_id': state.id});
    } catch (e) {
      state.syncing = false;
      state.syncTimer?.cancel();
      if (state == _view) reportError(e);
    }
    _notify();
  }

  void _recoverSessions() {
    for (final state in _states.values.toList()) {
      if (state != _view &&
          state.profile == profile &&
          (state.timeline.working ||
              state.timeline.interaction != null ||
              (_tasks[_key(state)]?.active ?? false))) {
        _resumeState(state);
      }
    }
    _resumeState(_view);
  }

  void onForeground() {
    foreground = true;
    if (!authenticated) return;
    if (api != null && !sessionSync.transport.connected) {
      sessionSync.connect(api!);
    } else {
      sessionSync.refresh();
    }
    if (sessionId == null) unawaited(refreshAgents());
    if (connected) {
      _recoverSessions();
    } else {
      // A foreground transition is an explicit opportunity to recover a
      // socket that was disposed by the platform (or by a network-loss
      // boundary). `isStarted` only means that a transport object exists; it
      // does not mean that its underlying socket is still reconnectable.
      // Rebuild it when the app is actually offline, while leaving a healthy
      // connection untouched to avoid needless disconnect/reconnect flashes.
      reconnect();
    }
  }

  void _activity(
    String id,
    ConversationTaskStatus status, {
    int timestamp = 0,
  }) {
    if (id.isEmpty) return;
    final key = _stateKey(profile, id);
    if (timestamp > 0 && timestamp < (_activityTimes[key] ?? 0)) return;
    if (timestamp > 0) _activityTimes[key] = timestamp;
    _tasks[key] = status;
  }

  void _event(String event, Map<String, dynamic> data) {
    if (event == 'connected') {
      connected = true;
      for (final state in {..._states.values, _view}) {
        state.syncing = false;
      }
      _recoverSessions();
      _notify();
      return;
    }
    if (event == 'disconnected' || event == 'connection.error') {
      connected = false;
      for (final state in {..._states.values, _view}) {
        state.timeline.markUncertain();
        state.awaitingStart = false;
        state.timeline.queue = state.timeline.queue
            .map((q) => q.status == 'sending' ? q.withStatus('uncertain') : q)
            .toList();
        state.cancelTimers();
        state.syncing = false;
      }
      if (event == 'connection.error' &&
          text(data['error']).toLowerCase().contains('auth')) {
        unawaited(logout(expired: true));
        return;
      }
      // Socket.IO retries transient failures automatically. Keep the chat
      // readable and let the thin AppBar line communicate the transient
      // state instead of interrupting the conversation with a banner.
      _notify();
      return;
    }
    if (text(data['profile']).isNotEmpty && text(data['profile']) != profile) {
      return;
    }
    if (event == 'session.activity.snapshot') {
      final timestamp = integer(data['timestamp']);
      final running = <String>{};
      for (final row in asList(data['sessions']).map(asMap)) {
        final id = text(row['session_id']);
        if (id.isEmpty || row['status'] != 'running') continue;
        running.add(id);
        _activity(id, ConversationTaskStatus.running, timestamp: timestamp);
      }
      // A snapshot is a point-in-time view. Missing cached runs are unknown,
      // never proof of completion; reconcile them via resume.
      for (final state in _states.values.toList()) {
        if (state.profile != profile ||
            state.id == null ||
            running.contains(state.id) ||
            state.awaitingStart ||
            (state.submittedAt != null &&
                timestamp > 0 &&
                timestamp < state.submittedAt!.millisecondsSinceEpoch)) {
          continue;
        }
        if (state.timeline.working || (_tasks[_key(state)]?.active ?? false)) {
          _activity(
            state.id!,
            ConversationTaskStatus.checking,
            timestamp: timestamp,
          );
          _resumeState(state);
        }
      }
      _notify();
      return;
    }
    final sid = text(data['session_id']);
    if (event == 'session.activity') {
      final status = switch (text(data['status'])) {
        'running' => ConversationTaskStatus.running,
        'completed' => ConversationTaskStatus.completed,
        'failed' => ConversationTaskStatus.failed,
        _ => null,
      };
      if (status == null || sid.isEmpty) return;
      final stamp = integer(data['timestamp']);
      if (stamp > 0 && stamp < (_activityTimes[_stateKey(profile, sid)] ?? 0)) {
        return;
      }
      final state = _findState(sid);
      if (state?.submittedAt != null &&
          stamp > 0 &&
          stamp < state!.submittedAt!.millisecondsSinceEpoch) {
        return;
      }
      _activity(sid, status, timestamp: stamp);
      if (state != null &&
          !state.syncing &&
          ((status == ConversationTaskStatus.running &&
                  !state.timeline.working) ||
              (!status.active && state.timeline.working))) {
        _resumeState(state);
      }
      _notify();
      return;
    }
    final state = _findState(sid);
    if (state == null || state.profile != profile) {
      if (['approval.resolved', 'clarify.resolved'].contains(event) &&
          _tasks[_stateKey(profile, sid)] == ConversationTaskStatus.waiting) {
        _activity(sid, ConversationTaskStatus.running);
        _notify();
      }
      // Profile-wide interaction broadcasts can arrive before a conversation
      // has been opened. Mark its list entry; resume hydrates the prompt on tap.
      if (['approval.requested', 'clarify.requested'].contains(event) &&
          conversations.any((c) => c.id == sid) &&
          (data['remaining_timeout_ms'] == null ||
              integer(data['remaining_timeout_ms']) > 0)) {
        _activity(sid, ConversationTaskStatus.waiting);
        _notify();
      }
      return;
    }
    if (event == 'session.command') {
      state.awaitingStart = false;
      state.timeline.apply(event, data);
      state.revision++;
      state.runTimer?.cancel();
      _activity(
        sid,
        state.timeline.working
            ? ConversationTaskStatus.running
            : data['ok'] == false
            ? ConversationTaskStatus.failed
            : ConversationTaskStatus.idle,
      );
      if (data['ok'] != false &&
          data['action'] == 'title' &&
          data['title'] is String) {
        final old = state.conversation;
        if (old != null) {
          final renamed = Conversation(
            id: old.id,
            title: text(data['title']),
            profile: old.profile,
            agent: old.agent,
            source: old.source,
            model: old.model,
            provider: old.provider,
            agentMode: old.agentMode,
            apiMode: old.apiMode,
            reasoningEffort: old.reasoningEffort,
          );
          state.conversation = renamed;
          conversations = conversations
              .map((c) => c.id == sid ? renamed : c)
              .toList();
        }
      }
      if (data['ok'] != false && data['action'] == 'clear') {
        state.loadRequest++;
        state.loading = false;
        _invalidateReadingWindow(state, clearTimeline: false);
        if (flag(data['clearHistory'])) {
          state.offset = 0;
          state.hasMore = false;
        }
      }
      if (data['ok'] != false && data['action'] == 'branch') {
        final branch = asMap(data['branchSession']);
        final id = text(data['newSessionId'] ?? branch['id']);
        if (id.isNotEmpty) {
          final conversation = Conversation.fromJson({
            ...branch,
            'id': id,
            'profile': state.profile,
            'title': data['newSessionTitle'] ?? branch['title'] ?? 'Branch',
          });
          conversations = [
            conversation,
            ...conversations.where((c) => c.id != id),
          ];
          // A late response must not hijack a different conversation.
          if (state == _view) unawaited(openConversation(conversation));
        }
      }
      _notify();
      return;
    }
    if (event == 'resumed') {
      state.awaitingStart = false;
      state.syncTimer?.cancel();
      state.runTimer?.cancel();
      state.syncing = false;
      state.loading = false;
      state.revision++;
      state.loadRequest++;
      if (state == _view) _chatEpoch++;
      state.queueTimer?.cancel();
      final cleared =
          data['messages'] is List &&
          asList(data['messages']).isEmpty &&
          data['messageTotal'] == 0 &&
          data['messagesCached'] != true &&
          data['isWorking'] != true;
      if (cleared) _invalidateReadingWindow(state);
      state.timeline.resume(
        cleared
            ? {...data, 'events': <dynamic>[], 'taskPlans': <dynamic>[]}
            : data,
      );
      if (state.returningLatest) {
        state.readingTimeline = null;
        state.returningLatest = false;
        state.hasNewerMessages = false;
        state.draft.scrollOffset = 0;
      } else if (state.readingTimeline != null) {
        final previous = {
          for (final message in state.readingTimeline!.messages)
            message.id: message.content,
        };
        state.hasNewerMessages =
            state.hasNewerMessages ||
            state.timeline.messages.any(
              (message) => previous[message.id] != message.content,
            );
      }
      _armInteraction(state);
      final loaded = integer(data['messageLoadedCount']);
      state.readingTimeline?.mergeVisibleState(state.timeline);
      if (state.readingTimeline == null && data['messages'] is List) {
        state.offset = loaded == 0 ? asList(data['messages']).length : loaded;
        state.hasMore = flag(data['hasMoreBefore']);
      }
      if (!cleared &&
          state.readingTimeline != null &&
          data['messages'] is List &&
          asList(data['messages']).isEmpty &&
          data['messagesCached'] != true &&
          !state.timeline.working) {
        unawaited(_loadHistoryState(state));
      }
      if (data.containsKey('reasoning_effort')) {
        state.reasoningEffort = text(data['reasoning_effort']);
      }
      if (data.containsKey('agent_mode')) {
        state.agentMode = sessionAgentMode(
          data['agent_mode'],
          fallback:
              state.agentMode ?? state.conversation?.agentMode ?? 'scoped',
        );
      }
      final model = text(data['model']), provider = text(data['provider']);
      if (model.isNotEmpty ||
          (state.agentMode == 'global' && data.containsKey('model'))) {
        state.model = state.agentMode == 'global'
            ? ModelChoice(
                id: model,
                provider: '',
                label: model,
                native: true,
                reasoningEfforts: const [],
              )
            : models
                      .where((m) => m.id == model && m.provider == provider)
                      .firstOrNull ??
                  ModelChoice(
                    id: model,
                    provider: provider,
                    label: model,
                    apiMode: text(data['api_mode']),
                  );
        if (state.agentMode != 'global' && data.containsKey('api_mode')) {
          state.model = state.model?.withApiMode(text(data['api_mode']));
        }
      }
      final status = state.timeline.interaction != null
          ? ConversationTaskStatus.waiting
          : state.timeline.working || integer(data['queueLength']) > 0
          ? ConversationTaskStatus.running
          : state.timeline.messages.any((m) => m.delivery == 'uncertain')
          ? ConversationTaskStatus.checking
          : state.timeline.messages
                    .where((m) => m.role == 'user')
                    .lastOrNull
                    ?.delivery ==
                'failed'
          ? ConversationTaskStatus.failed
          : ConversationTaskStatus.idle;
      _activity(sid, status);
      _notify();
      return;
    }
    if (event == 'run.failed' &&
        state.syncing &&
        text(data['run_id']).isEmpty) {
      state.syncing = false;
      state.syncTimer?.cancel();
      _activity(sid, ConversationTaskStatus.checking);
      if (state == _view) {
        error = text(data['error']).isEmpty
            ? '同步会话失败，请重新连接核对'
            : text(data['error']);
      }
      _notify();
      return;
    }
    final failedQueued =
        event == 'run.failed' &&
        state.timeline.queue.any((q) => q.id == text(data['queue_id']));
    if (!state.timeline.apply(event, data)) return;
    state.readingTimeline?.mergeVisibleState(state.timeline);
    if (state.readingTimeline != null && event.startsWith('message.')) {
      state.hasNewerMessages = true;
    }
    if (failedQueued) {
      _notify();
      return;
    }
    if (event == 'run.queued') {
      state.queueTimer?.cancel();
      _notify();
      return;
    }
    if (['run.started', 'message.delta', 'message.interim'].contains(event)) {
      state.awaitingStart = false;
      state.revision++;
      state.runTimer?.cancel();
      _activity(sid, ConversationTaskStatus.running);
    }
    if (['approval.requested', 'clarify.requested'].contains(event) &&
        state.timeline.interaction != null) {
      state.awaitingStart = false;
      state.runTimer?.cancel();
      _armInteraction(state);
      _activity(sid, ConversationTaskStatus.waiting);
    }
    if (['approval.resolved', 'clarify.resolved'].contains(event)) {
      state.responseTimer?.cancel();
      _armInteraction(state);
      _activity(
        sid,
        state.timeline.interaction != null
            ? ConversationTaskStatus.waiting
            : ConversationTaskStatus.running,
      );
    }
    if (['run.completed', 'run.failed', 'abort.completed'].contains(event)) {
      state.awaitingStart = false;
      state.runTimer?.cancel();
      state.syncing = false;
      state.syncTimer?.cancel();
      state.revision++;
      final queued =
          integer(data['queue_remaining'] ?? data['queue_length']) > 0 ||
          state.timeline.queue.isNotEmpty;
      if (queued) state.timeline.working = true;
      _activity(
        sid,
        queued
            ? ConversationTaskStatus.running
            : event == 'run.failed'
            ? ConversationTaskStatus.failed
            : ConversationTaskStatus.completed,
      );
      if (state == _view &&
          event != 'run.failed' &&
          !queued &&
          state.timeline.queue.isEmpty) {
        unawaited(_loadHistoryState(state));
      }
      unawaited(refreshSessions());
    }
    final streaming = [
      'message.delta',
      'message.interim',
      'reasoning.delta',
      'thinking.delta',
    ].contains(event);
    if (state != _view && streaming) return;
    if (streaming) {
      _notifyActiveChat(batch: true);
    } else {
      _notifyDomains(activeChat: true, conversations: true, workspace: true);
    }
  }

  void respondToInteraction(
    String response, {
    String? expectedSession,
    String? expectedInteraction,
  }) {
    final pending = timeline.interaction;
    if (pending == null ||
        !connected ||
        syncing ||
        !timeline.canApprove(response) ||
        current?.canContinue == false ||
        (expectedSession != null && expectedSession != sessionId)) {
      return;
    }
    final approval = pending['kind'] == 'approval.requested';
    if (expectedInteraction != null &&
        expectedInteraction !=
            text(pending[approval ? 'approval_id' : 'clarify_id'])) {
      return;
    }
    try {
      transport.emit(approval ? 'approval.respond' : 'clarify.respond', {
        'session_id': sessionId,
        if (approval) 'approval_id': pending['approval_id'],
        if (!approval) 'clarify_id': pending['clarify_id'],
        approval ? 'choice' : 'response': response,
      });
      // Keep prompt locked until authoritative success/failure; do not double-submit.
      timeline.interactionSubmitting = true;
      timeline.interactionError = null;
      final state = _view;
      state.responseTimer?.cancel();
      state.responseTimer = Timer(const Duration(seconds: 15), () {
        if (_disposed || state.timeline.interaction != pending) return;
        // Outcome unknown: stay locked until authoritative resume/result.
        state.timeline.interactionSubmitting = true;
        state.timeline.interactionError = '审批响应超时，请同步状态后重试；不会自动重发';
        _notify();
      });
      timeline.activity = '等待服务器确认';
      _notify();
    } catch (e) {
      reportError(e);
    }
  }

  void _armInteraction(ConversationState state) {
    state.interactionTimer?.cancel();
    final deadline = state.timeline.interactionDeadline;
    if (state.timeline.interaction == null || deadline == null) return;
    final duration = deadline.difference(DateTime.now());
    state.interactionTimer = Timer(
      duration.isNegative ? Duration.zero : duration,
      () {
        if (_disposed || state.timeline.interaction == null) return;
        state.timeline.interactionSubmitting = false;
        state.timeline.interactionError = '审批已过期，请同步会话';
        _notify();
      },
    );
  }

  void syncCurrentConversation() => _resumeState(_view);

  void cancelQueued(String id, {required String expectedSession}) {
    if (!connected ||
        syncing ||
        expectedSession != sessionId ||
        current?.canContinue == false) {
      return;
    }
    if (!timeline.queue.any((q) => q.id == id && q.status == 'queued')) return;
    try {
      timeline.queue = timeline.queue
          .map((q) => q.id == id ? q.withStatus('canceling') : q)
          .toList();
      _notify();
      transport.emit('cancel_queued_run', {
        'session_id': sessionId,
        'queue_id': id,
      });
      final state = _view;
      state.queueTimer?.cancel();
      state.queueTimer = Timer(const Duration(seconds: 15), () {
        if (!_disposed && state.profile == profile && connected) {
          _resumeState(state);
        }
      });
    } catch (e) {
      timeline.queue = timeline.queue
          .map((q) => q.id == id ? q.withStatus('queued') : q)
          .toList();
      reportError(e);
    }
  }

  Future<void> renameConversation(
    Conversation conversation,
    String title,
  ) async {
    if (title.trim().isEmpty) return;
    final epoch = _epoch;
    try {
      await api!.rename(conversation.id, title.trim());
      if (!_valid(epoch)) return;
      if (current?.id == conversation.id) {
        current = Conversation(
          id: conversation.id,
          title: title.trim(),
          profile: conversation.profile,
          agent: conversation.agent,
          source: conversation.source,
          model: conversation.model,
          provider: conversation.provider,
          agentMode: conversation.agentMode,
          apiMode: conversation.apiMode,
          reasoningEffort: conversation.reasoningEffort,
        );
      }
      await refreshSessions();
    } catch (e) {
      if (_valid(epoch)) reportError(e);
    }
  }

  Future<void> deleteConversation(Conversation conversation) async {
    if (taskStatus(conversation).active) return;
    final epoch = _epoch;
    try {
      await api!.delete(conversation.id);
      if (!_valid(epoch)) return;
      final removed = _states.remove(
        _stateKey(conversation.profile, conversation.id),
      );
      removed?.cancelTimers();
      _tasks.remove(_stateKey(conversation.profile, conversation.id));
      if (sessionId == conversation.id) _resetChat(preserve: false);
      await refreshSessions();
    } catch (e) {
      if (_valid(epoch)) reportError(e);
    }
  }

  Future<bool> updateCredentials(
    String currentPassword,
    String replacement, {
    bool username = false,
  }) async {
    if (busy) return false;
    busy = true;
    _notify();
    final epoch = _epoch;
    try {
      if (username) {
        await api!.changeUsername(currentPassword, replacement.trim());
      } else {
        await api!.changePassword(currentPassword, replacement);
      }
      if (!_valid(epoch)) return false;
      await logout();
      error = '账号信息已更新，请使用新凭据登录';
      _notify();
      return true;
    } catch (e) {
      if (_valid(epoch)) reportError(e);
      return false;
    } finally {
      busy = false;
      _notify();
    }
  }

  Future<void> setLanguage(String value) async {
    if (!const ['zh', 'en'].contains(value) || value == language) return;
    language = value;
    _notifyAuth();
    await _writeStorage(() => storage.saveLanguage(value));
  }

  Future<void> setTheme(String value) async {
    theme = value;
    _notifyAuth();
    await storage.saveTheme(value);
  }

  Future<void> logout({
    bool expired = false,
    bool preserveServer = false,
  }) async {
    final oldServer = api?.address.value;
    if (api != null) savedLocalHttp = api!.address.allowLocalHttp;
    if (!preserveServer && oldServer != null) {
      servers = [
        for (final record in servers)
          if (record['server'] == oldServer)
            {...record, 'token': ''}
          else
            record,
      ];
    }
    final records = List<Map<String, dynamic>>.of(servers);
    _disposePersons();
    _epoch++;
    _searchEpoch++;
    transport.dispose();
    _disposeStates();
    api?.close();
    api = null;
    account = null;
    profiles = [];
    models = [];
    _newChatModel = null;
    _newChatEngine = StudioProtocol.builtInAgentId;
    _newChatReasoning = '';
    workspaceNotice = null;
    conversations = [];
    pinnedConversationIds.clear();
    archivedConversationIds.clear();
    conversationCategories.clear();
    conversationCategoryNames.clear();
    conversationCategoryById.clear();
    _includeArchivedSessions = false;
    selectedModel = null;
    sttProvider = null;
    _clearAgents();
    _resetChat(preserve: false);
    connected = false;
    busy = preserveServer;
    loadingSessions = false;
    search = '';
    error = expired ? '登录已过期或已失效，请重新登录' : null;
    _notify();
    try {
      await _writeStorage(() async {
        try {
          await storage.saveServers(records);
        } finally {
          // Still attempt to remove the active session if the record write fails.
          await storage.clearSession();
        }
      });
    } catch (e) {
      reportError('本地凭据清理失败，请在系统设置中清除应用数据');
    }
  }

  @override
  void dispose() {
    _disposePersons();
    _disposed = true;
    _epoch++;
    _paintTimer?.cancel();
    _disposeStates();
    transport.dispose();
    sessionSync.removeListener(_onSessionSyncChanged);
    sessionSync.dispose();
    activeChatStore.dispose();
    conversationsStore.dispose();
    workspaceStore.dispose();
    catalogStore.dispose();
    authStore.dispose();
    api?.close();
    transcription.dispose();
    speech.dispose();
    super.dispose();
  }
}
