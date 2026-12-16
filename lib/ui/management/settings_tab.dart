import 'package:flutter/material.dart';
import '../../data/compression_settings.dart';
import '../../data/models.dart';
import '../../l10n.dart';
import '../theme.dart';
import '../widgets/settings_editors.dart';
import 'management_controller.dart';
import 'management_widgets.dart';

class SettingsTab extends StatelessWidget {
  const SettingsTab({super.key, required this.controller});
  final ManagementController controller;

  @override
  Widget build(BuildContext context) {
    final config = controller.config;
    final configError = controller.configError;
    return managementPage([
      ManagementSection(
        title: context.tr("显示与聊天"),
        subtitle: context.tr("与 Web 端 Profile 配置同步，保存后由服务端生效。"),
        children: [
          _switchRow(
            context,
            context.tr("流式输出"),
            'display',
            'streaming',
            flag(asMap(config['display'])['streaming']),
          ),
          _switchRow(
            context,
            context.tr("显示思考过程"),
            'display',
            'show_reasoning',
            flag(asMap(config['display'])['show_reasoning']),
          ),
          _switchRow(
            context,
            context.tr("显示费用"),
            'display',
            'show_cost',
            flag(asMap(config['display'])['show_cost']),
          ),
          _switchRow(
            context,
            context.tr("启用记忆"),
            'memory',
            'memory_enabled',
            flag(asMap(config['memory'])['memory_enabled']),
          ),
          _switchRow(
            context,
            context.tr("隐私脱敏"),
            'privacy',
            'redact_pii',
            flag(asMap(config['privacy'])['redact_pii']),
          ),
        ],
      ),
      if (configError != null)
        ErrorNotice(
          message: context.l10n.format("服务配置读取失败：{0}", {'0': configError}),
          onDismiss: () => controller.loadTab(3, force: true),
        ),
      ManagementSection(
        title: context.tr("运行参数"),
        subtitle: context.tr("当前 Profile 的配置策略，不代表当前会话已经发生压缩。"),
        children: [
          ListTile(
            leading: const Icon(Icons.speed_outlined),
            title: Text(context.tr("最大运行步数")),
            subtitle: Text(
              context.l10n.format("{0} 步", {
                '0': integer(asMap(config['agent'])['max_turns']),
              }),
            ),
            trailing: const Icon(Icons.edit_outlined),
            onTap: controller.saving || configError != null
                ? null
                : () => _showNumberConfig(
                    context,
                    'agent',
                    'max_turns',
                    integer(asMap(config['agent'])['max_turns']),
                  ),
          ),
          ListTile(
            key: const Key('compression-settings'),
            leading: const Icon(Icons.compress_outlined),
            title: Text(context.tr("上下文自动压缩")),
            subtitle: Text(
              configError != null
                  ? context.tr("状态未知 · 配置读取失败")
                  : _compressionSummary(
                      context,
                      CompressionSettings.fromConfig(config),
                    ),
            ),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: controller.saving || configError != null
                ? null
                : () => _showCompressionSettings(context),
          ),
        ],
      ),
      ManagementSection(
        title: context.tr("高级服务配置"),
        subtitle: context.tr("完整配置仍由服务端保存；此处可编辑移动端未单独展开的字段。"),
        children: [
          ListTile(
            leading: const Icon(Icons.data_object_rounded),
            title: Text(context.tr("编辑完整服务配置")),
            subtitle: Text(context.tr("显示、记忆、隐私、代理和平台配置等")),
            trailing: const Icon(Icons.chevron_right_rounded),
            onTap: controller.saving || configError != null
                ? null
                : () => showManagementJsonEditor(
                    context,
                    title: context.tr("完整服务配置"),
                    value: config,
                    save: (value) => _saveFullConfig(context, value),
                  ),
          ),
        ],
      ),
      ManagementSection(
        title: context.tr("权限说明"),
        subtitle: context.tr("以下能力由服务端角色控制。移动端不会绕过权限。"),
        children: [
          ListTile(
            leading: const Icon(Icons.admin_panel_settings_outlined),
            title: Text(context.tr("管理员")),
            subtitle: Text(
              context.tr("可写 Provider、模型和 Profile 配置，具体以服务端鉴权结果为准。"),
            ),
          ),
          ListTile(
            leading: const Icon(Icons.security_outlined),
            title: Text(context.tr("超级管理员")),
            subtitle: Text(context.tr("可查看服务性能与系统级诊断。")),
          ),
        ],
      ),
    ]);
  }

  Widget _switchRow(
    BuildContext context,
    String title,
    String section,
    String key,
    bool value,
  ) => SwitchListTile(
    title: Text(title),
    value: value,
    onChanged: controller.saving || controller.configError != null
        ? null
        : (next) => runManagementAction(
            context,
            controller,
            tabIndex: 3,
            successMessage: context.l10n.format("{0}已更新", {'0': title}),
            action: () =>
                controller.api!.updateConfigSection(section, {key: next}),
          ),
  );

  Future<void> _saveFullConfig(
    BuildContext context,
    Map<String, dynamic> value,
  ) async {
    final api = controller.api;
    if (api == null) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 3,
      successMessage: context.tr("完整服务配置已保存"),
      action: () async {
        for (final entry in value.entries) {
          if (entry.value is Map) {
            await api.updateConfigSection(
              entry.key,
              Map<String, dynamic>.from(entry.value as Map),
            );
          }
        }
      },
    );
  }

  String _compressionSummary(
    BuildContext context,
    CompressionSettings settings,
  ) {
    final enabled = context.tr(settings.enabled ? '已启用' : '已关闭');
    final defaultText = settings.defaultEnabled ? context.tr('（服务端默认）') : '';
    return context.l10n.format('{0}{1} · 阈值 {2}%', {
      '0': enabled,
      '1': defaultText,
      '2': settings.percent,
    });
  }

  Future<void> _showCompressionSettings(BuildContext context) async {
    final api = controller.api;
    if (api == null) return;
    final savedMessage = context.tr("上下文压缩策略已保存");
    final values = await showSettingsSheet<Map<String, dynamic>>(
      context: context,
      builder: (_) => CompressionSettingsSheet(
        settings: CompressionSettings.fromConfig(controller.config),
      ),
    );
    if (!context.mounted || values == null) return;
    await runManagementAction(
      context,
      controller,
      tabIndex: 3,
      successMessage: savedMessage,
      action: () => api.updateConfigSection('compression', values),
    );
  }

  Future<void> _showNumberConfig(
    BuildContext context,
    String section,
    String key,
    int initial,
  ) async {
    final api = controller.api;
    if (api == null) return;
    final input = TextEditingController(text: initial > 0 ? '$initial' : '');
    String? error;
    final savedMessage = context.tr("配置已保存");
    final value = await showSettingsSheet<int>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => SettingsSheet(
          title: Text(context.tr("最大运行步数")),
          content: TextField(
            controller: input,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(
              labelText: context.tr("步数"),
              errorText: error,
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.tr("取消")),
            ),
            FilledButton(
              onPressed: () {
                final parsed = int.tryParse(input.text.trim());
                if (parsed == null || parsed <= 0) {
                  update(() => error = context.tr("请输入大于 0 的整数"));
                  return;
                }
                Navigator.pop(context, parsed);
              },
              child: Text(context.tr("保存")),
            ),
          ],
        ),
      ),
    );
    input.dispose();
    if (context.mounted && value != null) {
      await runManagementAction(
        context,
        controller,
        tabIndex: 3,
        successMessage: savedMessage,
        action: () => api.updateConfigSection(section, {key: value}),
      );
    }
  }
}
