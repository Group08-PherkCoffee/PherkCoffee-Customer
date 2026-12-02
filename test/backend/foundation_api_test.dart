import 'package:flutter_test/flutter_test.dart';
import 'package:pherkcoffee/backend/api.dart';
import 'package:shelf/shelf.dart';

import '../support/sqlite_database.dart';
import 'sprint2_api_test.dart' show data, send;

void main() {
  late SqliteTestDatabase database;
  late Handler handler;
  final now = DateTime.utc(2026, 11, 28);
  const registration = {
    'owner': {
      'name': 'New Manager',
      'email': ' NEW-OWNER@demo.test ',
      'password': demoPassword,
    },
    'cafe': {'name': ' New Café ', 'location': 'Phnom Penh'},
  };

  setUp(() {
    database = SqliteTestDatabase.memory()
      ..migrate()
      ..seedDemo();
    handler = LoyaltyApi(database, clock: () => now).handler;
  });
  tearDown(() => database.dispose());

  test(
    'rejects an oversized streamed JSON body before opening a transaction',
    () async {
      final response = await handler(
        Request(
          'POST',
          Uri.parse('http://fixture.test/api/v1/accounts'),
          body: Stream<List<int>>.fromIterable([
            List.filled(24 * 1024, 32),
            List.filled(12 * 1024, 32),
          ]),
        ),
      );
      expect(response.statusCode, 413);
      expect((await data(response))['error']['code'], 'REQUEST_TOO_LARGE');
    },
  );

  test(
    'registration creates a manager, café and default rule in one request',
    () async {
      final response = await send(
        handler,
        'POST',
        '/api/v1/cafes',
        '',
        registration,
      );
      expect(response.statusCode, 201);
      final result = await data(response);
      final cafe = result['cafe'] as Map<String, dynamic>;
      final owner = result['owner'] as Map<String, dynamic>;
      final cafeId = cafe['id'];
      expect(cafe['name'], 'New Café');
      expect(cafe['description'], isNull);
      expect(owner['email'], 'new-owner@demo.test');
      expect(owner['roles'], [
        {'cafeId': cafeId, 'cafeName': 'New Café', 'role': 'manager'},
      ]);
      final login = await send(handler, 'POST', '/api/v1/sessions', '', {
        'email': owner['email'],
        'password': demoPassword,
      });
      expect(login.statusCode, 201);
      final token = (await data(login))['token'] as String;
      final rule = await send(
        handler,
        'GET',
        '/api/v1/cafes/$cafeId/earning-rule',
        token,
      );
      expect(
        (await data(rule))['earningRule'],
        containsPair('pointsPerDollar', 1),
      );
      expect(
        database.db.select(
          'SELECT rounding_mode FROM cafe_earning_rules WHERE cafe_id=?',
          [cafeId],
        ).single['rounding_mode'],
        'FLOOR',
      );
      expect(
        (await send(
          handler,
          'GET',
          '/api/v1/cafes/1/dashboard',
          token,
        )).statusCode,
        403,
      );
    },
  );

  test(
    'registration validates details and never promotes an existing account',
    () async {
      final invalidOwner = await send(handler, 'POST', '/api/v1/cafes', '', {
        ...registration,
        'owner': {'name': '', 'email': 'invalid', 'password': 'weak'},
      });
      expect(invalidOwner.statusCode, 400);
      expect(
        (await data(invalidOwner))['error']['fields'],
        contains('owner.email'),
      );
      final invalidCafe = await send(handler, 'POST', '/api/v1/cafes', '', {
        ...registration,
        'cafe': {'name': '', 'location': true, 'description': 42},
      });
      expect(invalidCafe.statusCode, 400);
      expect(
        (await data(invalidCafe))['error']['fields'],
        contains('cafe.name'),
      );
      final role = await send(handler, 'POST', '/api/v1/cafes', '', {
        ...registration,
        'role': 'manager',
      });
      expect(role.statusCode, 400);
      final shortName = await send(handler, 'POST', '/api/v1/cafes', '', {
        ...registration,
        'owner': {
          'name': 'A',
          'email': 'short@demo.test',
          'password': demoPassword,
        },
      });
      expect(shortName.statusCode, 400);
      expect(
        (await data(shortName))['error']['fields'],
        contains('owner.name'),
      );
      final duplicate = await send(handler, 'POST', '/api/v1/cafes', '', {
        ...registration,
        'owner': {
          'name': 'Existing customer',
          'email': ' CUSTOMER@DEMO.TEST ',
          'password': demoPassword,
        },
      });
      expect(duplicate.statusCode, 409);
      expect((await data(duplicate))['error']['code'], 'DUPLICATE_EMAIL');
      expect(
        database.db.select('SELECT account_id FROM staff WHERE account_id=3'),
        isEmpty,
      );
      expect(database.db.select('SELECT id FROM cafes'), hasLength(3));
    },
  );

  test(
    'registration succeeds without an owner name and falls back to the café name',
    () async {
      final response = await send(handler, 'POST', '/api/v1/cafes', '', {
        'owner': {
          'email': 'no-name@demo.test',
          'password': demoPassword,
        },
        'cafe': {'name': '  Silent Roast  '},
      });
      expect(response.statusCode, 201);
      final createdOwner =
          (await data(response))['owner'] as Map<String, dynamic>;
      expect(createdOwner['name'], 'Silent Roast');
      final login = await send(handler, 'POST', '/api/v1/sessions', '', {
        'email': 'no-name@demo.test',
        'password': demoPassword,
      });
      expect(login.statusCode, 201);
    },
  );

  test(
    'failure writing the café rule rolls back owner, café and assignment',
    () async {
      database.db.execute('''
      CREATE TRIGGER reject_rule BEFORE INSERT ON cafe_earning_rules
      BEGIN SELECT RAISE(ABORT, 'test rule failure'); END
    ''');
      final response = await send(
        handler,
        'POST',
        '/api/v1/cafes',
        '',
        registration,
      );
      expect(response.statusCode, 500);
      expect(
        database.db.select('SELECT id FROM accounts WHERE email=?', [
          'new-owner@demo.test',
        ]),
        isEmpty,
      );
      expect(database.db.select('SELECT id FROM cafes'), hasLength(3));
      expect(database.db.select('SELECT account_id FROM staff'), hasLength(3));
    },
  );

  test('manager staff lifecycle is café scoped and affects already-issued sessions', () async {
    const path = '/api/v1/cafes/1/manage/staff';
    const account = {
      'name': 'New Cashier',
      'email': 'NEW-STAFF@demo.test',
      'password': demoPassword,
    };
    final existing = await send(handler, 'GET', path, demoManagerToken);
    expect(existing.statusCode, 200);
    expect((await data(existing))['staff'], hasLength(1));
    final created = await send(
      handler,
      'POST',
      path,
      demoManagerToken,
      account,
    );
    expect(created.statusCode, 201);
    final staff = (await data(created))['staff'] as Map<String, dynamic>;
    final id = staff['accountId'];
    expect(staff, {
      'accountId': id,
      'name': 'New Cashier',
      'email': 'new-staff@demo.test',
      'isActive': true,
    });
    expect(
      (await send(handler, 'POST', path, demoManagerToken, account)).statusCode,
      409,
    );
    expect(
      (await send(handler, 'POST', path, demoManagerToken, {
        ...account,
        'email': 'bad',
      })).statusCode,
      400,
    );
    expect(
      (await send(handler, 'POST', path, demoManagerToken, {
        ...account,
        'role': 'manager',
      })).statusCode,
      400,
    );
    expect(
      (await send(handler, 'GET', path, demoOtherManagerToken)).statusCode,
      403,
    );
    expect(
      (await send(handler, 'POST', path, demoCashierToken, account)).statusCode,
      403,
    );
    expect(
      (await send(handler, 'DELETE', '$path/$id', demoCashierToken)).statusCode,
      403,
    );
    expect(
      (await send(handler, 'DELETE', '$path/1', demoManagerToken)).statusCode,
      404,
    );
    database.db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (2, ?, 'staff')",
      [id],
    );

    final login = await send(handler, 'POST', '/api/v1/sessions', '', {
      'email': staff['email'],
      'password': demoPassword,
    });
    expect(login.statusCode, 201);
    final token = (await data(login))['token'] as String;
    const lookup = '/members/lookup';
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/1$lookup', token, {
        'qrPayload': 'PHERK_MEMBER:M1028',
      })).statusCode,
      200,
    );
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/1$lookup', token, {
        'qrPayload': 'PHERK_MEMBER:',
      })).statusCode,
      400,
    );
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/1$lookup', token, {
        'memberId': 'M2042',
      })).statusCode,
      404,
    );
    final purchase = await send(
      handler,
      'POST',
      '/api/v1/cafes/1/purchases',
      token,
      {
        'memberId': 'M1028',
        'amountCents': 2000,
        'receiptReference': 'DEACTIVATION-1',
      },
    );
    expect(purchase.statusCode, 201);
    final issued = await send(
      handler,
      'POST',
      '/api/v1/cafes/1/redemption-requests',
      demoCustomerToken,
      {'rewardId': 1},
    );
    final qr = (await data(issued))['qrPayload'];
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/1/redemptions', token, {
        'token': qr,
      })).statusCode,
      201,
    );
    expect(
      (await send(handler, 'DELETE', '$path/$id', demoManagerToken)).statusCode,
      204,
    );
    expect(
      (await send(handler, 'DELETE', '$path/$id', demoManagerToken)).statusCode,
      204,
    );
    final me = await send(handler, 'GET', '/api/v1/me', token);
    expect((await data(me))['user']['roles'], [
      {'cafeId': 2, 'cafeName': 'Riverstone Cafe', 'role': 'staff'},
    ]);
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/1$lookup', token, {
        'memberId': 'M1028',
      })).statusCode,
      403,
    );
    expect(
      (await send(handler, 'POST', '/api/v1/cafes/2$lookup', token, {
        'memberId': 'M2042',
      })).statusCode,
      200,
    );
    final listing = await send(handler, 'GET', path, demoManagerToken);
    expect(
      (await data(listing))['staff'],
      contains(equals({...staff, 'isActive': false})),
    );
    expect(
      database.db.select(
        'SELECT id FROM purchases WHERE cashier_account_id=?',
        [id],
      ),
      hasLength(1),
    );
    expect(
      database.db.select(
        'SELECT id FROM redemptions WHERE cashier_account_id=?',
        [id],
      ),
      hasLength(1),
    );
  });

  test(
    'sessions reject invalid, missing, expired and revoked credentials',
    () async {
      const path = '/api/v1/cafes/1/dashboard';
      final missing = await handler(
        Request('GET', Uri.parse('http://localhost$path')),
      );
      expect(missing.statusCode, 401);
      expect((await send(handler, 'GET', path, 'invalid')).statusCode, 401);
      expect(
        (await send(handler, 'POST', '/api/v1/sessions', '', {
          'email': 'owner@demo.test',
          'password': 'wrong',
        })).statusCode,
        401,
      );
      final login = await send(handler, 'POST', '/api/v1/sessions', '', {
        'email': 'owner@demo.test',
        'password': demoPassword,
      });
      final token = (await data(login))['token'] as String;
      expect((await send(handler, 'GET', path, token)).statusCode, 200);
      final expired = LoyaltyApi(
        database,
        clock: () => now.add(const Duration(hours: 12)),
      ).handler;
      expect((await send(expired, 'GET', path, token)).statusCode, 401);
      expect(
        (await send(
          handler,
          'DELETE',
          '/api/v1/sessions/current',
          token,
        )).statusCode,
        204,
      );
      expect((await send(handler, 'GET', path, token)).statusCode, 401);
    },
  );
}
