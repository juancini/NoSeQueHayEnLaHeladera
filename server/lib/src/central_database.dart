import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:sqflite_common/sqlite_api.dart';

/// The database about who can come in. What is in the lists is apart, in the
/// folder of each home.
Future<Database> openCentralDatabase(DatabaseFactory factory, String path) =>
    factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 6,
        onCreate: (db, version) async {
          await _createHomes(db);
          await _addAccounts(db);
          await _addVaults(db);
          await _addSessionPhones(db);
          await _addPlans(db);
          await _addPurchases(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          if (oldVersion < 2) await _addAccounts(db);
          if (oldVersion < 3) await _addVaults(db);
          if (oldVersion < 4) await _addSessionPhones(db);
          if (oldVersion < 5) await _addPlans(db);
          if (oldVersion < 6) await _addPurchases(db);
        },
      ),
    );

/// What is kept of a key or a code, so that a copy of the database opens nothing.
String fingerprint(String secret) =>
    sha256.convert(utf8.encode(secret)).toString();

Future<void> _createHomes(Database db) async {
  await db.execute('''
    CREATE TABLE home (
      id TEXT PRIMARY KEY,
      created_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE phone (
      home_id TEXT NOT NULL REFERENCES home(id),
      member_id TEXT NOT NULL,
      key_hash TEXT NOT NULL UNIQUE,
      added_at INTEGER NOT NULL,
      last_seen_at INTEGER NOT NULL,
      removed_at INTEGER,
      PRIMARY KEY (home_id, member_id)
    )
  ''');
  await db.execute('''
    CREATE TABLE invite (
      code_hash TEXT PRIMARY KEY,
      home_id TEXT NOT NULL REFERENCES home(id),
      made_by TEXT NOT NULL,
      expires_at INTEGER NOT NULL,
      used_at INTEGER,
      used_by_key_hash TEXT
    )
  ''');
}

/// Homes from before have no owner until someone in them links an account.
Future<void> _addAccounts(Database db) async {
  await db.execute('''
    CREATE TABLE account (
      id TEXT PRIMARY KEY,
      email TEXT NOT NULL UNIQUE,
      created_at INTEGER NOT NULL
    )
  ''');
  // One per email: asking for another one ends the one before.
  await db.execute('''
    CREATE TABLE sign_in_code (
      email TEXT PRIMARY KEY,
      code_hash TEXT,
      sent_at INTEGER NOT NULL,
      tries INTEGER NOT NULL,
      day_started_at INTEGER NOT NULL,
      sent_that_day INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE session (
      key_hash TEXT PRIMARY KEY,
      account_id TEXT NOT NULL REFERENCES account(id),
      created_at INTEGER NOT NULL,
      last_seen_at INTEGER NOT NULL
    )
  ''');
  await db.execute('ALTER TABLE home ADD COLUMN owner_id TEXT');
  // To show it in the list of homes, and to bring it back whole on a new phone.
  await db.execute('ALTER TABLE home ADD COLUMN name TEXT');
  await db.execute('ALTER TABLE home ADD COLUMN wifi_secret TEXT');
}

/// The private lists of each account. They arrive encrypted, so it is only known
/// how much they take.
Future<void> _addVaults(Database db) async {
  // Without `data` it was erased.
  await db.execute('''
    CREATE TABLE vault (
      account_id TEXT PRIMARY KEY REFERENCES account(id),
      version TEXT NOT NULL,
      data TEXT,
      updated_at INTEGER NOT NULL
    )
  ''');
  await db.execute('''
    CREATE TABLE vault_drawing (
      account_id TEXT NOT NULL REFERENCES account(id),
      name TEXT NOT NULL,
      data TEXT NOT NULL,
      size INTEGER NOT NULL,
      added_at INTEGER NOT NULL,
      PRIMARY KEY (account_id, name)
    )
  ''');
}

/// Which phone of a home each session is on, to end it when that phone is removed.
Future<void> _addSessionPhones(Database db) async {
  await db.execute('ALTER TABLE session ADD COLUMN home_id TEXT');
  await db.execute('ALTER TABLE session ADD COLUMN member_id TEXT');
}

/// What each account has paid, and until when.
Future<void> _addPlans(Database db) async {
  await db.execute('ALTER TABLE account ADD COLUMN plan TEXT');
  await db.execute('ALTER TABLE account ADD COLUMN plan_until INTEGER');
  // The ones with a home could only connect it with the setup code.
  await db.execute(
    "UPDATE account SET plan = 'gift' "
    'WHERE id IN (SELECT owner_id FROM home)',
  );
}

/// What was bought in a store, to ask it again. Nothing about how it was paid.
Future<void> _addPurchases(Database db) async {
  for (final column in [
    'purchase_token TEXT',
    'plan_renews INTEGER',
    'plan_checked_at INTEGER',
  ]) {
    await db.execute('ALTER TABLE account ADD COLUMN $column');
  }
}
