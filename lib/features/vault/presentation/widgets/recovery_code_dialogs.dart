import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/vault_sync.dart';
import '../vault_messages.dart';

/// The letters of the app look handwritten, and some are hard to tell apart.
const _codeStyle = TextStyle(
  fontFamily: 'monospace',
  fontWeight: FontWeight.w600,
);

/// Shows the recovery code, to keep it somewhere else.
Future<void> showRecoveryCode(
  BuildContext context,
  String code, {
  required bool isNew,
}) =>
    showDialog<void>(
      context: context,
      // The first time, closing it by accident would be closing it unread.
      barrierDismissible: !isNew,
      builder: (_) => _RecoveryCodeDialog(code: code, isNew: isNew),
    );

class _RecoveryCodeDialog extends StatefulWidget {
  const _RecoveryCodeDialog({required this.code, required this.isNew});

  final String code;
  final bool isNew;

  @override
  State<_RecoveryCodeDialog> createState() => _RecoveryCodeDialogState();
}

class _RecoveryCodeDialogState extends State<_RecoveryCodeDialog> {
  bool _copied = false;

  Future<void> _copy() async {
    await Clipboard.setData(ClipboardData(text: widget.code));
    if (mounted) setState(() => _copied = true);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.isNew ? 'Guardá este código' : 'Tu código'),
        scrollable: true,
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SelectableText(
              widget.code,
              textAlign: TextAlign.center,
              style: _codeStyle.copyWith(fontSize: 20, height: 1.6),
            ),
            const SizedBox(height: 12),
            const Text(
              'Con él recuperás tus listas privadas en otro teléfono. Anotalo o '
              'guardalo en un lugar que no sea este teléfono.\n\n'
              'Solo lo tenés vos: si lo perdés, nosotros no podemos abrirlas.',
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _copy,
            child: Text(_copied ? 'Copiado' : 'Copiar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: Text(widget.isNew ? 'Ya lo guardé' : 'Listo'),
          ),
        ],
      );
}

/// Asks for the recovery code. Returns whether the lists came back.
Future<bool> askForRecoveryCode(BuildContext context, VaultSync vault) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (_) => _UnlockDialog(vault: vault),
    ) ??
    false;

class _UnlockDialog extends StatefulWidget {
  const _UnlockDialog({required this.vault});

  final VaultSync vault;

  @override
  State<_UnlockDialog> createState() => _UnlockDialogState();
}

class _UnlockDialogState extends State<_UnlockDialog> {
  final _controller = TextEditingController();
  bool _busy = false;
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _unlock() async {
    final code = _controller.text.trim();
    if (code.isEmpty || _busy) return;
    setState(() {
      _busy = true;
      _problem = null;
    });
    final problem = await problemWithVault(() => widget.vault.unlock(code));
    if (!mounted) return;
    if (problem == null) {
      Navigator.of(context).pop(true);
      return;
    }
    setState(() {
      _busy = false;
      _problem = problem;
    });
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Recuperar mis listas'),
        scrollable: true,
        content: TextField(
          controller: _controller,
          autofocus: true,
          readOnly: _busy,
          autocorrect: false,
          enableSuggestions: false,
          minLines: 1,
          maxLines: 3,
          style: _codeStyle,
          textCapitalization: TextCapitalization.characters,
          textInputAction: TextInputAction.done,
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          // Not `onSubmitted`, which takes the cursor away.
          onEditingComplete: _unlock,
          decoration: InputDecoration(
            labelText: 'Código de recuperación',
            helperText: 'Está en Mis listas privadas, en un teléfono donde las '
                'tengas, o donde lo hayas guardado.',
            helperMaxLines: 4,
            errorText: _problem,
            errorMaxLines: 6,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _busy ? null : _unlock,
            child: Text(_busy ? 'Un momento…' : 'Recuperar'),
          ),
        ],
      );
}
