import 'dart:async';
import 'package:flutter/foundation.dart';
import '../../data/models.dart';
import '../../data/studio_api.dart';
import '../../data/studio_protocol.dart';
import '../../state/app_controller.dart';

class ManagementController extends ChangeNotifier {
  ManagementController({required this.app});

  final AppController app;

  StudioApi? get api => app.api;
  bool _disposed = false;

  final Set<int> _loadedTabs = <int>{};
  final Set<int> _loadingTabs = <int>{};
  final Map<int, String?> _tabErrors = <int, String?>{};

  Map<String, dynamic> agents = const {};
  Map<String, dynamic> agentPolicies = const {};
  Map<String, dynamic> modelCatalog = const {};
  Map<String, dynamic> auxiliary = const {};
  Map<String, dynamic> delegation = const {};
  Map<String, dynamic> combination = const {};
  Map<String, dynamic> stt = const {};
  Map<String, dynamic> tts = const {};
  Map<String, dynamic> config = const {};
  String? configError;
  Map<String, dynamic> runtimeAgents = const {};
  String? runtimeError;
  String? agentsError;
  UsageSummary usageSummary = const UsageSummary();
  SkillUsageSummary skillUsageSummary = const SkillUsageSummary();
  List<LogFileEntry> logFileEntries = const [];
  List<LogEntry> logEntries = const [];
  RuntimePerformance runtimePerformance = const RuntimePerformance();
  String selectedLog = '';

  bool refreshingCache = false;
  bool refreshingPerformance = false;
  bool saving = false;
  final Set<String> providerRefreshing = <String>{};
  final Set<String> agentRefreshing = <String>{};

  bool isTabLoaded(int index) => _loadedTabs.contains(index);
  bool isTabLoading(int index) => _loadingTabs.contains(index);
  String? tabError(int index) => _tabErrors[index];

  void clearTabError(int index) {
    _tabErrors[index] = null;
    _notify();
  }

  List<Map<String, dynamic>> get agentRows {
    final tools = asList(agents['tools']);
    return tools
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .where(
          (row) => ![
            'hermes',
            StudioProtocol.builtInAgentId,
          ].contains(text(row['id'])),
        )
        .toList();
  }

  List<Map<String, dynamic>> get modelGroups {
    final groups = asList(modelCatalog['groups']);
    return groups
        .whereType<Map>()
        .map((row) => Map<String, dynamic>.from(row))
        .toList();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  String friendlyError(Object error) => error is ApiException
      ? error.message
      : error.toString().replaceFirst('Exception: ', '');

  Future<Object?> _attempt(Future<Object?> Function() action) async {
    try {
      return await action();
    } catch (error) {
      return error;
    }
  }

  Map<String, dynamic> _mapResult(Object? value) =>
      value is Map<String, dynamic> ? value : const {};

  Future<void> loadTab(int index, {bool force = false}) async {
    final client = api;
    if (client == null || _disposed) return;
    if (!force &&
        (_loadedTabs.contains(index) || _loadingTabs.contains(index))) {
      return;
    }
    if (_loadingTabs.contains(index)) return;
    _loadingTabs.add(index);
    if (force) _tabErrors[index] = null;
    _notify();
    try {
      switch (index) {
        case 0:
          await _loadAgentsTab(client);
        case 1:
          await _loadModelsTab(client);
        case 2:
          await _loadDiagnosticsTab(client);
        case 3:
          await _loadSettingsTab(client);
      }
      if (!_disposed) _loadedTabs.add(index);
    } finally {
      _loadingTabs.remove(index);
      _notify();
    }
  }

  Future<void> _loadAgentsTab(StudioApi client) async {
    final results = await Future.wait<Object?>([
      _attempt(() => client.codingAgents()),
      _attempt(() => client.codingAgentUpdatePolicies()),
      _attempt(() => client.agentAvailability()),
    ]);
    if (_disposed || client != api) return;
    agents = _mapResult(results[0]);
    agentPolicies = _mapResult(results[1]);
    agentsError = results[0] is Map<String, dynamic>
        ? null
        : friendlyError(results[0]!);
    runtimeAgents = _mapResult(results[2]);
    runtimeError =
        results[2] is Map<String, dynamic> && runtimeAgents['agents'] is List
        ? null
        : '无法读取运行时状态，请刷新重试';
    final failures = results.whereType<ApiException>().toList();
    _tabErrors[0] = failures.length == results.length && failures.isNotEmpty
        ? failures.first.message
        : null;
  }

  Future<void> _loadModelsTab(StudioApi client) async {
    final results = await Future.wait<Object?>([
      _attempt(() => client.models()),
      _attempt(() => client.auxiliaryModels()),
      _attempt(() => client.combinationModels()),
      _attempt(() => client.delegationModel()),
      _attempt(() => client.sttSettings()),
      _attempt(() => client.ttsSettings()),
    ]);
    if (_disposed || client != api) return;
    if (results[0] is Map<String, dynamic>) {
      modelCatalog = results[0] as Map<String, dynamic>;
    }
    auxiliary = _mapResult(results[1]);
    combination = _mapResult(results[2]);
    delegation = _mapResult(results[3]);
    stt = _mapResult(results[4]);
    tts = _mapResult(results[5]);
    final failures = results.whereType<ApiException>().toList();
    _tabErrors[1] = failures.length == results.length && failures.isNotEmpty
        ? failures.first.message
        : null;
  }

  Future<void> _loadDiagnosticsTab(StudioApi client) async {
    final results = await Future.wait<Object?>([
      _attempt(() => client.usageStatsTyped()),
      _attempt(() => client.skillUsageStatsTyped()),
      _attempt(() => client.logFilesTyped()),
      _attempt(() => client.performanceRuntimeTyped()),
    ]);
    if (_disposed || client != api) return;
    usageSummary = results[0] is UsageSummary
        ? results[0] as UsageSummary
        : const UsageSummary();
    skillUsageSummary = results[1] is SkillUsageSummary
        ? results[1] as SkillUsageSummary
        : const SkillUsageSummary();
    logFileEntries = results[2] is List<LogFileEntry>
        ? results[2] as List<LogFileEntry>
        : const [];
    runtimePerformance = results[3] is RuntimePerformance
        ? results[3] as RuntimePerformance
        : const RuntimePerformance();
    final available = logFileEntries.map((f) => f.name).toSet();
    selectedLog = available.contains(selectedLog)
        ? selectedLog
        : (available.isEmpty ? '' : available.first);
    final failures = results.whereType<ApiException>().toList();
    _tabErrors[2] = failures.length == results.length && failures.isNotEmpty
        ? failures.first.message
        : null;
    if (selectedLog.isNotEmpty) {
      await loadLogs();
    }
  }

  Future<void> _loadSettingsTab(StudioApi client) async {
    final result = await _attempt(() => client.fetchConfig());
    if (_disposed || client != api) return;
    config = _mapResult(result);
    configError = result is Map<String, dynamic>
        ? null
        : friendlyError(result!);
  }

  Future<String?> loadLogs() async {
    final client = api;
    if (client == null || selectedLog.isEmpty) return null;
    try {
      final rows = await client.logsTyped(selectedLog);
      if (!_disposed && client == api) {
        logEntries = rows;
        _notify();
      }
      return null;
    } catch (error) {
      return friendlyError(error);
    }
  }

  void selectLog(String name) {
    selectedLog = name;
    _notify();
  }

  Future<String?> refreshPerformanceData() async {
    final client = api;
    if (client == null || refreshingPerformance) return null;
    refreshingPerformance = true;
    _notify();
    final result = await _attempt(() => client.performanceRuntimeTyped());
    refreshingPerformance = false;
    if (_disposed) return null;
    if (result is RuntimePerformance) {
      runtimePerformance = result;
      _notify();
      return null;
    }
    _notify();
    return friendlyError(result!);
  }

  void updateModelGroupsLocally(String poolKey, List<String> models) {
    final groups = modelGroups.map((item) {
      if (text(item['provider']) != poolKey) return item;
      return {...item, 'models': models};
    }).toList();
    modelCatalog = {...modelCatalog, 'groups': groups};
    _notify();
  }

  void setRefreshingCache(bool value) {
    refreshingCache = value;
    _notify();
  }

  void addProviderRefreshing(String key) {
    providerRefreshing.add(key);
    _notify();
  }

  void removeProviderRefreshing(String key) {
    providerRefreshing.remove(key);
    _notify();
  }

  void addAgentRefreshing(String id) {
    agentRefreshing.add(id);
    _notify();
  }

  void removeAgentRefreshing(String id) {
    agentRefreshing.remove(id);
    _notify();
  }

  Future<String?> runSaving(
    Future<void> Function() action, {
    required int tabIndex,
  }) async {
    if (saving) return null;
    saving = true;
    _notify();
    try {
      await action();
      await loadTab(tabIndex, force: true);
      return null;
    } catch (error) {
      return friendlyError(error);
    } finally {
      saving = false;
      _notify();
    }
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
