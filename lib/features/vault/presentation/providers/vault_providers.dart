import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../../sync/presentation/providers/sync_providers.dart';
import '../../data/vault_sync.dart';

/// Null when there is no server.
final vaultSyncProvider = Provider<VaultSync?>((ref) {
  final account = ref.watch(accountSyncProvider);
  if (account == null) return null;
  final vault = VaultSync(
    ref.watch(appDatabaseProvider),
    drawings: ref.watch(drawingImageStorageProvider),
    account: account,
  );
  ref.onDispose(() => unawaited(vault.dispose()));
  return vault;
});

final vaultStateProvider = StreamProvider<VaultState>((ref) {
  final vault = ref.watch(vaultSyncProvider);
  if (vault == null) return Stream.value(const VaultState(VaultPhase.off));
  return Stream.multi((controller) {
    controller.add(vault.state);
    final subscription = vault.states.listen(controller.add);
    controller.onCancel = subscription.cancel;
  });
});
