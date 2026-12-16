import '../agent_catalog.dart';
import '../models.dart';
import '../protocol_capabilities.dart';
import '../studio_dtos.dart';
import '../studio_http_client.dart';

/// Agent management, providers, Hermes config, channels, voice, and diagnostics APIs.
mixin ManagementApiMixin on StudioApiHost {
  Future<Map<String, dynamic>> agentAvailability() =>
      request('/api/agents/availability');

  Future<List<AgentChoice>> discoverAgents() async {
    final generation = identityGeneration;
    List<AgentChoice>? descriptors;
    try {
      descriptors = await capabilities.read(
        ProtocolCapability.agents,
        () async {
          final data = await request('/api/studio/agents');
          return AgentChoice.parseDescriptors(
            data['agents'],
            enablePlugins: enablePluginAgents,
          );
        },
        isMissingRoute: (error) => error is ApiException && error.status == 404,
      );
    } catch (error) {
      if (classifyProtocolFailure(
            error,
            confirmedMissingRoute: error is ApiException && error.status == 404,
          ) !=
          ProtocolFailure.unsupported) {
        rethrow;
      }
    }
    if (generation != identityGeneration) throw const StaleProtocolResponse();
    final availability = AgentChoice.parse(
      (await agentAvailability())['agents'],
    );
    if (generation != identityGeneration) throw const StaleProtocolResponse();
    // The unified registry contains Coding Agents and plugins, not core built-in Agents.
    // Only a missing registry permits availability to supply Coding Agents.
    if (descriptors == null) return availability;
    return List.unmodifiable([
      ...availability.where((agent) => AgentChoice.coreIds.contains(agent.id)),
      ...descriptors.where((agent) => !AgentChoice.coreIds.contains(agent.id)),
    ]);
  }

  Future<Map<String, dynamic>> codingAgents() => request('/api/coding-agents');

  Future<Map<String, dynamic>> installCodingAgent(String id) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/install',
    method: 'POST',
  );

  Future<Map<String, dynamic>> checkCodingAgentUpdate(String id) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/check-update',
    method: 'POST',
  );

  Future<Map<String, dynamic>> deleteCodingAgent(String id) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}',
    method: 'DELETE',
  );

  Future<Map<String, dynamic>> codingAgentConfig(
    String id,
    String key,
  ) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/config-files/${Uri.encodeComponent(key)}',
  );

  Future<Map<String, dynamic>> saveCodingAgentConfig(
    String id,
    String key,
    String content,
  ) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/config-files/${Uri.encodeComponent(key)}',
    method: 'PUT',
    body: {'content': content},
  );

  Future<Map<String, dynamic>> refreshModelCache() =>
      request('/api/hermes/provider-models/cache/refresh', method: 'POST');

  Future<Map<String, dynamic>> providerEditor(String poolKey) => request(
    '/api/hermes/config/providers/${Uri.encodeComponent(poolKey)}/editor',
  );

  Future<Map<String, dynamic>> patchProviderEditor(
    String poolKey,
    String revision,
    Map<String, dynamic> values,
  ) => request(
    '/api/hermes/config/providers/${Uri.encodeComponent(poolKey)}/editor',
    method: 'PATCH',
    body: {...values, 'revision': revision},
  );

  Future<Map<String, dynamic>> testProviderEditor(
    String poolKey,
    Map<String, dynamic> values,
  ) => request(
    '/api/hermes/config/providers/${Uri.encodeComponent(poolKey)}/editor/test',
    method: 'POST',
    body: values,
  );

  Future<Map<String, dynamic>> refreshProviderModels(
    String poolKey, {
    bool confirm = false,
  }) => request(
    '/api/hermes/config/providers/${Uri.encodeComponent(poolKey)}/models/refresh',
    method: 'POST',
    body: {'confirm': confirm},
  );

  Future<Map<String, dynamic>> restoreProviderModels(String poolKey) => request(
    '/api/hermes/config/providers/${Uri.encodeComponent(poolKey)}/models/restore',
    method: 'POST',
    body: const {},
  );

  Future<Map<String, dynamic>> codingAgentUpdatePolicies() =>
      request('/api/coding-agents/update-policies');

  Future<Map<String, dynamic>> setCodingAgentAutoUpdate(
    String id,
    bool enabled,
  ) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/update-policy',
    method: 'PUT',
    body: {'autoUpdate': enabled},
  );

  Future<Map<String, dynamic>> codingAgentMcpServers(String id) =>
      request('/api/coding-agents/${Uri.encodeComponent(id)}/mcp/servers');

  Future<Map<String, dynamic>> addCodingAgentMcpServer(
    String id,
    String name,
    Map<String, dynamic> config,
  ) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/mcp/servers',
    method: 'POST',
    body: {'name': name, 'config': config},
  );

  Future<Map<String, dynamic>> testCodingAgentMcpServer(
    String id,
    String name,
  ) => request(
    '/api/coding-agents/${Uri.encodeComponent(id)}/mcp/servers/${Uri.encodeComponent(name)}/test',
    method: 'POST',
  );

  Future<void> deleteCodingAgentMcpServer(String id, String name) async {
    await request(
      '/api/coding-agents/${Uri.encodeComponent(id)}/mcp/servers/${Uri.encodeComponent(name)}',
      method: 'DELETE',
    );
  }

  Future<void> setDefaultModel(String model, String provider) async {
    await request(
      '/api/hermes/config/model',
      method: 'PUT',
      body: {'default': model, 'provider': provider},
    );
  }

  Future<void> addProvider({
    required String name,
    required String baseUrl,
    required String apiKey,
    required String model,
    String apiMode = 'chat_completions',
  }) async {
    await request(
      '/api/hermes/config/providers',
      method: 'POST',
      body: {
        'name': name,
        'base_url': baseUrl,
        'api_key': apiKey,
        'model': model,
        'api_mode': apiMode,
      },
    );
  }

  Future<void> removeProvider(
    String provider, {
    String? source,
    String? providerKey,
  }) async {
    await request(
      '/api/hermes/config/providers/${Uri.encodeComponent(provider)}',
      method: 'DELETE',
      query: {
        ...(source == null ? const <String, String>{} : {'source': source}),
        ...(providerKey == null
            ? const <String, String>{}
            : {'providerKey': providerKey}),
      },
    );
  }

  Future<Map<String, dynamic>> fetchConfig({List<String>? sections}) => request(
    '/api/hermes/config',
    query: {if (sections != null) 'sections': sections.join(',')},
  );

  Future<void> updateConfigSection(
    String section,
    Map<String, dynamic> values, {
    bool restart = false,
  }) async {
    await request(
      '/api/hermes/config',
      method: 'PUT',
      body: {'section': section, 'values': values, 'restart': restart},
      timeout: Duration(seconds: restart ? 90 : 25),
    );
  }

  Future<void> updateHermesChannelCredentials(
    String platform,
    Map<String, dynamic> values,
  ) async {
    await request(
      '/api/hermes/config/credentials',
      method: 'PUT',
      body: {'platform': platform, 'values': values},
      timeout: const Duration(seconds: 90),
    );
  }

  Future<Map<String, dynamic>> clearHermesChannelCredentials(String platform) =>
      request(
        '/api/hermes/config/credentials/${Uri.encodeComponent(platform)}',
        method: 'DELETE',
        timeout: const Duration(seconds: 90),
      );

  Future<Map<String, dynamic>> hermesWeixinQrCode() =>
      request('/api/hermes/weixin/qrcode');

  Future<Map<String, dynamic>> hermesWeixinQrStatus(String code) => request(
    '/api/hermes/weixin/qrcode/status',
    query: {'qrcode': code},
    timeout: const Duration(seconds: 45),
  );

  Future<void> saveHermesWeixinCredentials(Map<String, dynamic> values) async {
    await request(
      '/api/hermes/weixin/save',
      method: 'POST',
      body: values,
      timeout: const Duration(seconds: 90),
    );
  }

  Future<Map<String, dynamic>> auxiliaryModels() =>
      request('/api/hermes/config/auxiliary-models');

  Future<void> saveAuxiliaryModels(Map<String, dynamic> auxiliary) async {
    await request(
      '/api/hermes/config/auxiliary-models',
      method: 'PUT',
      body: {'auxiliary': auxiliary},
    );
  }

  Future<Map<String, dynamic>> delegationModel() =>
      request('/api/hermes/config/delegation-model');

  Future<void> saveDelegationModel(Map<String, dynamic> delegation) async {
    await request(
      '/api/hermes/config/delegation-model',
      method: 'PUT',
      body: {'delegation': delegation},
    );
  }

  Future<Map<String, dynamic>> combinationModels() =>
      request('/api/hermes/config/moa');

  Future<void> saveCombinationModels(Map<String, dynamic> moa) async {
    await request('/api/hermes/config/moa', method: 'PUT', body: {'moa': moa});
  }

  Future<Map<String, dynamic>> usageStats({int days = 30}) =>
      request('/api/studio/usage/stats', query: {'days': '$days'});

  Future<UsageSummary> usageStatsTyped({int days = 30}) async =>
      UsageSummary.fromJson(await usageStats(days: days));

  Future<List<Map<String, dynamic>>> logFiles() async =>
      asList((await request('/api/studio/logs'))['files']).map(asMap).toList();

  Future<List<LogFileEntry>> logFilesTyped() async =>
      (await logFiles()).map(LogFileEntry.fromJson).toList(growable: false);

  Future<List<Map<String, dynamic>>> logs(
    String name, {
    int lines = 100,
    String level = '',
  }) async => asList(
    (await request(
      '/api/studio/logs/${Uri.encodeComponent(name)}',
      query: {'lines': '$lines', if (level.isNotEmpty) 'level': level},
    ))['entries'],
  ).map(asMap).toList();

  Future<List<LogEntry>> logsTyped(
    String name, {
    int lines = 100,
    String level = '',
  }) async => (await logs(
    name,
    lines: lines,
    level: level,
  )).map(LogEntry.fromJson).toList(growable: false);

  Future<Map<String, dynamic>> performanceRuntime() =>
      request('/api/studio/performance/runtime');

  Future<RuntimePerformance> performanceRuntimeTyped() async =>
      RuntimePerformance.fromJson(await performanceRuntime());

  Future<Map<String, dynamic>> skillUsageStats({int days = 7}) =>
      request('/api/hermes/skills/usage/stats', query: {'days': '$days'});

  Future<SkillUsageSummary> skillUsageStatsTyped({int days = 7}) async =>
      SkillUsageSummary.fromJson(await skillUsageStats(days: days));

  Future<Map<String, dynamic>> sttSettings() =>
      request('/api/studio/stt/settings');

  Future<Map<String, dynamic>> ttsSettings() =>
      request('/api/studio/tts/settings');

  Future<void> setActiveVoiceProvider(String kind, String provider) async {
    await request(
      '/api/studio/$kind/settings/active',
      method: 'PUT',
      body: {'provider': provider},
    );
  }

  Future<void> deleteVoiceProvider(String kind, String provider) async {
    await request(
      '/api/studio/$kind/settings/${Uri.encodeComponent(provider)}',
      method: 'DELETE',
    );
  }

  Future<void> saveVoiceProvider(
    String kind,
    String provider,
    Map<String, dynamic> settings, {
    String apiKey = '',
  }) async {
    await request(
      '/api/studio/$kind/settings/${Uri.encodeComponent(provider)}',
      method: 'PUT',
      body: {
        'settings': settings,
        if (apiKey.isNotEmpty) 'secrets': {'apiKey': apiKey},
      },
    );
  }
}
