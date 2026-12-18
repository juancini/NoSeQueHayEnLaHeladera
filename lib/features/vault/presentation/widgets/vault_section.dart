import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../../sync/data/account_sync.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../../sync/presentation/widgets/sync_status_box.dart';
import '../../data/vault_sync.dart';
import '../providers/vault_providers.dart';
import '../vault_messages.dart';
import 'recovery_code_dialogs.dart';

/// Saves the private lists in the account, and brings them back.
///
/// It only shows to who can use it: someone signed in who has a home in their
/// name, or private lists in their account.
class VaultSection extends ConsumerStatefulWidget {
  const VaultSection({required this.vault, super.key});

  final VaultSync vault;

  @override
  ConsumerState<VaultSection> createState() => _VaultSectionState();
}

class _VaultSectionState extends ConsumerState<VaultSection> {
  bool _busy = false;

  /// Returns whether it worked. If not, it says why.
  Future<bool> _do(Future<void> Function() action) async {
    setState(() => _busy = true);
    final problem = await problemWithVault(action);
    if (!mounted) return false;
    setState(() => _busy = false);
    if (problem != null) _say(problem);
    return problem == null;
  }

  void _say(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));

  Future<void> _turnOn({bool replace = false}) async {
    if (!await _do(() => widget.vault.turnOn(replace: replace))) return;
    await _showCode(isNew: true);
  }

  Future<void> _showCode({bool isNew = false}) async {
    final code = await widget.vault.recoveryCode;
    if (code == null || !mounted) return;
    await showRecoveryCode(context, code, isNew: isNew);
  }

  Future<void> _unlock() async {
    if (!await askForRecoveryCode(context, widget.vault) || !mounted) return;
    // If it got cut off halfway, the box says so.
    if (widget.vault.state.phase == VaultPhase.saved) {
      _say('Tus listas privadas ya están en este teléfono.');
    }
  }

  Future<void> _startOver() async {
    final count = await widget.vault.countLists();
    if (!mounted) return;
    final here = switch (count) {
      0 => 'En este teléfono no hay ninguna, así que empezarías de cero.',
      1 => 'En su lugar se guarda la que hay en este teléfono.',
      _ => 'En su lugar se guardan las $count que hay en este teléfono.',
    };
    final confirmed = await _confirm(
      title: 'No tengo el código',
      text: 'Sin él nadie puede abrir las listas guardadas, tampoco nosotros. '
          'Si las tenés en otro teléfono, buscalo ahí, en Ver mi código.\n\n'
          'Si no, podés empezar de nuevo con otro código. Se borran las que '
          'están guardadas. $here\n\nNo se puede deshacer.',
      action: 'Empezar de nuevo',
    );
    if (confirmed && mounted) await _turnOn(replace: true);
  }

  Future<void> _turnOff() async {
    final confirmed = await _confirm(
      title: 'Dejar de guardarlas',
      text: 'Se borran de tu cuenta. Siguen en los teléfonos donde ya están, '
          'pero si los perdés no se pueden recuperar.',
      action: 'Dejar de guardarlas',
    );
    if (!confirmed || !mounted) return;
    if (await _do(widget.vault.turnOff)) {
      _say('Tus listas privadas ya no están en tu cuenta.');
    }
  }

  Future<bool> _confirm({
    required String title,
    required String text,
    required String action,
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          scrollable: true,
          content: Text(text),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(true),
              style: _destructive,
              child: Text(action),
            ),
          ],
        ),
      ) ??
      false;

  ButtonStyle get _destructive => TextButton.styleFrom(
        foregroundColor: Theme.of(context).colorScheme.error,
      );

  @override
  Widget build(BuildContext context) {
    final account = ref.watch(accountStateProvider).when(
          data: (state) => state,
          loading: () => const AccountState(),
          error: (_, __) => const AccountState(),
        );
    final state = ref.watch(vaultStateProvider).when(
          data: (state) => state,
          loading: () => widget.vault.state,
          error: (_, __) => widget.vault.state,
        );
    final isOff = state.phase == VaultPhase.off;
    final hasOthers = account.hasVault ?? false;
    final canSave = account.homes?.isNotEmpty ?? false;
    if (!account.isSignedIn || (isOff && !hasOthers && !canSave)) {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: CafePanel(
        icon: Icons.lock,
        title: 'Mis listas privadas',
        children: [
          if (!isOff || state.reason != null) ...[
            _buildState(state),
            const SizedBox(height: 12),
          ],
          ...switch (state.phase) {
            VaultPhase.locked => _buildRecover(),
            VaultPhase.off => hasOthers ? _buildRecover() : _buildOff(),
            _ => _buildOn(),
          },
        ],
      ),
    );
  }

  Widget _buildState(VaultState state) {
    final error = Theme.of(context).colorScheme.error;
    final (icon, color) = switch (state.phase) {
      VaultPhase.saved => (Icons.check_circle, CafeColors.leaf),
      VaultPhase.saving => (Icons.sync, CafeColors.coffee),
      VaultPhase.retrying => (Icons.cloud_off, CafeColors.coffee),
      VaultPhase.off => (Icons.info_outline, CafeColors.coffee),
      VaultPhase.refused || VaultPhase.locked => (Icons.error_outline, error),
    };
    return SyncStatusBox(
      icon: icon,
      text: vaultStateMessage(state),
      color: color,
      lastSyncedAt: state.phase == VaultPhase.off ? null : state.lastSavedAt,
    );
  }

  List<Widget> _buildOff() => [
        const Text(
          'Solo están en este teléfono. Si las guardás en tu cuenta, podés '
          'recuperarlas en otro.\n\nVan cifradas: nadie más puede leerlas, ni '
          'siquiera quien maneja el servidor.',
        ),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.lock,
          label: _busy ? 'Guardando…' : 'Guardar mis listas',
          color: CafeButtonColor.leaf,
          busy: _busy,
          onPressed: _busy ? null : _turnOn,
        ),
      ];

  List<Widget> _buildRecover() => [
        const Text(
          'Hay listas privadas guardadas en tu cuenta. Para traerlas hace falta '
          'tu código de recuperación. Las que ya tengas en este teléfono se '
          'guardan con esas.',
        ),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.lock_open,
          label: 'Recuperar mis listas',
          color: CafeButtonColor.leaf,
          busy: _busy,
          onPressed: _busy ? null : _unlock,
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _busy ? null : _startOver,
          child: const Text('No tengo el código'),
        ),
      ];

  List<Widget> _buildOn() => [
        const Text(
          'Van cifradas: nadie más puede leerlas. En otro teléfono vuelven con '
          'tu código de recuperación.',
        ),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.key,
          label: 'Ver mi código',
          onPressed: _busy ? null : _showCode,
        ),
        const SizedBox(height: 4),
        TextButton(
          onPressed: _busy ? null : _turnOff,
          style: _destructive,
          child: const Text('Dejar de guardarlas'),
        ),
      ];
}
