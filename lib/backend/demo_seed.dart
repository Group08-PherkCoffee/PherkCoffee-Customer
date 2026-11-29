import 'database.dart';
import 'mysql_database.dart';
import 'subscription.dart';

Future<void> seedDemo(
  MySqlDatabase database, {
  bool includeSubscriptions = true,
}) async {
  if (!database.name.endsWith('_demo')) {
    throw StateError(
      'Demo fixtures require a dedicated schema ending in _demo.',
    );
  }
  await database.transaction((db) async {
    final instant = DateTime.now().toUtc();
    final now = utcTimestamp(instant);
    final passwordHash = hashPassword('Coffee123!');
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
      await db.execute(
        '''INSERT INTO cafes(id, name, location, description) VALUES (?, ?, ?, ?)
          ON DUPLICATE KEY UPDATE id=cafes.id''',
        [cafe.$1, cafe.$2, cafe.$3, cafe.$4],
      );
      final stored = await db.select('SELECT name FROM cafes WHERE id=?', [
        cafe.$1,
      ]);
      if (stored.single['name'] != cafe.$2) {
        throw StateError(
          'Demo café IDs are already in use. Use a clean demo schema.',
        );
      }
    }
    if (includeSubscriptions) {
      final endsAt = utcTimestamp(demoSubscriptionEnd(instant));
      for (final cafeId in [1, 2]) {
        await db.execute(
          '''
          INSERT INTO cafe_subscriptions(cafe_id, started_at, renews_at)
          VALUES (?, ?, ?) ON DUPLICATE KEY UPDATE cafe_id=cafe_subscriptions.cafe_id
          ''',
          [cafeId, now, endsAt],
        );
      }
    }
    const accounts = [
      (1, 'owner@demo.test', 'Demo Manager'),
      (2, 'cashier@demo.test', 'Demo Cashier'),
      (3, 'customer@demo.test', 'Demo Customer'),
      (4, 'other-owner@demo.test', 'Riverstone Manager'),
      (5, 'newcustomer@demo.test', 'New Customer'),
    ];
    for (final account in accounts) {
      await db.execute(
        '''INSERT INTO accounts(id, email, display_name, password_hash) VALUES (?, ?, ?, ?)
          ON DUPLICATE KEY UPDATE id=accounts.id''',
        [account.$1, account.$2, account.$3, passwordHash],
      );
      final stored = await db.select('SELECT email FROM accounts WHERE id=?', [
        account.$1,
      ]);
      if (stored.singleOrNull?['email'] != account.$2) {
        throw StateError(
          'Demo account IDs are already in use. Use a clean demo schema.',
        );
      }
    }
    await db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (1, 1, 'manager') ON DUPLICATE KEY UPDATE cafe_id=staff.cafe_id",
    );
    await db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (1, 2, 'staff') ON DUPLICATE KEY UPDATE cafe_id=staff.cafe_id",
    );
    await db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (2, 4, 'manager') ON DUPLICATE KEY UPDATE cafe_id=staff.cafe_id",
    );
    await db.execute(
      "INSERT INTO memberships(id, cafe_id, account_id, points_balance, public_member_id) VALUES (1, 1, 3, 0, 'M1028') ON DUPLICATE KEY UPDATE id=memberships.id",
    );
    await db.execute(
      "INSERT INTO memberships(id, cafe_id, account_id, points_balance, public_member_id) VALUES (2, 2, 3, 10, 'M2042') ON DUPLICATE KEY UPDATE id=memberships.id",
    );
    const lowBalanceEmail = 'lowbalance@demo.test';
    await db.execute(
      '''INSERT INTO accounts(email, display_name, password_hash) VALUES (?, ?, ?)
         ON DUPLICATE KEY UPDATE id=accounts.id''',
      [lowBalanceEmail, 'Low Balance Customer', passwordHash],
    );
    final lowBalanceAccount = (await db.select(
      'SELECT id FROM accounts WHERE email=?',
      [lowBalanceEmail],
    )).single['id'];
    await db.execute(
      '''INSERT INTO memberships(cafe_id, account_id, points_balance, public_member_id)
         VALUES (1, ?, 0, 'M-DEMO-LOW') ON DUPLICATE KEY UPDATE id=memberships.id''',
      [lowBalanceAccount],
    );
    for (final rule in const [
      (1, 1, 'FLOOR'),
      (2, 2, 'HALF_UP'),
      (3, 1, 'FLOOR'),
    ]) {
      await db.execute(
        '''INSERT INTO cafe_earning_rules(cafe_id, points_per_dollar, rounding_mode, updated_at)
          VALUES (?, ?, ?, ?) ON DUPLICATE KEY UPDATE cafe_id=cafe_earning_rules.cafe_id''',
        [rule.$1, rule.$2, rule.$3, now],
      );
    }
    const rewards = [
      (1, 1, 'Free iced latte', 'Any regular iced latte', 20, 1),
      (2, 1, r'$2 off your order', 'Discount on one order', 50, 1),
      (3, 1, 'Free cookie', 'One house cookie', 12, 0),
      (4, 2, 'River cold brew', 'One regular cold brew', 10, 1),
      (5, 3, 'Sunday espresso', 'One espresso', 15, 1),
    ];
    for (final reward in rewards) {
      await db.execute(
        '''INSERT INTO rewards(id, cafe_id, name, description, points_cost, is_active, created_at, updated_at)
          VALUES (?, ?, ?, ?, ?, ?, ?, ?) ON DUPLICATE KEY UPDATE id=rewards.id''',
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
    await db.execute(
      '''INSERT INTO purchases(id, cafe_id, membership_id, cashier_account_id,
          amount_cents, receipt_reference, receipt_normalized, awarded_points, rate_snapshot,
          rounding_snapshot, created_at) VALUES (900, 2, 2, 4, 500, 'SEED-RIVER-001',
          'SEED-RIVER-001', 10, 2, 'HALF_UP', ?) ON DUPLICATE KEY UPDATE id=purchases.id''',
      [now],
    );
    await db.execute(
      '''INSERT INTO points(id, cafe_id, membership_id, type, delta, purchase_id,
          description, created_at) VALUES (900, 2, 2, 'earned', 10, 900,
          'Counter purchase', ?) ON DUPLICATE KEY UPDATE id=points.id''',
      [now],
    );
  });
}
