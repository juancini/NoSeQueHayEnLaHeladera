import '../../sync/presentation/server_messages.dart';
import '../data/vault_key.dart';
import '../data/vault_sync.dart';

/// What saving the private lists is doing.
String vaultStateMessage(VaultState state) => switch (state.phase) {
      VaultPhase.off => state.reason == 'erased'
          ? 'Se dejaron de guardar desde otro teléfono. Las de este siguen acá.'
          : '',
      VaultPhase.saving => 'Guardando…',
      VaultPhase.saved => 'Guardadas en tu cuenta',
      VaultPhase.retrying =>
        'No se pudieron guardar. Se vuelve a intentar sola.',
      VaultPhase.refused => serverRefusalMessage(state.reason ?? ''),
      VaultPhase.locked => 'En otro teléfono se guardaron con un código nuevo. '
          'Hasta que lo pongas acá, las de este teléfono no se guardan.',
    };

/// Does [action], and returns what to tell the person if it didn't work.
Future<String?> problemWithVault(Future<void> Function() action) =>
    problemAsking(
      action,
      orElse: (error) => switch (error) {
        InvalidRecoveryCode() => 'Ese código no está bien escrito. Son 28 '
            'letras y números.',
        WrongVaultKey() => 'Ese código no es el de tus listas. Puede ser uno '
            'anterior.',
        VaultExists() => 'Ya hay listas privadas guardadas en tu cuenta.',
        // Saved by a newer version.
        FormatException() => serverRefusalMessage('protocol'),
        _ => null,
      },
    );
