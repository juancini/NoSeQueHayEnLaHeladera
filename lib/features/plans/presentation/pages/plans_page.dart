import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/theme/cafe_theme.dart';
import '../../../../core/widgets/cafe_button.dart';
import '../../../../core/widgets/cafe_page_header.dart';
import '../../../../core/widgets/cafe_panel.dart';
import '../../../sync/presentation/server_messages.dart';
import '../../../sync/presentation/widgets/sync_status_box.dart';
import '../../data/plan_purchases.dart';
import '../../data/plan_store.dart';
import '../providers/plan_providers.dart';

enum PlansResult { bought, hasCode }

/// Shows what the plan has and how much it is. Returns null when nothing was
/// chosen.
///
/// [isCovered] is for who is in a home that someone else already pays for: they are
/// told before seeing any price. [offersCode] is for who came to connect a home.
Future<PlansResult?> showPlans(
  BuildContext context, {
  required PlanPurchases purchases,
  bool isCovered = false,
  bool offersCode = false,
}) =>
    Navigator.of(context).push<PlansResult>(
      MaterialPageRoute(
        builder: (_) => _PlansPage(
          purchases: purchases,
          isCovered: isCovered,
          offersCode: offersCode,
        ),
      ),
    );

class _PlansPage extends ConsumerStatefulWidget {
  const _PlansPage({
    required this.purchases,
    required this.isCovered,
    required this.offersCode,
  });

  final PlanPurchases purchases;
  final bool isCovered;
  final bool offersCode;

  @override
  ConsumerState<_PlansPage> createState() => _PlansPageState();
}

class _PlansPageState extends ConsumerState<_PlansPage> {
  late Future<List<PlanOffer>> _offers = widget.purchases.offers();

  /// What happened before opening this page is not about it.
  bool _hasTried = false;
  late final StreamSubscription<PurchaseState> _states;

  @override
  void initState() {
    super.initState();
    _states = widget.purchases.states.listen((state) {
      if (!mounted ||
          !_hasTried ||
          state.phase != PurchasePhase.confirmed) {
        return;
      }
      _hasTried = false;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('¡Listo! Tu plan está activo.')),
      );
      Navigator.of(context).pop(PlansResult.bought);
    });
  }

  @override
  void dispose() {
    unawaited(_states.cancel());
    super.dispose();
  }

  Future<void> _buy(PlanOffer offer) async {
    setState(() => _hasTried = true);
    await widget.purchases.buy(context, offer);
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(purchaseStateProvider).when(
          data: (state) => state,
          loading: () => widget.purchases.state,
          error: (_, __) => widget.purchases.state,
        );
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark,
      child: Scaffold(
        // Nothing is typed here, and it shouldn't be redone behind a keyboard.
        resizeToAvoidBottomInset: false,
        body: SafeArea(
          bottom: false,
          child: Column(
            children: [
              const CafePageHeader(title: 'Planes'),
              Expanded(
                child: ListView(
                  padding: EdgeInsets.fromLTRB(
                    14,
                    6,
                    14,
                    20 + MediaQuery.paddingOf(context).bottom,
                  ),
                  children: [
                    if (widget.isCovered) ...[
                      const SyncStatusBox(
                        icon: Icons.check_circle,
                        text: 'Este hogar ya lo cubre otra cuenta, así que no '
                            'tenés que pagar nada. Un plan tuyo sirve para otro '
                            'hogar, o para guardar tus listas privadas.',
                        color: CafeColors.leaf,
                      ),
                      const SizedBox(height: 14),
                    ],
                    const _Included(),
                    const SizedBox(height: 14),
                    if (_statusOf(state) case final status?) ...[
                      status,
                      const SizedBox(height: 14),
                    ],
                    FutureBuilder<List<PlanOffer>>(
                      future: _offers,
                      builder: (context, snapshot) => _buildOffers(
                        snapshot,
                        canBuy: switch (state.phase) {
                          PurchasePhase.inStore ||
                          PurchasePhase.confirming =>
                            false,
                          _ => true,
                        },
                      ),
                    ),
                    if (widget.offersCode)
                      TextButton(
                        onPressed: () =>
                            Navigator.of(context).pop(PlansResult.hasCode),
                        child: const Text('Tengo un código de activación'),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget? _statusOf(PurchaseState state) {
    final error = Theme.of(context).colorScheme.error;
    return switch (state.phase) {
      // Whoever paid has to see it, also after closing the page and coming back.
      PurchasePhase.confirming => SyncStatusBox(
          icon: Icons.sync,
          text: state.reason == 'offline'
              ? 'El pago ya está. Falta avisarle al servidor, y se hace solo '
                  'cuando haya conexión. No hace falta que pagues de nuevo.'
              : 'El pago ya está. Activando tu plan…',
          color: CafeColors.coffee,
        ),
      PurchasePhase.pending => const SyncStatusBox(
          icon: Icons.schedule,
          text: 'El pago está en camino. Cuando se acredite, tu plan se activa '
              'solo.',
          color: CafeColors.coffee,
        ),
      PurchasePhase.problem when _hasTried => SyncStatusBox(
          icon: Icons.error_outline,
          text: state.reason == 'store_failed'
              ? 'No se pudo hacer el pago. No se te cobró nada.'
              : serverRefusalMessage(state.reason ?? ''),
          color: error,
        ),
      _ => null,
    };
  }

  Widget _buildOffers(
    AsyncSnapshot<List<PlanOffer>> snapshot, {
    required bool canBuy,
  }) {
    final offers = snapshot.data;
    if (snapshot.connectionState != ConnectionState.done) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (offers == null || offers.isEmpty) {
      return CafePanel(
        icon: Icons.cloud_off,
        title: 'No se ven los precios',
        children: [
          const Text('La tienda no respondió.'),
          const SizedBox(height: 12),
          CafeButton(
            icon: Icons.refresh,
            label: 'Probar de nuevo',
            onPressed: () => setState(() {
              _offers = widget.purchases.offers();
            }),
          ),
        ],
      );
    }
    final month = offers.where((offer) => offer.kind == 'month').firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final offer in [
          // The one that costs less in the end goes first.
          ...offers.where((offer) => offer.kind == 'year'),
          ...offers.where((offer) => offer.kind != 'year'),
        ]) ...[
          _Offer(
            offer: offer,
            saving: offer.kind == 'year' && month != null
                ? _percentLess(offer.amount, month.amount * 12)
                : 0,
            onBuy: canBuy ? () => _buy(offer) : null,
          ),
          const SizedBox(height: 14),
        ],
        Text(
          'Se renueva sola hasta que la canceles. Podés cancelarla cuando '
          'quieras en Google Play, y tu plan sigue hasta el último día que '
          'pagaste.',
          style: Theme.of(context).textTheme.bodySmall,
        ),
      ],
    );
  }

  static int _percentLess(double amount, double than) =>
      than <= 0 ? 0 : ((1 - amount / than) * 100).round();
}

class _Included extends StatelessWidget {
  const _Included();

  @override
  Widget build(BuildContext context) => CafePanel(
        icon: Icons.star_rounded,
        title: 'Con un plan',
        children: [
          for (final text in const [
            'Las listas de tu hogar al día en todos los teléfonos, estén donde '
                'estén.',
            'Hasta 5 hogares, con todas las personas que los compartan. Las '
                'demás no pagan nada.',
            'Tus listas privadas guardadas, cifradas, para recuperarlas en otro '
                'teléfono.',
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.check, size: 20, color: CafeColors.leaf),
                  const SizedBox(width: 8),
                  Expanded(child: Text(text)),
                ],
              ),
            ),
          Text(
            'Sin un plan, la app y la sincronización por wifi siguen siendo '
            'gratis.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      );
}

class _Offer extends StatelessWidget {
  const _Offer({
    required this.offer,
    required this.saving,
    required this.onBuy,
  });

  final PlanOffer offer;
  final int saving;
  final VoidCallback? onBuy;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context).textTheme;
    final (name, period) = switch (offer.kind) {
      'year' => ('Anual', 'por año'),
      _ => ('Mensual', 'por mes'),
    };
    final hasTrial = offer.trialDays > 0;
    return CafePanel(
      icon: offer.kind == 'year' ? Icons.calendar_month : Icons.today,
      title: saving > 0 ? '$name · $saving% menos' : name,
      children: [
        Text('${offer.price} $period', style: theme.titleLarge),
        if (hasTrial)
          Text(
            'Los primeros ${offer.trialDays} días son gratis. Si la cancelás '
            'antes de que terminen, no pagás nada.',
          ),
        const SizedBox(height: 12),
        CafeButton(
          icon: Icons.star_rounded,
          label: hasTrial ? 'Probar ${offer.trialDays} días gratis' : 'Elegir',
          color: CafeButtonColor.leaf,
          onPressed: onBuy,
        ),
      ],
    );
  }
}
