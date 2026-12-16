import 'dart:convert';
import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../data/studio_protocol.dart';
import '../../l10n.dart';
import '../agent_configuration_screen.dart';
import '../widgets/agent_avatar.dart';
import '../widgets/settings_editors.dart';
import 'management_controller.dart';
import 'management_widgets.dart';

class RuntimeAgentsTab extends StatelessWidget {
  const RuntimeAgentsTab({super.key, required this.controller});
  final ManagementController controller;

  @override
  Widget build(BuildContext context) => managementPage([
    ManagementSection(
      title: context.tr("Agent 管理"),
      subtitle: context.tr("运行时设置与 Agent 能力已合并到各 Agent 入口。"),
      children: [
        if (controller.runtimeError != null) ...[
          ManagementEmptyRow(label: context.tr(controller.runtimeError!)),
        ],
        if (controller.runtimeError == null)
          ...asList(controller.runtimeAgents['agents'])
              .map(asMap)
              .where(
                (row) => [
                  'hermes',
                  StudioProtocol.builtInAgentId,
                ].contains(text(row['id'])),
              )
              .map(
                (row) => ListTile(
                  leading: AgentAvatar(
                    controller: controller.app,
                    agentId: text(row['id']),
                    size: 38,
                  ),
                  title: Text(
                    row['id'] == 'hermes'
                        ? 'Hermes Runtime'
                        : StudioProtocol.builtInAgentLabel,
                  ),
                  trailing: Icon(
                    controller.app.account?.role == 'super_admin'
                        ? Icons.chevron_right_rounded
                        : Icons.lock_outline_rounded,
                    size: 20,
                  ),
                  onTap: controller.app.account?.role != 'super_admin'
                      ? null
                      : () async {
                          final api = controller.api;
                          if (api == null) return;
                          await Navigator.of(context).push(
                            MaterialPageRoute<void>(
                              builder: (_) => row['id'] == 'hermes'
                                  ? HermesAgentSettingsScreen(
                                      api: api,
                                      controller: controller.app,
                                    )
                                  : BuiltInAgentSettingsScreen(
                                      api: api,
                                      controller: controller.app,
                                    ),
                            ),
                          );
                          if (context.mounted && controller.api == api) {
                            await controller.loadTab(0, force: true);
                            await controller.app.refreshCapabilities();
                          }
                        },
                  subtitle: Text(
                    context.l10n.format('{0} · {1}', {
                      '0': row['installed'] is! bool
                          ? context.tr('状态未知')
                          : row['installed'] == true &&
                                row['source'] != 'not-installed'
                          ? context.tr('已安装')
                          : context.tr('未安装或不可用'),
                      '1': row['id'] == 'hermes'
                          ? context.tr('运行、记忆、会话、网关与版本管理')
                          : context.tr('运行、模型、工具、模块与高级设置'),
                    }),
                  ),
                ),
              ),
      ],
    ),
    ManagementSection(
      title: context.tr("Coding Agent 管理"),
      subtitle: context.tr("以下 CLI 的安装、更新和配置均在服务端执行；不包含 Hermes Runtime。"),
      children: [
        if (controller.agentsError != null)
          ManagementEmptyRow(label: controller.agentsError!),
        if (controller.agentRows.isEmpty)
          ManagementEmptyRow(label: context.tr("服务端未返回 Agent 管理数据")),
        for (final agent in controller.agentRows) _agentTile(context, agent),
      ],
    ),
    ManagementSection(
      title: context.tr("移动端边界"),
      subtitle: context.tr("手机端只管理服务端运行环境，不会在手机上安装 CLI 或执行 Agent。"),
      children: [
        ListTile(
          leading: const Icon(Icons.info_outline_rounded),
          title: Text(context.tr("配置文件与 MCP")),
          subtitle: Text(
            context.tr("配置文件使用全屏编辑；Hermes Runtime 与 CLI 使用不同的管理接口。"),
          ),
        ),
      ],
    ),
  ]);

  Widget _agentTile(BuildContext context, Map<String, dynamic> agent) {
    final id = text(agent['id']);
    final installed = flag(agent['installed']);
    final name = switch (id) {
      'claude-code' => 'Claude Code',
      'codex' => 'Codex',
      'opencode' => 'OpenCode',
      'grok' => 'Grok',
      'pi' => 'Pi',
      'hermes' => 'Hermes',
      _ => id.isEmpty ? context.tr("未知 Agent") : id,
    };
    return ListTile(
      leading: AgentAvatar(controller: controller.app, agentId: id, size: 38),
      title: Text(name),
      subtitle: Text(
        installed
            ? '${text(agent['version']).isEmpty ? context.tr("已安装") : text(agent['version'])} · ${text(agent['source'])}'
            : context.tr("未安装"),
      ),
      trailing: PopupMenuButton<String>(
        tooltip: context.tr("Agent 操作"),
        onSelected: (action) => _agentAction(context, id, action),
        itemBuilder: (_) => [
          if (!installed)
            PopupMenuItem(value: 'install', child: Text(context.tr("安装"))),
          if (installed)
            PopupMenuItem(value: 'update', child: Text(context.tr("检查更新"))),
          if (installed && id != 'hermes')
            PopupMenuItem(value: 'delete', child: Text(context.tr("删除"))),
          if (installed && id != 'hermes')
            PopupMenuItem(value: 'config', child: Text(context.tr("编辑配置"))),
          if (installed && id != 'hermes')
            PopupMenuItem(
              value: 'toggle-auto-update',
              child: Text(
                flag(
                      asMap(
                        asMap(controller.agentPolicies['agents'])[id],
                      )['autoUpdate'],
                    )
                    ? context.tr("关闭自动更新")
                    : context.tr("开启自动更新"),
              ),
            ),
          if (installed && id != 'hermes')
            PopupMenuItem(value: 'mcp', child: Text(context.tr("管理 MCP 服务"))),
        ],
      ),
    );
  }

  Future<void> _agentAction(
    BuildContext context,
    String id,
    String action,
  ) async {
    final api = controller.api;
    if (api == null) return;
    if (action == 'config') {
      await _showAgentConfig(context, id);
      return;
    }
    if (action == 'toggle-auto-update') {
      final current = flag(
        asMap(asMap(controller.agentPolicies['agents'])[id])['autoUpdate'],
      );
      await runManagementAction(
        context,
        controller,
        tabIndex: 0,
        successMessage: current ? context.tr("自动更新已关闭") : context.tr("自动更新已开启"),
        action: () => api.setCodingAgentAutoUpdate(id, !current),
      );
      return;
    }
    if (action == 'mcp') {
      await _showMcpManager(context, id);
      return;
    }
    if (action == 'delete') {
      final deletedMessage = context.tr("Agent 已删除");
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(context.tr("删除 Agent？")),
          content: Text(
            context.l10n.format("将从服务端移除 {0}，已存在的历史对话不会删除。", {'0': id}),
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
        tabIndex: 0,
        successMessage: deletedMessage,
        action: () => api.deleteCodingAgent(id),
      );
      return;
    }
    if (controller.agentRefreshing.contains(id)) return;
    controller.addAgentRefreshing(id);
    try {
      await runManagementAction(
        context,
        controller,
        tabIndex: 0,
        successMessage: action == 'install'
            ? context.tr("Agent 安装请求已完成")
            : context.tr("已完成更新检查"),
        action: () => action == 'install'
            ? api.installCodingAgent(id)
            : api.checkCodingAgentUpdate(id),
      );
    } finally {
      controller.removeAgentRefreshing(id);
    }
  }

  Future<void> _showAgentConfig(BuildContext context, String id) async {
    final api = controller.api;
    if (api == null) return;
    final key = switch (id) {
      'claude-code' || 'opencode' => 'settings',
      'codex' || 'pi' => 'config',
      _ => 'settings',
    };
    final data = await tryManagementRequest(
      context,
      controller,
      () => api.codingAgentConfig(id, key),
    );
    if (!context.mounted || data == null) return;
    final savedMessage = context.tr("Agent 配置已保存");
    final content = await showSettingsTextEditor(
      context: context,
      title: context.l10n.format("{0} 配置", {'0': id}),
      label: text(data['path']).isEmpty ? key : text(data['path']),
      initialValue: text(data['content']),
    );
    if (!context.mounted || content == null) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 0,
      successMessage: savedMessage,
      action: () => api.saveCodingAgentConfig(id, key, content),
    );
  }

  Future<void> _showMcpManager(BuildContext context, String id) async {
    final api = controller.api;
    if (api == null) return;
    final Map<String, dynamic> data;
    try {
      data = await api.codingAgentMcpServers(id);
    } catch (error) {
      if (context.mounted) {
        showManagementMessage(
          context,
          controller.friendlyError(error),
          error: true,
        );
      }
      return;
    }
    if (!context.mounted) return;
    final servers = asList(
      data['servers'],
    ).whereType<Map>().map((item) => Map<String, dynamic>.from(item)).toList();
    final mcpSuccessMessage = context.tr("MCP 测试成功");
    final mcpFailureMessage = context.tr("MCP 测试失败");
    final mcpDeletedMessage = context.tr("MCP 服务已删除");
    final selected = await showSettingsSheet<String>(
      context: context,
      builder: (context) => SettingsSheet(
        title: Text(context.l10n.format("{0} MCP 服务", {'0': id})),
        content: SizedBox(
          width: 620,
          child: servers.isEmpty
              ? ManagementEmptyRow(label: context.tr("暂无 MCP 服务"))
              : SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: servers
                        .map(
                          (server) => ListTile(
                            dense: true,
                            leading: Icon(
                              flag(server['connected'])
                                  ? Icons.check_circle_outline
                                  : Icons.error_outline,
                            ),
                            title: Text(text(server['name'])),
                            subtitle: Text(
                              context.l10n.format("{0} · {1}/{2} 个工具", {
                                '0': text(server['transport']),
                                '1': integer(server['tools_registered']),
                                '2': integer(server['tools']),
                              }),
                            ),
                            trailing: Wrap(
                              spacing: 0,
                              children: [
                                IconButton(
                                  tooltip: context.tr("测试"),
                                  icon: const Icon(
                                    Icons.network_check_outlined,
                                  ),
                                  onPressed: () async {
                                    try {
                                      final result = await api
                                          .testCodingAgentMcpServer(
                                            id,
                                            text(server['name']),
                                          );
                                      if (!context.mounted) return;
                                      showManagementMessage(
                                        context,
                                        flag(result['ok'])
                                            ? mcpSuccessMessage
                                            : text(result['error']).isEmpty
                                            ? mcpFailureMessage
                                            : text(result['error']),
                                        error: !flag(result['ok']),
                                      );
                                    } catch (error) {
                                      if (context.mounted) {
                                        showManagementMessage(
                                          context,
                                          controller.friendlyError(error),
                                          error: true,
                                        );
                                      }
                                    }
                                  },
                                ),
                                IconButton(
                                  tooltip: context.tr("删除"),
                                  icon: const Icon(
                                    Icons.delete_outline_rounded,
                                  ),
                                  onPressed: () {
                                    Navigator.pop(
                                      context,
                                      'delete:${text(server['name'])}',
                                    );
                                  },
                                ),
                              ],
                            ),
                          ),
                        )
                        .toList(),
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.tr("关闭")),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(context, 'add'),
            icon: const Icon(Icons.add_rounded),
            label: Text(context.tr("添加")),
          ),
        ],
      ),
    );
    if (!context.mounted) return;
    if (selected == 'add') {
      await _showMcpEditor(context, id);
    } else if (selected case final action? when action.startsWith('delete:')) {
      final name = action.substring('delete:'.length);
      await runManagementAction(
        context,
        controller,
        tabIndex: 0,
        successMessage: mcpDeletedMessage,
        action: () => api.deleteCodingAgentMcpServer(id, name),
      );
    }
  }

  Future<void> _showMcpEditor(BuildContext context, String id) async {
    final api = controller.api;
    if (api == null) return;
    final name = TextEditingController();
    var config = '{\n  "command": ""\n}';
    String? error;
    final addedMessage = context.tr("MCP 服务已添加");
    final result = await showSettingsSheet<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SettingsSheet(
          title: Text(context.tr("添加 MCP 服务")),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: name,
                decoration: InputDecoration(
                  labelText: context.tr("服务名称"),
                  errorText: error,
                ),
              ),
              const SizedBox(height: 12),
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.tr("编辑 MCP JSON 配置")),
                subtitle: Text(
                  config,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                ),
                trailing: const Icon(Icons.fullscreen_rounded),
                onTap: () async {
                  final value = await showSettingsTextEditor(
                    context: context,
                    title: context.tr("MCP 配置"),
                    label: context.tr("JSON 配置"),
                    initialValue: config,
                    validator: validateJsonObject,
                  );
                  if (context.mounted && value != null) {
                    update(() => config = value);
                  }
                },
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr("取消")),
            ),
            FilledButton(
              onPressed: () {
                if (name.text.trim().isEmpty) {
                  update(() => error = context.tr("请输入服务名称"));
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
    if (context.mounted && result == true) {
      await runManagementAction(
        context,
        controller,
        tabIndex: 0,
        successMessage: addedMessage,
        action: () => api.addCodingAgentMcpServer(
          id,
          name.text.trim(),
          Map<String, dynamic>.from(jsonDecode(config) as Map),
        ),
      );
    }
    name.dispose();
  }
}
