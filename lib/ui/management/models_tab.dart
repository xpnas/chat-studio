import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../l10n.dart';
import '../widgets/settings_editors.dart';
import 'management_controller.dart';
import 'management_widgets.dart';

class ModelsTab extends StatelessWidget {
  const ModelsTab({super.key, required this.controller});
  final ManagementController controller;

  @override
  Widget build(BuildContext context) => managementPage([
    ManagementSection(
      title: context.tr("通用模型"),
      subtitle: context.tr("按 Provider 分组展示，当前默认模型会固定在顶部。"),
      children: [
        ListTile(
          leading: const Icon(Icons.cached_rounded),
          title: Text(context.tr("刷新模型缓存")),
          subtitle: Text(context.tr("重新读取已配置 Provider 的模型目录")),
          trailing: IconButton(
            tooltip: context.tr("刷新模型缓存"),
            onPressed: controller.refreshingCache
                ? null
                : () => _refreshModelCache(context),
            icon: controller.refreshingCache
                ? const SizedBox.square(
                    dimension: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.refresh_rounded),
          ),
        ),
        for (final group in controller.modelGroups)
          _modelGroupTile(context, group),
        ListTile(
          leading: const Icon(Icons.add_link_rounded),
          title: Text(context.tr("添加 Provider")),
          subtitle: Text(context.tr("OpenAI 兼容、Anthropic 等接口由服务端保存凭据")),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _showProviderDialog(context),
        ),
      ],
    ),
    ManagementSection(
      title: context.tr("辅助模型"),
      subtitle: context.tr("视觉、压缩、标题生成、委派等后台任务使用的模型。"),
      children: [
        managementJsonSummary(
          controller.auxiliary['auxiliary'],
          empty: context.tr("暂无辅助模型配置"),
        ),
        ListTile(
          leading: const Icon(Icons.edit_outlined),
          title: Text(context.tr("编辑辅助模型配置")),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            final savedMessage = context.tr("辅助模型已保存");
            showManagementJsonEditor(
              context,
              title: context.tr("辅助模型"),
              value: controller.auxiliary['auxiliary'],
              save: (value) => runManagementAction(
                context,
                controller,
                tabIndex: 1,
                successMessage: savedMessage,
                action: () => controller.api!.saveAuxiliaryModels(value),
              ),
            );
          },
        ),
      ],
    ),
    ManagementSection(
      title: context.tr("组合模型 / MoA"),
      subtitle: context.tr("多个参考模型协作后由聚合模型输出结果。"),
      children: [
        managementJsonSummary(
          controller.combination['moa'],
          empty: context.tr("暂无组合模型配置"),
        ),
        ListTile(
          leading: const Icon(Icons.account_tree_outlined),
          title: Text(context.tr("编辑组合模型")),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            final savedMessage = context.tr("组合模型已保存");
            showManagementJsonEditor(
              context,
              title: context.tr("组合模型"),
              value: controller.combination['moa'],
              save: (value) => runManagementAction(
                context,
                controller,
                tabIndex: 1,
                successMessage: savedMessage,
                action: () => controller.api!.saveCombinationModels(value),
              ),
            );
          },
        ),
      ],
    ),
    ManagementSection(
      title: context.tr("委派模型"),
      subtitle: context.tr("需要把任务交给其他 Agent 时使用的服务端模型。"),
      children: [
        managementJsonSummary(
          controller.delegation['delegation'],
          empty: context.tr("暂无委派模型配置"),
        ),
        ListTile(
          leading: const Icon(Icons.alt_route_rounded),
          title: Text(context.tr("编辑委派模型")),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () {
            final savedMessage = context.tr("委派模型已保存");
            showManagementJsonEditor(
              context,
              title: context.tr("委派模型"),
              value: controller.delegation['delegation'],
              save: (value) => runManagementAction(
                context,
                controller,
                tabIndex: 1,
                successMessage: savedMessage,
                action: () => controller.api!.saveDelegationModel(value),
              ),
            );
          },
        ),
      ],
    ),
    _voiceSection(context, context.tr("STT 语音识别"), controller.stt, 'stt'),
    _voiceSection(context, context.tr("TTS 语音合成"), controller.tts, 'tts'),
  ]);

  Widget _modelGroupTile(BuildContext context, Map<String, dynamic> group) {
    final models = asList(group['models']).whereType<String>().toList();
    final provider = text(group['provider']);
    final defaultModel = text(controller.modelCatalog['default']);
    final defaultProvider = text(controller.modelCatalog['default_provider']);
    final isDefault =
        provider == defaultProvider && models.contains(defaultModel);
    final refreshing = controller.providerRefreshing.contains(provider);
    return ExpansionTile(
      leading: Icon(
        isDefault ? Icons.star_rounded : Icons.hub_outlined,
        color: isDefault ? Theme.of(context).colorScheme.primary : null,
      ),
      title: Text(
        text(group['label']).isEmpty ? provider : text(group['label']),
      ),
      subtitle: Text(
        context.l10n.format("{0} · {1} 个模型{2}", {
          '0': provider,
          '1': models.length,
          '2': isDefault ? context.tr(" · 当前默认") : '',
        }),
      ),
      children: [
        if (text(group['provider_key']).isNotEmpty || provider.isNotEmpty)
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            leading: const Icon(Icons.edit_outlined, size: 18),
            title: Text(context.tr("编辑 Provider")),
            onTap: () => _showProviderEditor(context, group),
          ),
        if (flag(group['model_refreshable']))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            leading: const Icon(Icons.sync_rounded, size: 18),
            title: Text(
              refreshing
                  ? context.tr("正在刷新此 Provider")
                  : context.tr("刷新此 Provider 模型"),
            ),
            trailing: refreshing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : null,
            onTap: refreshing ? null : () => _refreshProvider(context, group),
          ),
        for (final model in models.take(80))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            title: Text(model, style: const TextStyle(fontSize: 13)),
            trailing: model == defaultModel && provider == defaultProvider
                ? const Icon(Icons.check_circle_rounded, size: 18)
                : null,
            onTap: () => _setDefaultModel(context, model, provider),
          ),
        if (models.length > 80)
          Padding(
            padding: const EdgeInsets.fromLTRB(72, 4, 16, 12),
            child: Text(
              context.l10n.format("还有 {0} 个模型，请在 Web 端精细管理。", {
                '0': models.length - 80,
              }),
              style: const TextStyle(fontSize: 12),
            ),
          ),
        if (flag(group['provider_editable']) || provider.startsWith('custom:'))
          ListTile(
            dense: true,
            contentPadding: const EdgeInsets.only(left: 72, right: 16),
            leading: const Icon(Icons.delete_outline_rounded, size: 18),
            title: Text(context.tr("删除此 Provider")),
            onTap: () => _removeProvider(
              context,
              provider,
              text(group['provider_source']),
              text(group['provider_key']),
            ),
          ),
      ],
    );
  }

  Future<void> _setDefaultModel(
    BuildContext context,
    String model,
    String provider,
  ) async {
    final api = controller.api;
    if (api == null) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 1,
      successMessage: context.tr("默认模型已更新"),
      action: () => api.setDefaultModel(model, provider),
    );
  }

  Future<void> _refreshModelCache(BuildContext context) async {
    final api = controller.api;
    if (api == null) return;
    final refreshedMessage = context.tr("模型缓存刷新完成");
    controller.setRefreshingCache(true);
    try {
      await api.refreshModelCache();
      if (!context.mounted) return;
      showManagementMessage(context, refreshedMessage);
      await controller.loadTab(1, force: true);
    } catch (error) {
      if (context.mounted) {
        showManagementMessage(
          context,
          controller.friendlyError(error),
          error: true,
        );
      }
    } finally {
      controller.setRefreshingCache(false);
    }
  }

  Future<void> _refreshProvider(
    BuildContext context,
    Map<String, dynamic> group,
  ) async {
    final api = controller.api;
    final poolKey = text(group['provider']);
    if (api == null ||
        poolKey.isEmpty ||
        controller.providerRefreshing.contains(poolKey)) {
      return;
    }
    final updatedMessage = context.tr("Provider 模型目录已更新");
    controller.addProviderRefreshing(poolKey);
    try {
      var result = await api.refreshProviderModels(poolKey);
      if (!context.mounted) return;
      if (flag(result['requires_confirmation'])) {
        final proceed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: Text(context.tr("确认更新模型目录")),
            content: Text(
              text(result['message']).isEmpty
                  ? context.tr("部分旧模型将从当前 Provider 列表中移除，是否继续？")
                  : text(result['message']),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.tr("取消")),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr("继续更新")),
              ),
            ],
          ),
        );
        if (proceed != true) return;
        result = await api.refreshProviderModels(poolKey, confirm: true);
        if (!context.mounted) return;
      }
      final models = asList(result['models']).whereType<String>().toList();
      if (models.isNotEmpty) {
        controller.updateModelGroupsLocally(poolKey, models);
      }
      showManagementMessage(context, updatedMessage);
    } catch (error) {
      if (context.mounted) {
        showManagementMessage(
          context,
          controller.friendlyError(error),
          error: true,
        );
      }
    } finally {
      controller.removeProviderRefreshing(poolKey);
    }
  }

  Future<void> _showProviderEditor(
    BuildContext context,
    Map<String, dynamic> group,
  ) async {
    final api = controller.api;
    final poolKey = text(group['provider']);
    if (api == null || poolKey.isEmpty) return;
    final providerSavedMessage = context.tr("Provider 已保存");
    final detail = await tryManagementRequest(context, controller, () async {
      final response = await api.providerEditor(poolKey);
      return asMap(response['provider']).isEmpty
          ? response
          : asMap(response['provider']);
    });
    if (!context.mounted || detail == null || detail.isEmpty) return;
    final label = TextEditingController(text: text(detail['label']));
    final baseUrl = TextEditingController(text: text(detail['base_url']));
    final model = TextEditingController(text: text(detail['preferred_model']));
    final key = TextEditingController();
    var mode = text(detail['api_mode']).isEmpty
        ? 'chat_completions'
        : text(detail['api_mode']);
    final revision = text(detail['revision']);
    final editable = flag(detail['editable']);
    String? testResult;
    bool? testSucceeded;
    bool testBusy = false;
    final result = await showSettingsSheet<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => SettingsSheet(
          title: Text(
            text(detail['label']).isEmpty ? poolKey : text(detail['label']),
          ),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: label,
                  enabled: editable,
                  decoration: InputDecoration(labelText: context.tr("显示名称")),
                ),
                TextField(
                  controller: baseUrl,
                  enabled: editable,
                  decoration: const InputDecoration(labelText: 'Base URL'),
                ),
                TextField(
                  controller: model,
                  enabled: editable,
                  decoration: InputDecoration(labelText: context.tr("首选模型")),
                ),
                TextField(
                  controller: key,
                  enabled: editable,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: flag(detail['credential_configured'])
                        ? context.tr("替换 API Key（留空保持不变）")
                        : 'API Key',
                  ),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: mode,
                  decoration: InputDecoration(labelText: context.tr("接口模式")),
                  items: const [
                    DropdownMenuItem(
                      value: 'chat_completions',
                      child: Text('Chat Completions'),
                    ),
                    DropdownMenuItem(
                      value: 'codex_responses',
                      child: Text('Responses'),
                    ),
                    DropdownMenuItem(
                      value: 'anthropic_messages',
                      child: Text('Anthropic Messages'),
                    ),
                    DropdownMenuItem(
                      value: 'bedrock_converse',
                      child: Text('Bedrock Converse'),
                    ),
                    DropdownMenuItem(
                      value: 'codex_app_server',
                      child: Text('Codex App Server'),
                    ),
                  ],
                  onChanged: editable
                      ? (value) => setDialogState(() => mode = value ?? mode)
                      : null,
                ),
                if (flag(detail['credential_configured']))
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: editable
                          ? () => setDialogState(() => key.text = '__CLEAR__')
                          : null,
                      icon: const Icon(Icons.key_off_outlined, size: 18),
                      label: Text(context.tr("清除已保存的 API Key")),
                    ),
                  ),
                if (!editable)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        context.tr("此 Provider 由服务端环境变量管理，不能在此修改。"),
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                  ),
                if (testResult != null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 10),
                      child: Text(
                        testResult!,
                        style: TextStyle(
                          color: testSucceeded == true
                              ? Theme.of(context).colorScheme.primary
                              : testSucceeded == false
                              ? Theme.of(context).colorScheme.error
                              : Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr("取消")),
            ),
            if (editable)
              OutlinedButton(
                onPressed: testBusy
                    ? null
                    : () async {
                        setDialogState(() {
                          testBusy = true;
                          testResult = context.tr("正在测试连接…");
                        });
                        try {
                          final response = await api
                              .testProviderEditor(poolKey, {
                                'label': label.text.trim(),
                                'base_url': baseUrl.text.trim(),
                                'preferred_model': model.text.trim(),
                                'api_mode': mode,
                                if (key.text.trim().isNotEmpty &&
                                    key.text != '__CLEAR__')
                                  'api_key': key.text,
                              });
                          if (!context.mounted) return;
                          setDialogState(() {
                            testBusy = false;
                            testSucceeded = flag(response['success']);
                            testResult = flag(response['success'])
                                ? context.tr("Provider 连接测试成功")
                                : text(response['error']).isEmpty
                                ? context.tr("Provider 连接测试失败")
                                : text(response['error']);
                          });
                        } catch (error) {
                          if (!context.mounted) return;
                          setDialogState(() {
                            testBusy = false;
                            testSucceeded = false;
                            testResult = controller.friendlyError(error);
                          });
                        }
                      },
                child: Text(context.tr("测试连接")),
              ),
            FilledButton(
              onPressed: editable ? () => Navigator.pop(context, 'save') : null,
              child: Text(context.tr("保存")),
            ),
          ],
        ),
      ),
    );
    if (result == 'save' && context.mounted) {
      final values = <String, dynamic>{
        'label': label.text.trim(),
        'base_url': baseUrl.text.trim(),
        'preferred_model': model.text.trim(),
        'api_mode': mode,
        if (key.text == '__CLEAR__')
          'credential_action': 'clear'
        else if (key.text.trim().isNotEmpty) ...{
          'credential_action': 'replace',
          'api_key': key.text,
        },
      };
      await runManagementAction(
        context,
        controller,
        tabIndex: 1,
        successMessage: providerSavedMessage,
        action: () => api.patchProviderEditor(poolKey, revision, values),
      );
    }
    label.dispose();
    baseUrl.dispose();
    model.dispose();
    key.dispose();
  }

  Future<void> _removeProvider(
    BuildContext context,
    String provider,
    String source,
    String providerKey,
  ) async {
    final api = controller.api;
    if (api == null) return;
    final providerDeletedMessage = context.tr("Provider 已删除");
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr("删除 Provider？")),
        content: Text(
          context.l10n.format("删除 {0} 后，服务端会切换到其他可用 Provider（如有）。", {
            '0': provider,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr("取消")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr("删除")),
          ),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 1,
      successMessage: providerDeletedMessage,
      action: () => api.removeProvider(
        provider,
        source: source.isEmpty ? null : source,
        providerKey: providerKey.isEmpty ? null : providerKey,
      ),
    );
  }

  Future<void> _showProviderDialog(BuildContext context) async {
    final providerAddedMessage = context.tr("Provider 已添加");
    final name = TextEditingController();
    final url = TextEditingController();
    final key = TextEditingController();
    final model = TextEditingController();
    var mode = 'chat_completions';
    final save = await showSettingsSheet<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) => SettingsSheet(
          title: Text(context.tr("添加 Provider")),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: name,
                  decoration: InputDecoration(labelText: context.tr("名称")),
                ),
                TextField(
                  controller: url,
                  decoration: const InputDecoration(labelText: 'Base URL'),
                ),
                TextField(
                  controller: key,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'API Key'),
                ),
                TextField(
                  controller: model,
                  decoration: InputDecoration(labelText: context.tr("默认模型")),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: mode,
                  decoration: InputDecoration(labelText: context.tr("接口模式")),
                  items: const [
                    DropdownMenuItem(
                      value: 'chat_completions',
                      child: Text('Chat Completions'),
                    ),
                    DropdownMenuItem(
                      value: 'codex_responses',
                      child: Text('Responses'),
                    ),
                    DropdownMenuItem(
                      value: 'anthropic_messages',
                      child: Text('Anthropic Messages'),
                    ),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => mode = value ?? mode),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.tr("取消")),
            ),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty ||
                    url.text.trim().isEmpty ||
                    model.text.trim().isEmpty) {
                  showManagementMessage(
                    context,
                    context.tr("名称、Base URL 和默认模型不能为空"),
                    error: true,
                  );
                  return;
                }
                if (key.text.trim().isEmpty) {
                  showManagementMessage(
                    context,
                    context.tr("请输入 API Key；无需密钥的 Provider 请在服务端 Web 端添加"),
                    error: true,
                  );
                  return;
                }
                Navigator.pop(context, true);
              },
              child: Text(context.tr("保存")),
            ),
          ],
        ),
      ),
    );
    if (save == true && context.mounted) {
      final api = controller.api;
      if (api != null) {
        await runManagementAction(
          context,
          controller,
          tabIndex: 1,
          successMessage: providerAddedMessage,
          action: () => api.addProvider(
            name: name.text.trim(),
            baseUrl: url.text.trim(),
            apiKey: key.text,
            model: model.text.trim(),
            apiMode: mode,
          ),
        );
      }
    }
    name.dispose();
    url.dispose();
    key.dispose();
    model.dispose();
  }

  Widget _voiceSection(
    BuildContext context,
    String title,
    Map<String, dynamic> data,
    String kind,
  ) {
    final rawProviders = data['providers'] ?? data['settings'];
    final providers = asList(
      rawProviders,
    ).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
    final active = text(data['activeProvider']);
    return ManagementSection(
      title: title,
      subtitle: context.tr("配置由服务端保存，移动端不保存 API Key。"),
      children: [
        ListTile(
          leading: Icon(
            kind == 'stt' ? Icons.mic_none_rounded : Icons.volume_up_outlined,
          ),
          title: Text(active.isEmpty ? context.tr("未启用") : active),
          subtitle: Text(
            context.l10n.format("{0} 个已保存的 Provider", {'0': providers.length}),
          ),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _showVoiceDialog(context, kind, providers, active),
        ),
        ListTile(
          leading: const Icon(Icons.add_circle_outline_rounded),
          title: Text(
            context.l10n.format("添加或编辑{0} Provider", {
              '0': kind == 'stt' ? ' STT' : ' TTS',
            }),
          ),
          subtitle: Text(context.tr("仅提交新的 API Key；已保存密钥不会回显")),
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: () => _showVoiceProviderEditor(context, kind, providers),
        ),
      ],
    );
  }

  Future<void> _showVoiceDialog(
    BuildContext context,
    String kind,
    List<Map<String, dynamic>> providers,
    String active,
  ) async {
    final voiceSwitchedMessage = context.tr("语音 Provider 已切换");
    final options = providers
        .map((item) => text(item['provider']))
        .where((value) => value.isNotEmpty)
        .toSet()
        .toList();
    if (options.isEmpty) {
      showManagementMessage(
        context,
        context.l10n.format("当前没有已配置的 {0} Provider，请在 Web 端先添加。", {'0': kind}),
      );
      return;
    }
    var selected = options.contains(active) ? active : options.first;
    final result = await showSettingsSheet<String>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => SettingsSheet(
          title: Text(
            kind == 'stt'
                ? context.tr("选择 STT Provider")
                : context.tr("选择 TTS Provider"),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: selected,
                  items: options
                      .map(
                        (item) =>
                            DropdownMenuItem(value: item, child: Text(item)),
                      )
                      .toList(),
                  onChanged: (value) =>
                      setState(() => selected = value ?? selected),
                ),
                const SizedBox(height: 8),
                ...providers.map(
                  (provider) => ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    title: Text(text(provider['provider'])),
                    subtitle: Text(
                      _voiceSettingsLabel(context, asMap(provider['settings'])),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                    trailing: text(provider['provider']) == 'edge'
                        ? null
                        : IconButton(
                            tooltip: context.tr("删除 Provider"),
                            icon: const Icon(Icons.delete_outline_rounded),
                            onPressed: () async {
                              final name = text(provider['provider']);
                              if (name.isEmpty) return;
                              Navigator.pop(context);
                              await _deleteVoiceProvider(context, kind, name);
                            },
                          ),
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr("取消")),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, selected),
              child: Text(context.tr("启用")),
            ),
          ],
        ),
      ),
    );
    if (result != null && controller.api != null && context.mounted) {
      await runManagementAction(
        context,
        controller,
        tabIndex: 1,
        successMessage: voiceSwitchedMessage,
        action: () => controller.api!.setActiveVoiceProvider(kind, result),
      );
    }
  }

  String _voiceSettingsLabel(
    BuildContext context,
    Map<String, dynamic> settings,
  ) {
    final fields = [
      text(settings['model']),
      text(settings['voice']),
      text(settings['language']),
      text(settings['baseUrl']),
    ].where((value) => value.isNotEmpty);
    return fields.isEmpty ? context.tr("使用服务端默认设置") : fields.join(' · ');
  }

  Future<void> _deleteVoiceProvider(
    BuildContext context,
    String kind,
    String provider,
  ) async {
    final api = controller.api;
    if (api == null) return;
    final voiceDeletedMessage = context.tr("语音 Provider 已删除");
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr("删除语音 Provider？")),
        content: Text(
          context.l10n.format("将删除服务端 {0} 配置和该 Provider 保存的密钥。", {
            '0': provider,
          }),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr("取消")),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr("删除")),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 1,
      successMessage: voiceDeletedMessage,
      action: () => api.deleteVoiceProvider(kind, provider),
    );
  }

  Future<void> _showVoiceProviderEditor(
    BuildContext context,
    String kind,
    List<Map<String, dynamic>> providers,
  ) async {
    final voiceSavedMessage = context.tr("语音 Provider 已保存并启用");
    final choices = kind == 'stt'
        ? const [
            'openai',
            'custom',
            'doubao',
            'groq',
            'mistral',
            'xai',
            'elevenlabs',
            'deepinfra',
            'local',
          ]
        : const [
            'edge',
            'openai',
            'custom',
            'doubao',
            'elevenlabs',
            'gemini',
            'xai',
            'mistral',
            'minimax',
            'deepinfra',
          ];
    String provider = choices.first;
    final baseUrl = TextEditingController();
    final model = TextEditingController();
    final voice = TextEditingController();
    final language = TextEditingController();
    final apiKey = TextEditingController();
    final result = await showSettingsSheet<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setDialogState) {
          final existing = providers
              .where((item) => text(item['provider']) == provider)
              .firstOrNull;
          final settings = asMap(existing?['settings']);
          if (baseUrl.text.isEmpty && model.text.isEmpty && existing != null) {
            baseUrl.text = text(settings['baseUrl']);
            model.text = text(settings['model']);
            voice.text = text(settings['voice']);
            language.text = text(settings['language']);
          }
          return SettingsSheet(
            title: Text(
              kind == 'stt'
                  ? context.tr("配置 STT Provider")
                  : context.tr("配置 TTS Provider"),
            ),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: provider,
                    decoration: const InputDecoration(labelText: 'Provider'),
                    items: choices
                        .map(
                          (item) =>
                              DropdownMenuItem(value: item, child: Text(item)),
                        )
                        .toList(),
                    onChanged: (value) {
                      if (value == null) return;
                      setDialogState(() {
                        provider = value;
                        final existing = providers
                            .where((item) => text(item['provider']) == provider)
                            .firstOrNull;
                        final settings = asMap(existing?['settings']);
                        baseUrl.text = text(settings['baseUrl']);
                        model.text = text(settings['model']);
                        voice.text = text(settings['voice']);
                        language.text = text(settings['language']);
                        apiKey.clear();
                      });
                    },
                  ),
                  TextField(
                    controller: baseUrl,
                    decoration: InputDecoration(
                      labelText: context.tr("Base URL（可选）"),
                    ),
                  ),
                  TextField(
                    controller: model,
                    decoration: InputDecoration(
                      labelText: context.tr("模型（可选）"),
                    ),
                  ),
                  if (kind == 'tts')
                    TextField(
                      controller: voice,
                      decoration: InputDecoration(
                        labelText: context.tr("音色 / Voice（可选）"),
                      ),
                    ),
                  TextField(
                    controller: language,
                    decoration: InputDecoration(
                      labelText: context.tr("语言（可选）"),
                    ),
                  ),
                  if (provider != 'edge' && provider != 'local')
                    TextField(
                      controller: apiKey,
                      obscureText: true,
                      decoration: InputDecoration(
                        labelText: existing == null
                            ? 'API Key'
                            : context.tr("替换 API Key（留空保持不变）"),
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: Text(context.tr("取消")),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: Text(context.tr("保存并启用")),
              ),
            ],
          );
        },
      ),
    );
    if (result == true && controller.api != null && context.mounted) {
      final settings = <String, dynamic>{
        if (baseUrl.text.trim().isNotEmpty) 'baseUrl': baseUrl.text.trim(),
        if (model.text.trim().isNotEmpty) 'model': model.text.trim(),
        if (voice.text.trim().isNotEmpty && kind == 'tts')
          'voice': voice.text.trim(),
        if (language.text.trim().isNotEmpty) 'language': language.text.trim(),
      };
      await runManagementAction(
        context,
        controller,
        tabIndex: 1,
        successMessage: voiceSavedMessage,
        action: () => controller.api!.saveVoiceProvider(
          kind,
          provider,
          settings,
          apiKey: apiKey.text,
        ),
      );
    }
    baseUrl.dispose();
    model.dispose();
    voice.dispose();
    language.dispose();
    apiKey.dispose();
  }
}
