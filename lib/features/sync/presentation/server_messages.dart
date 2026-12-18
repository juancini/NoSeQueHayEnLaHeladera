import 'package:heladera_sync/heladera_sync.dart';

import '../data/server_sync.dart';

/// The same as in the server.
const maxOwnedHomes = 5;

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
      'key' => 'Este teléfono ya no está conectado. Tu lista sigue acá. Si '
          'alguien de tu hogar sigue conectado, pedile una invitación.',
      'too_many_attempts' => 'Hubo demasiados intentos. Esperá unos minutos.',
      'clock' => 'La hora de este teléfono está mal. Corregila para volver a '
          'sincronizar.',
      'protocol' => 'Actualizá la app para volver a sincronizar.',
      'too_many_products' => 'El hogar llegó al máximo de productos. Eliminá '
          'algunos para volver a sincronizar.',
      'no_space' => 'El hogar llegó al máximo de espacio para dibujos. Eliminá '
          'algunos productos para volver a sincronizar.',
      'email' => 'Ese email no parece estar bien escrito.',
      'email_service' => 'El servidor no pudo mandar el email. Probá más '
          'tarde.',
      'code_wait' => 'Ya te mandamos un código hace menos de un minuto. Usá '
          'ese, o esperá para pedir otro.',
      'too_many_codes' => 'Ya se mandaron muchos códigos a ese email. Probá '
          'mañana.',
      'sign_in_code' => 'Ese código no sirve: puede estar mal escrito o haber '
          'vencido. Revisalo o pedí otro.',
      'session' => 'Se cerró tu cuenta en este teléfono. Volvé a entrar.',
      'home_unknown' => 'Ese hogar ya no está a tu nombre.',
      'home_owned' => 'Este hogar ya está a nombre de otra cuenta.',
      'too_many_homes' => 'Tu cuenta ya tiene $maxOwnedHomes hogares, que es '
          'el máximo.',
      'no_store' || 'store_unavailable' => 'La tienda no responde. Probá más '
          'tarde.',
      'purchase_taken' => 'Esa compra es de otra cuenta. Entrá con la cuenta '
          'con la que la hiciste.',
      'purchase_unknown' || 'purchase_ended' => 'La tienda no encuentra esa '
          'compra. Si te la cobraron, te la devuelve sola en unos días.',
      'plan_is_gift' => 'Ya tenés un plan gratis que no vence. Si te cobraron, '
          'la tienda te lo devuelve sola en unos días.',
      'plan_needed' => 'Tu cuenta ya no tiene un plan activo. Probá de nuevo '
          'con un código de activación.',
      'plan_ended' => 'El plan de este hogar venció. Tus listas siguen acá, y '
          'por wifi se siguen sincronizando.',
      'vault_not_covered' => 'Para guardar tus listas privadas, tu cuenta '
          'necesita un plan activo.',
      'vault_empty' => 'Ya no hay listas privadas guardadas en tu cuenta.',
      'vault_full' => 'Tus listas privadas ocupan demasiado. Eliminá algunos '
          'productos con dibujo.',
      'vault_changed' => 'Se estaban guardando desde otro teléfono. Probá de '
          'nuevo.',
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

const noConnectionMessage =
    'No se pudo conectar con el servidor. Probá de nuevo.';

/// Does [action], and returns what to tell the person if it didn't work. [orElse]
/// explains what only who asks knows about.
Future<String?> problemAsking(
  Future<void> Function() action, {
  String? Function(Object error)? orElse,
}) async {
  try {
    await action();
    return null;
  } on ServerRefusal catch (refusal) {
    return serverRefusalMessage(refusal.reason);
  } catch (error) {
    return orElse?.call(error) ?? noConnectionMessage;
  }
}
