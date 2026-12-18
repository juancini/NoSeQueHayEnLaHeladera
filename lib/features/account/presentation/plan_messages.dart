import 'package:heladera_sync/heladera_sync.dart';

const _months = [
  'enero',
  'febrero',
  'marzo',
  'abril',
  'mayo',
  'junio',
  'julio',
  'agosto',
  'septiembre',
  'octubre',
  'noviembre',
  'diciembre',
];

/// Like `17 de enero de 2027`.
String _day(DateTime date) =>
    '${date.day} de ${_months[date.month - 1]} de ${date.year}';

/// What the account has, in a line.
String planSummary(ServerPlan? plan) {
  if (plan == null) return 'Sin plan';
  final name = switch (plan.kind) {
    'gift' => 'Gratis, de regalo',
    'trial' => 'Prueba gratis',
    'month' => 'Mensual',
    'year' => 'Anual',
    // Of a newer version.
    _ => 'Activo',
  };
  final until = plan.until;
  if (until == null) return name;
  if (plan.state != ServerPlanState.active) {
    return '$name, venció el ${_day(until)}';
  }
  final renews = (plan.renews ?? false) && plan.kind != 'trial';
  return '$name, ${renews ? 'se renueva' : 'hasta'} el ${_day(until)}';
}

/// What that means, when there is something to know. [canBuy] is false when this
/// app has no store, and [isCovered] is for who is in a home that someone else
/// pays for.
String? planExplanation(
  ServerPlan? plan, {
  required bool canBuy,
  required bool isCovered,
}) =>
    switch (plan?.state) {
      null when isCovered =>
        'No te hace falta: el hogar en el que estás lo cubre otra cuenta.',
      null when canBuy =>
        'Con un plan podés conectar tus hogares a internet y guardar tus listas '
            'privadas.',
      null =>
        'Todavía no se puede pagar desde la app. Para conectar un hogar te '
            'va a pedir un código de activación.',
      ServerPlanState.active => switch (plan!) {
          ServerPlan(kind: 'gift', until: null) =>
            'Te lo dieron con un código de activación. No vence ni se cobra.',
          ServerPlan(kind: 'gift') => 'Te lo dieron sin que tengas que pagar.',
          ServerPlan(kind: 'trial', renews: true) =>
            'Después se empieza a cobrar, si no la cancelás antes.',
          ServerPlan(renews: false) => 'La cancelaste, así que no se renueva.',
          _ => null,
        },
      ServerPlanState.grace => switch (plan!.graceUntil) {
          null => null,
          final last =>
            'Todo sigue funcionando hasta el ${_day(last)}. Después, '
                'tus hogares dejan de sincronizarse por internet.',
        },
      ServerPlanState.ended =>
        'Tus hogares ya no se sincronizan por internet. Las listas siguen en '
            'cada teléfono, y por wifi se siguen sincronizando.',
    };
