import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../data/person_models.dart';
import '../../l10n.dart';
import '../../state/person_controller.dart';
import '../theme.dart';
import 'person_shared.dart';
import 'person_task_screen.dart';

class PersonActivityDrawer extends StatelessWidget {
  const PersonActivityDrawer({
    super.key,
    required this.person,
    required this.onOpenFlow,
  });
  final PersonController person;
  final ValueChanged<PersonFlow> onOpenFlow;

  @override
  Widget build(BuildContext context) {
    final flows = person.timeline.flows.values
        .where((flow) => !flow.terminal)
        .toList();
    return Drawer(
      key: const Key('bot-activity-drawer'),
      width: responsiveDrawerWidth(context),
      child: SafeArea(
        child: ListView(
          children: [
            ListTile(
              title: Text(
                context.tr('活动协作'),
                style: Theme.of(context).textTheme.titleLarge,
              ),
              trailing: IconButton(
                tooltip: context.tr('关闭'),
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close_rounded),
              ),
            ),
            if (flows.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Text(context.tr('暂无活动协作')),
              ),
            for (final flow in flows)
              PersonFlowCard(flow: flow, onOpen: () => onOpenFlow(flow)),
            const Divider(),
            ListTile(
              title: Text(
                context.l10n.format('后台任务 {0}', {
                  '0': person.backgroundPending,
                }),
              ),
            ),
            for (final task in person.snapshot?.tasks ?? <PersonTask>[])
              ListTile(
                leading: const Icon(Icons.task_alt_outlined),
                title: Text(task.title),
                subtitle: Text(
                  personStateLabel(
                    context,
                    task.executionState.isEmpty
                        ? task.status
                        : task.executionState,
                  ),
                ),
                onTap: () {
                  Navigator.pop(context);
                  Navigator.push<void>(
                    context,
                    MaterialPageRoute(
                      builder: (_) =>
                          PersonTaskScreen(person: person, taskId: task.id),
                    ),
                  );
                },
              ),
            const Divider(),
            ListTile(
              leading: const Icon(Icons.settings_outlined),
              title: Text(context.tr('BOT 模型与工作区')),
              subtitle: Text(
                '${text(asMap(person.snapshot?.settings['model'])['model'])} · ${person.snapshot?.session.profile ?? ''}',
              ),
            ),
          ],
        ),
      ),
    );
  }
}
