import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/models.dart';
import '../../data/native_models.dart';
import '../../data/person_models.dart';
import '../../data/studio_api.dart';
import '../../l10n.dart';
import '../../state/app_controller.dart';
import '../../state/conversation_state.dart';
import '../../state/group_chat_controller.dart';
import '../../state/person_controller.dart';
import 'model_sheet.dart';
import 'person_model_picker.dart';

/// Adapter unifying single chat, group chat, and BOT composer capabilities.
abstract class ComposerAdapter {
  const ComposerAdapter();

  bool get isOrdinary => false;
  bool get supportsSlashCommands => false;
  bool get supportsReasoning => false;
  bool get supportsModelSelection => false;
  bool get supportsVoiceInput => false;
  bool get showSpacerInToolbar => false;

  Listenable? get listenable => null;
  ConversationDraft get draft;
  bool get working;
  bool get connected;
  bool get hasPendingInteraction;
  bool get canStop;
  bool get canCompose;
  bool canSubmit(String inputText);
  bool get canChangeModel => false;
  bool get canConfigureReasoning => false;
  bool get valid => true;

  String? get groupRoomId => null;
  String? get stopOwner => null;
  StudioApi? get api;

  String inputHint(BuildContext context);

  String modelLabel(BuildContext context) => '';

  String? queuedSendTooltip(BuildContext context, String inputText) => null;

  bool validateAttachmentsForSend(
    BuildContext context,
    String inputText, {
    required bool hasAttachments,
    required void Function(String message) setError,
  }) => true;

  Future<bool> send(
    String text, {
    required List<Map<String, dynamic>> attachments,
  });

  void stop(String? expectedSession);

  Future<void> openModelPicker(
    BuildContext context, {
    required bool Function() mounted,
    required void Function(String? error) onError,
  }) async {}

  Future<void> openReasoningPicker(
    BuildContext context, {
    required bool Function() mounted,
  }) async {}
}

/// Composer adapter for single-agent conversations managed by [AppController].
class SingleChatComposerAdapter extends ComposerAdapter {
  const SingleChatComposerAdapter(this.app);

  final AppController app;

  @override
  bool get isOrdinary => true;

  @override
  bool get supportsSlashCommands => true;

  @override
  bool get supportsReasoning => true;

  @override
  bool get supportsModelSelection => true;

  @override
  bool get supportsVoiceInput => true;

  @override
  Listenable? get listenable => app;

  @override
  ConversationDraft get draft => app.draft;

  @override
  bool get working => app.working;

  @override
  bool get connected => app.connected;

  @override
  bool get hasPendingInteraction => app.timeline.interaction != null;

  @override
  bool get canStop => connected && app.current?.canContinue != false;

  @override
  bool get canCompose => app.canSend || app.canQueue;

  @override
  bool canSubmit(String inputText) => app.canSubmit(inputText);

  @override
  bool get canChangeModel => app.canConfigure;

  @override
  bool get canConfigureReasoning =>
      app.canConfigure && !(app.agentMode == 'global' && app.sessionId != null);

  @override
  String? get stopOwner => app.sessionId;

  @override
  StudioApi? get api => app.api;

  @override
  String inputHint(BuildContext context) => context.tr("发消息，输入 / 使用命令");

  @override
  String modelLabel(BuildContext context) {
    final model = app.selectedModel;
    if (model?.native == true && model!.id.isEmpty) {
      return context.tr('Agent 默认模型');
    }
    return model == null || model.label.isEmpty
        ? context.tr('服务端默认模型')
        : model.label;
  }

  @override
  String? queuedSendTooltip(BuildContext context, String inputText) =>
      app.working && !app.isBridgeCommand(inputText)
      ? context.tr("加入队列")
      : null;

  @override
  bool validateAttachmentsForSend(
    BuildContext context,
    String inputText, {
    required bool hasAttachments,
    required void Function(String message) setError,
  }) {
    if (app.working && app.isBridgeCommand(inputText) && hasAttachments) {
      setError(context.tr("运行中发送命令不能携带附件，请先移除附件"));
      return false;
    }
    return true;
  }

  @override
  Future<bool> send(
    String text, {
    required List<Map<String, dynamic>> attachments,
  }) async => app.send(text, attachments: attachments);

  @override
  void stop(String? expectedSession) =>
      app.stop(expectedSession: expectedSession);

  @override
  Future<void> openModelPicker(
    BuildContext context, {
    required bool Function() mounted,
    required void Function(String? error) onError,
  }) async {
    final currentDraft = app.draft;
    if (app.agentMode == 'global') unawaited(app.refreshNativeModels());
    final selected = await showModalBottomSheet<ModelChoice>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      showDragHandle: true,
      builder: (context) => AnimatedBuilder(
        animation: app,
        builder: (context, _) {
          final current = app.selectedModel;
          final models = app.selectableModels;
          final missing =
              current != null &&
              !models.any((model) => model.key == current.key);
          final status = switch (app.nativeModelStatus) {
            NativeModelStatus.ready => '原生模型已更新',
            NativeModelStatus.empty => '没有原生模型，可使用 Agent 默认模型',
            NativeModelStatus.notInstalled => '服务端未安装此 Agent',
            NativeModelStatus.authRequired => 'Agent 原生账号需要登录',
            NativeModelStatus.unsupported => '服务端不支持原生模型发现',
            NativeModelStatus.timeout => '原生模型发现超时，请重试',
            NativeModelStatus.error => '原生模型发现失败，请重试',
            null => '使用 Agent 原生模型与默认配置',
          };
          return SizedBox(
            height: MediaQuery.sizeOf(context).height * .86,
            child: Column(
              children: [
                Wrap(
                  spacing: 8,
                  children: [
                    for (final mode in app.agentModes)
                      ChoiceChip(
                        key: ValueKey('agent-mode:$mode'),
                        label: Text(
                          context.tr(mode == 'global' ? '原生模式' : 'Provider 模式'),
                        ),
                        selected: app.agentMode == mode,
                        onSelected: app.canConfigure && app.sessionId == null
                            ? (_) => app.chooseAgentMode(mode)
                            : null,
                      ),
                  ],
                ),
                if (app.sessionId != null && app.agentModes.length > 1)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(context.tr('已有会话的模式不可修改，请新建会话选择另一模式。')),
                  ),
                if (!app.canConfigure)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(context.tr('请等待当前回复结束后修改模型')),
                  ),
                if (app.agentMode == 'global')
                  ListTile(
                    dense: true,
                    title: Text(
                      context.tr(
                        app.nativeModelsError != null ? '原生模型发现失败，请重试' : status,
                      ),
                    ),
                    trailing: app.nativeModelsLoading
                        ? const SizedBox(
                            width: 20,
                            height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : IconButton(
                            tooltip: context.tr('刷新原生模型'),
                            onPressed: app.refreshNativeModels,
                            icon: const Icon(Icons.refresh_rounded),
                          ),
                  ),
                if (missing)
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(
                      '${current.id} · ${context.tr('已保存，当前目录未重新验证')}',
                    ),
                  ),
                Expanded(
                  child: AbsorbPointer(
                    absorbing: !app.canConfigure,
                    child: ModelSheet(
                      models: [if (missing) current, ...models],
                      selected: current,
                    ),
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
    if (context.mounted &&
        mounted() &&
        identical(currentDraft, app.draft) &&
        selected != null) {
      var choice = selected;
      if (choice.canOverrideApiMode && choice.key == app.selectedModel?.key) {
        final protocol = await showDialog<String>(
          context: context,
          builder: (context) => SimpleDialog(
            title: Text(context.tr('选择 API 协议')),
            children: [
              for (final mode in const [
                'auto',
                'chat_completions',
                'codex_responses',
                'anthropic_messages',
                'bedrock_converse',
                'codex_app_server',
              ])
                SimpleDialogOption(
                  onPressed: () => Navigator.pop(context, mode),
                  child: Text(mode == 'auto' ? context.tr('使用服务端模型协议') : mode),
                ),
            ],
          ),
        );
        if (protocol == null ||
            !mounted() ||
            !identical(currentDraft, app.draft)) {
          return;
        }
        choice = choice.withApiMode(
          protocol == 'auto' ? selected.apiMode : protocol,
        );
      }
      await app.chooseModel(choice);
    }
  }

  @override
  Future<void> openReasoningPicker(
    BuildContext context, {
    required bool Function() mounted,
  }) async {
    final currentDraft = app.draft;
    final chosen = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      isScrollControlled: true,
      builder: (context) => SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Column(
          children: [
            Text(
              context.tr("思考深度"),
              style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w600),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Text(
                context.tr("实际效果取决于服务端引擎与模型支持；更深的思考可能更慢。"),
                style: const TextStyle(fontSize: 12),
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  for (final entry in app.availableReasoningEfforts.entries)
                    ListTile(
                      key: ValueKey('reasoning:${entry.key}'),
                      selected: app.reasoningEffort == entry.key,
                      title: Text(context.tr(entry.value)),
                      subtitle: entry.key.isEmpty
                          ? Text(context.tr("使用服务端 / 模型默认值"))
                          : null,
                      trailing: app.reasoningEffort == entry.key
                          ? const Icon(Icons.check_rounded)
                          : null,
                      onTap: () => Navigator.pop(context, entry.key),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
    if (chosen != null && mounted() && identical(currentDraft, app.draft)) {
      await app.chooseReasoningEffort(chosen);
    }
  }
}

/// Composer adapter for group chat rooms.
class GroupChatComposerAdapter extends ComposerAdapter {
  const GroupChatComposerAdapter(this.group, {this.app});

  final GroupChatController group;
  final AppController? app;

  @override
  bool get supportsVoiceInput => true;

  @override
  bool get showSpacerInToolbar => true;

  @override
  ConversationDraft get draft => group.draft;

  @override
  bool get working => group.working;

  @override
  bool get connected => group.connected;

  @override
  bool get hasPendingInteraction => group.timeline.interaction != null;

  @override
  bool get canStop => connected;

  @override
  bool get canCompose => group.canSend;

  @override
  bool canSubmit(String inputText) => group.canSend;

  @override
  String get groupRoomId => group.room.id;

  @override
  StudioApi? get api => app?.api;

  @override
  String inputHint(BuildContext context) => context.tr("发消息，输入 @ 选择 Agent");

  @override
  Future<bool> send(
    String text, {
    required List<Map<String, dynamic>> attachments,
  }) => group.send(text, attachments: attachments);

  @override
  void stop(String? expectedSession) {
    unawaited(group.stop());
  }
}

/// Composer adapter for autonomous BOT (Person) sessions.
class PersonChatComposerAdapter extends ComposerAdapter {
  const PersonChatComposerAdapter(this.person, {this.app});

  final PersonController person;
  final AppController? app;

  @override
  bool get supportsModelSelection => true;

  @override
  Listenable? get listenable => person;

  @override
  bool get valid => person.valid;

  @override
  ConversationDraft get draft => person.draft;

  @override
  bool get working => person.working;

  @override
  bool get connected => person.connected;

  @override
  bool get hasPendingInteraction =>
      person.live.interaction != null || person.interactions.isNotEmpty;

  @override
  bool get canStop => connected;

  @override
  bool get canCompose => person.canSend;

  @override
  bool canSubmit(String inputText) => person.canSend;

  @override
  bool get canChangeModel => person.canChangeModel;

  @override
  StudioApi? get api => person.api;

  @override
  String inputHint(BuildContext context) => context.tr("发送给当前 BOT");

  @override
  String modelLabel(BuildContext context) {
    final saved = text(asMap(person.snapshot?.settings['model'])['model']);
    return saved.isEmpty ? context.tr('模型与工作区沿用 BOT 配置') : saved;
  }

  @override
  Future<bool> send(
    String text, {
    required List<Map<String, dynamic>> attachments,
  }) async => person.send(text, attachments: attachments);

  @override
  void stop(String? expectedSession) => person.stop();

  @override
  Future<void> openModelPicker(
    BuildContext context, {
    required bool Function() mounted,
    required void Function(String? error) onError,
  }) async {
    final selection = await showPersonModelPicker(
      context,
      api: person.api,
      scopeChanges: Listenable.merge([person, ?app]),
      valid: () => person.valid,
      selected: PersonModelChoice.fromSelection(
        person.snapshot?.settings['model'],
      ),
      canSelect: () => person.canChangeModel,
    );
    if (!mounted() || !person.valid || selection == null) return;
    final saved = await person.changeModel(selection);
    if (!mounted() || !person.valid) return;
    onError(saved ? null : person.modelError);
    if (saved && context.mounted) {
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(context.tr('BOT 模型已更新'))));
    }
  }
}
