import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';

import '../../../../core/database/app_database.dart';
import '../../../groceries/presentation/providers/grocery_providers.dart';
import '../../data/auto_sync.dart';
import '../../data/server_sync.dart';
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

/// Where the server is. Null unless the app was built with
/// `--dart-define=HELADERA_SERVER=https://…`, and then nothing about it shows.
final serverAddressProvider = Provider<Uri?>(
  (ref) => ServerSync.parseAddress(
    const String.fromEnvironment('HELADERA_SERVER'),
  ),
);

final serverSyncProvider = Provider<ServerSync?>((ref) {
  final address = ref.watch(serverAddressProvider);
  if (address == null) return null;
  final client = HttpClient()..connectionTimeout = const Duration(seconds: 10);
  final sync = ServerSync(
    ref.watch(appDatabaseProvider),
    drawings: ref.watch(drawingImageStorageProvider),
    send: ServerSyncPeer.over(client, address),
    open: ServerSyncPeer.openOver(client, address),
  );
  ref.onDispose(() {
    client.close(force: true);
    unawaited(sync.dispose());
  });
  return sync;
});

final serverStateProvider = StreamProvider<ServerState>((ref) {
  final sync = ref.watch(serverSyncProvider);
  if (sync == null) {
    return Stream.value(const ServerState(ServerPhase.disconnected));
  }
  return Stream.multi((controller) {
    controller.add(sync.state);
    final subscription = sync.states.listen(controller.add);
    controller.onCancel = subscription.cancel;
  });
});
