import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../sync/presentation/providers/sync_providers.dart';
import '../../domain/entities/household_invite.dart';

/// What to say about something that isn't an invite, and where to get one.
const notAnInviteMessage = 'Eso no es una invitación. En un teléfono que ya '
    'esté en el hogar, tocá Invitar a alguien y después Copiar.';

/// Asks for an invite copied on another phone. Only returns it if it is one.
Future<String?> askForPastedInvite(BuildContext context) => showDialog<String>(
      context: context,
      builder: (_) => const _PasteInviteDialog(),
    );

class _PasteInviteDialog extends ConsumerStatefulWidget {
  const _PasteInviteDialog();

  @override
  ConsumerState<_PasteInviteDialog> createState() => _PasteInviteDialogState();
}

class _PasteInviteDialogState extends ConsumerState<_PasteInviteDialog> {
  final _controller = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// Stays open when it isn't an invite, to try again.
  void _continue() {
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    if (HouseholdInvite.isInvite(text)) {
      Navigator.of(context).pop(text);
      return;
    }
    // The setup code is the other thing someone may have at hand.
    final hasServer = ref.read(serverSyncProvider) != null;
    setState(
      () => _problem = hasServer
          ? '$notAnInviteMessage\n\nEl código de activación va en ese teléfono, '
              'en Conectar este hogar.'
          : notAnInviteMessage,
    );
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Pegar invitación'),
        scrollable: true,
        content: TextField(
          controller: _controller,
          autofocus: true,
          minLines: 2,
          maxLines: 4,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.multiline,
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          decoration: InputDecoration(
            labelText: 'Invitación',
            helperText: 'La que copiaste en el otro teléfono.',
            helperMaxLines: 2,
            errorText: _problem,
            errorMaxLines: 12,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _continue,
            child: const Text('Continuar'),
          ),
        ],
      );
}
