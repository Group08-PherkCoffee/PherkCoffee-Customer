import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pherkcoffee/backend/api.dart';
import 'package:pherkcoffee/backend/demo_seed.dart';
import 'package:pherkcoffee/backend/mysql_database.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

const _fixturePassword = 'ReviewOnly1!';
typedef Json = Map<String, dynamic>;

void main() {
  final env = Platform.environment;
  final schema = env['PHERK_TEST_MYSQL_SCHEMA'];
  final upgradeSchema = env['PHERK_TEST_MYSQL_UPGRADE_SCHEMA'];
  if (schema == null && upgradeSchema == null) {
    test(
      'MySQL foundation integration',
      () {},
      skip: 'Set the two PHERK_TEST_MYSQL schema variables to opt in.',
    );
    return;
  }

  MySqlDatabase openDatabase(String? name) {
    final host = env['PHERK_DB_HOST'] ?? '127.0.0.1';
    if (name == null ||
        !RegExp(r'^pherk_[a-z0-9_]+_demo$').hasMatch(name) ||
        name == env['PHERK_DB_NAME'] ||
        !{'127.0.0.1', 'localhost', '::1'}.contains(host)) {
      throw StateError('Use a separate loopback pherk_*_demo test schema.');
    }
    return MySqlDatabase(
      host: host,
      port: int.parse(env['PHERK_DB_PORT'] ?? '3306'),
      name: name,
      user: env['PHERK_DB_USER']!,
      password: env['PHERK_DB_PASSWORD'] ?? '',
      tls: env['PHERK_DB_TLS'] != 'false',
      caFile: env['PHERK_DB_CA_FILE'],
    );
  }

  test('fresh migration, ordered history, seed, restart and additive upgrade', () async {
    expect(schema, isNot(upgradeSchema));
    final database = openDatabase(schema);
    final upgrade = openDatabase(upgradeSchema);
    addTearDown(database.close);
    addTearDown(upgrade.close);
    final directory = await Directory.systemTemp.createTemp('pherk-migration-');
    addTearDown(() => directory.delete(recursive: true));
    await File('migrations/001_loyalty_schema.sql')
        .copy('${directory.path}/001_loyalty_schema.sql');

    await upgrade.migrate(directory: directory.path);
    await seedDemo(upgrade, includeSubscriptions: false);
    final before = await upgrade.transaction(
      (db) => db.select('SELECT * FROM memberships ORDER BY id'),
    );
    final history = await upgrade.transaction(
      (db) => db.select(
        'SELECT version, applied_at FROM schema_migrations ORDER BY version',
      ),
    );
    expect(history.map((row) => row['version']), [1]);
    await File('migrations/002_active_staff_assignments.sql')
        .copy('${directory.path}/002_active_staff_assignments.sql');
    await upgrade.migrate(directory: directory.path);
    expect(
      await upgrade.transaction(
        (db) => db.select('SELECT * FROM memberships ORDER BY id'),
      ),
      before,
    );
    // Build a previously committed redemption in the Phase 3 schema. The
    // current HTTP service expects migration 003 before accepting requests.
    const recordedAt = '2026-11-18T08:00:00.000000Z';
    await upgrade.transaction((db) async {
      final request = await db.execute(
        '''
        INSERT INTO redemption_requests(cafe_id, membership_id, reward_id,
          token_hash, reward_name_snapshot, points_cost_snapshot, created_at,
          expires_at, consumed_at)
        VALUES (2, 2, 4, REPEAT('a',64), 'River cold brew', 10, ?, ?, ?)
        ''',
        [recordedAt, '2026-11-18T08:05:00.000000Z', recordedAt],
      );
      final redemption = await db.execute(
        '''
        INSERT INTO redemptions(cafe_id, membership_id, reward_id, request_id,
          reward_name_snapshot, points_spent, cashier_account_id, confirmed_at)
        VALUES (2, 2, 4, ?, 'River cold brew', 10, 4, ?)
        ''',
        [request.insertId, recordedAt],
      );
      await db.execute(
        '''
        INSERT INTO points(cafe_id,membership_id,type,delta,redemption_id,description,created_at)
        VALUES (2,2,'redeemed',-10,?,'Historical reward',?)
        ''',
        [redemption.insertId, recordedAt],
      );
      await db.execute('UPDATE memberships SET points_balance=0 WHERE id=2');
    });
    const historicalTables = [
      'cafes',
      'accounts',
      'staff',
      'memberships',
      'purchases',
      'redemptions',
      'points',
    ];
    Future<Map<String, Object>> snapshot() => upgrade.transaction(
      (db) async => {
        for (final table in historicalTables)
          table: await db.select('SELECT * FROM $table'),
      },
    );
    final phase3 = await snapshot();
    await upgrade.migrate();
    expect(await snapshot(), phase3);
    expect(
      await upgrade.transaction(
        (db) => db.select('SELECT * FROM cafe_subscriptions'),
      ),
      isEmpty,
    );
    final afterUpgrade = await upgrade.transaction(
      (db) => db.select(
        'SELECT version, applied_at FROM schema_migrations ORDER BY version',
      ),
    );
    expect(afterUpgrade.map((row) => row['version']), [1, 2, 3]);
    expect(afterUpgrade.first, history.first);
    expect(
      await upgrade.transaction(
        (db) => db.select('''
      SELECT DISTINCT INDEX_NAME AS name FROM information_schema.STATISTICS
      WHERE TABLE_SCHEMA=DATABASE() AND INDEX_NAME IN ('purchases_owner_report','redemptions_owner_report')
    '''),
      ),
      unorderedEquals([
        {'name': 'purchases_owner_report'},
        {'name': 'redemptions_owner_report'},
      ]),
    );
    await expectLater(
      upgrade.transaction(
        (db) => db.execute(
          'INSERT INTO cafe_subscriptions VALUES (999999,?,?)',
          ['2026-01-01T00:00:00.000000Z', '2026-02-01T00:00:00.000000Z'],
        ),
      ),
      throwsException,
    );
    expect(
      await upgrade.transaction(
        (db) => db.select('SELECT is_active FROM staff'),
      ),
      everyElement(containsPair('is_active', 1)),
    );

    // Replay both migrations after their DDL was committed.
    await upgrade.transaction(
      (db) =>
          db.execute('DELETE FROM schema_migrations WHERE version IN (2,3)'),
    );
    await upgrade.migrate();
    expect(
      await upgrade.transaction(
        (db) =>
            db.select('SELECT version FROM schema_migrations ORDER BY version'),
      ),
      [
        {'version': 1},
        {'version': 2},
        {'version': 3},
      ],
    );

    await database.migrate();
    final versions = await database.transaction(
      (db) => db.select(
        'SELECT version, applied_at FROM schema_migrations ORDER BY version',
      ),
    );
    expect(versions.map((row) => row['version']), [1, 2, 3]);
    await database.migrate();
    expect(
      await database.transaction(
        (db) => db.select(
          'SELECT version, applied_at FROM schema_migrations ORDER BY version',
        ),
      ),
      versions,
    );
    await seedDemo(database);
    await seedDemo(database);
    final eligible = await database.transaction(
      (db) => db.select('''
      SELECT m.points_balance FROM memberships m JOIN rewards r ON r.cafe_id=m.cafe_id
      WHERE m.account_id=3 AND r.is_active=1 AND m.points_balance>=r.points_cost
    '''),
    );
    expect(eligible, isNotEmpty);
    expect(
      await database.transaction(
        (db) => db.select('''SELECT m.points_balance FROM memberships m JOIN accounts a ON a.id=m.account_id
               WHERE a.email='lowbalance@demo.test' AND m.cafe_id=1'''),
      ),
      [containsPair('points_balance', 0)],
    );
    expect(
      await database.transaction((db) => db.select('SELECT id FROM cafes')),
      hasLength(3),
    );
    expect(
      await database.transaction(
        (db) => db.select('SELECT id FROM rewards WHERE is_active=0'),
      ),
      hasLength(1),
    );
    expect(
      await database.transaction(
        (db) => db.select('SELECT id FROM purchases WHERE cafe_id=3'),
      ),
      isEmpty,
    );
    await expectLater(
      database.transaction(
        (db) => db.execute(
          "INSERT INTO memberships(cafe_id, account_id, public_member_id) VALUES (2, 3, 'DUPLICATE-MEMBER')",
        ),
      ),
      throwsException,
    );
    await expectLater(
      database.transaction(
        (db) => db.execute(
          "INSERT INTO staff(cafe_id, account_id, role) VALUES (1, 99999, 'staff')",
        ),
      ),
      throwsException,
    );
  });

  test('real HTTP sessions, café registration, lookup and staff lifecycle on MySQL', () async {
    final database = openDatabase(schema);
    addTearDown(database.close);
    final api = await _Api.start(database);
    addTearDown(api.close);
    await api.call('GET', '/health', status: 200);
    await api.call('GET', '/ready', status: 200);
    final before = await api.call('GET', '/api/v1/cafes', status: 200);
    expect(before['cafes'], hasLength(2));
    await api.call('GET', '/api/v1/me', status: 401);
    await api.call('GET', '/api/v1/me', status: 401, token: 'invalid');
    final initial = await api.createCafe('north');
    final other = await api.createCafe('south');
    final owner = initial.token;
    final cafe = '/api/v1/cafes/${initial.id}';
    final otherCafe = '/api/v1/cafes/${other.id}';
    final assignments = '$cafe/manage/staff';
    await api.call(
      'POST',
      '/api/v1/cafes',
      status: 409,
      body: {
        'owner': {
          'name': 'Duplicate manager',
          'email': ' ${initial.email.toUpperCase()} ',
          'password': _fixturePassword,
        },
        'cafe': {'name': 'Duplicate café'},
      },
    );
    await api.call('GET', '$otherCafe/dashboard', status: 403, token: owner);
    final rule = await api.call(
      'GET',
      '$cafe/earning-rule',
      status: 200,
      token: owner,
    );
    expect(rule['earningRule'], containsPair('pointsPerDollar', 1));
    expect(rule['earningRule'], containsPair('roundingMode', 'FLOOR'));
    final empty = await api.call(
      'GET',
      '$cafe/dashboard',
      status: 200,
      token: owner,
    );
    expect((empty['metrics'] as Map).values, everyElement(0));

    final staffEmail = api.email('counter');
    final staff = await api.call(
      'POST',
      assignments,
      status: 201,
      token: owner,
      body: {
        'name': 'Test Cashier',
        'email': staffEmail,
        'password': _fixturePassword,
      },
    );
    final accountId = staff['staff']['accountId'];
    await database.transaction(
      (db) => db.execute(
        "INSERT INTO staff(cafe_id, account_id, role) VALUES (?, ?, 'staff')",
        [other.id, accountId],
      ),
    );
    final cashier = await api.login(staffEmail);
    await api.call('GET', assignments, status: 403, token: cashier);
    await api.call(
      'DELETE',
      '$assignments/$accountId',
      status: 403,
      token: cashier,
    );
    await api.call('GET', '$otherCafe/manage/staff', status: 403, token: owner);
    await api.call(
      'DELETE',
      '$assignments/${initial.ownerId}',
      status: 404,
      token: owner,
    );
    await api.call('PUT', '$cafe/earning-rule', status: 403, token: cashier);
    await api.call('POST', '$cafe/manage/rewards', status: 403, token: cashier);
    final customer = await api.createCustomer('member');
    final another = await api.createCustomer('other-member');
    final first = await api.join(cafe, customer);
    final second = await api.join(otherCafe, customer);
    expect(first['memberId'], isNot(second['memberId']));
    await api.call('GET', '$cafe/membership', status: 404, token: another);
    await api.call(
      'GET',
      '$cafe/membership/activity',
      status: 404,
      token: another,
    );
    final lookup = await api.call(
      'POST',
      '$cafe/members/lookup',
      status: 200,
      token: cashier,
      body: {'qrPayload': first['qrPayload']},
    );
    expect(lookup['member']['memberId'], first['memberId']);
    for (final memberId in [second['memberId'], 'UNKNOWN']) {
      await api.call(
        'POST',
        '$cafe/members/lookup',
        status: 404,
        token: cashier,
        body: {'memberId': memberId},
      );
    }
    await api.call(
      'POST',
      '$cafe/members/lookup',
      status: 400,
      token: cashier,
      body: {'qrPayload': 'PHERK_MEMBER:'},
    );
    await api.call(
      'POST',
      '$cafe/members/lookup',
      status: 403,
      token: another,
      body: {'memberId': first['memberId']},
    );

    final purchase = await api.purchase(
      cafe,
      cashier,
      first['memberId'],
      2500,
      'staff-history',
    );
    expect(purchase['purchase']['awardedPoints'], 25);
    final reward = await api.reward(cafe, owner, 20);
    final issued = await api.issue(cafe, customer, reward);
    await api.call(
      'POST',
      '$cafe/redemption-preview',
      status: 200,
      token: cashier,
      body: {'token': issued['qrPayload']},
    );
    await api.call(
      'POST',
      '$cafe/redemptions',
      status: 201,
      token: cashier,
      body: {'token': issued['qrPayload']},
    );
    await api.call(
      'DELETE',
      '$assignments/$accountId',
      status: 204,
      token: owner,
    );
    await api.call(
      'DELETE',
      '$assignments/$accountId',
      status: 204,
      token: owner,
    );
    final list = await api.call('GET', assignments, status: 200, token: owner);
    expect(list['staff'], [containsPair('isActive', false)]);
    final roles = (await api.call(
      'GET',
      '/api/v1/me',
      status: 200,
      token: cashier,
    ))['user']['roles'];
    expect(roles, [containsPair('cafeId', other.id)]);
    await api.call(
      'POST',
      '$otherCafe/members/lookup',
      status: 200,
      token: cashier,
      body: {'memberId': second['memberId']},
    );
    await api.call('POST', '$cafe/members/lookup', status: 403, token: cashier);
    await api.call('POST', '$cafe/purchases', status: 403, token: cashier);
    await api.call(
      'POST',
      '$cafe/redemption-preview',
      status: 403,
      token: cashier,
    );
    await api.call('POST', '$cafe/redemptions', status: 403, token: cashier);
    expect(
      await database.transaction(
        (db) => db.select(
          'SELECT id FROM purchases WHERE cashier_account_id=?',
          [accountId],
        ),
      ),
      hasLength(1),
    );
    expect(
      await database.transaction(
        (db) => db.select(
          'SELECT id FROM redemptions WHERE cashier_account_id=?',
          [accountId],
        ),
      ),
      hasLength(1),
    );
    await api.call(
      'DELETE',
      '/api/v1/sessions/current',
      status: 204,
      token: cashier,
    );
    await api.call('GET', '/api/v1/me', status: 401, token: cashier);
    await api.call(
      'POST',
      '/api/v1/sessions',
      status: 401,
      body: {'email': staffEmail, 'password': 'wrong'},
    );
  });

  test(
    'MySQL purchase retries, rounding, rollback and reconciliation',
    () async {
      final database = openDatabase(schema);
      addTearDown(database.close);
      final api = await _Api.start(database);
      addTearDown(api.close);
      final owner = await api.createCafe('purchase');
      final cafe = '/api/v1/cafes/${owner.id}';
      final customer = await api.createCustomer('purchase');
      final member = await api.join(cafe, customer);
      final id = member['memberId'] as String;
      final token = owner.token;
      const receipt = 'SAME-RECEIPT';
      for (final body in [
        {'memberId': id, 'amountCents': 0, 'receiptReference': receipt},
        {'memberId': id, 'amountCents': 100},
      ]) {
        await api.call(
          'POST',
          '$cafe/purchases',
          status: 400,
          token: token,
          body: body,
        );
      }
      await api.purchase(cafe, token, 'UNKNOWN', 100, receipt, status: 404);
      await api.purchase(cafe, token, 'M2042', 100, receipt, status: 404);
      await api.purchase(cafe, customer, id, 100, receipt, status: 403);
      final first = await api.purchase(cafe, token, id, 99, 'zero');
      expect(first['purchase']['awardedPoints'], 0);
      final races = await Future.wait([
        api.purchase(cafe, token, id, 475, receipt, status: [200, 201]),
        api.purchase(
          cafe,
          token,
          id,
          475,
          ' same-receipt ',
          status: [200, 201],
        ),
      ]);
      expect(
        races.map((result) => result['replayed']),
        unorderedEquals([false, true]),
      );
      expect(
        races.map((result) => result['purchase']['id']).toSet(),
        hasLength(1),
      );
      expect(races.first['purchase']['awardedPoints'], 4);
      await api.purchase(cafe, token, id, 500, receipt, status: 409);
      await api.call(
        'PUT',
        '$cafe/earning-rule',
        status: 400,
        token: token,
        body: {'pointsPerDollar': 0, 'roundingMode': 'HALF_UP'},
      );
      await api.call(
        'PUT',
        '$cafe/earning-rule',
        status: 200,
        token: token,
        body: {'pointsPerDollar': 2, 'roundingMode': 'HALF_UP'},
      );
      final round = await api.purchase(cafe, token, id, 475, 'ROUND');
      expect(round['purchase']['awardedPoints'], 10);
      final replay = await api.purchase(
        cafe,
        token,
        id,
        475,
        receipt,
        status: 200,
      );
      expect(replay['purchase']['awardedPoints'], 4);

      await _fault(database, 'reject_purchase_ledger', 'points', () async {
        await api.purchase(cafe, token, id, 100, 'ROLLBACK', status: 500);
      });
      final dashboard = await api.call(
        'GET',
        '$cafe/dashboard',
        status: 200,
        token: token,
      );
      expect(dashboard['metrics'], containsPair('recordedPurchases', 3));
      expect(dashboard['metrics'], containsPair('totalPointsIssued', 14));
      await seedDemo(database);
      await _expectLedger(database, owner.id, 14, entries: 2);

      final failedEmail = api.email('rollback-owner');
      await _fault(
        database,
        'reject_initial_rule',
        'cafe_earning_rules',
        () async {
          await api.call(
            'POST',
            '/api/v1/cafes',
            status: 500,
            body: {
              'owner': {
                'name': 'Rollback Owner',
                'email': failedEmail,
                'password': _fixturePassword,
              },
              'cafe': {'name': failedEmail},
            },
          );
        },
      );
      expect(
        await database.transaction(
          (db) =>
              db.select('SELECT id FROM accounts WHERE email=?', [failedEmail]),
        ),
        isEmpty,
      );
      expect(
        await database.transaction(
          (db) => db.select('SELECT id FROM cafes WHERE name=?', [failedEmail]),
        ),
        isEmpty,
      );
    },
  );

  test(
    'MySQL redemption expiry, contention, post-issuance changes and rollback',
    () async {
      final database = openDatabase(schema);
      addTearDown(database.close);
      var clock = DateTime.now().toUtc();
      final api = await _Api.start(database, clock: () => clock);
      addTearDown(api.close);
      final owner = await api.createCafe('redeem');
      final cafe = '/api/v1/cafes/${owner.id}';
      final other = await api.createCafe('other-redeem');
      final otherCafe = '/api/v1/cafes/${other.id}';
      final customer = await api.createCustomer('redeem');
      final member = await api.join(cafe, customer);
      final token = owner.token;
      final reward = await api.reward(cafe, token, 20);
      await api.issue(cafe, customer, reward, status: 409);
      await api.purchase(
        cafe,
        token,
        member['memberId'] as String,
        3000,
        'FUND',
      );
      await api.call(
        'PATCH',
        '$cafe/manage/rewards/$reward',
        status: 200,
        token: token,
        body: {'isActive': false},
      );
      await api.issue(cafe, customer, reward, status: 409);
      await api.call(
        'PATCH',
        '$cafe/manage/rewards/$reward',
        status: 200,
        token: token,
        body: {'isActive': true},
      );
      final expired = await api.issue(cafe, customer, reward);
      clock = clock.add(const Duration(minutes: 6));
      await api.call(
        'POST',
        '$cafe/redemption-preview',
        status: 410,
        token: token,
        body: {'token': expired['qrPayload']},
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 410,
        token: token,
        body: {'token': expired['qrPayload']},
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 404,
        token: token,
        body: {'token': 'invalid'},
      );
      final paused = await api.issue(cafe, customer, reward);
      await api.call(
        'PATCH',
        '$cafe/manage/rewards/$reward',
        status: 200,
        token: token,
        body: {'isActive': false},
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 409,
        token: token,
        body: {'token': paused['qrPayload']},
        error: 'REWARD_UNAVAILABLE',
      );
      await api.call(
        'PATCH',
        '$cafe/manage/rewards/$reward',
        status: 200,
        token: token,
        body: {'isActive': true, 'pointsCost': 21},
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 409,
        token: token,
        body: {'token': paused['qrPayload']},
        error: 'REWARD_CHANGED',
      );
      final request = await api.issue(cafe, customer, reward);
      final competitor = await api.issue(cafe, customer, reward);
      final qr = {'token': request['qrPayload']};
      await _expectLedger(database, owner.id, 30, entries: 1);
      await api.call(
        'POST',
        '$otherCafe/redemptions',
        status: 404,
        token: other.token,
        body: qr,
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 403,
        token: customer,
        body: qr,
      );
      await api.call(
        'POST',
        '$cafe/redemption-preview',
        status: 200,
        token: token,
        body: qr,
      );
      await _fault(database, 'reject_redemption_ledger', 'points', () async {
        await api.call(
          'POST',
          '$cafe/redemptions',
          status: 500,
          token: token,
          body: qr,
        );
      });
      await _expectLedger(database, owner.id, 30, entries: 1);
      expect(
        await database.transaction(
          (db) => db.select('SELECT id FROM redemptions WHERE cafe_id=?', [
            owner.id,
          ]),
        ),
        isEmpty,
      );
      expect(
        await database.transaction(
          (db) => db.select(
            'SELECT consumed_at FROM redemption_requests WHERE id=?',
            [request['requestId']],
          ),
        ),
        [containsPair('consumed_at', isNull)],
      );

      final sameRequest = await Future.wait([
        api.call(
          'POST',
          '$cafe/redemptions',
          status: [200, 201],
          token: token,
          body: qr,
        ),
        api.call(
          'POST',
          '$cafe/redemptions',
          status: [200, 201],
          token: token,
          body: qr,
        ),
      ]);
      expect(
        sameRequest.where((result) => result.containsKey('pointsSpent')),
        hasLength(1),
      );
      expect(
        sameRequest.where((result) => result['replayed'] == true),
        hasLength(1),
      );
      expect(
        sameRequest.map((result) => result['redemptionId']).toSet(),
        hasLength(1),
      );
      await api.call(
        'POST',
        '$cafe/redemption-preview',
        status: 409,
        token: token,
        body: qr,
        error: 'QR_ALREADY_USED',
      );
      await api.call(
        'POST',
        '$cafe/redemptions',
        status: 409,
        token: token,
        body: {'token': competitor['qrPayload']},
        error: 'INSUFFICIENT_POINTS',
      );
      await _expectLedger(database, owner.id, 9, entries: 2);

      await api.purchase(
        cafe,
        token,
        member['memberId'] as String,
        2100,
        'SECOND-PURCHASE',
      );
      final left = await api.issue(cafe, customer, reward);
      final right = await api.issue(cafe, customer, reward);
      final results = await Future.wait([
        for (final item in [left, right])
          api.call(
            'POST',
            '$cafe/redemptions',
            status: [201, 409],
            token: token,
            body: {'token': item['qrPayload']},
          ),
      ]);
      expect(
        results.where((result) => result.containsKey('pointsSpent')),
        hasLength(1),
      );
      expect(
        results.where(
          (result) => result['error']?['code'] == 'INSUFFICIENT_POINTS',
        ),
        hasLength(1),
      );
      expect(
        await database.transaction(
          (db) => db.select('SELECT id FROM redemptions WHERE cafe_id=?', [
            owner.id,
          ]),
        ),
        hasLength(2),
      );
      await _expectLedger(database, owner.id, 9, entries: 4);
    },
  );
  test('MySQL owner reporting reconciles dated history, roles and simulated activation', () async {
    final database = openDatabase(schema);
    addTearDown(database.close);
    final boundary = DateTime.utc(2026, 11, 28, 17);
    var clock = boundary.subtract(const Duration(microseconds: 1));
    final api = await _Api.start(database, clock: () => clock);
    addTearDown(api.close);
    final owner = await api.createCafe('reports');
    final other = await api.createCafe('empty-reports');
    final cafe = '/api/v1/cafes/${owner.id}';
    final otherCafe = '/api/v1/cafes/${other.id}';
    final manager = owner.token;
    final customer = await api.createCustomer('reports');
    final member = (await api.join(cafe, customer))['memberId'] as String;
    final staff = await api.call(
      'POST',
      '$cafe/manage/staff',
      status: 201,
      token: manager,
      body: {
        'name': 'Reporting Cashier',
        'email': api.email('reports-counter'),
        'password': _fixturePassword,
      },
    );
    final staffId = staff['staff']['accountId'];
    final cashier = await api.login(api.email('reports-counter'));
    await api.purchase(cafe, cashier, member, 2400, 'BEFORE-DAY');

    clock = boundary;
    await api.call(
      'PUT',
      '$cafe/earning-rule',
      status: 200,
      token: manager,
      body: {'pointsPerDollar': 2, 'roundingMode': 'HALF_UP'},
    );
    final first = await api.purchase(cafe, cashier, member, 425, 'IN-DAY-A');
    final second = await api.purchase(cafe, cashier, member, 200, 'IN-DAY-B');
    expect(
      (await api.purchase(
        cafe,
        cashier,
        member,
        425,
        'IN-DAY-A',
        status: 200,
      ))['replayed'],
      true,
    );
    final reward = await api.reward(cafe, manager, 20);
    final consumed = await api.issue(cafe, customer, reward);
    final pending = await api.issue(cafe, customer, reward);
    await api.call(
      'POST',
      '$cafe/redemption-preview',
      status: 200,
      token: cashier,
      body: {'token': pending['qrPayload']},
    );
    final result = await api.call(
      'POST',
      '$cafe/redemptions',
      status: 201,
      token: cashier,
      body: {'token': consumed['qrPayload']},
    );
    expect(
      (await api.call(
        'POST',
        '$cafe/redemptions',
        status: 200,
        token: cashier,
        body: {'token': consumed['qrPayload']},
      ))['replayed'],
      true,
    );
    await api.call(
      'PATCH',
      '$cafe/manage/rewards/$reward',
      status: 200,
      token: manager,
      body: {'name': 'Changed reward', 'pointsCost': 99},
    );

    clock = boundary.add(const Duration(days: 1));
    final renewedManager = await api.login(owner.email);
    final expiredCashier = cashier;
    final freshCashier = await api.login(api.email('reports-counter'));
    await api.purchase(cafe, freshCashier, member, 100, 'AFTER-DAY');
    await api.call(
      'DELETE',
      '$cafe/manage/staff/$staffId',
      status: 204,
      token: renewedManager,
    );

    const day = 'startDate=2026-11-29&endDate=2026-11-29';
    final dashboard = await api.call(
      'GET',
      '$cafe/dashboard?$day',
      status: 200,
      token: renewedManager,
    );
    expect(dashboard['metrics'], {
      'totalMembers': 1,
      'recordedPurchases': 2,
      'totalPurchaseCents': 625,
      'totalPointsIssued': 13,
      'confirmedRedemptions': 1,
      'totalPointsRedeemed': 20,
    });
    expect(dashboard['timeSeries'], [
      {
        'startDate': '2026-11-29',
        'endDate': '2026-11-29',
        'purchaseCents': 625,
        'pointsIssued': 13,
        'pointsRedeemed': 20,
      },
    ]);
    final neighbors = await api.call(
      'GET',
      '$cafe/dashboard?startDate=2026-11-27&endDate=2026-11-30',
      status: 200,
      token: renewedManager,
    );
    final chart = neighbors['timeSeries'] as List;
    expect(chart.map((row) => row['purchaseCents']), [0, 2400, 625, 100]);
    expect(chart.map((row) => row['pointsIssued']), [0, 24, 13, 2]);
    expect(chart.map((row) => row['pointsRedeemed']), [0, 0, 20, 0]);
    final long = await api.call(
      'GET',
      '$cafe/dashboard?startDate=2026-01-01&endDate=2026-12-31',
      status: 200,
      token: renewedManager,
    );
    final compressed = long['timeSeries'] as List;
    expect(compressed.length, lessThanOrEqualTo(60));
    expect(compressed.first['startDate'], '2026-01-01');
    expect(compressed.last['endDate'], '2026-12-31');
    for (final (series, metric) in [
      ('purchaseCents', 'totalPurchaseCents'),
      ('pointsIssued', 'totalPointsIssued'),
      ('pointsRedeemed', 'totalPointsRedeemed'),
    ]) {
      expect(
        compressed.fold<int>(0, (sum, row) => sum + (row[series] as int)),
        long['metrics'][metric],
      );
    }
    final blank = await api.call(
      'GET',
      '$otherCafe/dashboard?$day',
      status: 200,
      token: await api.login(other.email),
    );
    expect(
      (blank['timeSeries'] as List).single,
      containsPair('purchaseCents', 0),
    );
    expect(
      (blank['timeSeries'] as List).single,
      containsPair('pointsIssued', 0),
    );
    expect(
      (blank['timeSeries'] as List).single,
      containsPair('pointsRedeemed', 0),
    );

    expect((dashboard['recentActivity'] as List).map((row) => row['type']), [
      'purchase',
      'purchase',
      'redemption',
    ]);
    expect(
      (await api.call(
        'GET',
        '$otherCafe/dashboard',
        status: 200,
        token: await api.login(other.email),
      ))['metrics'].values,
      everyElement(0),
    );

    final history = '$cafe/manage/purchases';
    final page = await api.call(
      'GET',
      '$history?$day&limit=1',
      status: 200,
      token: renewedManager,
    );
    expect(
      (page['records'] as List).single,
      allOf(
        containsPair('id', second['purchase']['id']),
        containsPair('staffName', 'Reporting Cashier'),
        containsPair('staffAccountId', staffId),
      ),
    );
    final cursor = Uri.encodeQueryComponent(page['nextCursor'] as String);
    final next = await api.call(
      'GET',
      '$history?$day&limit=1&cursor=$cursor',
      status: 200,
      token: renewedManager,
    );
    expect(
      (next['records'] as List).single,
      allOf(
        containsPair('id', first['purchase']['id']),
        containsPair('amountCents', 425),
        containsPair('awardedPoints', 9),
        containsPair('pointsPerDollar', 2),
        containsPair('roundingMode', 'HALF_UP'),
      ),
    );
    expect(next['nextCursor'], isNull);
    final all = await api.call(
      'GET',
      history,
      status: 200,
      token: renewedManager,
    );
    expect(
      (all['records'] as List).last,
      allOf(
        containsPair('receiptReference', 'BEFORE-DAY'),
        containsPair('pointsPerDollar', 1),
        containsPair('roundingMode', 'FLOOR'),
      ),
    );
    final completed = await api.call(
      'GET',
      '$cafe/manage/redemptions?$day',
      status: 200,
      token: renewedManager,
    );
    expect(
      (completed['records'] as List).single,
      allOf(
        containsPair('id', result['redemptionId']),
        containsPair('rewardName', 'Integration reward'),
        containsPair('pointsSpent', 20),
        containsPair('staffAccountId', staffId),
        isNot(contains('token')),
      ),
    );
    for (final invalid in [
      'startDate=2026-11-30&endDate=2026-11-29',
      'startDate=2026-11-29',
      'startDate=2026-02-30&endDate=2026-11-29',
      'limit=101',
      'cursor=bad',
    ]) {
      await api.call(
        'GET',
        '$history?$invalid',
        status: 400,
        token: renewedManager,
        error: 'VALIDATION_ERROR',
      );
    }
    final activeCustomer = await api.login(api.email('customer-reports'));
    final subscription = '$cafe/manage/subscription';
    for (final path in [
      history,
      '$cafe/manage/redemptions',
      '$cafe/dashboard',
      subscription,
    ]) {
      await api.call('GET', path, status: 401);
      await api.call('GET', path, status: 401, token: 'bad');
      await api.call('GET', path, status: 401, token: expiredCashier);
      await api.call('GET', path, status: 403, token: activeCustomer);
      await api.call('GET', path, status: 403, token: freshCashier);
      await api.call(
        'GET',
        path.replaceFirst(cafe, otherCafe),
        status: 403,
        token: renewedManager,
      );
    }
    await database.transaction(
      (db) => db.execute(
        'UPDATE staff SET is_active=0 WHERE cafe_id=? AND account_id=?',
        [owner.id, owner.ownerId],
      ),
    );
    await api.call('GET', history, status: 403, token: renewedManager);
    await database.transaction(
      (db) => db.execute(
        'UPDATE staff SET is_active=1 WHERE cafe_id=? AND account_id=?',
        [owner.id, owner.ownerId],
      ),
    );
    for (final token in [activeCustomer, freshCashier]) {
      await api.call('POST', subscription, status: 403, token: token);
    }
    await api.call(
      'POST',
      '$otherCafe/manage/subscription',
      status: 403,
      token: renewedManager,
    );

    // A one-cent transaction at 2 points/USD earns zero points but remains in the value chart.
    await api.purchase(cafe, renewedManager, member, 1, 'ZERO-AWARD');
    final zeroAward = await api.call(
      'GET',
      '$cafe/dashboard?startDate=2026-11-30&endDate=2026-11-30',
      status: 200,
      token: renewedManager,
    );
    expect(
      (zeroAward['timeSeries'] as List).single,
      allOf(
        containsPair('purchaseCents', 101),
        containsPair('pointsIssued', 2),
      ),
    );

    clock = DateTime.utc(2027, 1, 30, 18);
    final planOwner = await api.createCafe('subscription', activate: false);
    final januaryManager = planOwner.token;
    final planPath = '/api/v1/cafes/${planOwner.id}/manage/subscription';
    final before = await api.call(
      'GET',
      planPath,
      status: 200,
      token: januaryManager,
    );
    expect(
      before['subscription'],
      allOf(
        containsPair('status', 'NOT_ACTIVATED'),
        containsPair('monthlyPriceCents', 1499),
      ),
    );
    final activated = await Future.wait([
      for (var i = 0; i < 2; i++)
        api.call('POST', planPath, status: 200, token: januaryManager),
    ]);
    final active = activated.first;
    expect(activated.last, active);
    expect(
      active['subscription'],
      allOf(
        containsPair('status', 'ACTIVE'),
        containsPair('renewsAt', '2027-02-27T18:00:00.000000Z'),
      ),
    );
    expect(
      await api.call('GET', planPath, status: 200, token: januaryManager),
      active,
    );
    final persisted = await database.transaction(
      (db) => db.select(
        'SELECT cafe_id, started_at FROM cafe_subscriptions WHERE cafe_id=?',
        [planOwner.id],
      ),
    );
    expect(persisted.single['cafe_id'], planOwner.id);
    expect(persisted.single['started_at'], active['subscription']['startedAt']);
    clock = DateTime.parse(active['subscription']['renewsAt'] as String);
    final februaryManager = await api.login(planOwner.email);
    final expired = await api.call(
      'GET',
      planPath,
      status: 200,
      token: februaryManager,
    );
    expect(expired['subscription'], containsPair('status', 'EXPIRED'));
    expect(
      await api.call('POST', planPath, status: 200, token: februaryManager),
      expired,
    );
    await _expectLedger(database, owner.id, 19, entries: 5);
  }, timeout: const Timeout(Duration(minutes: 2)));
  test(
    'MySQL café preparation, activation, expiry and authorized replay',
    () async {
      final database = openDatabase(schema);
      addTearDown(database.close);
      var clock = DateTime.utc(2026, 11, 28, 8);
      final api = await _Api.start(database, clock: () => clock);
      addTearDown(api.close);
      final owner = await api.createCafe('availability', activate: false);
      final base = '/api/v1/cafes/${owner.id}';
      final subscription = '$base/manage/subscription';
      final customer = await api.createCustomer('availability');
      final staffEmail = api.email('availability-counter');
      final staff = await api.call(
        'POST',
        '$base/manage/staff',
        status: 201,
        token: owner.token,
        body: {
          'name': 'Availability Cashier',
          'email': staffEmail,
          'password': _fixturePassword,
        },
      );
      final staffId = staff['staff']['accountId'];
      final staffToken = await api.login(staffEmail);
      await api.call(
        'PUT',
        '$base/earning-rule',
        status: 200,
        token: owner.token,
        body: {'pointsPerDollar': 1, 'roundingMode': 'FLOOR'},
      );
      final reward = await api.reward(base, owner.token, 20);
      for (final path in [
        'dashboard',
        'manage/purchases',
        'manage/redemptions',
        'manage/rewards',
        'manage/staff',
      ]) {
        await api.call('GET', '$base/$path', status: 200, token: owner.token);
      }
      expect(
        (await api.call(
          'GET',
          subscription,
          status: 200,
          token: owner.token,
        ))['subscription']['status'],
        'NOT_ACTIVATED',
      );
      Future<Iterable<Object?>> discovered() async => (await api.call(
        'GET',
        '/api/v1/cafes',
        status: 200,
      ))['cafes'].map<Object?>((row) => row['id']) as Iterable<Object?>;
      Future<Json> staffUser(String session) async =>
          (await api.call(
                'GET',
                '/api/v1/me',
                status: 200,
                token: session,
              ))['user']
              as Json;
      expect(await discovered(), isNot(contains(owner.id)));
      final before = await staffUser(staffToken);
      expect(before['roles'], [containsPair('cafeId', owner.id)]);
      expect(before['operationalCafeIds'], isEmpty);
      for (final path in [base, '$base/rewards']) {
        await api.call('GET', path, status: 409, error: 'CAFE_UNAVAILABLE');
      }
      await api.call(
        'POST',
        '$base/membership',
        status: 409,
        token: customer,
        error: 'CAFE_UNAVAILABLE',
      );
      await api.call(
        'POST',
        '$base/members/lookup',
        status: 409,
        token: staffToken,
        body: {'memberId': 'M-UNKNOWN'},
        error: 'CAFE_UNAVAILABLE',
      );
      await api.purchase(
        base,
        staffToken,
        'M-UNKNOWN',
        2500,
        'BEFORE',
        status: 409,
      );
      await api.call(
        'POST',
        '$base/redemption-requests',
        status: 409,
        token: customer,
        body: {'rewardId': reward},
        error: 'CAFE_UNAVAILABLE',
      );
      for (final path in ['redemption-preview', 'redemptions']) {
        await api.call(
          'POST',
          '$base/$path',
          status: 409,
          token: staffToken,
          body: {'token': 'unissued'},
          error: 'CAFE_UNAVAILABLE',
        );
      }
      final plan =
          (await api.call(
                'POST',
                subscription,
                status: 200,
                token: owner.token,
              ))['subscription']
              as Json;
      expect(await discovered(), contains(owner.id));
      expect((await staffUser(staffToken))['operationalCafeIds'], [owner.id]);
      final member = await api.join(base, customer);
      final memberId = member['memberId'] as String;
      expect(member['qrPayload'], 'PHERK_MEMBER:$memberId');
      final duplicate = await api.call(
        'POST',
        '$base/membership',
        status: 200,
        token: customer,
      );
      expect(duplicate['membership'], member);
      final first = await api.purchase(
        base,
        staffToken,
        memberId,
        5000,
        'BEFORE-EXPIRY',
      );
      final issued = await api.issue(base, customer, reward);
      final confirmation = await api.call(
        'POST',
        '$base/redemptions',
        status: 201,
        token: staffToken,
        body: {'token': issued['qrPayload']},
      );

      // Keep a second café active past the first café's expiry and mint a staff
      // session just before the exact boundary.
      final ends = DateTime.parse(plan['renewsAt'] as String);
      clock = ends.subtract(const Duration(seconds: 1));
      final other = await api.createCafe('availability-other');
      final otherBase = '/api/v1/cafes/${other.id}';
      await database.transaction(
        (db) => db.execute(
          "INSERT INTO staff(cafe_id,account_id,role) VALUES (?,?,'staff')",
          [other.id, staffId],
        ),
      );
      final freshCustomer = await api.login(api.email('customer-availability'));
      final nearExpiry = await api.login(staffEmail);
      final alternate = await api.join(otherBase, freshCustomer);
      final pending = await api.issue(base, freshCustomer, reward);
      final snapped = await api.call(
        'GET',
        '$base/redemption-requests/${pending['requestId']}',
        status: 200,
        token: freshCustomer,
      );
      expect(snapped['status'], 'PENDING');
      expect((await staffUser(nearExpiry))['operationalCafeIds'], [
        owner.id,
        other.id,
      ]);

      clock = ends;
      expect(
        await discovered(),
        allOf(contains(other.id), isNot(contains(owner.id))),
      );
      expect((await staffUser(nearExpiry))['operationalCafeIds'], [other.id]);
      final memberships = await api.call(
        'GET',
        '/api/v1/me/memberships',
        status: 200,
        token: freshCustomer,
      );
      expect(memberships['cafes'], [
        allOf(
          containsPair('id', owner.id),
          containsPair('isAvailable', false),
          containsPair('pointsBalance', 30),
        ),
        allOf(
          containsPair('id', other.id),
          containsPair('isAvailable', true),
          containsPair('pointsBalance', 0),
        ),
      ]);
      expect(
        (await api.call(
          'GET',
          base,
          status: 200,
          token: freshCustomer,
        ))['cafe'],
        containsPair('isAvailable', false),
      );
      await api.call('GET', base, status: 409, error: 'CAFE_UNAVAILABLE');
      expect(
        (await api.call(
          'GET',
          '$base/membership/activity',
          status: 200,
          token: freshCustomer,
        ))['pointsBalance'],
        30,
      );
      expect(
        (await api.call(
          'GET',
          '$base/redemption-requests/${pending['requestId']}',
          status: 200,
          token: freshCustomer,
        ))['status'],
        'CAFE_UNAVAILABLE',
      );
      expect(
        (await api.call(
          'GET',
          '$base/redemption-requests/${issued['requestId']}',
          status: 200,
          token: freshCustomer,
        ))['status'],
        'CONFIRMED',
      );
      for (final path in ['redemption-preview', 'redemptions']) {
        await api.call(
          'POST',
          '$base/$path',
          status: 409,
          token: nearExpiry,
          body: {'token': pending['qrPayload']},
          error: 'CAFE_UNAVAILABLE',
        );
      }
      await api.purchase(
        base,
        nearExpiry,
        memberId,
        5000,
        'NEW-ON-EXPIRY',
        status: 409,
      );
      final replay = await api.purchase(
        base,
        nearExpiry,
        memberId,
        5000,
        'BEFORE-EXPIRY',
        status: 200,
      );
      expect(replay['replayed'], true);
      expect(replay['purchase']['id'], first['purchase']['id']);
      expect(
        await api.call(
          'POST',
          '$base/redemptions',
          status: 200,
          token: nearExpiry,
          body: {'token': issued['qrPayload']},
        ),
        {'redemptionId': confirmation['redemptionId'], 'replayed': true},
      );
      await api.call(
        'POST',
        '$otherBase/redemptions',
        status: 404,
        token: nearExpiry,
        body: {'token': issued['qrPayload']},
        error: 'REDEMPTION_NOT_FOUND',
      );
      await api.purchase(
        otherBase,
        nearExpiry,
        alternate['memberId'] as String,
        900,
        'ACTIVE-OTHER',
      );
      final activeOwner = await api.login(owner.email);
      final history = await api.call(
        'GET',
        '$base/manage/purchases',
        status: 200,
        token: activeOwner,
      );
      expect(history['records'], hasLength(1));
      expect(
        (await api.call(
          'GET',
          '$base/manage/redemptions',
          status: 200,
          token: activeOwner,
        ))['records'],
        hasLength(1),
      );
      await api.call(
        'DELETE',
        '$base/manage/staff/$staffId',
        status: 204,
        token: activeOwner,
      );
      await api.purchase(
        base,
        nearExpiry,
        memberId,
        5000,
        'BEFORE-EXPIRY',
        status: 403,
      );
      await api.call(
        'POST',
        '$base/redemptions',
        status: 403,
        token: nearExpiry,
        body: {'token': issued['qrPayload']},
      );
      await _expectLedger(database, owner.id, 30, entries: 2);
      await _expectLedger(database, other.id, 9, entries: 1);
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );
}

Future<void> _fault(
  MySqlDatabase database,
  String trigger,
  String table,
  Future<void> Function() check,
) async {
  await database.transaction(
    (db) => db.execute(
      "CREATE TRIGGER $trigger BEFORE INSERT ON $table FOR EACH ROW SIGNAL SQLSTATE '45000' SET MESSAGE_TEXT='Phase 1 rollback check'",
    ),
  );
  try {
    await check();
  } finally {
    await database.transaction((db) => db.execute('DROP TRIGGER $trigger'));
  }
}

Future<void> _expectLedger(
  MySqlDatabase database,
  int cafe,
  int total, {
  required int entries,
}) async {
  await database.transaction((db) async {
    expect(
      (await db.select(
        'SELECT points_balance FROM memberships WHERE cafe_id=?',
        [cafe],
      )).single['points_balance'],
      total,
    );
    final ledger = await db.select('SELECT delta FROM points WHERE cafe_id=?', [
      cafe,
    ]);
    expect(ledger, hasLength(entries));
    expect(
      ledger.fold(0, (sum, entry) => sum + (entry['delta'] as int)),
      total,
    );
  });
}

class _Api {
  _Api(this.server);
  final HttpServer server;
  final String suffix = DateTime.now().microsecondsSinceEpoch.toString();
  final http.Client _client = http.Client();

  static Future<_Api> start(
    MySqlDatabase database, {
    DateTime Function()? clock,
  }) async => _Api(
    await shelf_io.serve(
      LoyaltyApi(database, clock: clock).handler,
      '127.0.0.1',
      0,
    ),
  );

  Future<void> close() async {
    _client.close();
    await server.close(force: true);
  }

  String email(String prefix) => '$prefix-$suffix@fixture.test';

  Future<Json> call(
    String method,
    String path, {
    required Object status,
    String? token,
    Json? body,
    String? error,
  }) async {
    final request = http.Request(
      method,
      Uri.parse('http://127.0.0.1:${server.port}$path'),
    );
    if (token != null) request.headers['Authorization'] = 'Bearer $token';
    if (body != null) {
      request.headers['Content-Type'] = 'application/json';
      request.body = jsonEncode(body);
    }
    final response = await _client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 8));
    final json = response.body.isEmpty
        ? <String, dynamic>{}
        : jsonDecode(response.body) as Json;
    expect(
      response.statusCode,
      status is List<int> ? isIn(status) : status,
      reason: '$method $path ${json['error'] ?? ''}',
    );
    if (error != null) expect(json['error']['code'], error);
    return json;
  }

  Future<String> login(String email) async =>
      (await call(
            'POST',
            '/api/v1/sessions',
            status: 201,
            body: {'email': email, 'password': _fixturePassword},
          ))['token']
          as String;

  Future<({int id, int ownerId, String token, String email})> createCafe(
    String label, {
    bool activate = true,
  }) async {
    final address = email('manager-$label');
    final result = await call(
      'POST',
      '/api/v1/cafes',
      status: 201,
      body: {
        'owner': {
          'name': 'Integration Manager',
          'email': address,
          'password': _fixturePassword,
        },
        'cafe': {'name': 'Integration $label'},
      },
    );
    final id = result['cafe']['id'] as int;
    final token = await login(address);
    if (activate) {
      await call(
        'POST',
        '/api/v1/cafes/$id/manage/subscription',
        status: 200,
        token: token,
      );
    }
    return (
      id: id,
      ownerId: result['owner']['id'] as int,
      token: token,
      email: address,
    );
  }

  Future<String> createCustomer(String label) async {
    final address = email('customer-$label');
    await call(
      'POST',
      '/api/v1/accounts',
      status: 201,
      body: {
        'name': 'Integration Customer',
        'email': address,
        'password': _fixturePassword,
      },
    );
    return login(address);
  }

  Future<Json> join(String cafe, String token) async =>
      (await call(
            'POST',
            '$cafe/membership',
            token: token,
            status: 201,
          ))['membership']
          as Json;

  Future<Json> purchase(
    String cafe,
    String token,
    String memberId,
    int cents,
    String receipt, {
    Object status = 201,
  }) => call(
    'POST',
    '$cafe/purchases',
    status: status,
    token: token,
    body: {
      'memberId': memberId,
      'amountCents': cents,
      'receiptReference': receipt,
    },
  );

  Future<int> reward(String cafe, String token, int cost) async =>
      (await call(
            'POST',
            '$cafe/manage/rewards',
            status: 201,
            token: token,
            body: {'name': 'Integration reward', 'pointsCost': cost},
          ))['reward']['id']
          as int;

  Future<Json> issue(
    String cafe,
    String token,
    int reward, {
    int status = 201,
  }) => call(
    'POST',
    '$cafe/redemption-requests',
    status: status,
    token: token,
    body: {'rewardId': reward},
  );
}
