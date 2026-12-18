import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../sync/presentation/providers/sync_providers.dart';
import '../../data/plan_purchases.dart';
import '../../data/plan_store.dart';
import '../../data/pretend_store.dart';

/// Who charges. Null when the app was built without one, and then nothing about
/// prices shows. Google Play goes here.
final planStoreProvider = Provider<PlanStore?>(
  (ref) => const String.fromEnvironment('HELADERA_STORE') == 'pretend'
      ? PretendStore()
      : null,
);

final planPurchasesProvider = Provider<PlanPurchases?>((ref) {
  final store = ref.watch(planStoreProvider);
  final account = ref.watch(accountSyncProvider);
  if (store == null || account == null) return null;
  final purchases = PlanPurchases(store, account);
  ref.onDispose(() => unawaited(purchases.dispose()));
  return purchases;
});

final purchaseStateProvider = StreamProvider<PurchaseState>((ref) {
  final purchases = ref.watch(planPurchasesProvider);
  if (purchases == null) {
    return Stream.value(const PurchaseState(PurchasePhase.idle));
  }
  return Stream.multi((controller) {
    controller.add(purchases.state);
    final subscription = purchases.states.listen(controller.add);
    controller.onCancel = subscription.cancel;
  });
});
