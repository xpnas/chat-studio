import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../l10n.dart';
import '../../state/person_controller.dart';
import '../../state/person_task_controller.dart';
import '../widgets/message_bubble.dart';
import 'person_shared.dart';

class PersonTaskScreen extends StatefulWidget {
  const PersonTaskScreen({
    super.key,
    required this.person,
    required this.taskId,
  });
  final PersonController person;
  final String taskId;
  @override
  State<PersonTaskScreen> createState() => _PersonTaskScreenState();
}

class _PersonTaskScreenState extends State<PersonTaskScreen> {
  late final c = PersonTaskController(widget.person, widget.taskId);
  final input = TextEditingController();
  @override
  void initState() {
    super.initState();
    c.addListener(changed);
    widget.person.addListener(personChanged);
    unawaited(c.refresh());
  }

  void changed() {
    if (mounted) setState(() {});
  }

  void personChanged() {
    final current = widget.person.snapshot?.tasks
        .where((task) => task.id == widget.taskId)
        .firstOrNull;
    if (!c.loading &&
        current != null &&
        current.revision > (c.task?.revision ?? -1)) {
      unawaited(c.refresh());
    }
    changed();
  }

  @override
  void dispose() {
    widget.person.removeListener(personChanged);
    c.removeListener(changed);
    c.dispose();
    input.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final person = widget.person, task = c.task;
    if (!person.valid) {
      return Scaffold(body: Center(child: Text(context.tr('账号已变化'))));
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(task?.title ?? context.tr('BOT 任务')),
        actions: [
          IconButton(
            tooltip: context.tr('刷新'),
            onPressed: () => c.refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            PersonOperationNotice(person: person),
            if (c.loading) const LinearProgressIndicator(),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(c.error!, style: TextStyle(color: colors.error)),
              ),
            if (task != null) ...[
              if (task.summary.isNotEmpty) ...[
                Text(task.summary),
                const SizedBox(height: 6),
              ],
              Text(
                '${personStateLabel(context, task.status)} · ${personStateLabel(context, task.executionState)}',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 4),
              Text(
                '${context.tr('验收状态')} · ${personStateLabel(context, task.acceptanceState)}${task.acceptanceReason.isEmpty ? '' : ' ${task.acceptanceReason}'}',
                style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 8),
              DropdownButton<String>(
                isExpanded: true,
                value: c.selectedExecution,
                items: [
                  DropdownMenuItem(value: '', child: Text(context.tr('当前执行'))),
                  for (final execution in c.executions)
                    DropdownMenuItem(
                      value: execution.id,
                      child: Text(
                        '${execution.id} · ${personStateLabel(context, execution.state)}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                ],
                onChanged: c.loading
                    ? null
                    : (id) => c.refresh(executionId: id),
              ),
              if (!c.current)
                Padding(
                  padding: const EdgeInsets.only(top: 4),
                  child: Text(
                    context.tr('历史执行只读'),
                    style: TextStyle(
                      fontSize: 12,
                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ),
              if (c.execution != null) ...[
                const SizedBox(height: 8),
                Text(
                  personStateLabel(context, c.execution!.state),
                  style: TextStyle(
                    fontSize: 13,
                    color: colors.onSurfaceVariant,
                  ),
                ),
                if (c.execution!.error.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      c.execution!.error,
                      style: TextStyle(color: colors.error),
                    ),
                  ),
                MessageBubble(
                  message: ChatMessage(
                    id: c.execution!.id,
                    role: 'assistant',
                    content: c.execution!.output,
                    attachments: MessageAttachment.parse(c.execution!.output),
                  ),
                  controller: person,
                ),
              ],
              if (c.pending.isNotEmpty) ...[
                const SizedBox(height: 8),
                Text(
                  context.tr('待处理输入'),
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ],
              for (final row in c.pending)
                ListTile(title: Text(messageText(row['input']))),
              const SizedBox(height: 12),
              TextField(
                controller: input,
                enabled: c.canFollowUp,
                minLines: 1,
                maxLines: 5,
                decoration: InputDecoration(labelText: context.tr('追问当前任务')),
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  FilledButton(
                    onPressed: c.canFollowUp
                        ? () async {
                            final value = input.text;
                            await c.followUp(value);
                            if (mounted &&
                                !person.operation.uncertain &&
                                person.operation.error == null) {
                              input.clear();
                            }
                          }
                        : null,
                    child: Text(context.tr('提交追问')),
                  ),
                  if (c.current && task.running)
                    TextButton(
                      onPressed:
                          person.operation.pending || person.operation.uncertain
                          ? null
                          : c.stop,
                      child: Text(context.tr('停止任务')),
                    ),
                ],
              ),
            ],
          ],
        ),
      ),
    );
  }
}
