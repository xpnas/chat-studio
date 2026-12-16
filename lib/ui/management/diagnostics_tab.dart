import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/studio_dtos.dart';
import '../../l10n.dart';
import 'management_controller.dart';
import 'management_widgets.dart';

class DiagnosticsTab extends StatelessWidget {
  const DiagnosticsTab({super.key, required this.controller});
  final ManagementController controller;

  @override
  Widget build(BuildContext context) {
    final usage = controller.usageSummary;
    final skills = controller.skillUsageSummary;
    final perf = controller.runtimePerformance;
    return managementPage([
      ManagementSection(
        title: context.tr("用量"),
        subtitle: context.tr("按当前 Profile 统计最近 30 天的模型、Agent 和 Token 使用情况。"),
        children: [
          _diagnosticChart([
            (context.tr("会话"), usage.totalSessions),
            (context.tr("输入 Token"), usage.totalInputTokens),
            (context.tr("输出 Token"), usage.totalOutputTokens),
            (context.tr("估算费用"), usage.totalCost),
          ]),
        ],
      ),
      ManagementSection(
        title: context.tr("技能用量"),
        subtitle: context.tr("记录 Skill 加载与管理操作，不展开聊天正文。"),
        children: [
          _diagnosticChart([
            (context.tr("技能动作"), skills.totalSkillActions),
            (context.tr("加载次数"), skills.totalSkillLoads),
            (context.tr("编辑次数"), skills.totalSkillEdits),
            (context.tr("使用过的技能"), skills.distinctSkillsUsed),
          ]),
        ],
      ),
      ManagementSection(
        title: context.tr("性能监控"),
        subtitle: context.tr("需要超级管理员权限；数据来自服务端进程，不是手机性能。"),
        children: [
          _diagnosticChart([
            (context.tr("系统 CPU"), perf.cpuPercent),
            (context.tr("系统内存"), perf.memoryPercent),
            (context.tr("活动会话"), perf.activeSessions),
            (context.tr("运行会话"), perf.runningSessions),
          ], percent: true),
          ListTile(
            leading: const Icon(Icons.refresh_rounded),
            title: Text(context.tr("刷新性能数据")),
            onTap: controller.refreshingPerformance
                ? null
                : () async {
                    final err = await controller.refreshPerformanceData();
                    if (err != null && context.mounted) {
                      showManagementMessage(context, err, error: true);
                    }
                  },
          ),
        ],
      ),
      ManagementSection(
        title: context.tr("服务日志"),
        subtitle: context.tr("按文件查看最近日志，便于定位断网、Agent 和 Provider 问题."),
        children: [
          _logSelector(context),
          ...controller.logEntries
              .take(80)
              .map((row) => _logTile(context, row)),
        ],
      ),
    ]);
  }

  String _number(double value) => value.toStringAsFixed(4);

  Color _levelColor(BuildContext context, String value) {
    final colors = Theme.of(context).colorScheme;
    return switch (value.toUpperCase()) {
      'ERROR' || 'FATAL' => colors.error,
      'WARNING' || 'WARN' => Colors.orange,
      _ => colors.onSurfaceVariant,
    };
  }

  Widget _diagnosticChart(
    List<(String, double)> values, {
    bool percent = false,
  }) {
    final maxValue = values.fold<double>(
      0,
      (max, item) => item.$2 > max ? item.$2 : max,
    );
    return Column(
      children: [
        for (final item in values)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                SizedBox(
                  width: 78,
                  child: Text(item.$1, style: const TextStyle(fontSize: 11)),
                ),
                Expanded(
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      minHeight: 10,
                      value: maxValue <= 0
                          ? 0
                          : (item.$2 / maxValue).clamp(0, 1),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                SizedBox(
                  width: 68,
                  child: Text(
                    percent
                        ? '${item.$2.toStringAsFixed(1)}%'
                        : _number(item.$2),
                    textAlign: TextAlign.end,
                    style: const TextStyle(fontSize: 11),
                  ),
                ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _logSelector(BuildContext context) {
    if (controller.logFileEntries.isEmpty) {
      return ManagementEmptyRow(label: context.tr("暂无可读日志或权限不足"));
    }
    final items = controller.logFileEntries
        .map(
          (file) => DropdownMenuItem<String>(
            value: file.name,
            child: Text(file.name),
          ),
        )
        .toList();
    // InputDecoration.labelText floats above the field border. The section card
    // clips its children, so leave room for the floating label instead of
    // letting the top half of the label be clipped by the card boundary.
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: DropdownButtonFormField<String>(
        isExpanded: true,
        initialValue: items.any((item) => item.value == controller.selectedLog)
            ? controller.selectedLog
            : null,
        decoration: InputDecoration(
          prefixIcon: const Icon(Icons.description_outlined),
          labelText: context.tr("日志文件"),
        ),
        items: items,
        onChanged: (value) {
          if (value == null) return;
          controller.selectLog(value);
          unawaited(
            controller.loadLogs().then((err) {
              if (err != null && context.mounted) {
                showManagementMessage(context, err, error: true);
              }
            }),
          );
        },
      ),
    );
  }

  Widget _logTile(BuildContext context, LogEntry row) => ListTile(
    dense: true,
    leading: Text(
      row.level,
      style: TextStyle(fontSize: 10, color: _levelColor(context, row.level)),
    ),
    title: Text(
      row.displayMessage,
      maxLines: 3,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12),
    ),
    subtitle: Text(row.timestamp, style: const TextStyle(fontSize: 10)),
  );
}
