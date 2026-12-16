import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../../data/person_api.dart';
import '../../data/person_models.dart';
import '../../l10n.dart';
import '../../state/person_controller.dart';
import 'person_shared.dart';

class PersonFlowForm extends StatefulWidget {
  const PersonFlowForm({super.key, required this.person});
  final PersonController person;
  @override
  State<PersonFlowForm> createState() => _PersonFlowFormState();
}

class _FlowStageFields {
  String bot = '';
  int group = 0;
  final goal = TextEditingController(), expectation = TextEditingController();
  void dispose() {
    goal.dispose();
    expectation.dispose();
  }
}

class _PersonFlowFormState extends State<PersonFlowForm> {
  final title = TextEditingController(),
      goal = TextEditingController(),
      rounds = TextEditingController(text: '1');
  final stages = [_FlowStageFields()];
  List<PersonConversation> bots = [];
  String? error;
  bool loading = true;
  @override
  void initState() {
    super.initState();
    widget.person.addListener(changed);
    unawaited(load());
  }

  void changed() {
    if (mounted) setState(() {});
  }

  Future<void> load() async {
    try {
      int? offset = 0;
      final all = <String, PersonConversation>{};
      while (offset != null && widget.person.valid) {
        final page = await widget.person.api.personConversations(
          widget.person.account,
          offset: offset,
        );
        for (final bot in page.sessions) {
          all[bot.id] = bot;
        }
        if (page.nextOffset == offset) break;
        offset = page.nextOffset;
      }
      if (mounted) {
        setState(() {
          bots = all.values.toList();
          loading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          error = '$e';
          loading = false;
        });
      }
    }
  }

  @override
  void dispose() {
    widget.person.removeListener(changed);
    title.dispose();
    goal.dispose();
    rounds.dispose();
    for (final stage in stages) {
      stage.dispose();
    }
    super.dispose();
  }

  Future<void> submit() async {
    final person = widget.person;
    final draft = PersonFlowDraft(
      creator: person.sessionId,
      title: title.text,
      goal: goal.text,
      rounds: int.tryParse(rounds.text) ?? 0,
      stages: [
        for (final stage in stages)
          (
            sessionId: stage.bot,
            goal: stage.goal.text,
            expectation: stage.expectation.text,
            group: stage.group,
          ),
      ],
    );
    final invalid = draft.validate(bots.map((b) => b.id).toSet());
    if (invalid != null) {
      setState(() => error = invalid);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.tr(invalid))));
      return;
    }
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('确认协作路线')),
        content: SingleChildScrollView(
          child: Text(
            '${draft.title}\n${draft.goal}\n${draft.rounds} ${context.tr('轮')}\n${draft.stages.map((s) => '${s.group + 1}: ${bots.where((b) => b.id == s.sessionId).first.title}\n${s.goal}\n${s.expectation}').join('\n↓\n')}',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.tr('取消')),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.tr('发起协作')),
          ),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final input = draft.toJson('')..remove('idempotency_key');
    final result = await person.operation.perform(
      'flow',
      input,
      (body) async => (await person.api.applyPersonFlow(body)).json,
    );
    if (!mounted) return;
    if (result != null) {
      await person.refreshSnapshot();
      if (mounted) Navigator.pop(context);
    } else {
      setState(() => error = person.operation.error);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('发起协作'))),
    body: SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PersonOperationNotice(person: widget.person),
          if (loading) const LinearProgressIndicator(),
          TextField(
            controller: title,
            decoration: InputDecoration(labelText: context.tr('协作标题')),
          ),
          const SizedBox(height: 12),
          TextField(
            controller: goal,
            decoration: InputDecoration(labelText: context.tr('总体目标')),
            minLines: 2,
            maxLines: 5,
          ),
          const SizedBox(height: 12),
          TextField(
            controller: rounds,
            keyboardType: TextInputType.number,
            decoration: InputDecoration(labelText: context.tr('轮次（1–1000）')),
          ),
          const SizedBox(height: 12),
          for (final (index, stage) in stages.indexed)
            Card(
              key: ValueKey(stage),
              margin: const EdgeInsets.only(bottom: 12),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: stage.bot.isEmpty ? null : stage.bot,
                      items: [
                        for (final bot in bots)
                          DropdownMenuItem(
                            value: bot.id,
                            child: Text(bot.title),
                          ),
                      ],
                      onChanged: (value) =>
                          setState(() => stage.bot = value ?? ''),
                      decoration: InputDecoration(
                        labelText: context.tr('选择既有 BOT'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: stage.goal,
                      decoration: InputDecoration(
                        labelText: context.tr('阶段目标'),
                      ),
                    ),
                    const SizedBox(height: 10),
                    TextField(
                      controller: stage.expectation,
                      decoration: InputDecoration(
                        labelText: context.tr('返回期望'),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Text(context.tr('并行分组（从 1 连续）')),
                        const SizedBox(width: 8),
                        Expanded(
                          child: DropdownButton<int>(
                            value: stage.group.clamp(0, 12),
                            items: [
                              for (var group = 0; group <= 12; group++)
                                DropdownMenuItem(
                                  value: group,
                                  child: Text('${group + 1}'),
                                ),
                            ],
                            onChanged: (value) =>
                                setState(() => stage.group = value ?? 0),
                          ),
                        ),
                        if (stages.length > 1)
                          IconButton(
                            tooltip: context.tr('移除阶段'),
                            onPressed: () {
                              setState(() => stages.removeAt(index));
                              stage.dispose();
                            },
                            icon: const Icon(Icons.remove_circle_outline),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          if (stages.length < 13)
            TextButton(
              onPressed: () => setState(
                () => stages.add(
                  _FlowStageFields()
                    ..group = math.min(stages.last.group + 1, 12),
                ),
              ),
              child: Text(context.tr('添加阶段')),
            ),
          if (error != null)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 8),
              child: Text(
                context.tr(error!),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            ),
          const SizedBox(height: 8),
          FilledButton(
            onPressed:
                loading ||
                    widget.person.operation.pending ||
                    widget.person.operation.uncertain
                ? null
                : submit,
            child: Text(context.tr('预览并确认')),
          ),
        ],
      ),
    ),
  );
}
