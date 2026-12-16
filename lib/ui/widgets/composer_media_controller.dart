import 'dart:async';
import 'package:flutter/material.dart';
import '../../data/mobile_media.dart';
import '../../data/models.dart';
import '../../data/studio_api.dart';
import '../../l10n.dart';
import '../../state/conversation_state.dart';

/// Lifecycle states of composer media capture and upload operations.
enum ComposerPhase {
  idle,
  picking,
  preparingVoice,
  recording,
  transcribing,
  cancelingVoice,
  uploading,
}

/// Returns the localized status label for an active [ComposerPhase].
String composerPhaseLabel(BuildContext context, ComposerPhase phase) =>
    switch (phase) {
      ComposerPhase.idle => '',
      ComposerPhase.picking => context.tr("选择附件"),
      ComposerPhase.preparingVoice => context.tr("准备录音"),
      ComposerPhase.recording => context.tr("录音中"),
      ComposerPhase.transcribing => context.tr("识别中"),
      ComposerPhase.cancelingVoice => context.tr("取消中"),
      ComposerPhase.uploading => context.tr("上传中"),
    };

/// Coordinates attachment selection, voice recording/transcription, and uploads
/// independently of [ChatComposer] layout rendering.
class ComposerMediaController extends ChangeNotifier {
  ComposerMediaController({
    required this.media,
    bool Function()? isValidContext,
  }) : _isValidContext = isValidContext ?? _alwaysValid;

  static bool _alwaysValid() => true;

  final MediaAccess media;
  final bool Function() _isValidContext;

  ComposerPhase _phase = ComposerPhase.idle;
  String? _inlineError;
  double _uploadProgress = 0;
  double _level = 0;
  int _lastAudibleSecond = 0;
  int _seconds = 0;
  int _operation = 0;
  Timer? _timer;
  StreamSubscription<double>? _levels;
  Completer<void>? _cancel;
  bool _disposed = false;

  ComposerPhase get phase => _phase;
  bool get busy => _phase != ComposerPhase.idle;
  String? get inlineError => _inlineError;
  double get uploadProgress => _uploadProgress;
  double get level => _level;
  int get lastAudibleSecond => _lastAudibleSecond;
  int get seconds => _seconds;
  bool get supportsAudioLevels => media is AudioLevelSource;

  bool isValidOperation(int operation) =>
      !_disposed && operation == _operation && _isValidContext();

  void clearError() {
    if (_inlineError == null || _disposed) return;
    _inlineError = null;
    notifyListeners();
  }

  void setError(Object error) {
    if (_disposed || !_isValidContext()) return;
    _inlineError = '$error';
    notifyListeners();
  }

  /// Cancels any active media operation and cleans up native recording state.
  void abort() {
    final operation = ++_operation;
    _timer?.cancel();
    _timer = null;
    _levels?.cancel();
    _levels = null;
    if (_cancel?.isCompleted == false) _cancel!.complete();
    _cancel = null;
    final voice =
        _phase == ComposerPhase.recording ||
        _phase == ComposerPhase.transcribing ||
        _phase == ComposerPhase.preparingVoice ||
        _phase == ComposerPhase.cancelingVoice;
    if (!_disposed && _isValidContext()) {
      _phase = voice ? ComposerPhase.cancelingVoice : ComposerPhase.idle;
      notifyListeners();
    }
    if (voice) {
      unawaited(
        media.cancelRecording().catchError((Object _) {}).whenComplete(() {
          if (isValidOperation(operation)) {
            _phase = ComposerPhase.idle;
            notifyListeners();
          }
        }),
      );
    }
  }

  /// Picks image/file attachments and validates count and byte-size limits.
  Future<void> pickAttachments({
    required Future<bool?> Function() chooseSource,
    required ConversationDraft draft,
    required String attachmentLimitError,
  }) async {
    final operation = ++_operation;
    _phase = ComposerPhase.picking;
    notifyListeners();
    try {
      final images = await chooseSource();
      if (images == null || !isValidOperation(operation)) return;
      final selected = await media.pick(images: images);
      if (!isValidOperation(operation)) return;
      final combined = [...draft.files, ...selected];
      if (combined.length + draft.uploaded.length > LocalAttachment.maxCount ||
          combined.any(
            (f) => f.size <= 0 || f.size > LocalAttachment.maxBytes,
          ) ||
          combined.fold<int>(0, (n, f) => n + f.size) +
                  draft.uploaded.fold<int>(0, (n, f) => n + f.size) >
              LocalAttachment.maxTotalBytes) {
        throw StateError(attachmentLimitError);
      }
      draft.files.addAll(selected);
      notifyListeners();
    } catch (error) {
      if (isValidOperation(operation)) setError(error);
    } finally {
      if (isValidOperation(operation)) {
        _phase = ComposerPhase.idle;
        notifyListeners();
      }
    }
  }

  /// Verifies STT availability and starts timed microphone recording.
  Future<void> startVoice({
    required Future<void> Function() prepareCapability,
    required String? Function() getSttProvider,
    required String Function() getVoiceHint,
    required VoidCallback onMaxDurationReached,
  }) async {
    final operation = ++_operation;
    _phase = ComposerPhase.preparingVoice;
    notifyListeners();
    try {
      await prepareCapability();
      if (!isValidOperation(operation)) return;
      if (getSttProvider() == null) throw StateError(getVoiceHint());
      await media.startRecording();
      if (!isValidOperation(operation)) return;
      _phase = ComposerPhase.recording;
      _seconds = 0;
      _level = 0;
      _lastAudibleSecond = 0;
      _inlineError = null;
      notifyListeners();
      if (media is AudioLevelSource) {
        _levels = (media as AudioLevelSource).audioLevels.listen(
          (value) {
            if (!isValidOperation(operation) ||
                _phase != ComposerPhase.recording) {
              return;
            }
            _level = value;
            if (value > .2) _lastAudibleSecond = _seconds;
            notifyListeners();
          },
          onError: (Object _) {
            /* Recording remains usable without a meter. */
          },
        );
      }
      _timer = Timer.periodic(const Duration(seconds: 1), (_) {
        if (!isValidOperation(operation)) return;
        _seconds++;
        notifyListeners();
        if (_seconds >= 60) onMaxDurationReached();
      });
    } catch (error) {
      if (isValidOperation(operation)) {
        await media.cancelRecording().catchError((Object _) {});
        if (isValidOperation(operation)) {
          _phase = ComposerPhase.idle;
          _inlineError = '$error';
          notifyListeners();
        }
      }
    }
  }

  /// Stops active recording and appends transcribed speech via [applyText].
  Future<void> finishVoice({
    required StudioApi? client,
    required String? provider,
    required String transcriptionLengthError,
    required String Function() readText,
    required void Function(String value) applyText,
  }) async {
    if (_phase != ComposerPhase.recording) return;
    final operation = _operation;
    _timer?.cancel();
    _timer = null;
    _cancel = Completer<void>();
    _levels?.cancel();
    _levels = null;
    _phase = ComposerPhase.transcribing;
    notifyListeners();
    try {
      final path = await media.stopRecording();
      if (!isValidOperation(operation) ||
          path == null ||
          client == null ||
          provider == null) {
        return;
      }
      final result = await client.transcribe(
        path,
        provider,
        cancel: _cancel?.future,
      );
      if (!isValidOperation(operation)) return;
      final previous = readText();
      final value = previous.isEmpty ? result : '$previous\n$result';
      if (value.length > 64000) {
        throw StateError(transcriptionLengthError);
      }
      applyText(value);
    } catch (error) {
      if (isValidOperation(operation)) setError(error);
    } finally {
      // A canceled old operation must not delete a newer recording.
      if (isValidOperation(operation)) {
        await media.cancelRecording().catchError((Object _) {});
        if (isValidOperation(operation)) {
          _phase = ComposerPhase.idle;
          notifyListeners();
        }
      }
    }
  }

  /// Uploads pending local attachments (if any) and dispatches the message.
  Future<void> sendWithUploads({
    required ConversationDraft draft,
    required StudioApi? client,
    required String? groupRoomId,
    required String inputText,
    required String messageTooLongError,
    required String sendUnavailableError,
    required Future<bool> Function(
      String text,
      List<Map<String, dynamic>> attachments,
    )
    performSend,
    required VoidCallback onSent,
  }) async {
    if (busy) return;
    final operation = ++_operation;
    _inlineError = null;
    _uploadProgress = 0;
    if (inputText.length > 64000) {
      setError(messageTooLongError);
      return;
    }
    _cancel = Completer<void>();
    _phase = ComposerPhase.uploading;
    notifyListeners();
    try {
      final blocks = draft.files.isEmpty
          ? <Map<String, dynamic>>[]
          : await client!.uploadAttachments(
              List.of(draft.files),
              groupRoomId: groupRoomId,
              cancel: _cancel!.future,
              onProgress: (value) {
                if (isValidOperation(operation)) {
                  _uploadProgress = value;
                  notifyListeners();
                }
              },
            );
      if (!isValidOperation(operation)) return;
      draft.uploaded.addAll(MessageAttachment.parse(blocks));
      draft.files.clear();
      final attachments = draft.uploaded.map((f) => f.toBlock()).toList();
      final sent = await performSend(inputText, attachments);
      if (!isValidOperation(operation)) return;
      if (sent) {
        draft.files.clear();
        draft.uploaded.clear();
        onSent();
      } else {
        setError(sendUnavailableError);
      }
    } catch (error) {
      if (isValidOperation(operation)) setError(error);
    } finally {
      if (isValidOperation(operation)) {
        _phase = ComposerPhase.idle;
        notifyListeners();
      }
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _operation++;
    _timer?.cancel();
    _timer = null;
    if (_cancel?.isCompleted == false) _cancel!.complete();
    _cancel = null;
    _levels?.cancel();
    _levels = null;
    unawaited(media.dispose().catchError((Object _) {}));
    super.dispose();
  }
}
