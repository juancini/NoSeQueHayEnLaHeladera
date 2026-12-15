import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../data/auto_sync.dart';
import '../../data/sync_service.dart';

final syncServiceProvider = Provider<SyncService>((ref) {
  final service = SyncService(
    ref.watch(appDatabaseProvider),
    imageStorage: ref.watch(drawingImageStorageProvider),
  );
  ref.onDispose(() {
    unawaited(
      service.dispose().catchError((Object error, StackTrace stackTrace) {
        FlutterError.reportError(
          FlutterErrorDetails(
            exception: error,
            stack: stackTrace,
            library: 'sync service disposal',
          ),
        );
      }),
    );
  });
  return service;
});

final autoSyncProvider = Provider<AutoSync>((ref) {
  final autoSync = AutoSync(ref.watch(syncServiceProvider));
  ref.onDispose(() => unawaited(autoSync.dispose()));
  return autoSync;
});

/// What the sync is doing, starting with what it is doing now.
final syncStateProvider = StreamProvider<SyncState>((ref) {
  final service = ref.watch(syncServiceProvider);
  return Stream.multi((controller) {
    controller.add(service.state);
    final subscription = service.states.listen(controller.add);
    controller.onCancel = subscription.cancel;
  });
});
