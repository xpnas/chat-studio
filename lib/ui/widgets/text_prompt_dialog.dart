import 'package:flutter/material.dart';
import '../../l10n.dart';

/// A modal text-input dialog that owns its [TextEditingController] lifecycle
/// and disposes it only after the dialog widget unmounts post-transition.
class TextPromptDialog extends StatefulWidget {
  const TextPromptDialog({
    super.key,
    required this.title,
    required this.labelText,
    this.initialValue = '',
    this.maxLength,
    this.confirmLabel,
    this.cancelLabel,
  });

  final String title;
  final String labelText;
  final String initialValue;
  final int? maxLength;
  final String? confirmLabel;
  final String? cancelLabel;

  @override
  State<TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<TextPromptDialog> {
  late final TextEditingController _controller = TextEditingController(
    text: widget.initialValue,
  );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() => Navigator.pop(context, _controller.text);

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: TextField(
      controller: _controller,
      autofocus: true,
      maxLength: widget.maxLength,
      textInputAction: TextInputAction.done,
      onSubmitted: (_) => _submit(),
      decoration: InputDecoration(labelText: widget.labelText),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(widget.cancelLabel ?? context.tr('取消')),
      ),
      FilledButton(
        onPressed: _submit,
        child: Text(widget.confirmLabel ?? context.tr('保存')),
      ),
    ],
  );
}

Future<String?> showTextPromptDialog(
  BuildContext context, {
  required String title,
  required String labelText,
  String initialValue = '',
  int? maxLength,
  String? confirmLabel,
  String? cancelLabel,
}) => showDialog<String>(
  context: context,
  builder: (_) => TextPromptDialog(
    title: title,
    labelText: labelText,
    initialValue: initialValue,
    maxLength: maxLength,
    confirmLabel: confirmLabel,
    cancelLabel: cancelLabel,
  ),
);
