import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:pherkcoffee/backend/database.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

const demoManagerToken = 'demo-manager-session';
const demoCashierToken = 'demo-cashier-session';
const demoCustomerToken = 'demo-customer-session';
const demoOtherManagerToken = 'demo-other-manager-session';
const demoPassword = 'Coffee123!';

class SqliteTestDatabase implements LoyaltyDatabase {
  SqliteTestDatabase._(this.db);
  final sqlite.Database db;
  Future<void> _tail = Future.value();

  @override
  Future<void> ping() async => db.select('SELECT 1');

  @override
  Future<T> transaction<T>(Future<T> Function(LoyaltyConnection) action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    await previous;
    try {
      db.execute('BEGIN IMMEDIATE');
      try {
        final result = await action(_SqliteConnection(db));
        db.execute('COMMIT');
        return result;
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    } finally {
      done.complete();
    }
  }

  factory SqliteTestDatabase.memory() {
    final database = sqlite.sqlite3.openInMemory();
    database.execute('PRAGMA foreign_keys = ON');
    database.execute('PRAGMA busy_timeout = 5000');
    return SqliteTestDatabase._(database);
  }

  factory SqliteTestDatabase.file(String path) {
    Directory(p.dirname(p.absolute(path))).createSync(recursive: true);
    final database = sqlite.sqlite3.open(path);
    database.execute('PRAGMA foreign_keys = ON');
    database.execute('PRAGMA journal_mode = WAL');
    database.execute('PRAGMA busy_timeout = 5000');
    return SqliteTestDatabase._(database);
  }

  void migrate({String migrationsDirectory = 'test/support/sqlite'}) {
    db.execute(
      'CREATE TABLE IF NOT EXISTS schema_migrations (version INTEGER PRIMARY KEY, applied_at TEXT NOT NULL)',
    );
    final directory = Directory(migrationsDirectory);
    if (!directory.existsSync()) {
      throw StateError('Migration directory not found: $migrationsDirectory');
    }
    final files =
        directory
            .listSync()
            .whereType<File>()
            .where((file) => p.extension(file.path) == '.sql')
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
    for (final file in files) {
      final name = p.basename(file.path);
      final version = int.tryParse(name.split('_').first);
      if (version == null) {
        throw StateError('Migration filename must start with a number: $name');
      }
      if (db.select('SELECT 1 FROM schema_migrations WHERE version = ?', [
        version,
      ]).isNotEmpty) {
        continue;
      }
      db.execute('BEGIN IMMEDIATE');
      try {
        db.execute(file.readAsStringSync());
        db.execute(
          'INSERT INTO schema_migrations(version, applied_at) VALUES (?, ?)',
          [version, DateTime.now().toUtc().toIso8601String()],
        );
        db.execute('COMMIT');
      } catch (_) {
        db.execute('ROLLBACK');
        rethrow;
      }
    }
  }

  /// Repeatable review fixtures. Rerunning never adds transactional rows or
  /// changes existing balances.
  void seedDemo() {
    final now = utcTimestamp(DateTime.now());
    final expiry = DateTime.now()
        .toUtc()
        .add(const Duration(days: 30))
        .toIso8601String();
    final passwordHash = hashPassword(demoPassword, iterations: 10000);
    db.execute('BEGIN IMMEDIATE');
    try {
      const cafes = [
        (
          1,
          'Bloom & Bean',
          'BKK1, Phnom Penh',
          'Neighborhood coffee and easy rewards.',
        ),
        (
          2,
          'Riverstone Cafe',
          'Riverside, Phnom Penh',
          'Slow mornings beside the river.',
        ),
        (
          3,
          'Sunday Roast',
          'Toul Tom Poung, Phnom Penh',
          'Good cold brew and warm company.',
        ),
      ];
      for (final cafe in cafes) {
        db.execute(
          '''INSERT INTO cafes(id, name, location, description) VALUES (?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET name=excluded.name, location=excluded.location, description=excluded.description''',
          [cafe.$1, cafe.$2, cafe.$3, cafe.$4],
        );
      }
      for (final id in [1, 2]) {
        db.execute(
          '''
          INSERT OR IGNORE INTO cafe_subscriptions(cafe_id, started_at, renews_at)
          VALUES (?, '2000-01-01T00:00:00.000000Z', '2099-01-01T00:00:00.000000Z')
          ''',
          [id],
        );
      }
      const accounts = [
        (1, 'owner@demo.test', 'Demo Manager'),
        (2, 'cashier@demo.test', 'Demo Cashier'),
        (3, 'customer@demo.test', 'Demo Customer'),
        (4, 'other-owner@demo.test', 'Riverstone Manager'),
        (5, 'newcustomer@demo.test', 'New Customer'),
      ];
      for (final account in accounts) {
        db.execute(
          '''INSERT INTO accounts(id, email, display_name, password_hash) VALUES (?, ?, ?, ?)
          ON CONFLICT(id) DO UPDATE SET email=excluded.email, display_name=excluded.display_name,
          password_hash=COALESCE(accounts.password_hash, excluded.password_hash)''',
          [account.$1, account.$2, account.$3, passwordHash],
        );
      }
      db.execute(
        "INSERT OR IGNORE INTO staff(cafe_id, account_id, role) VALUES (1, 1, 'manager')",
      );
      db.execute(
        "INSERT OR IGNORE INTO staff(cafe_id, account_id, role) VALUES (1, 2, 'staff')",
      );
      db.execute(
        "INSERT OR IGNORE INTO staff(cafe_id, account_id, role) VALUES (2, 4, 'manager')",
      );
      db.execute(
        "INSERT OR IGNORE INTO memberships(id, cafe_id, account_id, points_balance, public_member_id) VALUES (1, 1, 3, 0, 'M1028')",
      );
      db.execute(
        "INSERT OR IGNORE INTO memberships(id, cafe_id, account_id, points_balance, public_member_id) VALUES (2, 2, 3, 10, 'M2042')",
      );
      for (final entry in <(String, int)>[
        (demoManagerToken, 1),
        (demoCashierToken, 2),
        (demoCustomerToken, 3),
        (demoOtherManagerToken, 4),
      ]) {
        db.execute(
          'INSERT OR REPLACE INTO sessions(token_hash, account_id, expires_at) VALUES (?, ?, ?)',
          [hashSecret(entry.$1), entry.$2, expiry],
        );
      }
      for (final rule in const [
        (1, 1, 'FLOOR'),
        (2, 2, 'HALF_UP'),
        (3, 1, 'FLOOR'),
      ]) {
        db.execute(
          '''INSERT INTO cafe_earning_rules(cafe_id, points_per_dollar, rounding_mode, updated_at)
          VALUES (?, ?, ?, ?) ON CONFLICT(cafe_id) DO NOTHING''',
          [rule.$1, rule.$2, rule.$3, now],
        );
      }
      const rewards = [
        (1, 1, 'Free iced latte', 'Any regular iced latte', 20, 1),
        (2, 1, r'$2 off your order', 'Discount on one order', 50, 1),
        (3, 1, 'Free cookie', 'One house cookie', 12, 0),
        (4, 2, 'River cold brew', 'One regular cold brew', 25, 1),
        (5, 3, 'Sunday espresso', 'One espresso', 15, 1),
      ];
      for (final reward in rewards) {
        db.execute(
          '''INSERT INTO rewards(id, cafe_id, name, description, points_cost, is_active, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON CONFLICT(id) DO NOTHING''',
          [
            reward.$1,
            reward.$2,
            reward.$3,
            reward.$4,
            reward.$5,
            reward.$6,
            now,
            now,
          ],
        );
      }
      db.execute(
        '''INSERT OR IGNORE INTO purchases(id, cafe_id, membership_id, cashier_account_id,
          amount_cents, receipt_reference, receipt_normalized, awarded_points, rate_snapshot,
          rounding_snapshot, created_at) VALUES (900, 2, 2, 4, 500, 'SEED-RIVER-001',
          'SEED-RIVER-001', 10, 2, 'HALF_UP', ?)''',
        [now],
      );
      db.execute(
        '''INSERT OR IGNORE INTO points(id, cafe_id, membership_id, type, delta, purchase_id,
          description, created_at) VALUES (900, 2, 2, 'earned', 10, 900,
          'Counter purchase', ?)''',
        [now],
      );
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  }

  void dispose() => db.dispose();
}

class _SqliteConnection implements LoyaltyConnection {
  const _SqliteConnection(this.db);
  final sqlite.Database db;

  @override
  Future<List<Row>> select(
    String sql, [
    List<Object?> params = const [],
  ]) async => db.select(sql, params);

  @override
  Future<List<Row>> selectForUpdate(String sql, List<Object?> params) =>
      select(sql, params);

  @override
  Future<WriteResult> execute(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    try {
      db.execute(sql, params);
      return WriteResult(db.lastInsertRowId, db.updatedRows);
    } on sqlite.SqliteException catch (error) {
      if ({1555, 2067}.contains(error.extendedResultCode)) {
        throw const DuplicateKey();
      }
      rethrow;
    }
  }

  @override
  Future<bool> cafeExists(int cafeId, {required bool lock}) async =>
      db.select('SELECT id FROM cafes WHERE id = ?', [cafeId]).isNotEmpty;
}
