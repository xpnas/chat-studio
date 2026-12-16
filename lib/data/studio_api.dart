import 'dart:async';
import 'dart:io';
import 'dart:typed_data';
import 'package:http/http.dart' as http;
import '../core/server_address.dart';
import 'agent_catalog.dart';
import 'api/capabilities_api.dart';
import 'api/group_api.dart';
import 'api/management_api.dart';
import 'api/session_api.dart';
import 'api/workspace_api.dart';
import 'mobile_media.dart';
import 'models.dart';
import 'native_models.dart';
import 'protocol_capabilities.dart';
import 'studio_http_client.dart';

export 'api/capabilities_api.dart';
export 'api/group_api.dart';
export 'api/management_api.dart';
export 'api/session_api.dart';
export 'api/workspace_api.dart';
export 'studio_dtos.dart';
export 'studio_http_client.dart';

/// Unified client facade delegating transport to [StudioHttpClient] and
/// domain operations to `lib/data/api/*.dart` extensions.
class StudioApi extends StudioApiHost
    with
        SessionApiMixin,
        WorkspaceApiMixin,
        ManagementApiMixin,
        GroupApiMixin,
        CapabilitiesApiMixin {
  StudioApi(this.address, {http.Client? client}) {
    _http = StudioHttpClient(
      address,
      client: client,
      onIdentityChanged: _clearCapabilityCaches,
    );
  }

  final ServerAddress address;
  late final StudioHttpClient _http;
  @override
  final capabilities = ProtocolCapabilities();

  final _nativeModels = <String, NativeModelCatalog>{};
  final _nativeModelRequests = <String, int>{};

  // Verified against the pinned preview. Compile-time switch permits rollback.
  @override
  bool enablePluginAgents = const bool.fromEnvironment(
    'STUDIO_PLUGIN_AGENTS',
    defaultValue: true,
  );

  StudioHttpClient get httpClient => _http;
  @override
  int get identityGeneration => _http.identityGeneration;

  String get token => _http.token;
  set token(String value) => _http.token = value;

  @override
  String get profile => _http.profile;
  set profile(String value) => _http.profile = value;

  void Function()? get onUnauthorized => _http.onUnauthorized;
  set onUnauthorized(void Function()? callback) =>
      _http.onUnauthorized = callback;

  void _clearCapabilityCaches() {
    capabilities.invalidate();
    _nativeModels.clear();
    _nativeModelRequests.clear();
  }

  void resetCapabilities() => _http.resetIdentity();

  NativeModelCatalog? cachedNativeModels(String agent) => _nativeModels[agent];

  Future<NativeModelCatalog> nativeModels(
    String agent, {
    bool refresh = false,
  }) async {
    if (!AgentChoice.supportedIds.contains(agent) &&
        !(enablePluginAgents && AgentChoice.isPluginId(agent))) {
      throw const ApiException('不支持的 Agent 模型路由');
    }
    final generation = identityGeneration;
    final requestId = (_nativeModelRequests[agent] ?? 0) + 1;
    _nativeModelRequests[agent] = requestId;
    final unified =
        capabilities[ProtocolCapability.agents] == CapabilityState.supported;
    final response = await request(
      unified
          ? '/api/studio/agents/${Uri.encodeComponent(agent)}/models'
          : '/api/coding-agents/models',
      query: {if (!unified) 'agent': agent, 'refresh': '$refresh'},
    );
    if (generation != identityGeneration ||
        requestId != _nativeModelRequests[agent]) {
      throw const StaleProtocolResponse();
    }
    final data = unified
        ? response
        : asList(
            response['agents'],
          ).map(asMap).where((row) => row['agentId'] == agent).firstOrNull;
    if (data == null) {
      throw const FormatException('Native model directory missing Agent');
    }
    final catalog = NativeModelCatalog.fromJson(agent, data);
    if (catalog.usable) _nativeModels[agent] = catalog;
    return catalog;
  }

  Future<Map<String, dynamic>> readCapability(
    ProtocolCapability capability,
    String path, {
    Map<String, String>? query,
    bool Function(Object error)? isMissingRoute,
  }) => capabilities.read(
    capability,
    () => request(path, query: query),
    isMissingRoute: isMissingRoute,
  );

  void retryAgentIcons() => _http.retryAgentIcons();

  Future<Uint8List?> agentIcon(String file) => _http.agentIcon(file);

  @override
  Future<Map<String, dynamic>> request(
    String path, {
    String method = 'GET',
    Map<String, dynamic>? body,
    Map<String, String>? query,
    bool public = false,
    Duration timeout = const Duration(seconds: 25),
  }) => _http.request(
    path,
    method: method,
    body: body,
    query: query,
    public: public,
    timeout: timeout,
  );

  Future<List<Map<String, dynamic>>> uploadAttachments(
    List<LocalAttachment> attachments, {
    String? groupRoomId,
    Future<void>? cancel,
    void Function(double)? onProgress,
  }) async {
    if (attachments.isEmpty ||
        attachments.length > LocalAttachment.maxCount ||
        attachments.any(
          (f) => f.size <= 0 || f.size > LocalAttachment.maxBytes,
        ) ||
        attachments.fold<int>(0, (sum, f) => sum + f.size) >
            LocalAttachment.maxTotalBytes) {
      throw const ApiException('最多 5 个附件，单个不超过 20 MB，总计不超过 40 MB');
    }
    final scope = profile, credential = token;
    var canceled = false;
    cancel?.then((_) => canceled = true);
    final files = <http.MultipartFile>[];
    for (final file in attachments) {
      final part = await http.MultipartFile.fromPath(
        'file',
        file.path,
        filename: file.name,
      );
      if (part.length != file.size) throw const ApiException('附件已发生变化，请重新选择');
      files.add(part);
    }
    if (canceled || scope != profile || credential != token) {
      throw const ApiException('已取消：会话或 Profile 已变化');
    }
    final data = await _http.multipart(
      groupRoomId == null
          ? '/api/studio/uploads'
          : '/api/studio/group-chat/rooms/${Uri.encodeComponent(groupRoomId)}/attachments',
      files,
      cancel: cancel,
      onProgress: onProgress,
    );
    final rows = asList(data['files']).map(asMap).toList();
    if (rows.length != attachments.length ||
        rows.any((f) => text(f['path']).isEmpty)) {
      throw const ApiException('服务端未返回完整附件，请重试');
    }
    return List.generate(
      rows.length,
      (i) => {
        'type': attachments[i].isImage ? 'image' : 'file',
        'name': attachments[i].name,
        'path': text(rows[i]['path']),
        'media_type': attachments[i].mimeType,
        'size': attachments[i].size,
      },
    );
  }

  Future<String> transcribe(
    String path,
    String provider, {
    Future<void>? cancel,
    String fileName = 'voice.wav',
    String mimeType = 'audio/wav',
    int maxBytes = 4 * 1024 * 1024,
  }) async {
    final scope = profile, credential = token;
    var canceled = false;
    cancel?.then((_) => canceled = true);
    final audio = await http.MultipartFile.fromPath(
      'audio',
      path,
      filename: fileName,
      contentType: http.MediaType.parse(mimeType),
    );
    if (audio.length > maxBytes) throw const ApiException('音频超出转文字大小限制，请先分段');
    if (canceled || scope != profile || credential != token) {
      throw const ApiException('已取消：会话或 Profile 已变化');
    }
    final data = await _http.multipart(
      '/api/studio/stt/transcribe',
      [audio],
      fields: {'provider': provider},
      cancel: cancel,
    );
    if (canceled || scope != profile || credential != token) {
      throw const ApiException('已取消：会话或 Profile 已变化');
    }
    final result = text(data['text']).trim();
    if (result.isEmpty) throw const ApiException('未识别到语音，请重试');
    return result;
  }

  Uri _attachmentUri(MessageAttachment file, {bool thumbnail = false}) {
    if (file.groupRoomId.isNotEmpty) {
      final storedName = file.path.replaceAll('\\', '/').split('/').last;
      return address.uri.replace(
        pathSegments: [
          '',
          'api',
          'studio',
          'group-chat',
          'rooms',
          file.groupRoomId,
          'attachments',
          storedName,
        ],
        queryParameters: {'name': file.name},
      );
    }
    return address.uri.replace(
      path: '/api/studio/files/download',
      queryParameters: {
        'path': file.path,
        'name': file.name,
        if (thumbnail) 'variant': 'app-image',
      },
    );
  }

  /// Download to a unique temporary file, with bounded memory and backpressure.
  /// The caller owns cleanup after export; never writes to a server-supplied path.
  Future<File> downloadAttachment(
    MessageAttachment file,
    Directory directory, {
    Future<void>? cancel,
    void Function(int received, int? total)? onProgress,
    int? maxBytes,
  }) => _http.downloadToTemp(
    _attachmentUri(file),
    directory,
    cancel: cancel,
    onProgress: onProgress,
    maxBytes: maxBytes,
  );

  Future<Uint8List> attachmentBytes(
    MessageAttachment file, {
    bool thumbnail = false,
    Future<void>? cancel,
  }) => _http.previewBytes(
    _attachmentUri(file, thumbnail: thumbnail),
    cacheKey: '${file.groupRoomId}|${file.path}',
    thumbnail: thumbnail,
    cancel: cancel,
  );

  Future<Uint8List> groupWorkspaceBytes(
    String roomId,
    String path,
  ) => _http.previewBytes(
    address.uri.replace(
      path:
          '/api/studio/group-chat/rooms/${Uri.encodeComponent(roomId)}/workspace-file/content',
      queryParameters: {'path': path},
    ),
  );

  /// Official profile/user configured TTS. No provider credentials in the App.
  Future<(Uint8List, String)> synthesizeSpeech(
    String text, {
    Future<void>? cancel,
  }) => _http.synthesizeSpeech(text, cancel: cancel);

  void close() {
    resetCapabilities();
    _http.close();
  }
}
