import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../../household/domain/entities/household_invite.dart';
import '../../../plans/presentation/pages/plans_page.dart';
import '../../../plans/presentation/providers/plan_providers.dart';
import '../../data/account_sync.dart';
import '../../data/server_sync.dart';
import '../providers/sync_providers.dart';
import '../server_messages.dart';
import 'sign_in_dialog.dart';
import 'sync_status_box.dart';

/// Connects the household to the server and says how it is going.
class ServerSection extends ConsumerStatefulWidget {
  const ServerSection({
    required this.sync,
    required this.account,
    required this.onScanInvite,
    super.key,
  });

  final ServerSync sync;

  /// Whose the household will be. Only who connects it needs one.
  final AccountSync account;

  /// For a household that someone else already connected.
  final VoidCallback onScanInvite;

  @override
  ConsumerState<ServerSection> createState() => _ServerSectionState();
}

class _ServerSectionState extends ConsumerState<ServerSection> {
  bool _connecting = false;
  bool _syncing = false;

  Future<void> _connect() async {
    if (!widget.account.state.isSignedIn &&
        !await askToSignIn(context, widget.account)) {
      return;
    }
    if (!mounted) return;
    String? code;
    final purchases = ref.read(planPurchasesProvider);
    if (!widget.account.state.isCovered &&
        purchases != null &&
        widget.account.state.storeTag != null) {
      final result =
          await showPlans(context, purchases: purchases, offersCode: true);
      if (result == null || !mounted) return;
    }
    if (!widget.account.state.isCovered) {
      code = await showDialog<String>(
        context: context,
        builder: (_) => const _SetupCodeDialog(),
      );
      if (code == null || !mounted) return;
    }
    setState(() => _connecting = true);
    final problem = await problemAsking(() => widget.account.connectHome(code));
    if (!mounted) return;
    setState(() => _connecting = false);
    if (problem != null) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(problem)));
    }
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    await widget.sync.sync();
    if (mounted) setState(() => _syncing = false);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(serverStateProvider).when(
          data: (state) => state,
          loading: () => widget.sync.state,
          error: (_, __) => widget.sync.state,
        );
    return CafePanel(
      icon: Icons.auto_awesome,
      title: 'Sincronización automágica',
      children: state.phase == ServerPhase.disconnected
          ? _buildDisconnected(context, state)
          : _buildConnected(context, state),
    );
  }

  List<Widget> _buildDisconnected(BuildContext context, ServerState state) => [
        const Text(
          'Conectá el hogar y las listas compartidas se ponen al día solas, '
          'estés donde estés. Las privadas no se comparten con nadie.',
        ),
        const SizedBox(height: 12),
        if (state.reason != null) ...[
          SyncStatusBox(
            icon: Icons.error_outline,
            text: serverStateMessage(state),
            color: Theme.of(context).colorScheme.error,
          ),
          const SizedBox(height: 12),
        ],
        CafeButton(
          icon: Icons.cloud_upload,
          label: _connecting ? 'Conectando…' : 'Conectar este hogar',
          color: CafeButtonColor.leaf,
          busy: _connecting,
          onPressed: _connecting ? null : _connect,
        ),
        const SizedBox(height: 12),
        const Text(
          '¿Alguien de tu hogar ya lo conectó? Escaneá una invitación suya.',
        ),
        const SizedBox(height: 8),
        CafeButton(
          icon: Icons.qr_code_scanner,
          label: 'Sumar este teléfono',
          onPressed: _connecting ? null : widget.onScanInvite,
        ),
      ];

  List<Widget> _buildConnected(BuildContext context, ServerState state) {
    final (icon, color) = switch (state.phase) {
      ServerPhase.synced => (Icons.check_circle, CafeColors.leaf),
      ServerPhase.retrying => (Icons.cloud_off, CafeColors.coffee),
      ServerPhase.refused => (
          Icons.error_outline,
          Theme.of(context).colorScheme.error,
        ),
      _ => (Icons.sync, CafeColors.coffee),
    };
    return [
      const Text(
        'El hogar está conectado. Con la app abierta, las listas compartidas '
        'se ponen al día solas, estés donde estés.',
      ),
      const SizedBox(height: 12),
      SyncStatusBox(
        icon: icon,
        text: serverStateMessage(state),
        color: color,
        lastSyncedAt: state.lastSyncedAt,
      ),
      const SizedBox(height: 12),
      CafeButton(
        icon: Icons.sync,
        label: _syncing ? 'Sincronizando…' : 'Sincronizar ahora',
        color: CafeButtonColor.caramel,
        busy: _syncing,
        onPressed: _syncing ? null : _syncNow,
      ),
    ];
  }
}

class _SetupCodeDialog extends StatefulWidget {
  const _SetupCodeDialog();

  @override
  State<_SetupCodeDialog> createState() => _SetupCodeDialogState();
}

class _SetupCodeDialogState extends State<_SetupCodeDialog> {
  final _controller = TextEditingController();
  String? _problem;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _connect() {
    final code = _controller.text.trim();
    if (code.isEmpty) return;
    if (HouseholdInvite.isInvite(code)) {
      setState(
        () => _problem = 'Eso es una invitación. Cancelá y tocá Sumar este '
            'teléfono.',
      );
      return;
    }
    Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: const Text('Conectar este hogar'),
        scrollable: true,
        content: TextField(
          controller: _controller,
          autofocus: true,
          autocorrect: false,
          enableSuggestions: false,
          onChanged: (_) {
            if (_problem != null) setState(() => _problem = null);
          },
          decoration: InputDecoration(
            labelText: 'Código de activación',
            helperText: 'Lo tiene quien maneja el servidor. No es una '
                'invitación.',
            helperMaxLines: 3,
            errorText: _problem,
            errorMaxLines: 4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: _connect,
            child: const Text('Conectar'),
          ),
        ],
      );
}
