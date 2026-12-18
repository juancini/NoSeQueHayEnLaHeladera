import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../data/account_sync.dart';
import '../../data/server_sync.dart';
import '../providers/sync_providers.dart';
import '../server_messages.dart';
import 'sign_in_dialog.dart';
import 'sync_status_box.dart';

/// The account of whoever uses this phone, if they have one.
///
/// Most people don't need it, so it only shows to who is signed in, or when the
/// household is connected and someone may want it in their name.
class AccountSection extends ConsumerStatefulWidget {
  const AccountSection({
    required this.account,
    required this.householdId,
    super.key,
  });

  final AccountSync account;

  /// Null when this phone isn't in any.
  final String? householdId;

  @override
  ConsumerState<AccountSection> createState() => _AccountSectionState();
}

class _AccountSectionState extends ConsumerState<AccountSection> {
  bool _busy = false;

  /// Says [done] if it worked, or why not.
  Future<void> _do(Future<void> Function() action, String done) async {
    setState(() => _busy = true);
    final problem = await problemAsking(action);
    if (!mounted) return;
    setState(() => _busy = false);
    _say(problem ?? done);
  }

  void _say(String text) => ScaffoldMessenger.of(context)
      .showSnackBar(SnackBar(content: Text(text)));

  Future<void> _delete() async {
    // The warning has to name all the homes that will be deleted.
    setState(() => _busy = true);
    final isFresh = await widget.account.refresh();
    if (!mounted) return;
    setState(() => _busy = false);
    final AccountState(:isSignedIn, :homes, :hasVault) = widget.account.state;
    // The box already says why.
    if (!isSignedIn) return;
    if (!isFresh || homes == null) {
      _say(noConnectionMessage);
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar mi cuenta'),
        scrollable: true,
        content: Text(
          [
            if (homes.isEmpty)
              'Se borra tu email del servidor. No hay hogares a tu nombre, así '
                  'que no cambia nada más.'
            else ...[
              'Se borran del servidor tu email y estos hogares: '
                  '${homes.map((home) => home.name).join(', ')}.',
              'Dejan de sincronizarse automágicamente, para todos. Nadie '
                  'pierde sus listas: quedan en cada teléfono, y por wifi se '
                  'siguen sincronizando.',
            ],
            if (hasVault ?? false)
              'También se borran las listas privadas que guardaste. Siguen '
                  'solo en los teléfonos donde ya están.',
            'No se puede deshacer.',
          ].join('\n\n'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.of(context).pop(true),
            style: TextButton.styleFrom(
              foregroundColor: Theme.of(context).colorScheme.error,
            ),
            child: const Text('Eliminar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _do(widget.account.delete, 'Tu cuenta se eliminó.');
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(accountStateProvider).when(
          data: (state) => state,
          loading: () => widget.account.state,
          error: (_, __) => widget.account.state,
        );
    // What the server said the last time. Null when the household isn't there.
    final hasOwner = ref.watch(serverStateProvider).when(
          data: (state) => state.phase == ServerPhase.disconnected
              ? null
              : state.hasOwner,
          loading: () => null,
          error: (_, __) => null,
        );
    if (!state.isSignedIn && hasOwner == null && state.reason == null) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: CafePanel(
        icon: Icons.person,
        title: 'Mi cuenta',
        children: state.email == null
            ? _buildSignedOut(context, state, hasOwner: hasOwner)
            : _buildSignedIn(context, state, hasOwner: hasOwner),
      ),
    );
  }

  List<Widget> _buildSignedOut(
    BuildContext context,
    AccountState state, {
    required bool? hasOwner,
  }) =>
      [
        if (state.reason case final reason?) ...[
          SyncStatusBox(
            icon: Icons.error_outline,
            text: serverRefusalMessage(reason),
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(height: 12),
        ],
        if (hasOwner != null) ...[
          Text(
            hasOwner
                ? 'Este hogar ya está a nombre de alguien, así que no te hace '
                    'falta una cuenta. Si es la tuya, entrá para manejarlo.'
                : '¿Conectaste vos este hogar? Entrá y ponelo a tu nombre. Los '
                    'demás no necesitan una cuenta.',
          ),
          const SizedBox(height: 12),
        ],
        CafeButton(
          icon: Icons.mail_outline,
          label: 'Entrar con mi email',
          onPressed: () => askToSignIn(context, widget.account),
        ),
      ];

  List<Widget> _buildSignedIn(
    BuildContext context,
    AccountState state, {
    required bool? hasOwner,
  }) {
    final householdId = widget.householdId;
    final isMine = householdId == null ? null : state.owns(householdId);
    return [
      SyncStatusBox(
        icon: Icons.check_circle,
        text: state.email!,
        color: CafeColors.leaf,
      ),
      const SizedBox(height: 12),
      if (isMine ?? false) ...[
        const Text('Este hogar está a tu nombre.'),
        const SizedBox(height: 12),
      ] else if (isMine == false && (hasOwner ?? false)) ...[
        const Text('Este hogar está a nombre de otra cuenta.'),
        const SizedBox(height: 12),
      ] else if (isMine == false && hasOwner == false) ...[
        const Text('Este hogar todavía no está a nombre de nadie.'),
        const SizedBox(height: 8),
        CafeButton(
          icon: Icons.home_rounded,
          label: 'Ponerlo a mi nombre',
          color: CafeButtonColor.leaf,
          onPressed: _busy
              ? null
              : () => _do(
                    widget.account.linkHome,
                    'Listo, el hogar está a tu nombre.',
                  ),
        ),
        const SizedBox(height: 12),
      ],
      CafeButton(
        icon: Icons.logout,
        label: 'Cerrar sesión',
        onPressed: _busy
            ? null
            : () => _do(
                  widget.account.signOut,
                  'Cerraste tu sesión. Las listas siguen igual.',
                ),
      ),
      const SizedBox(height: 4),
      TextButton(
        onPressed: _busy ? null : _delete,
        style: TextButton.styleFrom(
          foregroundColor: Theme.of(context).colorScheme.error,
        ),
        child: const Text('Eliminar mi cuenta'),
      ),
    ];
  }
}
