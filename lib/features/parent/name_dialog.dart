import 'package:flutter/material.dart';

/// Asks for a phone's name. Returns the trimmed name, or null if cancelled.
///
/// The text field's controller belongs to the dialog itself, so it's only thrown away after the dialog has
/// finished closing (disposing it right after showDialog returns breaks the closing animation).
Future<String?> showNameDialog(BuildContext context, {required String title, required String initial, bool canCancel = true}) =>
    showDialog<String>(
      context: context,
      barrierDismissible: canCancel,
      builder: (_) => _NameDialog(title: title, initial: initial, canCancel: canCancel),
    );

class _NameDialog extends StatefulWidget {
  final String title;
  final String initial;
  final bool canCancel;
  const _NameDialog({required this.title, required this.initial, required this.canCancel});

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  late final _name = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  void _save() => Navigator.pop(context, _name.text.trim());

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: TextField(
        controller: _name,
        autofocus: true,
        maxLength: 30,
        textCapitalization: TextCapitalization.sentences,
        decoration: const InputDecoration(hintText: "e.g. Ali's phone"),
        onSubmitted: (_) => _save(),
      ),
      actions: [
        if (widget.canCancel) TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
        FilledButton(onPressed: _save, child: const Text('Save')),
      ],
    );
  }
}
