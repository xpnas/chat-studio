import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../data/person_api.dart';
import '../../data/person_models.dart';
import '../../l10n.dart';
import '../../state/person_controller.dart';
import '../../state/person_flow_details_controller.dart';
import '../widgets/message_bubble.dart';
import 'person_shared.dart';

class PersonFlowScreen extends StatefulWidget {
  const PersonFlowScreen({super.key, required this.person, required this.flow});
  final PersonController person;
  final PersonFlow flow;
  @override
  State<PersonFlowScreen> createState() => _PersonFlowScreenState();
}

class _PersonFlowScreenState extends State<PersonFlowScreen> {
  late int _mainGeneration = widget.person.timeline.generation;
  late final c = PersonFlowDetailsController(
    widget.person.api,
    widget.flow.id,
    () => widget.person.valid,
  );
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
    if (!mounted) return;
    if (_mainGeneration != widget.person.timeline.generation) {
      _mainGeneration = widget.person.timeline.generation;
      c.invalidate();
      unawaited(c.refresh());
    } else if (!c.loading &&
        (widget.person.timeline.flows[widget.flow.id]?.revision ?? 0) >
            (c.flow?.revision ?? widget.flow.revision)) {
      unawaited(c.refresh());
    }
    changed();
  }

  @override
  void dispose() {
    widget.person.removeListener(personChanged);
    c.removeListener(changed);
    c.dispose();
    super.dispose();
  }

  Future<void> control(String action) async {
    final person = widget.person, flow = c.flow ?? widget.flow;
    if (action == 'stop' && !flow.canStop ||
        action == 'resume' && !flow.canResume) {
      return;
    }
    await person.operation.perform('flow', {
      'action': action,
      'flow_id': flow.id,
      'expected_revision': flow.revision,
    }, (body) async => (await person.api.applyPersonFlow(body)).json);
    await c.refresh();
    await person.refreshSnapshot();
  }

  @override
  Widget build(BuildContext context) {
    final person = widget.person, flow = c.flow ?? widget.flow;
    if (!person.valid) {
      return Scaffold(body: Center(child: Text(context.tr('账号已变化'))));
    }
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      appBar: AppBar(
        title: Text(flow.title),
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
            if (flow.goal.isNotEmpty) ...[
              Text(flow.goal),
              const SizedBox(height: 6),
            ],
            Text(
              '${personStateLabel(context, flow.state)} · ${flow.roundNumber}/${flow.roundLimit == 0 ? context.tr('持续运行') : flow.roundLimit}',
              style: TextStyle(fontSize: 13, color: colors.onSurfaceVariant),
            ),
            if (flow.error.isNotEmpty) ...[
              const SizedBox(height: 6),
              Text(flow.error, style: TextStyle(color: colors.error)),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (flow.canStop)
                  TextButton(
                    onPressed:
                        person.operation.pending || person.operation.uncertain
                        ? null
                        : () => control('stop'),
                    child: Text(context.tr('停止协作')),
                  ),
                if (flow.canResume)
                  TextButton(
                    onPressed:
                        person.operation.pending || person.operation.uncertain
                        ? null
                        : () => control('resume'),
                    child: Text(context.tr('恢复协作')),
                  ),
              ],
            ),
            for (final stage in flow.stages)
              Card(
                key: ValueKey('${stage.id}:${stage.group}:${stage.position}'),
                child: ListTile(
                  title: Text(
                    '${stage.group + 1} · ${stage.sessionTitle.isEmpty ? stage.sessionId : stage.sessionTitle}',
                  ),
                  subtitle: Text(
                    '${stage.goal}\n${stage.returnExpectation}\n${stage.confirmation['decision_pending'] == true ? context.tr('服务端确认中') : personStateLabel(context, stage.state)}\n${personStateLabel(context, stage.deliveryState)} ${stage.deliveryError}',
                  ),
                  onTap: stage.resultMessageId == null
                      ? null
                      : () async {
                          final found = await c.locate(
                            stage.resultMessageId!,
                            stage.id,
                          );
                          if (!context.mounted || c.locating) return;
                          showDialog<void>(
                            context: context,
                            builder: (context) => AlertDialog(
                              content: found == null
                                  ? Text(context.tr(c.error ?? '协作结果已删除或不可用'))
                                  : MessageBubble(
                                      message: ChatMessage.fromJson(found),
                                      controller: person,
                                    ),
                              actions: [
                                TextButton(
                                  onPressed: () => Navigator.pop(context),
                                  child: Text(context.tr('关闭')),
                                ),
                              ],
                            ),
                          );
                        },
                ),
              ),
            if (c.locating)
              TextButton(
                onPressed: c.cancelLocate,
                child: Text(context.tr('取消定位')),
              ),
            if (c.loading) const LinearProgressIndicator(),
            if (c.error != null)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(c.error!, style: TextStyle(color: colors.error)),
              ),
            for (final row in c.messages)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '${row['session_title'] ?? row['session_id']} · ${row['stage_id']} · ${row['round_number']}',
                      style: TextStyle(
                        fontSize: 12,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                    MessageBubble(
                      message: ChatMessage.fromJson(row),
                      controller: person,
                    ),
                  ],
                ),
              ),
            if (c.hasMore)
              TextButton(
                onPressed: c.loading ? null : () => c.refresh(more: true),
                child: Text(context.tr('加载更多')),
              ),
          ],
        ),
      ),
    );
  }
}
