import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../../../core/widgets/cafe_sign.dart';
import '../../../sync/data/account_sync.dart';
import '../../../sync/data/server_sync.dart';
import '../../../sync/data/sync_service.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../../sync/presentation/server_messages.dart';
import '../../../sync/presentation/widgets/account_section.dart';
import '../../../sync/presentation/widgets/server_section.dart';
import '../../../sync/presentation/widgets/sign_in_dialog.dart';
import '../../../sync/presentation/widgets/sync_status_box.dart';
import '../../../sync/presentation/widgets/which_home_sheet.dart';
import '../../../reminders/presentation/widgets/reminder_settings_section.dart';
import '../../../vault/presentation/providers/vault_providers.dart';
import '../../../vault/presentation/widgets/vault_section.dart';
import '../../domain/entities/household_invite.dart';
import '../providers/household_providers.dart';
import '../widgets/paste_invite_dialog.dart';
import '../widgets/people_section.dart';
import '../widgets/qr_scanner_page.dart';

class HouseholdPage extends ConsumerStatefulWidget {
  const HouseholdPage({super.key, this.invitePayload});

  final String? invitePayload;

  @override
  ConsumerState<HouseholdPage> createState() => _HouseholdPageState();
}

class _HouseholdPageState extends ConsumerState<HouseholdPage> {
  final _addressController = TextEditingController();
  bool _syncing = false;

  @override
  void initState() {
    super.initState();
    if (ref.read(accountSyncProvider) case final account?) {
      unawaited(account.refresh());
    }
    final invitePayload = widget.invitePayload;
    if (invitePayload != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _reviewInvite(context, ref, invitePayload);
      });
    }
  }

  @override
  void dispose() {
    _addressController.dispose();
    super.dispose();
  }

  Future<void> _createHousehold(BuildContext context, WidgetRef ref) async {
    final result = await _askForNames(context, title: 'Crear un hogar');
    if (result == null || !context.mounted) return;
    try {
      await ref
          .read(householdRepositoryProvider)
          .createHousehold(result.$1, result.$2);
      if (context.mounted) ref.invalidate(currentHouseholdProvider);
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo crear el hogar: $error')),
        );
      }
    }
  }

  Future<void> _joinHousehold(BuildContext context, WidgetRef ref) async {
    final payload = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => const QrScannerPage()),
    );
    if (payload == null || !context.mounted) return;
    await _reviewInvite(context, ref, payload);
  }

  Future<void> _pasteInvite(BuildContext context, WidgetRef ref) async {
    final payload = await askForPastedInvite(context);
    if (payload == null || !context.mounted) return;
    await _reviewInvite(context, ref, payload);
  }

  /// With an invite of someone who is already on the server.
  Future<void> _addThisPhone(BuildContext context, WidgetRef ref) async {
    final paste = await showModalBottomSheet<bool>(
      context: context,
      builder: (context) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.qr_code_scanner),
              title: const Text('Escanear invitación'),
              onTap: () => Navigator.of(context).pop(false),
            ),
            ListTile(
              leading: const Icon(Icons.content_paste),
              title: const Text('Pegar invitación'),
              onTap: () => Navigator.of(context).pop(true),
            ),
          ],
        ),
      ),
    );
    if (paste == null || !context.mounted) return;
    await (paste ? _pasteInvite(context, ref) : _joinHousehold(context, ref));
  }

  Future<void> _reviewInvite(
    BuildContext context,
    WidgetRef ref,
    String payload,
  ) async {
    late final HouseholdInvite invite;
    try {
      invite = HouseholdInvite.fromPayload(payload);
    } on FormatException {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text(notAnInviteMessage)),
        );
      }
      return;
    }
    try {
      final currentHousehold =
          await ref.read(householdRepositoryProvider).current();
      if (!context.mounted) return;
      if (currentHousehold?.id == invite.householdId) {
        // The same household: there is nothing to join, but this phone may
        // still have to get into its copy on the server.
        await _joinServer(context, ref, invite);
        return;
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
              content: Text('No se pudo comprobar el hogar actual: $error')),
        );
      }
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Unirte a este hogar'),
        content: Text(
          'Hogar: ${invite.householdName}\nID: ${invite.householdId}',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Continuar'),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;

    final name = await _askForName(context, 'Tu nombre');
    if (name == null || !context.mounted) return;
    await _join(context, ref, invite, name);
  }

  Future<void> _join(
    BuildContext context,
    WidgetRef ref,
    HouseholdInvite invite,
    String name, {
    bool isReturning = false,
  }) async {
    try {
      await ref
          .read(householdRepositoryProvider)
          .joinFromQr(invite.toPayload(), name);
      ref.invalidate(currentHouseholdProvider);
      if (context.mounted) {
        await _joinServer(context, ref, invite, isReturning: isReturning);
      }
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo usar la invitación: $error')),
        );
      }
    }
  }

  /// Brings back a home of the account, for example on a new phone.
  Future<void> _returnHome(
    BuildContext context,
    WidgetRef ref,
    AccountSync account,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    void say(String text) =>
        messenger.showSnackBar(SnackBar(content: Text(text)));

    if (!account.state.isSignedIn && !await askToSignIn(context, account)) {
      return;
    }
    final isFresh = await account.refresh();
    if (!context.mounted) return;
    final AccountState(:homes, :reason, :email) = account.state;
    if (!isFresh || homes == null) {
      say(reason == null ? noConnectionMessage : serverRefusalMessage(reason));
      return;
    }
    if (homes.isEmpty) {
      say('No hay hogares a nombre de $email. Creá uno, o pedile una '
          'invitación a alguien de tu hogar.');
      return;
    }
    final homeId = await askWhichHome(context, homes);
    if (homeId == null || !context.mounted) return;
    final name = await _askForName(context, 'Tu nombre');
    if (name == null || !context.mounted) return;

    late final HouseholdInvite invite;
    final problem = await problemAsking(
      () async => invite = await account.returnTo(homeId),
    );
    if (!context.mounted) return;
    if (problem != null) {
      say(problem);
      return;
    }
    await _join(context, ref, invite, name, isReturning: true);
  }

  Future<void> _joinServer(
    BuildContext context,
    WidgetRef ref,
    HouseholdInvite invite, {
    bool isReturning = false,
  }) async {
    final server = ref.read(serverSyncProvider);
    final account = ref.read(accountSyncProvider);
    final code = invite.serverCode;
    if (server == null || code == null) return;
    final messenger = ScaffoldMessenger.of(context);
    await server.join(code);
    // So that the server knows on which phone the account is.
    await account?.refresh();
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          switch (server.state.phase) {
            // Whoever comes back is someone new for the household.
            ServerPhase.synced when isReturning =>
              'Volviste a ${invite.householdName}. Si en Personas aparecés dos '
                  'veces, tocá la anterior para quitarla.',
            ServerPhase.synced ||
            ServerPhase.syncing =>
              '¡Automágico! Este teléfono ya se sincroniza solo.',
            ServerPhase.retrying => 'Este teléfono se va a conectar solo cuando '
                'haya conexión con el servidor.',
            _ => serverStateMessage(server.state),
          },
        ),
      ),
    );
  }

  /// The invite with a code for the server, when the household is there. Without
  /// a connection it still works for the same network.
  Future<({String payload, String? warning})> _makeInvite(WidgetRef ref) async {
    final payload =
        await ref.read(householdRepositoryProvider).inviteQrPayload();
    String? problem;
    try {
      final code = await ref.read(serverSyncProvider)?.createInvite();
      if (code == null) return (payload: payload, warning: null);
      return (
        payload: HouseholdInvite.fromPayload(payload)
            .withServerCode(code)
            .toPayload(),
        warning: null,
      );
    } on ServerRefusal catch (refusal) {
      problem = serverRefusalMessage(refusal.reason);
    } catch (_) {
      problem = 'No hay conexión con el servidor.';
    }
    return (
      payload: payload,
      warning: '$problem Esta invitación solo sirve para sincronizar por '
          'wifi.',
    );
  }

  Future<void> _showInvite(BuildContext context, WidgetRef ref) async {
    try {
      final (:payload, :warning) = await _makeInvite(ref);
      if (!context.mounted) return;
      await showDialog<void>(
        context: context,
        builder: (_) => AlertDialog(
          title: const Text('Invitá a tu hogar'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Escaneá este código desde el otro teléfono.'),
              const SizedBox(height: 16),
              SizedBox.square(
                dimension: 220,
                child: QrImageView(
                  data: payload,
                  size: 220,
                  errorStateBuilder: (context, error) => Text(
                    'No se pudo generar el código QR: $error',
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
              if (warning != null) ...[
                const SizedBox(height: 16),
                Text(warning),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () =>
                  Clipboard.setData(ClipboardData(text: payload)),
              child: const Text('Copiar'),
            ),
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Listo'),
            ),
          ],
        ),
      );
    } catch (error) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo generar la invitación: $error')),
        );
      }
    }
  }

  Future<void> _syncWithAddress() async {
    final address = InternetAddress.tryParse(_addressController.text.trim());
    if (address == null ||
        address.type != InternetAddressType.IPv4 ||
        !_isPrivateAddress(address.address)) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Ingresá una dirección IPv4 de tu red wifi')),
      );
      return;
    }
    setState(() => _syncing = true);
    try {
      final service = ref.read(syncServiceProvider);
      await service.syncWith(
        Uri(
          scheme: 'http',
          host: address.address,
          port: SyncService.port,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Lista sincronizada')),
        );
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo sincronizar: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _syncNow() async {
    setState(() => _syncing = true);
    try {
      final service = ref.read(syncServiceProvider);
      if (service.isRunning) {
        await service.syncNow();
      } else {
        // The card shows whether it worked.
        await ref.read(autoSyncProvider).retry();
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo sincronizar: $error')),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  bool _isPrivateAddress(String value) {
    final octets = value.split('.').map(int.tryParse).toList();
    if (octets.length != 4 || octets.any((octet) => octet == null)) {
      return false;
    }
    final first = octets[0]!;
    final second = octets[1]!;
    return first == 10 ||
        (first == 172 && second >= 16 && second <= 31) ||
        (first == 192 && second == 168) ||
        (first == 169 && second == 254);
  }

  @override
  Widget build(BuildContext context) {
    final household = ref.watch(currentHouseholdProvider);
    final server = ref.watch(serverSyncProvider);
    final account = ref.watch(accountSyncProvider);
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              _Header(
                name: household.when(
                  data: (current) => current?.name,
                  loading: () => null,
                  error: (_, __) => null,
                ),
              ),
              Expanded(
                child: household.when(
                  loading: () =>
                      const Center(child: CircularProgressIndicator()),
                  error: (error, _) => Center(
                    child: Text('No se pudo cargar el hogar: $error'),
                  ),
                  data: (current) => ListView(
                    padding: EdgeInsets.fromLTRB(
                      14,
                      6,
                      14,
                      20 + MediaQuery.paddingOf(context).bottom,
                    ),
                    children: [
                      if (current == null)
                        _buildWelcome(account)
                      else ...[
                        PeopleSection(
                          onInvite: () => _showInvite(context, ref),
                        ),
                        const SizedBox(height: 14),
                        if ((server, account)
                            case (final server?, final account?)) ...[
                          ServerSection(
                            sync: server,
                            account: account,
                            onScanInvite: () => _addThisPhone(context, ref),
                          ),
                          const SizedBox(height: 14),
                        ],
                        _buildSync(),
                      ],
                      const SizedBox(height: 14),
                      if (account != null)
                        AccountSection(
                          account: account,
                          householdId: current?.id,
                        ),
                      if (ref.watch(vaultSyncProvider) case final vault?)
                        VaultSection(vault: vault),
                      const ReminderSettingsSection(),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildWelcome(AccountSync? account) => CafePanel(
        icon: Icons.home_rounded,
        title: 'Compartí la lista de compras',
        children: [
          const Text(
            'Creá un hogar o sumate con una invitación QR para agregar '
            'productos. Los productos existentes siguen disponibles sin '
            'conexión.',
          ),
          const SizedBox(height: 12),
          CafeButton(
            icon: Icons.add_home,
            label: 'Crear un hogar',
            color: CafeButtonColor.leaf,
            onPressed: () => _createHousehold(context, ref),
          ),
          const SizedBox(height: 8),
          CafeButton(
            icon: Icons.qr_code_scanner,
            label: 'Escanear invitación',
            onPressed: () => _joinHousehold(context, ref),
          ),
          const SizedBox(height: 8),
          CafeButton(
            icon: Icons.content_paste,
            label: 'Pegar invitación',
            onPressed: () => _pasteInvite(context, ref),
          ),
          if (account != null) ...[
            const SizedBox(height: 16),
            const Text('¿Teléfono nuevo? Si el hogar está a tu nombre, entrá '
                'con tu email y traelo.'),
            const SizedBox(height: 8),
            CafeButton(
              icon: Icons.person,
              label: 'Ya tengo una cuenta',
              onPressed: () => _returnHome(context, ref, account),
            ),
          ],
        ],
      );

  Widget _buildSync() {
    final state = ref.watch(syncStateProvider).when(
          data: (state) => state,
          loading: () => SyncState.idle,
          error: (_, __) => SyncState.idle,
        );
    return CafePanel(
      icon: Icons.wifi,
      title: 'Sincronización por wifi',
      children: [
        const Text(
          'Con los teléfonos en el mismo wifi y la app abierta, las listas '
          'compartidas se ponen al día entre ellos, también sin internet.',
        ),
        const SizedBox(height: 12),
        _SyncStatus(state: state),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.sync,
          label: _syncing ? 'Sincronizando…' : 'Sincronizar ahora',
          color: CafeButtonColor.caramel,
          busy: _syncing,
          onPressed: _syncing ? null : _syncNow,
        ),
        const SizedBox(height: 4),
        _buildManualSync(),
      ],
    );
  }

  Widget _buildManualSync() => ExpansionTile(
        title: const Text('Opciones manuales'),
        subtitle: const Text('Para diagnóstico o si falla la búsqueda'),
        tilePadding: EdgeInsets.zero,
        childrenPadding: const EdgeInsets.only(top: 4),
        expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
        shape: const Border(),
        collapsedShape: const Border(),
        children: [
          FutureBuilder<List<NetworkInterface>>(
            future: NetworkInterface.list(type: InternetAddressType.IPv4),
            builder: (context, snapshot) {
              final addresses = snapshot.data
                      ?.expand((interface) => interface.addresses)
                      .map((address) => address.address)
                      .where(_isPrivateAddress)
                      .toSet()
                      .toList() ??
                  const <String>[];
              if (addresses.isEmpty) return const SizedBox.shrink();
              return Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text('IP de este teléfono: ${addresses.join(', ')}'),
              );
            },
          ),
          TextField(
            controller: _addressController,
            keyboardType: TextInputType.url,
            decoration: const InputDecoration(
              labelText: 'IP local del otro teléfono',
              hintText: '192.168.1.20',
              prefixIcon: Icon(Icons.wifi),
            ),
          ),
          const SizedBox(height: 10),
          CafeButton(
            icon: Icons.sync,
            label: _syncing ? 'Sincronizando…' : 'Sincronizar con esta IP',
            busy: _syncing,
            onPressed: _syncing ? null : _syncWithAddress,
          ),
        ],
      );
}

class _Header extends StatelessWidget {
  const _Header({required this.name});

  /// Name of the household, or null if there isn't one.
  final String? name;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 4),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (Navigator.of(context).canPop()) ...[
              SizedBox(
                width: 56,
                child: CafeButton(
                  icon: Icons.arrow_back_rounded,
                  tooltip: MaterialLocalizations.of(context).backButtonTooltip,
                  height: 62,
                  fontSize: 18,
                  onPressed: () => Navigator.of(context).maybePop(),
                ),
              ),
              const SizedBox(width: 8),
            ],
            Expanded(child: CafeSign(title: 'Tu hogar', tag: name)),
          ],
        ),
      );
}

/// What the sync is doing now, and when it last worked.
class _SyncStatus extends StatelessWidget {
  const _SyncStatus({required this.state});

  final SyncState state;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final (icon, status) = switch (state.phase) {
      SyncPhase.idle || SyncPhase.starting => (
          Icons.hourglass_top,
          'Iniciando sincronización…',
        ),
      SyncPhase.searching => (
          Icons.search,
          state.message ?? 'Buscando teléfonos del hogar…',
        ),
      SyncPhase.syncing => (Icons.sync, 'Sincronizando…'),
      SyncPhase.synced => (
          Icons.check_circle,
          state.message ?? 'Lista sincronizada',
        ),
      SyncPhase.discoveryUnavailable => (
          Icons.warning_amber_rounded,
          state.message ?? 'Búsqueda automática no disponible.',
        ),
      SyncPhase.error => (
          Icons.error_outline,
          state.message ?? 'No se pudo sincronizar.',
        ),
    };
    final color = switch (state.phase) {
      SyncPhase.error => theme.colorScheme.error,
      SyncPhase.synced => CafeColors.leaf,
      _ => CafeColors.coffee,
    };
    return SyncStatusBox(
      icon: icon,
      text: status,
      color: color,
      lastSyncedAt: state.lastSyncedAt,
    );
  }
}

Future<(String, String)?> _askForNames(
  BuildContext context, {
  required String title,
}) =>
    showDialog<(String, String)>(
      context: context,
      builder: (_) => _HouseholdNamesDialog(title: title),
    );

Future<String?> _askForName(BuildContext context, String title) =>
    showDialog<String>(
      context: context,
      builder: (_) => _NameDialog(title: title),
    );

class _HouseholdNamesDialog extends StatefulWidget {
  const _HouseholdNamesDialog({required this.title});

  final String title;

  @override
  State<_HouseholdNamesDialog> createState() => _HouseholdNamesDialogState();
}

class _HouseholdNamesDialogState extends State<_HouseholdNamesDialog> {
  final _householdController = TextEditingController();
  final _memberController = TextEditingController();

  @override
  void dispose() {
    _householdController.dispose();
    _memberController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: _householdController,
              decoration: const InputDecoration(labelText: 'Nombre del hogar'),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _memberController,
              decoration: const InputDecoration(labelText: 'Tu nombre'),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final home = _householdController.text.trim();
              final member = _memberController.text.trim();
              if (home.isNotEmpty && member.isNotEmpty) {
                Navigator.of(context).pop((home, member));
              }
            },
            child: const Text('Continuar'),
          ),
        ],
      );
}

class _NameDialog extends StatefulWidget {
  const _NameDialog({required this.title});

  final String title;

  @override
  State<_NameDialog> createState() => _NameDialogState();
}

class _NameDialogState extends State<_NameDialog> {
  final _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
        title: Text(widget.title),
        content: TextField(
          controller: _controller,
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Nombre'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () {
              final name = _controller.text.trim();
              if (name.isNotEmpty) Navigator.of(context).pop(name);
            },
            child: const Text('Continuar'),
          ),
        ],
      );
}
