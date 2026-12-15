import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:heladera_sync/heladera_sync.dart';
import 'package:path/path.dart' as path;
import 'package:sqflite/sqflite.dart';

final appDatabaseProvider = Provider<AppDatabase>(
  (ref) => throw StateError('AppDatabase must be overridden in main'),
);

/// The database of this phone. Its tables are shared with the server.
class AppDatabase extends HouseholdDatabase {
  AppDatabase(super.database);

  static Future<AppDatabase> open({String? databasePath}) async => AppDatabase(
        await openDatabase(
          databasePath ??
              path.join(await getDatabasesPath(), 'heladera.sqlite'),
          version: HouseholdDatabase.version,
          onConfigure: HouseholdDatabase.onConfigure,
          onCreate: HouseholdDatabase.onCreate,
          onUpgrade: HouseholdDatabase.onUpgrade,
        ),
      );
}
