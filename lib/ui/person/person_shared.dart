import 'package:flutter/material.dart';
import '../../data/person_api.dart';
import '../../data/person_models.dart';
import '../../l10n.dart';
import '../../state/person_controller.dart';
import '../widgets/chat_interaction_card.dart';

String personStateLabel(BuildContext context, String state) =>
    context.tr(switch (state) {
      'active' || 'open' => '进行中',
      'completed' => '已完成',
      'closed' => '已关闭',
      'pending' => '待处理',
      'queued' => '排队中',
      'starting' => '正在启动',
      'running' => '执行中',
      'stopping' => '正在停止',
      'waiting_person' => '等待 BOT',
      'waiting_user' => '等待用户',
      'waiting_approval' => '等待审批',
      'finished' => '执行结束',
      'failed' => '失败',
      'interrupted' => '已中断',
      'stopped' => '已停止',
      'idle' => '空闲',
      'delivered' => '已交付',
      'cancelling' => '正在取消',
      'cancelled' => '已取消',
      _ => state,
    });

class PersonQuestion extends StatelessWidget {
  const PersonQuestion({
    super.key,
    required this.event,
    required this.enabled,
    required this.submitting,
    required this.onAnswer,
  });
  final Map<String, dynamic> event;
  final bool enabled, submitting;
  final void Function(String) onAnswer;
  @override
  Widget build(BuildContext context) => ChatInteractionCard(
    data: event,
    enabled: enabled,
    submitting: submitting,
    onRespond: onAnswer,
    allowPermanent: false,
  );
}

class PersonOperationNotice extends StatelessWidget {
  const PersonOperationNotice({super.key, required this.person});
  final PersonController person;
  Future<void> retry() async {
    final operation = person.operation, payload = operation.payload;
    if (payload == null || operation.target == null) return;
    final input = Map<String, dynamic>.of(payload)..remove('idempotency_key');
    final target = operation.target!;
    await operation.perform(target, input, (body) async {
      if (target == 'flow') {
        return (await person.api.applyPersonFlow(body)).json;
      }
      if (target.startsWith('task-chat:')) {
        return person.api.continuePersonTask(target.substring(10), body);
      }
      if (target.startsWith('task-stop:')) {
        return person.api.stopPersonTask(body);
      }
      throw StateError('Unknown operation');
    }, retry: true);
    await person.refreshSnapshot();
    person.requestResume();
  }

  @override
  Widget build(BuildContext context) {
    final operation = person.operation;
    if (!operation.uncertain && operation.error == null) {
      return const SizedBox.shrink();
    }
    return MaterialBanner(
      content: Text(
        context.tr(
          operation.uncertain ? '操作结果未知，已保留原幂等键；请先核对服务端状态' : operation.error!,
        ),
      ),
      actions: [
        TextButton(
          onPressed: operation.pending ? null : () => person.scheduleRefresh(),
          child: Text(context.tr('刷新核对')),
        ),
        if (operation.uncertain)
          TextButton(
            onPressed: operation.pending ? null : retry,
            child: Text(context.tr('使用原操作重试')),
          ),
      ],
    );
  }
}

class PersonFlowCard extends StatelessWidget {
  const PersonFlowCard({super.key, required this.flow, required this.onOpen});
  final PersonFlow flow;
  final VoidCallback onOpen;
  @override
  Widget build(BuildContext context) => Card(
    child: ListTile(
      onTap: onOpen,
      leading: const Icon(Icons.route_outlined),
      title: Text(flow.title),
      subtitle: Text(
        '${personStateLabel(context, flow.state)} · ${context.l10n.format('第 {0} 轮 / {1}', {'0': flow.roundNumber, '1': flow.roundLimit == 0 ? context.tr('持续运行') : flow.roundLimit})}\n${flow.stages.where((s) => s.group == flow.position).map((s) => s.confirmation['decision_pending'] == true ? context.tr('服务端确认中') : personStateLabel(context, s.deliveryState.isNotEmpty ? s.deliveryState : s.state)).join(' · ')}',
      ),
      trailing: const Icon(Icons.chevron_right),
    ),
  );
}
