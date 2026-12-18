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
    'gift' => 'Regalo',
    'trial' => 'Prueba gratis',
    'month' => 'Mensual',
    'year' => 'Anual',
    // Of a newer version.
    _ => 'Activo',
  };
  final until = plan.until;
  if (until == null) return '$name, sin vencimiento';
  return plan.state == ServerPlanState.active
      ? '$name, hasta el ${_day(until)}'
      : '$name, venció el ${_day(until)}';
}

/// What that means, when there is something to know.
String? planExplanation(ServerPlan? plan) => switch (plan?.state) {
      null =>
        'Todavía no se puede pagar desde la app. Para conectar un hogar te '
            'va a pedir un código de activación.',
      ServerPlanState.active => null,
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
