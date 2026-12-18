import 'dart:async';

import 'package:flutter/material.dart';

import 'plan_store.dart';

/// For trying the plans without money, together with the pretend store of the
/// server. Only when the app is built with `--dart-define=HELADERA_STORE=pretend`.
class PretendStore implements PlanStore {
  final _events = StreamController<StoreEvent>.broadcast();
  final Set<String> _unfinished = {};

  @override
  Stream<StoreEvent> get events => _events.stream;

  @override
  Future<List<PlanOffer>> offers() async => const [
        PlanOffer(kind: 'month', price: r'$ 1.000', amount: 1000, trialDays: 7),
        PlanOffer(
            kind: 'year', price: r'$ 10.800', amount: 10800, trialDays: 7),
      ];

  @override
  Future<void> buy(
    BuildContext context,
    PlanOffer offer, {
    required String tag,
  }) async {
    final kind = await showDialog<StoreEventKind>(
      context: context,
      builder: (context) => AlertDialog(
        icon: const Icon(Icons.science_outlined),
        title: const Text('Tienda de mentira'),
        scrollable: true,
        content: Text(
          'Acá se abriría la ventana de Google Play para pagar ${offer.price}. '
          'No se cobra nada.',
        ),
        actions: [
          for (final (label, kind) in const [
            ('Cancelar', StoreEventKind.cancelled),
            ('Que falle', StoreEventKind.failed),
            ('Pago en camino', StoreEventKind.pending),
            ('Pagar', StoreEventKind.bought),
          ])
            TextButton(
              onPressed: () => Navigator.of(context).pop(kind),
              child: Text(label),
            ),
        ],
      ),
    );
    String? token;
    if (kind == StoreEventKind.bought) {
      token = 'pretend:${offer.kind}:'
          '${DateTime.now().millisecondsSinceEpoch}:$tag';
      _unfinished.add(token);
    }
    _events.add((kind: kind ?? StoreEventKind.cancelled, token: token));
  }

  @override
  Future<void> repeat() async {
    for (final token in _unfinished) {
      _events.add((kind: StoreEventKind.bought, token: token));
    }
  }

  @override
  Future<void> finish(String token) async => _unfinished.remove(token);

  @override
  Future<void> manage(BuildContext context) => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          icon: const Icon(Icons.science_outlined),
          title: const Text('Tienda de mentira'),
          content: const Text(
            'Acá se abriría Google Play, donde se cancela la suscripción o se '
            'cambia cómo se paga.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cerrar'),
            ),
          ],
        ),
      );
}
