import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../data/account_sync.dart';
import '../server_messages.dart';

/// Asks for an email and then for the code sent to it. Returns whether it signed
/// in.
Future<bool> askToSignIn(BuildContext context, AccountSync account) async =>
    await showDialog<bool>(
      context: context,
      // Going to read the email and coming back must not lose it by accident.
      barrierDismissible: false,
      builder: (_) => _SignInDialog(account: account),
    ) ??
    false;

class _SignInDialog extends StatefulWidget {
  const _SignInDialog({required this.account});

  final AccountSync account;

  @override
  State<_SignInDialog> createState() => _SignInDialogState();
}

/// The fields use `onEditingComplete` because with `onSubmitted`, Enter takes the
/// cursor away, and when something isn't right it has to be typed again.
class _SignInDialogState extends State<_SignInDialog> {
  final _emailController = TextEditingController();
  final _codeController = TextEditingController();

  /// Where the code went, or null while it wasn't asked for.
  String? _sentTo;
  bool _busy = false;
  String? _problem;
  String? _notice;

  @override
  void dispose() {
    _emailController.dispose();
    _codeController.dispose();
    super.dispose();
  }

  /// Returns whether it worked. If not, it says why.
  Future<bool> _ask(Future<void> Function() action) async {
    setState(() {
      _busy = true;
      _problem = null;
      _notice = null;
    });
    final problem = await problemAsking(action);
    if (!mounted) return false;
    setState(() {
      _busy = false;
      _problem = problem;
    });
    return problem == null;
  }

  Future<void> _sendCode(String email) async {
    if (email.isEmpty || _busy) return;
    final isAnother = _sentTo != null;
    var isRecent = false;
    final sent = await _ask(() async {
      try {
        await widget.account.requestCode(email);
      } on ServerRefusal catch (refusal) {
        // The one from before still works, so it can be typed.
        if (refusal.reason != 'code_wait' || isAnother) rethrow;
        isRecent = true;
      }
    });
    if (!sent) return;
    setState(() {
      _sentTo = email;
      if (isRecent) _notice = serverRefusalMessage('code_wait');
      if (isAnother) {
        _codeController.clear();
        _notice = 'Te mandamos otro. El anterior ya no sirve.';
      }
    });
  }

  Future<void> _signIn(String email) async {
    final code = _codeController.text.trim();
    if (code.isEmpty || _busy) return;
    final signedIn =
        await _ask(() => widget.account.signIn(email: email, code: code));
    if (signedIn && mounted) Navigator.of(context).pop(true);
  }

  void _changeEmail() => setState(() {
        _sentTo = null;
        _problem = null;
        _notice = null;
        _codeController.clear();
      });

  @override
  Widget build(BuildContext context) {
    final sentTo = _sentTo;
    return AlertDialog(
      title: Text(sentTo == null ? 'Tu cuenta' : 'Revisá tu email'),
      scrollable: true,
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: sentTo == null ? _buildEmail() : _buildCode(sentTo),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _busy
              ? null
              : () => sentTo == null
                  ? _sendCode(_emailController.text.trim())
                  : _signIn(sentTo),
          child: Text(
            switch ((sentTo, _busy)) {
              (null, true) => 'Mandando…',
              (null, false) => 'Mandar código',
              (_, true) => 'Un momento…',
              (_, false) => 'Entrar',
            },
          ),
        ),
      ],
    );
  }

  List<Widget> _buildEmail() => [
        const Text(
          'Te mandamos un código por email para entrar, sin contraseñas. La '
          'primera vez se crea la cuenta.',
        ),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('email'),
          controller: _emailController,
          autofocus: true,
          readOnly: _busy,
          autocorrect: false,
          keyboardType: TextInputType.emailAddress,
          autofillHints: const [AutofillHints.email],
          onChanged: _typed,
          onEditingComplete: () => _sendCode(_emailController.text.trim()),
          decoration: _decoration('Tu email'),
        ),
      ];

  List<Widget> _buildCode(String email) => [
        Text(_notice ?? 'Mandamos un código a $email. Sirve por 10 minutos.'),
        const SizedBox(height: 12),
        TextField(
          key: const ValueKey('code'),
          controller: _codeController,
          autofocus: true,
          readOnly: _busy,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          // Copying it from the email may bring spaces.
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(6),
          ],
          onChanged: _typed,
          onEditingComplete: () => _signIn(email),
          decoration: _decoration('Código de 6 números'),
        ),
        const SizedBox(height: 8),
        Wrap(
          children: [
            TextButton(
              onPressed: _busy ? null : () => _sendCode(email),
              child: const Text('Mandar otro'),
            ),
            TextButton(
              onPressed: _busy ? null : _changeEmail,
              child: const Text('Cambiar email'),
            ),
          ],
        ),
      ];

  void _typed(String _) {
    if (_problem != null) setState(() => _problem = null);
  }

  InputDecoration _decoration(String label) => InputDecoration(
        labelText: label,
        errorText: _problem,
        errorMaxLines: 6,
      );
}
