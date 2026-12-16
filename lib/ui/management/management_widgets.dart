import 'dart:convert';
import 'package:flutter/material.dart';
import '../../l10n.dart';
import '../widgets/settings_editors.dart';
import 'management_controller.dart';

Widget managementPage(List<Widget> children) => ListView(
  padding: const EdgeInsets.fromLTRB(16, 16, 16, 32),
  children: children,
);

class ManagementSection extends StatelessWidget {
  const ManagementSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.only(bottom: 18),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
              if (subtitle.isNotEmpty)
                Text(
                  subtitle,
                  style: TextStyle(
                    fontSize: 12,
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
        // Keep floating labels and popup anchors outside the section surface
        // from being cut off by the rounded card boundary.
        Material(
          color: Theme.of(context).colorScheme.surfaceContainerLow,
          borderRadius: BorderRadius.circular(16),
          clipBehavior: Clip.none,
          child: Column(children: children),
        ),
      ],
    ),
  );
}

class ManagementEmptyRow extends StatelessWidget {
  const ManagementEmptyRow({super.key, required this.label});
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(18),
    child: Center(
      child: Text(
        label,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

void showManagementMessage(
  BuildContext context,
  String message, {
  bool error = false,
}) {
  if (!context.mounted) return;
  ScaffoldMessenger.of(context).showSnackBar(
    SnackBar(
      content: Text(message),
      backgroundColor: error ? Theme.of(context).colorScheme.error : null,
    ),
  );
}

Future<void> runManagementAction(
  BuildContext context,
  ManagementController controller, {
  required int tabIndex,
  required String successMessage,
  required Future<void> Function() action,
}) async {
  final err = await controller.runSaving(action, tabIndex: tabIndex);
  if (!context.mounted) return;
  if (err == null) {
    showManagementMessage(context, successMessage);
  } else {
    showManagementMessage(context, err, error: true);
  }
}

String prettyManagementJson(dynamic value) {
  if (value is Map) {
    try {
      return const JsonEncoder.withIndent('  ').convert(value);
    } catch (_) {}
  }
  return '{}';
}

Widget managementJsonSummary(dynamic value, {required String empty}) {
  if (value is! Map || value.isEmpty) return ManagementEmptyRow(label: empty);
  return Padding(
    padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
    child: Text(
      prettyManagementJson(value),
      maxLines: 8,
      overflow: TextOverflow.ellipsis,
      style: const TextStyle(fontSize: 12, fontFamily: 'monospace'),
    ),
  );
}

Future<void> showManagementJsonEditor(
  BuildContext context, {
  required String title,
  required dynamic value,
  required Future<void> Function(Map<String, dynamic>) save,
}) async {
  final content = await showSettingsTextEditor(
    context: context,
    title: title,
    label: context.tr("JSON 配置"),
    initialValue: prettyManagementJson(value),
    validator: validateJsonObject,
  );
  if (!context.mounted || content == null) return;
  await save(Map<String, dynamic>.from(jsonDecode(content) as Map));
}

Future<Map<String, dynamic>?> tryManagementRequest(
  BuildContext context,
  ManagementController controller,
  Future<Map<String, dynamic>> Function() action,
) async {
  try {
    return await action();
  } catch (error) {
    if (context.mounted) {
      showManagementMessage(
        context,
        controller.friendlyError(error),
        error: true,
      );
    }
    return null;
  }
}
