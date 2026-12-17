import '../data/server_sync.dart';

/// What to tell the person when the server says no. It only sends a word.
String serverRefusalMessage(String reason) => switch (reason) {
      'setup_code' => 'Ese código de activación no es correcto.',
      'home_exists' => 'Este hogar ya está conectado desde otro teléfono. '
          'Pedile a alguien que ya esté que te muestre una invitación.',
      'home_full' => 'El hogar ya tiene 20 teléfonos conectados.',
      'phone_exists' => 'Este teléfono no se pudo conectar. Pedí otra '
          'invitación.',
      'invite_unknown' ||
      'invite_used' ||
      'invite_expired' =>
        'Esa invitación ya no sirve. Pedí una nueva.',
      'key' => 'Este teléfono ya no está conectado. Tu lista sigue acá. Para '
          'volver a conectarlo, pedí una invitación.',
      'too_many_attempts' => 'Hubo demasiados intentos. Esperá unos minutos.',
      'clock' => 'La hora de este teléfono está mal. Corregila para volver a '
          'sincronizar.',
      'protocol' => 'Actualizá la app para volver a sincronizar.',
      'too_many_products' => 'El hogar llegó al máximo de productos. Eliminá '
          'algunos para volver a sincronizar.',
      'no_space' => 'El hogar llegó al máximo de espacio para dibujos. Eliminá '
          'algunos productos para volver a sincronizar.',
      _ => 'El servidor no pudo sincronizar ($reason).',
    };

/// What the sync with the server is doing.
String serverStateMessage(ServerState state) => switch (state.phase) {
      ServerPhase.syncing => 'Sincronizando…',
      ServerPhase.synced => 'Lista sincronizada',
      ServerPhase.retrying => state.reason == 'too_many_attempts'
          ? serverRefusalMessage(state.reason!)
          : 'No se pudo conectar con el servidor. Se vuelve a intentar sola.',
      ServerPhase.refused => serverRefusalMessage(state.reason ?? ''),
      ServerPhase.disconnected =>
        state.reason == null ? '' : serverRefusalMessage(state.reason!),
    };
