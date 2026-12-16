import 'dart:async';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../data/mobile_media.dart';
import '../../data/models.dart';
import '../../l10n.dart';
import '../../state/app_controller.dart';
import '../../state/conversation_state.dart';
import '../../state/group_chat_controller.dart';
import '../../state/person_controller.dart';
import 'composer_adapter.dart';
import 'composer_context_info.dart';
import 'composer_media_controller.dart';
import 'reading_handle.dart';
import 'slash_command_picker.dart';

export 'composer_adapter.dart';
export 'composer_media_controller.dart'
    show ComposerPhase, ComposerMediaController;

typedef ComposerLayoutBuilder =
    Widget Function(Widget editor, Widget? readingHandle, Widget? stopButton);

/// Native pickers/recorder; no upload until Send (or Finish for speech).
class ChatComposer extends StatefulWidget {
  const ChatComposer({
    super.key,
    required this.controller,
    required this.input,
    this.focusNode,
    this.media,
    this.collapsed = false,
    this.onExpand,
    this.readingProgress = const AlwaysStoppedAnimation<double>(0),
    this.layoutBuilder,
    this.group,
    this.person,
    this.adapter,
  }) : assert(adapter != null || group == null || person == null);

  final AppController controller;
  final TextEditingController input;
  final FocusNode? focusNode;
  final MediaAccess? media;
  final bool collapsed;
  final VoidCallback? onExpand;
  final ValueListenable<double> readingProgress;
  final ComposerLayoutBuilder? layoutBuilder;
  final GroupChatController? group;
  final PersonController? person;
  final ComposerAdapter? adapter;

  @override
  State<ChatComposer> createState() => _ChatComposerState();
}

class _ChatComposerState extends State<ChatComposer>
    with WidgetsBindingObserver {
  late ComposerAdapter _adapter = _resolveAdapter();
  late final ComposerMediaController _media = ComposerMediaController(
    media: widget.media ?? NativeMediaAccess(),
    isValidContext: () => mounted && _adapter.valid,
  );
  late ConversationDraft _draft;
  List<LocalAttachment> get _attachments => _draft.files;
  List<MessageAttachment> get _remoteAttachments => _draft.uploaded;
  late FocusNode _focus = widget.focusNode ?? FocusNode();
  late bool _ownedFocus = widget.focusNode == null;
  Listenable? _adapterListenable;
  int _retryRevision = 0;

  AppController get c => widget.controller;
  ComposerPhase get _phase => _media.phase;
  bool get _busy => _media.busy;
  bool get _working => _adapter.working;
  bool get _hasPendingInteraction => _adapter.hasPendingInteraction;
  bool get _canStop => _adapter.canStop;
  bool get _canCompose => _adapter.canCompose;

  ComposerAdapter _resolveAdapter() {
    if (widget.adapter != null) return widget.adapter!;
    if (widget.person != null) {
      return PersonChatComposerAdapter(widget.person!, app: c);
    }
    if (widget.group != null) {
      return GroupChatComposerAdapter(widget.group!, app: c);
    }
    return SingleChatComposerAdapter(c);
  }

  void _bindAdapterListenable() {
    final next = _adapter.listenable;
    final listenable = next != null && !identical(next, c) ? next : null;
    if (identical(_adapterListenable, listenable)) return;
    _adapterListenable?.removeListener(_adapterChanged);
    _adapterListenable = listenable;
    _adapterListenable?.addListener(_adapterChanged);
  }

  @override
  void initState() {
    super.initState();
    _focus.addListener(_focusChanged);
    _media.addListener(_mediaChanged);
    _retryRevision = c.retryRevision;
    _draft = _adapter.draft;
    if (_draft.text.isNotEmpty) {
      widget.input.text = _draft.text;
    } else {
      _draft.text = widget.input.text;
    }
    widget.input.addListener(_saveDraft);
    c.addListener(_contextChanged);
    _bindAdapterListenable();
    WidgetsBinding.instance.addObserver(this);
  }

  void _mediaChanged() {
    if (mounted) setState(() {});
  }

  void _adapterChanged() {
    if (mounted) setState(() {});
  }

  void _focusChanged() {
    if (mounted) setState(() {});
  }

  void _saveDraft() => _draft.text = widget.input.text;

  void _contextChanged() {
    if (!_adapter.isOrdinary) return;
    if (!identical(_draft, _adapter.draft)) {
      _media.abort();
      _focus.unfocus();
      _draft = _adapter.draft;
      _retryRevision = c.retryRevision;
      _media.clearError();
      widget.input.value = TextEditingValue(
        text: _draft.text,
        selection: TextSelection.collapsed(offset: _draft.text.length),
      );
      if (mounted) setState(() {});
      return;
    }
    if (_retryRevision != c.retryRevision) {
      _retryRevision = c.retryRevision;
      if (_busy ||
          widget.input.text.isNotEmpty ||
          _attachments.isNotEmpty ||
          _remoteAttachments.isNotEmpty) {
        _media.setError(context.tr("请先完成当前操作或清空现有草稿，再恢复失败消息"));
        return;
      }
      widget.input.text = c.retryInput ?? '';
      widget.input.selection = TextSelection.collapsed(
        offset: widget.input.text.length,
      );
      _remoteAttachments
        ..clear()
        ..addAll(MessageAttachment.parse(c.retryAttachments));
      _media.clearError();
      widget.onExpand?.call();
      _focus.requestFocus();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // Permission prompts/pickers can be inactive; cancel active recording on background.
    if (state == AppLifecycleState.paused &&
        (_phase == ComposerPhase.recording ||
            _phase == ComposerPhase.preparingVoice)) {
      _media.abort();
    }
  }

  @override
  void didUpdateWidget(covariant ChatComposer oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(oldWidget.adapter, widget.adapter) ||
        !identical(oldWidget.group, widget.group) ||
        !identical(oldWidget.person, widget.person) ||
        !identical(oldWidget.controller, widget.controller)) {
      _adapter = _resolveAdapter();
      _bindAdapterListenable();
      if (!identical(_draft, _adapter.draft)) {
        _draft = _adapter.draft;
      }
    }
    if (oldWidget.focusNode != widget.focusNode) {
      _focus.removeListener(_focusChanged);
      if (_ownedFocus) _focus.dispose();
      _ownedFocus = widget.focusNode == null;
      _focus = widget.focusNode ?? FocusNode();
      _focus.addListener(_focusChanged);
    }
  }

  @override
  void dispose() {
    c.removeListener(_contextChanged);
    _adapterListenable?.removeListener(_adapterChanged);
    _media.removeListener(_mediaChanged);
    widget.input.removeListener(_saveDraft);
    _focus.removeListener(_focusChanged);
    if (_ownedFocus) _focus.dispose();
    WidgetsBinding.instance.removeObserver(this);
    _media.dispose();
    super.dispose();
  }

  Future<void> _models() => _adapter.openModelPicker(
    context,
    mounted: () => mounted,
    onError: (error) {
      if (error == null) {
        _media.clearError();
      } else {
        _media.setError(error);
      }
    },
  );

  Future<void> _reasoning() =>
      _adapter.openReasoningPicker(context, mounted: () => mounted);

  Future<void> _pick() => _media.pickAttachments(
    draft: _draft,
    attachmentLimitError: context.tr("最多 5 个非空附件，单个不超过 20 MB，总计不超过 40 MB"),
    chooseSource: () => showModalBottomSheet<bool>(
      context: context,
      showDragHandle: true,
      useSafeArea: true,
      builder: (context) => Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              title: Text(context.tr("添加附件")),
              subtitle: Text(context.tr("最多 5 个；单个 20 MB，总计 40 MB。发送时上传。")),
            ),
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: Text(context.tr("图片")),
              onTap: () => Navigator.pop(context, true),
            ),
            ListTile(
              leading: const Icon(Icons.attach_file_rounded),
              title: Text(context.tr("文件")),
              onTap: () => Navigator.pop(context, false),
            ),
          ],
        ),
      ),
    ),
  );

  Future<void> _voice() => _media.startVoice(
    prepareCapability: () => c.refreshCapabilities(includeAgents: false),
    getSttProvider: () => c.sttProvider,
    getVoiceHint: () => c.voiceHint,
    onMaxDurationReached: () => unawaited(_finishVoice()),
  );

  Future<void> _finishVoice() => _media.finishVoice(
    client: c.api,
    provider: c.sttProvider,
    transcriptionLengthError: context.tr("识别后文字超出输入上限，请缩短草稿"),
    readText: () => widget.input.text,
    applyText: (value) {
      widget.input.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
    },
  );

  Future<void> _send() async {
    final input = widget.input.text;
    if (_busy || !_adapter.canSubmit(input)) return;
    final allowed = _adapter.validateAttachmentsForSend(
      context,
      input,
      hasAttachments: _attachments.isNotEmpty || _remoteAttachments.isNotEmpty,
      setError: _media.setError,
    );
    if (!allowed) return;
    await _media.sendWithUploads(
      draft: _draft,
      client: _adapter.api ?? c.api,
      groupRoomId: _adapter.groupRoomId,
      inputText: input,
      messageTooLongError: context.tr("消息不能超过 64000 字符"),
      sendUnavailableError: context.tr("当前无法发送，草稿已保留。请恢复连接后重试。"),
      performSend: (text, attachments) =>
          _adapter.send(text, attachments: attachments),
      onSent: () {
        widget.input.clear();
        HapticFeedback.lightImpact();
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final owner = _adapter.stopOwner;
    final folded =
        widget.collapsed &&
        !_busy &&
        !_focus.hasFocus &&
        _attachments.isEmpty &&
        _remoteAttachments.isEmpty &&
        !_hasPendingInteraction;
    final editorBody = Visibility(
      visible: !folded,
      maintainState: true,
      child: _expanded(context),
    );
    final editor = MediaQuery.of(context).disableAnimations
        ? editorBody
        : AnimatedSize(
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOutCubic,
            alignment: Alignment.bottomCenter,
            // Keep the editor subtree mounted, but consume zero height when folded.
            child: editorBody,
          );
    final handle = folded
        ? ValueListenableBuilder(
            key: const Key('collapsed-composer'),
            valueListenable: widget.input,
            builder: (context, value, _) => ReadingHandle(
              progress: widget.readingProgress,
              onExpand: widget.onExpand,
              hasDraft: value.text.isNotEmpty,
            ),
          )
        : null;
    final stop = folded && _working
        ? IconButton.filledTonal(
            key: const Key('collapsed-stop-button'),
            tooltip: context.tr("停止生成"),
            onPressed: _canStop ? () => _adapter.stop(owner) : null,
            icon: const Icon(Icons.stop_rounded, size: 21),
          )
        : null;
    if (widget.layoutBuilder != null) {
      return widget.layoutBuilder!(editor, handle, stop);
    }
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        editor,
        if (handle != null)
          Row(
            children: [
              Expanded(child: Center(child: handle)),
              ?stop,
            ],
          ),
      ],
    );
  }

  Widget _expanded(BuildContext context) {
    final owner = _adapter.stopOwner;
    final colors = Theme.of(context).colorScheme;
    final inlineError = _media.inlineError;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 8),
      child: SlashCommandPicker(
        controller: c,
        input: widget.input,
        focus: _focus,
        enabled: !_busy && _adapter.supportsSlashCommands,
        child: DecoratedBox(
          key: const Key('composer-surface'),
          decoration: BoxDecoration(
            color: colors.surfaceContainerLow,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: colors.outlineVariant),
          ),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 8, 4),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (inlineError != null)
                  Row(
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(8),
                          child: Text(
                            context.l10n.format("{0} · 草稿已保留", {
                              '0': context.tr(inlineError),
                            }),
                            style: TextStyle(fontSize: 12, color: colors.error),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: context.tr("关闭输入提示"),
                        onPressed: _media.clearError,
                        icon: const Icon(Icons.close, size: 16),
                      ),
                    ],
                  ),
                if (_remoteAttachments.isNotEmpty)
                  Wrap(
                    children: [
                      for (final file in _remoteAttachments)
                        InputChip(
                          label: Text(file.name),
                          onDeleted: _busy
                              ? null
                              : () => setState(
                                  () => _remoteAttachments.remove(file),
                                ),
                        ),
                    ],
                  ),
                if (_attachments.isNotEmpty)
                  SizedBox(
                    height: 70,
                    child: ListView.separated(
                      scrollDirection: Axis.horizontal,
                      itemCount: _attachments.length,
                      separatorBuilder: (_, _) => const SizedBox(width: 6),
                      itemBuilder: (context, index) {
                        final file = _attachments[index];
                        return InputChip(
                          avatar: file.isImage
                              ? ClipRRect(
                                  borderRadius: BorderRadius.circular(4),
                                  child: Image.file(
                                    File(file.path),
                                    width: 32,
                                    height: 32,
                                    cacheWidth: 128,
                                    fit: BoxFit.cover,
                                    errorBuilder: (_, _, _) =>
                                        const Icon(Icons.image_outlined),
                                  ),
                                )
                              : const Icon(
                                  Icons.insert_drive_file_outlined,
                                  size: 20,
                                ),
                          label: SizedBox(
                            width: 112,
                            child: Text(
                              file.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          onPressed: file.isImage
                              ? () => showDialog<void>(
                                  context: context,
                                  builder: (context) => Dialog(
                                    child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Flexible(
                                          child: InteractiveViewer(
                                            child: Image.file(
                                              File(file.path),
                                              cacheWidth: 1600,
                                              errorBuilder: (_, _, _) =>
                                                  Padding(
                                                    padding:
                                                        const EdgeInsets.all(
                                                          24,
                                                        ),
                                                    child: Text(
                                                      context.tr("此图片格式暂不支持预览"),
                                                    ),
                                                  ),
                                            ),
                                          ),
                                        ),
                                        TextButton(
                                          onPressed: () =>
                                              Navigator.pop(context),
                                          child: Text(context.tr("关闭预览")),
                                        ),
                                      ],
                                    ),
                                  ),
                                )
                              : null,
                          onDeleted: _busy
                              ? null
                              : () => setState(
                                  () => _attachments.removeAt(index),
                                ),
                          deleteButtonTooltipMessage: context.l10n.format(
                            "移除 {0}",
                            {'0': file.name},
                          ),
                        );
                      },
                    ),
                  ),
                if (_phase == ComposerPhase.recording &&
                    _media.supportsAudioLevels)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                      children: [
                        LinearProgressIndicator(
                          key: const Key('voice-level'),
                          value: _media.level,
                          minHeight: 3,
                          borderRadius: BorderRadius.circular(3),
                        ),
                        if (_media.seconds - _media.lastAudibleSecond >= 5)
                          Text(
                            context.tr("暂未检测到声音，请靠近麦克风或检查权限"),
                            style: const TextStyle(fontSize: 11),
                          ),
                      ],
                    ),
                  ),
                if (_phase == ComposerPhase.uploading &&
                    _attachments.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(
                      children: [
                        LinearProgressIndicator(
                          key: const Key('upload-progress'),
                          value: _media.uploadProgress,
                          minHeight: 2,
                        ),
                        Text(
                          _media.uploadProgress >= 1
                              ? context.tr("上传数据已发送 · 等待服务器保存")
                              : context.l10n.format("上传 {0}%", {
                                  '0': (100 * _media.uploadProgress).floor(),
                                }),
                          style: const TextStyle(fontSize: 11),
                        ),
                      ],
                    ),
                  ),
                if (_busy)
                  Row(
                    children: [
                      if (_phase != ComposerPhase.recording &&
                          _phase != ComposerPhase.picking)
                        const SizedBox(
                          width: 12,
                          height: 12,
                          child: CircularProgressIndicator(strokeWidth: 1.5),
                        ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _phase == ComposerPhase.recording
                              ? context.l10n.format("录音 {0} / 60 秒 · 完成后可编辑", {
                                  '0': _media.seconds,
                                })
                              : composerPhaseLabel(context, _phase),
                          style: TextStyle(
                            fontSize: 12,
                            color: colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                      if (_phase == ComposerPhase.recording)
                        TextButton(
                          onPressed: _finishVoice,
                          child: Text(context.tr("完成")),
                        ),
                      IconButton(
                        tooltip: context.tr("取消当前操作"),
                        onPressed: _media.abort,
                        icon: const Icon(Icons.close_rounded, size: 18),
                      ),
                    ],
                  ),
                if (_adapter.isOrdinary)
                  ComposerContextInfo(controller: c, input: widget.input),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: TextField(
                    key: const Key('message-input'),
                    focusNode: _focus,
                    controller: widget.input,
                    readOnly: _busy,
                    minLines: 1,
                    maxLines: 5,
                    maxLength: 64000,
                    textCapitalization: TextCapitalization.sentences,
                    keyboardType: TextInputType.multiline,
                    decoration: InputDecoration(
                      hintText: _adapter.inputHint(context),
                      counterText: '',
                      filled: false,
                      contentPadding: const EdgeInsets.symmetric(vertical: 8),
                      border: InputBorder.none,
                      enabledBorder: InputBorder.none,
                      focusedBorder: InputBorder.none,
                    ),
                    style: const TextStyle(fontSize: 16, height: 1.4),
                    onTapOutside: (_) =>
                        FocusManager.instance.primaryFocus?.unfocus(),
                  ),
                ),
                Row(
                  key: const Key('composer-toolbar'),
                  children: [
                    SizedBox(
                      width: 44,
                      child: IconButton(
                        key: const Key('attachment-button'),
                        tooltip: context.tr("添加文件或图片"),
                        onPressed: !_busy && _canCompose ? _pick : null,
                        icon: const Icon(Icons.add_rounded, size: 22),
                      ),
                    ),
                    if (_adapter.supportsModelSelection)
                      Expanded(
                        child: Tooltip(
                          message: context.l10n.format("选择模型 · {0}", {
                            '0': _adapter.modelLabel(context),
                          }),
                          child: TextButton(
                            key: const Key('model-button'),
                            onPressed: !_busy && _adapter.canChangeModel
                                ? _models
                                : null,
                            style: TextButton.styleFrom(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              minimumSize: const Size(0, 44),
                            ),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    _adapter.modelLabel(context),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(fontSize: 12),
                                  ),
                                ),
                                const Icon(Icons.expand_more_rounded, size: 16),
                              ],
                            ),
                          ),
                        ),
                      ),
                    if (_adapter.supportsReasoning)
                      Flexible(
                        flex: 0,
                        child: Tooltip(
                          message: context.l10n.format("思考深度 · {0}", {
                            '0': context.tr(
                              reasoningEffortLabels[c.reasoningEffort] ?? "默认",
                            ),
                          }),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 112),
                            child: TextButton(
                              key: const Key('reasoning-button'),
                              onPressed:
                                  !_busy && _adapter.canConfigureReasoning
                                  ? _reasoning
                                  : null,
                              style: TextButton.styleFrom(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                ),
                                minimumSize: const Size(0, 44),
                              ),
                              child: Text(
                                context.l10n.format("思考 · {0}", {
                                  '0': context.tr(
                                    reasoningEffortLabels[c.reasoningEffort] ??
                                        "默认",
                                  ),
                                }),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 11),
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_adapter.supportsVoiceInput)
                      SizedBox(
                        width: 44,
                        child: IconButton(
                          key: const Key('voice-button'),
                          tooltip: c.sttProvider == null
                              ? context.tr("配置语音输入")
                              : context.tr("语音输入"),
                          onPressed: !_busy && _canCompose ? _voice : null,
                          icon: Icon(
                            Icons.mic_none_rounded,
                            size: 22,
                            color: c.sttProvider == null
                                ? colors.onSurfaceVariant
                                : colors.primary,
                          ),
                        ),
                      ),
                    if (_adapter.showSpacerInToolbar) const Spacer(),
                    ValueListenableBuilder(
                      valueListenable: widget.input,
                      builder: (context, value, _) =>
                          _working && value.text.trim().isNotEmpty
                          ? SizedBox(
                              width: 40,
                              child: IconButton(
                                tooltip: context.tr("停止生成"),
                                onPressed: _canStop
                                    ? () => _adapter.stop(owner)
                                    : null,
                                icon: const Icon(Icons.stop_rounded),
                              ),
                            )
                          : const SizedBox.shrink(),
                    ),
                    ValueListenableBuilder(
                      valueListenable: widget.input,
                      builder: (context, value, _) {
                        final stopMode =
                            _working &&
                            value.text.trim().isEmpty &&
                            _attachments.isEmpty &&
                            _remoteAttachments.isEmpty;
                        return IconButton.filled(
                          key: Key(stopMode ? 'stop-button' : 'send-button'),
                          tooltip: stopMode
                              ? context.tr("停止生成")
                              : _adapter.queuedSendTooltip(
                                      context,
                                      value.text,
                                    ) ??
                                    context.tr("发送消息"),
                          onPressed: stopMode
                              ? (_canStop ? () => _adapter.stop(owner) : null)
                              : (!_busy &&
                                        _adapter.canSubmit(value.text) &&
                                        (value.text.trim().isNotEmpty ||
                                            _attachments.isNotEmpty ||
                                            _remoteAttachments.isNotEmpty)
                                    ? _send
                                    : null),
                          icon: Icon(
                            stopMode
                                ? Icons.stop_rounded
                                : Icons.arrow_upward_rounded,
                            size: 23,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
