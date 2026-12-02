import 'dart:convert';
import 'dart:typed_data';

import 'package:shelf/shelf.dart';

import 'database.dart';
import 'subscription.dart';

part 'owner_reporting.dart';
part 'cafe_availability.dart';

class ApiException implements Exception {
  const ApiException(this.status, this.code, this.message, {this.fields});

  final int status;
  final String code;
  final String message;
  final Map<String, String>? fields;
}

class LoyaltyApi {
  LoyaltyApi(
    this.database, {
    DateTime Function()? clock,
    this.allowedOrigins = const {},
    this.rewardLifetime = const Duration(minutes: 5),
  }) : _clock = clock ?? (() => DateTime.now().toUtc());

  final LoyaltyDatabase database;
  final DateTime Function() _clock;
  final Set<String> allowedOrigins;
  final Duration rewardLifetime;

  Handler get handler => const Pipeline()
      .addMiddleware(_corsMiddleware())
      .addMiddleware(_errorMiddleware())
      .addHandler(_route);

  Middleware _errorMiddleware() =>
      (inner) => (request) async {
        try {
          return await inner(request);
        } on ApiException catch (error) {
          return _json(error.status, {
            'error': {
              'code': error.code,
              'message': error.message,
              if (error.fields != null) 'fields': error.fields,
            },
          });
        } on FormatException {
          return _json(400, {
            'error': {
              'code': 'INVALID_JSON',
              'message': 'The request body must contain valid JSON.',
            },
          });
        } catch (_) {
          return _json(500, {
            'error': {
              'code': 'INTERNAL_ERROR',
              'message': 'An unexpected error occurred.',
            },
          });
        }
      };

  Middleware _corsMiddleware() =>
      (inner) => (request) async {
        final origin = request.headers['origin'];
        final headers = {
          'vary': 'Origin',
          if (origin != null && allowedOrigins.contains(origin))
            'access-control-allow-origin': origin,
          'access-control-allow-methods':
              'GET, POST, PUT, PATCH, DELETE, OPTIONS',
          'access-control-allow-headers': 'Authorization, Content-Type',
        };
        if (request.method == 'OPTIONS') return Response(204, headers: headers);
        final response = await inner(request);
        return response.change(headers: {...response.headers, ...headers});
      };

  Future<Response> _route(Request request) async {
    if (request.method == 'GET' && request.url.path == 'health') {
      return _json(200, {'status': 'ok'});
    }
    if (request.method == 'GET' && request.url.path == 'ready') {
      try {
        await database.ping();
        return _json(200, {'status': 'ok'});
      } catch (_) {
        return _json(503, {'status': 'unavailable'});
      }
    }

    // Read request bodies before acquiring a database connection or café lock.
    final body = {'POST', 'PUT', 'PATCH'}.contains(request.method)
        ? await _body(request)
        : const <String, Object?>{};
    return database.transaction(
      (connection) => _LoyaltyRequest(
        connection,
        _clock,
        rewardLifetime,
        body,
      ).route(request),
    );
  }
}

class _LoyaltyRequest {
  _LoyaltyRequest(this.db, this._clock, this.rewardLifetime, this.body);

  final LoyaltyConnection db;
  final DateTime Function() _clock;
  final Duration rewardLifetime;
  final Map<String, Object?> body;

  Future<Response> route(Request request) async {
    final segments = request.url.pathSegments;
    if (segments.length == 3 && segments[0] == 'api' && segments[1] == 'v1') {
      if (segments[2] == 'accounts' && request.method == 'POST') {
        return _createAccount(request);
      }
      if (segments[2] == 'sessions' && request.method == 'POST') {
        return _createSession(request);
      }
      if (segments[2] == 'me') {
        if (request.method == 'GET') return _me(await _authenticate(request));
        if (request.method == 'PATCH') {
          return _updateName(await _authenticate(request));
        }
      }
      if (segments[2] == 'cafes') {
        if (request.method == 'GET') {
          return _listCafes(await _optionalAccount(request));
        }
        if (request.method == 'POST') return _registerCafe();
      }
    }
    if (segments.length == 4 &&
        segments[0] == 'api' &&
        segments[1] == 'v1' &&
        segments[2] == 'me') {
      if (segments[3] == 'password' && request.method == 'POST') {
        return _changePassword(request, await _authenticate(request));
      }
      if (segments[3] == 'statistics' && request.method == 'GET') {
        return _customerStatistics(await _authenticate(request));
      }
      if (segments[3] == 'memberships' && request.method == 'GET') {
        return _listCafes(await _authenticate(request), membershipsOnly: true);
      }
      if (segments[3] == 'activity' && request.method == 'GET') {
        return _activity(
          null,
          await _authenticate(request),
          request.url.queryParameters,
        );
      }
    }
    if (segments.length == 4 &&
        segments[0] == 'api' &&
        segments[1] == 'v1' &&
        segments[2] == 'sessions' &&
        segments[3] == 'current' &&
        request.method == 'DELETE') {
      return _logout(request);
    }
    if (segments.length < 4 ||
        segments[0] != 'api' ||
        segments[1] != 'v1' ||
        segments[2] != 'cafes') {
      throw const ApiException(404, 'NOT_FOUND', 'Route not found.');
    }
    final cafeId = int.tryParse(segments[3]);
    if (cafeId == null || cafeId <= 0) {
      throw const ApiException(404, 'CAFE_NOT_FOUND', 'Café not found.');
    }
    // All shared API writes for a café take the same InnoDB row lock before
    // reading staff, membership, reward or ledger state.
    if (!await db.cafeExists(cafeId, lock: request.method != 'GET')) {
      throw const ApiException(404, 'CAFE_NOT_FOUND', 'Café not found.');
    }

    if (segments.length == 4 && request.method == 'GET') {
      return _cafeDetail(request, cafeId);
    }

    if (segments.length == 5 && segments[4] == 'membership') {
      final accountId = await _authenticate(request);
      if (request.method == 'GET') return _membership(cafeId, accountId);
      if (request.method == 'POST') {
        await _requireCafeAvailable(cafeId);
        return _joinCafe(cafeId, accountId);
      }
    }

    if (segments.length == 6 &&
        segments[4] == 'membership' &&
        segments[5] == 'activity' &&
        request.method == 'GET') {
      return _activity(
        cafeId,
        await _authenticate(request),
        request.url.queryParameters,
      );
    }

    if (segments.length == 6 &&
        segments[4] == 'members' &&
        segments[5] == 'lookup' &&
        request.method == 'POST') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: false);
      await _requireCafeAvailable(cafeId);
      return _lookupMember(request, cafeId);
    }

    if (segments.length == 5 &&
        segments[4] == 'purchases' &&
        request.method == 'POST') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: false);
      return _recordPurchase(request, cafeId, accountId);
    }

    if (segments.length == 5 && segments[4] == 'earning-rule') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: true);
      if (request.method == 'GET') return _earningRule(cafeId);
      if (request.method == 'PUT') return _updateEarningRule(request, cafeId);
    }

    if (segments.length == 5 &&
        segments[4] == 'dashboard' &&
        request.method == 'GET') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: true);
      return _dashboard(cafeId, request.url.queryParameters);
    }

    if (segments.length == 6 && segments[4] == 'manage') {
      final resource = segments[5];
      if (request.method == 'GET' &&
          (resource == 'purchases' || resource == 'redemptions')) {
        await _requireRole(
          await _authenticate(request),
          cafeId,
          managerOnly: true,
        );
        return _transactionRecords(
          cafeId,
          request.url.queryParameters,
          purchases: resource == 'purchases',
        );
      }
      if (resource == 'subscription' &&
          (request.method == 'GET' || request.method == 'POST')) {
        await _requireRole(
          await _authenticate(request),
          cafeId,
          managerOnly: true,
        );
        return _subscription(cafeId, activate: request.method == 'POST');
      }
    }

    if (segments.length == 5 &&
        segments[4] == 'redemption-preview' &&
        request.method == 'POST') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: false);
      await _requireCafeAvailable(cafeId);
      return _redemptionPreview(request, cafeId);
    }

    if (segments.length >= 6 &&
        segments[4] == 'manage' &&
        segments[5] == 'staff') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: true);
      if (segments.length == 6) {
        if (request.method == 'GET') return _listStaff(cafeId);
        if (request.method == 'POST') return _createStaff(cafeId);
      }
      if (segments.length == 7 && request.method == 'DELETE') {
        return _deactivateStaff(cafeId, int.tryParse(segments[6]));
      }
    }

    if (segments.length == 7 &&
        segments[4] == 'manage' &&
        segments[5] == 'rewards') {
      final rewardId = int.tryParse(segments[6]);
      if (request.method == 'PATCH' && rewardId != null) {
        final accountId = await _authenticate(request);
        await _requireRole(accountId, cafeId, managerOnly: true);
        return _updateReward(request, cafeId, rewardId);
      }
    }

    if (segments.length == 6 &&
        segments[4] == 'manage' &&
        segments[5] == 'rewards') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: true);
      if (request.method == 'GET') return _listManagedRewards(cafeId);
      if (request.method == 'POST') return _createReward(request, cafeId);
    }

    if (segments.length == 5 &&
        segments[4] == 'rewards' &&
        request.method == 'GET') {
      await _requireCafeAvailable(cafeId);
      return _listActiveRewards(request, cafeId);
    }

    if (segments.length == 6 &&
        segments[4] == 'redemption-requests' &&
        request.method == 'GET') {
      final accountId = await _authenticate(request);
      return _redemptionStatus(cafeId, accountId, int.tryParse(segments[5]));
    }

    if (segments.length == 5 &&
        segments[4] == 'redemption-requests' &&
        request.method == 'POST') {
      final accountId = await _authenticate(request);
      await _requireCafeAvailable(cafeId);
      return _createRedemptionRequest(request, cafeId, accountId);
    }

    if (segments.length == 5 &&
        segments[4] == 'redemptions' &&
        request.method == 'POST') {
      final accountId = await _authenticate(request);
      await _requireRole(accountId, cafeId, managerOnly: false);
      return _confirmRedemption(request, cafeId);
    }

    throw const ApiException(404, 'NOT_FOUND', 'Route not found.');
  }

  ({String name, String email, String password}) _collectAccountInput(
    Map<String, Object?> input, {
    required Map<String, String> fields,
    String prefix = '',
    bool requireName = true,
    String? fallbackName,
  }) {
    final name = input['name'];
    final email = input['email'];
    final password = input['password'];
    final trimmedName = name is String ? name.trim() : null;
    if (name != null && name is! String) {
      fields['${prefix}name'] = 'Enter a name between 2 and 120 characters.';
    } else if (trimmedName != null && trimmedName.isNotEmpty) {
      if (trimmedName.length < 2 || trimmedName.length > 120) {
        fields['${prefix}name'] = 'Enter a name between 2 and 120 characters.';
      }
    } else if (requireName) {
      fields['${prefix}name'] = 'Enter a name between 2 and 120 characters.';
    }
    final normalizedEmail = email is String ? email.trim().toLowerCase() : '';
    if (!isValidAccountEmail(normalizedEmail)) {
      fields['${prefix}email'] = 'Enter a valid email address.';
    }
    if (!isValidAccountPassword(password)) {
      fields['${prefix}password'] = accountPasswordRequirements;
    }
    final resolvedName = (trimmedName != null && trimmedName.isNotEmpty)
        ? trimmedName
        : (fallbackName ?? '');
    return (
      name: resolvedName,
      email: normalizedEmail,
      password: password is String ? password : '',
    );
  }

  ({String name, String email, String password}) _accountInput(
    Map<String, Object?> input, {
    String prefix = '',
  }) {
    final fields = <String, String>{};
    final account = _collectAccountInput(input, fields: fields, prefix: prefix);
    if (fields.isNotEmpty) {
      throw ApiException(
        400,
        'VALIDATION_ERROR',
        'Please correct the highlighted fields.',
        fields: fields,
      );
    }
    return account;
  }

  Future<int> _insertAccount(
    ({String name, String email, String password}) account,
  ) async {
    try {
      return await insertPasswordAccount(
        db,
        name: account.name,
        email: account.email,
        password: account.password,
      );
    } on DuplicateKey {
      throw const ApiException(
        409,
        'DUPLICATE_EMAIL',
        'An account already uses that email.',
      );
    }
  }

  Future<Response> _createAccount(Request request) async {
    final account = _accountInput(body);
    return _json(201, {
      'account': {
        'id': await _insertAccount(account),
        'name': account.name,
        'email': account.email,
      },
    });
  }

  void _checkFields(Map<String, Object?> input, Set<String> allowed) {
    for (final key in input.keys) {
      if (!allowed.contains(key)) {
        throw ApiException(400, 'VALIDATION_ERROR', 'Unsupported field: $key.');
      }
    }
  }

  Future<Response> _registerCafe() async {
    _checkFields(body, {'owner', 'cafe'});
    final owner = body['owner'];
    final cafe = body['cafe'];
    if (owner is! Map<String, Object?> || cafe is! Map<String, Object?>) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Owner and café details are required.',
      );
    }
    _checkFields(owner, {'name', 'email', 'password'});
    _checkFields(cafe, {'name', 'location', 'description'});
    final name = cafe['name'];
    final location = cafe['location'];
    final description = cafe['description'];
    final fields = <String, String>{};
    if (name is! String || name.trim().isEmpty || name.trim().length > 120) {
      fields['cafe.name'] = 'Enter a café name of up to 120 characters.';
    }
    if (location != null &&
        (location is! String || location.trim().length > 254)) {
      fields['cafe.location'] = 'Use up to 254 characters.';
    }
    if (description != null &&
        (description is! String || description.trim().length > 2000)) {
      fields['cafe.description'] = 'Use up to 2,000 characters.';
    }
    final cafeName = name is String ? name.trim() : '';
    final account = _collectAccountInput(
      owner,
      fields: fields,
      prefix: 'owner.',
      requireName: false,
      fallbackName: cafeName,
    );
    if (fields.isNotEmpty) {
      throw ApiException(
        400,
        'VALIDATION_ERROR',
        'Please correct the highlighted fields.',
        fields: fields,
      );
    }
    final accountId = await _insertAccount(account);
    final cafeLocation = (location as String?)?.trim();
    final cafeDescription = (description as String?)?.trim();
    final cafeId = (await db.execute(
      'INSERT INTO cafes(name, location, description) VALUES (?, ?, ?)',
      [cafeName, cafeLocation, cafeDescription],
    )).insertId;
    await db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (?, ?, 'manager')",
      [cafeId, accountId],
    );
    await db.execute(
      '''INSERT INTO cafe_earning_rules(cafe_id, points_per_dollar, rounding_mode, updated_at)
         VALUES (?, 1, 'FLOOR', ?)''',
      [cafeId, utcTimestamp(_clock())],
    );
    return _json(201, {
      'owner': await _accountJson(accountId),
      'cafe': {
        'id': cafeId,
        'name': cafeName,
        'location': cafeLocation,
        'description': cafeDescription,
      },
    });
  }

  Future<Response> _listStaff(int cafeId) async {
    final assignments = await db.select(
      '''SELECT a.id, a.display_name, a.email, s.is_active
         FROM staff s JOIN accounts a ON a.id = s.account_id
         WHERE s.cafe_id = ? AND s.role = 'staff' ORDER BY a.display_name, a.id''',
      [cafeId],
    );
    return _json(200, {
      'staff': [
        for (final assignment in assignments)
          {
            'accountId': assignment['id'],
            'name': assignment['display_name'],
            'email': assignment['email'],
            'isActive': assignment['is_active'] == 1,
          },
      ],
    });
  }

  Future<Response> _createStaff(int cafeId) async {
    _checkFields(body, {'name', 'email', 'password'});
    final account = _accountInput(body);
    final accountId = await _insertAccount(account);
    await db.execute(
      "INSERT INTO staff(cafe_id, account_id, role) VALUES (?, ?, 'staff')",
      [cafeId, accountId],
    );
    return _json(201, {
      'staff': {
        'accountId': accountId,
        'name': account.name,
        'email': account.email,
        'isActive': true,
      },
    });
  }

  Future<Response> _deactivateStaff(int cafeId, int? accountId) async {
    final assignment = await db.select(
      "SELECT account_id FROM staff WHERE cafe_id=? AND account_id=? AND role='staff'",
      [cafeId, accountId],
    );
    if (assignment.isEmpty) {
      throw const ApiException(
        404,
        'STAFF_NOT_FOUND',
        'Staff assignment not found.',
      );
    }
    await db.execute(
      "UPDATE staff SET is_active=0 WHERE cafe_id=? AND account_id=? AND role='staff'",
      [cafeId, accountId],
    );
    return Response(204);
  }

  Future<Response> _createSession(Request request) async {
    final email = body['email'];
    final password = body['password'];
    if (email is! String ||
        password is! String ||
        email.length > 254 ||
        password.length > 128) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Email and password are required.',
      );
    }
    final rows = await db.selectForUpdate(
      'SELECT id, password_hash FROM accounts WHERE email = ?',
      [email.trim().toLowerCase()],
    );
    if (rows.isEmpty ||
        rows.first['password_hash'] == null ||
        !verifyPassword(password, rows.first['password_hash'] as String)) {
      throw const ApiException(
        401,
        'INVALID_CREDENTIALS',
        'Email or password is incorrect.',
      );
    }
    final token = randomHex(32);
    await db.execute(
      'INSERT INTO sessions(token_hash, account_id, expires_at) VALUES (?, ?, ?)',
      [
        hashSecret(token),
        rows.first['id'],
        utcTimestamp(_clock().add(const Duration(hours: 12))),
      ],
    );
    return _json(201, {
      'token': token,
      'user': await _accountJson(rows.first['id'] as int),
    });
  }

  Future<Response> _me(int accountId) async =>
      _json(200, {'user': await _accountJson(accountId)});

  Future<Response> _updateName(int accountId) async {
    final name = body['name'];
    if (name is! String || name.trim().length < 2 || name.trim().length > 120) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Enter a name between 2 and 120 characters.',
      );
    }
    if (body.length != 1) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'This endpoint only updates your name.',
      );
    }
    await db.execute('UPDATE accounts SET display_name=? WHERE id=?', [
      name.trim(),
      accountId,
    ]);
    return _me(accountId);
  }

  Future<Response> _changePassword(Request request, int accountId) async {
    final oldPassword = body['oldPassword'];
    final newPassword = body['newPassword'];
    if (oldPassword is! String ||
        oldPassword.isEmpty ||
        oldPassword.length > 128) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Enter your current password.',
      );
    }
    if (!isValidAccountPassword(newPassword)) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        accountPasswordRequirements,
      );
    }
    if (oldPassword == newPassword) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Choose a different new password.',
      );
    }
    final account = (await db.selectForUpdate(
      'SELECT password_hash FROM accounts WHERE id=?',
      [accountId],
    )).single;
    final passwordHash = account['password_hash'] as String?;
    if (passwordHash == null || !verifyPassword(oldPassword, passwordHash)) {
      throw const ApiException(
        400,
        'WRONG_PASSWORD',
        'The current password is incorrect.',
      );
    }
    await db.execute('UPDATE accounts SET password_hash=? WHERE id=?', [
      hashPassword(newPassword as String),
      accountId,
    ]);
    final currentToken = request.headers['authorization']!.substring(7).trim();
    await db.execute(
      'DELETE FROM sessions WHERE account_id=? AND token_hash<>?',
      [accountId, hashSecret(currentToken)],
    );
    return Response(204);
  }

  Future<Response> _customerStatistics(int accountId) async {
    final totals = (await db.select(
      '''
      SELECT COUNT(*) AS cafes_joined FROM memberships WHERE account_id=?
    ''',
      [accountId],
    )).single;
    final points = (await db.select(
      '''
      SELECT COALESCE(SUM(p.delta), 0) AS points_earned
      FROM memberships m JOIN points p ON p.cafe_id=m.cafe_id AND p.membership_id=m.id
      WHERE m.account_id=? AND p.type='earned'
    ''',
      [accountId],
    )).single;
    final redemptionCount = (await db.select(
      '''
      SELECT COUNT(*) AS rewards_redeemed
      FROM memberships m JOIN redemptions r ON r.cafe_id=m.cafe_id AND r.membership_id=m.id
      WHERE m.account_id=?
    ''',
      [accountId],
    )).single;
    final topCafe = await db.select(
      '''
      SELECT c.id, c.name, c.location, SUM(p.delta) AS points_earned
      FROM memberships m JOIN cafes c ON c.id=m.cafe_id
      JOIN points p ON p.cafe_id=m.cafe_id AND p.membership_id=m.id
      WHERE m.account_id=? AND p.type='earned'
      GROUP BY c.id, c.name, c.location ORDER BY points_earned DESC, c.id LIMIT 1
    ''',
      [accountId],
    );
    final topReward = await db.select(
      '''
      SELECT r.reward_name_snapshot, r.points_spent, c.name AS cafe_name
      FROM memberships m JOIN redemptions r ON r.cafe_id=m.cafe_id AND r.membership_id=m.id
      JOIN cafes c ON c.id=m.cafe_id
      WHERE m.account_id=?
      ORDER BY r.points_spent DESC, r.confirmed_at DESC, r.id DESC LIMIT 1
    ''',
      [accountId],
    );
    final cafe = topCafe.firstOrNull;
    final reward = topReward.firstOrNull;
    return _json(200, {
      'cafesJoined': totals['cafes_joined'],
      'pointsAcquired': _wholeNumber(points['points_earned']),
      'rewardsRedeemed': redemptionCount['rewards_redeemed'],
      'mostLoyalCafe': cafe == null
          ? null
          : {
              'id': cafe['id'],
              'name': cafe['name'],
              'location': cafe['location'],
              'pointsEarned': _wholeNumber(cafe['points_earned']),
            },
      'mostExpensiveReward': reward == null
          ? null
          : {
              'name': reward['reward_name_snapshot'],
              'pointsSpent': reward['points_spent'],
              'cafeName': reward['cafe_name'],
            },
    });
  }

  // MySQL returns SUM over an integer column as an exact DECIMAL string.
  int _wholeNumber(Object? value) =>
      value is int ? value : int.parse(value as String);

  Future<Map<String, Object?>> _accountJson(int accountId) async {
    final account = (await db.select(
      'SELECT id, email, display_name FROM accounts WHERE id = ?',
      [accountId],
    )).first;
    final now = utcTimestamp(_clock());
    final roles = await db.select(
      '''SELECT s.cafe_id, s.role, c.name AS cafe_name,
                CASE WHEN $_activePeriod THEN 1 ELSE 0 END AS operational
         FROM staff s JOIN cafes c ON c.id=s.cafe_id
         LEFT JOIN cafe_subscriptions cs ON cs.cafe_id=s.cafe_id
         WHERE s.account_id=? AND s.is_active=1 ORDER BY s.cafe_id''',
      [now, now, accountId],
    );
    return {
      'id': account['id'],
      'email': account['email'],
      'name': account['display_name'],
      'operationalCafeIds': [
        for (final role in roles)
          if (role['operational'] == 1) role['cafe_id'],
      ],
      'roles': [
        for (final role in roles)
          {
            'cafeId': role['cafe_id'],
            'role': role['role'],
            'cafeName': role['cafe_name'],
          },
      ],
    };
  }

  Future<Response> _logout(Request request) async {
    await _authenticate(request);
    final token = request.headers['authorization']!.substring(7).trim();
    await db.execute('DELETE FROM sessions WHERE token_hash = ?', [
      hashSecret(token),
    ]);
    return Response(204);
  }

  Future<Response> _listCafes(
    int? accountId, {
    bool membershipsOnly = false,
  }) async {
    final rows = await _visibleCafes(
      accountId,
      membershipsOnly: membershipsOnly,
    );
    return _json(200, {'cafes': rows.map(_cafeJson).toList()});
  }

  Future<Response> _cafeDetail(Request request, int cafeId) async {
    final rows = await _visibleCafes(
      await _optionalAccount(request),
      cafeId: cafeId,
    );
    if (rows.isEmpty) throw _cafeUnavailable;
    return _json(200, {'cafe': _cafeJson(rows.single)});
  }

  // Discovery is public and operational only. A member can still read their
  // own membership context when its café is unavailable.
  Future<List<Row>> _visibleCafes(
    int? accountId, {
    int? cafeId,
    bool membershipsOnly = false,
  }) {
    final now = utcTimestamp(_clock());
    final visibility = membershipsOnly
        ? 'm.id IS NOT NULL'
        : cafeId == null
        ? '($_activePeriod)'
        : '(($_activePeriod) OR m.id IS NOT NULL)';
    return db.select(
      '''
      SELECT c.id, c.name, c.location, CAST(c.description AS CHAR) AS description,
             m.public_member_id, m.points_balance,
             CASE WHEN $_activePeriod THEN 1 ELSE 0 END AS operational
      FROM cafes c
      LEFT JOIN memberships m ON m.cafe_id=c.id AND m.account_id=?
      LEFT JOIN cafe_subscriptions cs ON cs.cafe_id=c.id
      WHERE $visibility ${cafeId == null ? '' : 'AND c.id=?'} ORDER BY c.id
      ''',
      [
        now,
        now,
        accountId ?? -1,
        if (!membershipsOnly) ...[now, now],
        ?cafeId,
      ],
    );
  }

  Map<String, Object?> _cafeJson(Row row) => {
    'id': row['id'],
    'name': row['name'],
    'location': row['location'],
    'description': row['description'],
    'isAvailable': row['operational'] == 1,
    'isMember': row['public_member_id'] != null,
    'memberId': row['public_member_id'],
    'pointsBalance': row['points_balance'] ?? 0,
  };

  Future<Response> _membership(int cafeId, int accountId) async {
    final rows = await db.select(
      'SELECT * FROM memberships WHERE cafe_id=? AND account_id=?',
      [cafeId, accountId],
    );
    if (rows.isEmpty) {
      throw const ApiException(
        404,
        'MEMBERSHIP_NOT_FOUND',
        'You have not joined this cafe.',
      );
    }
    return _json(200, {'membership': _membershipJson(rows.first)});
  }

  Future<Response> _joinCafe(int cafeId, int accountId) async {
    final existing = await db.select(
      'SELECT * FROM memberships WHERE cafe_id=? AND account_id=?',
      [cafeId, accountId],
    );
    if (existing.isNotEmpty) {
      return _json(200, {'membership': _membershipJson(existing.first)});
    }
    final publicId = 'M${randomHex(12).toUpperCase()}';
    final inserted = await db.execute(
      'INSERT INTO memberships(cafe_id, account_id, points_balance, public_member_id) VALUES (?, ?, 0, ?)',
      [cafeId, accountId, publicId],
    );
    final row = (await db.select('SELECT * FROM memberships WHERE id=?', [
      inserted.insertId,
    ])).first;
    return _json(201, {'membership': _membershipJson(row)});
  }

  Map<String, Object?> _membershipJson(Row row) => {
    'id': row['id'],
    'cafeId': row['cafe_id'],
    'memberId': row['public_member_id'],
    'pointsBalance': row['points_balance'],
    'qrPayload': 'PHERK_MEMBER:${row['public_member_id']}',
  };

  Future<int?> _optionalAccount(Request request) async {
    if (request.headers['authorization'] == null) return null;
    return _authenticate(request);
  }

  Future<int> _authenticate(Request request) async {
    final authorization = request.headers['authorization'];
    if (authorization == null || !authorization.startsWith('Bearer ')) {
      throw const ApiException(
        401,
        'UNAUTHENTICATED',
        'A valid session is required.',
      );
    }
    final token = authorization.substring(7).trim();
    if (token.isEmpty) {
      throw const ApiException(
        401,
        'UNAUTHENTICATED',
        'A valid session is required.',
      );
    }
    final rows = await db.select(
      'SELECT account_id, expires_at FROM sessions WHERE token_hash = ?',
      [hashSecret(token)],
    );
    if (rows.isEmpty ||
        !DateTime.parse(rows.first['expires_at'] as String).isAfter(_clock())) {
      throw const ApiException(
        401,
        'UNAUTHENTICATED',
        'The session is invalid or expired.',
      );
    }
    return rows.first['account_id'] as int;
  }

  Future<void> _requireRole(
    int accountId,
    int cafeId, {
    required bool managerOnly,
  }) async {
    final rows = await db.select(
      'SELECT role FROM staff WHERE account_id = ? AND cafe_id = ? AND is_active = 1',
      [accountId, cafeId],
    );
    final allowed =
        rows.isNotEmpty && (!managerOnly || rows.first['role'] == 'manager');
    if (!allowed) {
      throw const ApiException(
        403,
        'FORBIDDEN',
        'You do not have permission for this café.',
      );
    }
  }

  Future<Response> _listManagedRewards(int cafeId) async {
    final rows = await db.select(
      'SELECT * FROM rewards WHERE cafe_id = ? ORDER BY created_at DESC, id DESC',
      [cafeId],
    );
    return _json(200, {'rewards': rows.map(_rewardJson).toList()});
  }

  Future<Response> _listActiveRewards(Request request, int cafeId) async {
    final accountId = await _optionalAccount(request);
    final membership = accountId == null
        ? const <Row>[]
        : await db.select(
            'SELECT points_balance FROM memberships WHERE cafe_id=? AND account_id=?',
            [cafeId, accountId],
          );
    final balance = membership.isEmpty
        ? 0
        : membership.first['points_balance'] as int;
    final rows = await db.select(
      'SELECT * FROM rewards WHERE cafe_id = ? AND is_active = 1 ORDER BY id',
      [cafeId],
    );
    return _json(200, {
      'rewards': [
        for (final row in rows)
          {
            ..._rewardJson(row),
            'eligibility': membership.isEmpty
                ? 'JOIN_REQUIRED'
                : balance >= (row['points_cost'] as int)
                ? 'ELIGIBLE'
                : 'INSUFFICIENT_POINTS',
            'pointsBalance': balance,
          },
      ],
    });
  }

  Future<Response> _createReward(Request request, int cafeId) async {
    final values = _validateReward(body, partial: false);
    final timestamp = utcTimestamp(_clock());
    final inserted = await db.execute(
      '''INSERT INTO rewards(cafe_id, name, description, points_cost, is_active, created_at, updated_at)
         VALUES (?, ?, ?, ?, ?, ?, ?)''',
      [
        cafeId,
        values['name'],
        values['description'],
        values['pointsCost'],
        values['isActive'] == false ? 0 : 1,
        timestamp,
        timestamp,
      ],
    );
    final row = (await db.select('SELECT * FROM rewards WHERE id=?', [
      inserted.insertId,
    ])).first;
    return _json(201, {'reward': _rewardJson(row)});
  }

  Future<Response> _updateReward(
    Request request,
    int cafeId,
    int rewardId,
  ) async {
    final existing = await db.select(
      'SELECT * FROM rewards WHERE id = ? AND cafe_id = ?',
      [rewardId, cafeId],
    );
    if (existing.isEmpty) {
      throw const ApiException(404, 'REWARD_NOT_FOUND', 'Reward not found.');
    }
    final values = _validateReward(body, partial: true);
    if (values.isEmpty) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'At least one editable field is required.',
      );
    }
    final current = existing.first;
    await db.execute(
      '''UPDATE rewards
         SET name = ?, description = ?, points_cost = ?, is_active = ?, updated_at = ?
         WHERE id = ? AND cafe_id = ?''',
      [
        values['name'] ?? current['name'],
        values.containsKey('description')
            ? values['description']
            : current['description'],
        values['pointsCost'] ?? current['points_cost'],
        values.containsKey('isActive')
            ? (values['isActive'] == true ? 1 : 0)
            : current['is_active'],
        utcTimestamp(_clock()),
        rewardId,
        cafeId,
      ],
    );
    final updated = (await db.select(
      'SELECT * FROM rewards WHERE id = ? AND cafe_id = ?',
      [rewardId, cafeId],
    )).first;
    return _json(200, {'reward': _rewardJson(updated)});
  }

  Future<Response> _createRedemptionRequest(
    Request request,
    int cafeId,
    int accountId,
  ) async {
    final rewardId = body['rewardId'];
    if (rewardId is! int || rewardId <= 0) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'A valid reward is required.',
        fields: {'rewardId': 'Select a valid reward.'},
      );
    }
    final membership = await db.select(
      'SELECT * FROM memberships WHERE cafe_id = ? AND account_id = ?',
      [cafeId, accountId],
    );
    if (membership.isEmpty) {
      throw const ApiException(
        403,
        'MEMBERSHIP_REQUIRED',
        'Join this café before redeeming rewards.',
      );
    }
    final rewards = await db.select(
      'SELECT * FROM rewards WHERE id = ? AND cafe_id = ?',
      [rewardId, cafeId],
    );
    if (rewards.isEmpty) {
      throw const ApiException(404, 'REWARD_NOT_FOUND', 'Reward not found.');
    }
    final reward = rewards.first;
    if (reward['is_active'] != 1) {
      throw const ApiException(
        409,
        'REWARD_UNAVAILABLE',
        'This reward is currently paused.',
      );
    }
    final cost = reward['points_cost'] as int;
    if ((membership.first['points_balance'] as int) < cost) {
      throw const ApiException(
        409,
        'INSUFFICIENT_POINTS',
        'There are not enough points for this reward.',
      );
    }
    final rawToken = randomHex(32);
    final now = _clock();
    final inserted = await db.execute(
      '''INSERT INTO redemption_requests(
           cafe_id, membership_id, reward_id, token_hash, reward_name_snapshot,
           points_cost_snapshot, created_at, expires_at)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        cafeId,
        membership.first['id'],
        rewardId,
        hashSecret(rawToken),
        reward['name'],
        cost,
        utcTimestamp(now),
        utcTimestamp(now.add(rewardLifetime)),
      ],
    );
    return _json(201, {
      'requestId': inserted.insertId,
      'rewardName': reward['name'],
      'pointsCost': cost,
      'token': rawToken,
      'qrPayload': 'PHERK_REWARD:$rawToken',
      'expiresAt': utcTimestamp(now.add(rewardLifetime)),
      'serverTime': utcTimestamp(now),
    });
  }

  Future<Response> _redemptionStatus(
    int cafeId,
    int accountId,
    int? requestId,
  ) async {
    final rows = await db.select(
      '''SELECT rr.consumed_at, rr.expires_at, rr.points_cost_snapshot,
                r.is_active, r.points_cost, m.points_balance
         FROM redemption_requests rr
         JOIN memberships m ON m.id=rr.membership_id AND m.cafe_id=rr.cafe_id
         JOIN rewards r ON r.id=rr.reward_id AND r.cafe_id=rr.cafe_id
         WHERE rr.id=? AND rr.cafe_id=? AND m.account_id=?''',
      [requestId, cafeId, accountId],
    );
    if (rows.isEmpty) {
      throw const ApiException(
        404,
        'REDEMPTION_NOT_FOUND',
        'Redemption request not found.',
      );
    }
    final row = rows.single;
    final status = switch (row) {
      {'consumed_at': final String _} => 'CONFIRMED',
      {'expires_at': final String expiry}
          when !DateTime.parse(expiry).isAfter(_clock()) =>
        'EXPIRED',
      _ => await _pendingRedemptionStatus(cafeId, row),
    };
    return _json(200, {'status': status});
  }

  Future<String> _pendingRedemptionStatus(int cafeId, Row row) async {
    if (!await _isCafeAvailable(cafeId)) return 'CAFE_UNAVAILABLE';
    if (row['is_active'] != 1) return 'REWARD_UNAVAILABLE';
    if (row['points_cost'] != row['points_cost_snapshot']) {
      return 'REWARD_CHANGED';
    }
    if ((row['points_balance'] as int) < (row['points_cost_snapshot'] as int)) {
      return 'INSUFFICIENT_POINTS';
    }
    return 'PENDING';
  }

  Future<Response> _confirmRedemption(Request request, int cafeId) async {
    final token = body['token'];
    if (token is! String || token.trim().isEmpty) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'A redemption token is required.',
        fields: {'token': 'Enter a valid token.'},
      );
    }
    final rows = await db.select(
      '''SELECT rr.*, r.name AS current_name, r.points_cost AS current_cost,
                r.is_active, m.points_balance
         FROM redemption_requests rr
         JOIN rewards r ON r.id = rr.reward_id AND r.cafe_id = rr.cafe_id
         JOIN memberships m ON m.id = rr.membership_id AND m.cafe_id = rr.cafe_id
         WHERE rr.token_hash = ? AND rr.cafe_id = ?''',
      [hashSecret(token.replaceFirst('PHERK_REWARD:', '')), cafeId],
    );
    if (rows.isEmpty) {
      await _requireCafeAvailable(cafeId);
      throw const ApiException(
        404,
        'REDEMPTION_NOT_FOUND',
        'Redemption request not found.',
      );
    }
    final pending = rows.first;
    if (pending['consumed_at'] != null) {
      final prior = await db.select(
        'SELECT id FROM redemptions WHERE request_id = ?',
        [pending['id']],
      );
      if (prior.isNotEmpty) {
        return _json(200, {
          'redemptionId': prior.first['id'],
          'replayed': true,
        });
      }
      throw const ApiException(
        409,
        'QR_ALREADY_USED',
        'This redemption code was already used.',
      );
    }
    await _requireCafeAvailable(cafeId);
    if (!DateTime.parse(pending['expires_at'] as String).isAfter(_clock())) {
      throw const ApiException(
        410,
        'QR_EXPIRED',
        'This redemption code has expired.',
      );
    }
    if (pending['is_active'] != 1) {
      throw const ApiException(
        409,
        'REWARD_UNAVAILABLE',
        'This reward is currently paused.',
      );
    }
    if (pending['current_cost'] != pending['points_cost_snapshot']) {
      throw const ApiException(
        409,
        'REWARD_CHANGED',
        'The reward cost changed. Request a new code.',
      );
    }
    final cost = pending['points_cost_snapshot'] as int;
    if ((pending['points_balance'] as int) < cost) {
      throw const ApiException(
        409,
        'INSUFFICIENT_POINTS',
        'There are not enough points for this reward.',
      );
    }

    // The write lock plus guarded update makes confirmation single-use and
    // prevents a balance from becoming negative.
    final deduction = await db.execute(
      '''UPDATE memberships SET points_balance = points_balance - ?
         WHERE id = ? AND points_balance >= ?''',
      [cost, pending['membership_id'], cost],
    );
    if (deduction.affectedRows != 1) {
      throw const ApiException(
        409,
        'INSUFFICIENT_POINTS',
        'There are not enough points for this reward.',
      );
    }
    final now = utcTimestamp(_clock());
    final redemption = await db.execute(
      '''INSERT INTO redemptions(cafe_id, membership_id, reward_id, request_id,
           reward_name_snapshot, points_spent, confirmed_at, cashier_account_id)
         VALUES (?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        cafeId,
        pending['membership_id'],
        pending['reward_id'],
        pending['id'],
        pending['reward_name_snapshot'],
        cost,
        now,
        await _authenticate(request),
      ],
    );
    final redemptionId = redemption.insertId;
    await db.execute(
      '''INSERT INTO points(cafe_id, membership_id, type, delta, redemption_id, description, created_at)
         VALUES (?, ?, 'redeemed', ?, ?, ?, ?)''',
      [
        cafeId,
        pending['membership_id'],
        -cost,
        redemptionId,
        pending['reward_name_snapshot'],
        now,
      ],
    );
    final consumption = await db.execute(
      'UPDATE redemption_requests SET consumed_at = ? WHERE id = ? AND consumed_at IS NULL',
      [now, pending['id']],
    );
    if (consumption.affectedRows != 1) {
      throw const ApiException(
        409,
        'QR_ALREADY_USED',
        'This redemption code was already used.',
      );
    }
    return _json(201, {'redemptionId': redemptionId, 'pointsSpent': cost});
  }

  Future<Response> _lookupMember(Request request, int cafeId) async {
    final raw = body['memberId'] ?? body['qrPayload'];
    if (raw is! String || raw.trim().isEmpty) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'A member ID or member QR is required.',
      );
    }
    final value = raw.trim();
    if (value.startsWith('PHERK_REWARD:')) {
      throw const ApiException(
        400,
        'WRONG_QR_TYPE',
        'Scan a membership QR, not a reward QR.',
      );
    }
    final memberId = value.startsWith('PHERK_MEMBER:')
        ? value.substring(13)
        : value.toUpperCase();
    if (memberId.trim().isEmpty ||
        memberId.length > 48 ||
        memberId.contains(':')) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Enter a valid member ID or scan the membership QR.',
      );
    }
    final rows = await db.select(
      '''SELECT m.public_member_id, m.points_balance, a.display_name
      FROM memberships m JOIN accounts a ON a.id=m.account_id
      WHERE m.cafe_id=? AND m.public_member_id=?''',
      [cafeId, memberId],
    );
    if (rows.isEmpty) {
      throw const ApiException(
        404,
        'MEMBER_NOT_FOUND',
        'Member not found for this cafe.',
      );
    }
    final row = rows.first;
    return _json(200, {
      'member': {
        'memberId': row['public_member_id'],
        'name': row['display_name'],
        'pointsBalance': row['points_balance'],
      },
    });
  }

  Future<Response> _recordPurchase(
    Request request,
    int cafeId,
    int cashierId,
  ) async {
    final memberId = body['memberId'];
    final amount = body['amountCents'];
    final receipt = body['receiptReference'];
    final fields = <String, String>{};
    if (memberId is! String || memberId.trim().isEmpty) {
      fields['memberId'] = 'Member ID is required.';
    }
    if (amount is! int || amount <= 0 || amount > 100000000) {
      fields['amountCents'] = 'Enter a positive amount in cents.';
    }
    if (receipt is! String ||
        receipt.trim().isEmpty ||
        receipt.trim().length > 80) {
      fields['receiptReference'] = 'Receipt reference is required.';
    }
    if (fields.isNotEmpty) {
      throw ApiException(
        400,
        'VALIDATION_ERROR',
        'Please correct the highlighted fields.',
        fields: fields,
      );
    }
    final normalized = (receipt as String).trim().toUpperCase();
    final prior = await db.select(
      'SELECT * FROM purchases WHERE cafe_id=? AND receipt_normalized=?',
      [cafeId, normalized],
    );
    if (prior.isEmpty) await _requireCafeAvailable(cafeId);
    final memberRows = await db.select(
      'SELECT * FROM memberships WHERE cafe_id=? AND public_member_id=?',
      [cafeId, (memberId as String).trim().toUpperCase()],
    );
    if (memberRows.isEmpty) {
      throw const ApiException(
        404,
        'MEMBER_NOT_FOUND',
        'Member not found for this cafe.',
      );
    }
    final member = memberRows.first;
    if (prior.isNotEmpty) {
      final purchase = prior.first;
      if (purchase['membership_id'] != member['id'] ||
          purchase['amount_cents'] != amount) {
        throw const ApiException(
          409,
          'RECEIPT_CONFLICT',
          'That receipt was already used for a different purchase.',
        );
      }
      return _json(200, {
        'purchase': _purchaseJson(purchase, member['points_balance'] as int),
        'replayed': true,
      });
    }
    final rule = (await db.select(
      'SELECT * FROM cafe_earning_rules WHERE cafe_id=?',
      [cafeId],
    )).first;
    final rate = rule['points_per_dollar'] as int;
    final numerator = (amount as int) * rate;
    final award = rule['rounding_mode'] == 'HALF_UP'
        ? (numerator + 50) ~/ 100
        : numerator ~/ 100;
    final timestamp = utcTimestamp(_clock());
    final inserted = await db.execute(
      '''INSERT INTO purchases(cafe_id, membership_id, cashier_account_id,
      amount_cents, receipt_reference, receipt_normalized, awarded_points, rate_snapshot,
      rounding_snapshot, created_at) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)''',
      [
        cafeId,
        member['id'],
        cashierId,
        amount,
        receipt.trim(),
        normalized,
        award,
        rate,
        rule['rounding_mode'],
        timestamp,
      ],
    );
    final purchaseId = inserted.insertId;
    if (award > 0) {
      await db.execute(
        'UPDATE memberships SET points_balance=points_balance+? WHERE id=?',
        [award, member['id']],
      );
      await db.execute(
        '''INSERT INTO points(cafe_id, membership_id, type, delta, purchase_id, description, created_at)
        VALUES (?, ?, 'earned', ?, ?, 'Counter purchase', ?)''',
        [cafeId, member['id'], award, purchaseId, timestamp],
      );
    }
    final purchase = (await db.select('SELECT * FROM purchases WHERE id=?', [
      purchaseId,
    ])).first;
    final currentBalance =
        (await db.select('SELECT points_balance FROM memberships WHERE id=?', [
              member['id'],
            ])).first['points_balance']
            as int;
    return _json(201, {
      'purchase': _purchaseJson(purchase, currentBalance),
      'replayed': false,
    });
  }

  Map<String, Object?> _purchaseJson(Row row, int balance) => {
    'id': row['id'],
    'receiptReference': row['receipt_reference'],
    'amountCents': row['amount_cents'],
    'awardedPoints': row['awarded_points'],
    'pointsBalance': balance,
    'createdAt': row['created_at'],
  };

  Future<Response> _earningRule(int cafeId) async {
    final row = (await db.select(
      'SELECT * FROM cafe_earning_rules WHERE cafe_id=?',
      [cafeId],
    )).first;
    return _json(200, {'earningRule': _ruleJson(row)});
  }

  Future<Response> _updateEarningRule(Request request, int cafeId) async {
    final rate = body['pointsPerDollar'];
    final mode = body['roundingMode'];
    if (rate is! int ||
        rate <= 0 ||
        rate > 1000000 ||
        (mode != 'FLOOR' && mode != 'HALF_UP')) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'Use a positive whole-number rate and FLOOR or HALF_UP.',
      );
    }
    final updatedAt = utcTimestamp(_clock());
    final existing = await db.select(
      'SELECT cafe_id FROM cafe_earning_rules WHERE cafe_id=?',
      [cafeId],
    );
    if (existing.isEmpty) {
      await db.execute(
        'INSERT INTO cafe_earning_rules(cafe_id, points_per_dollar, rounding_mode, updated_at) VALUES (?, ?, ?, ?)',
        [cafeId, rate, mode, updatedAt],
      );
    } else {
      await db.execute(
        'UPDATE cafe_earning_rules SET points_per_dollar=?, rounding_mode=?, updated_at=? WHERE cafe_id=?',
        [rate, mode, updatedAt, cafeId],
      );
    }
    return _earningRule(cafeId);
  }

  Map<String, Object?> _ruleJson(Row row) => {
    'cafeId': row['cafe_id'],
    'pointsPerDollar': row['points_per_dollar'],
    'roundingMode': row['rounding_mode'],
    'updatedAt': row['updated_at'],
  };

  Future<Response> _activity(
    int? cafeId,
    int accountId,
    Map<String, String> query,
  ) async {
    final limit = query.containsKey('limit')
        ? int.tryParse(query['limit']!)
        : 25;
    final cursor = query['cursor'];
    final parts = cursor?.split('|');
    final before = parts?.first;
    final beforeId = parts?.length == 2 ? int.tryParse(parts!.last) : null;
    if (limit == null ||
        limit < 1 ||
        limit > 100 ||
        (cursor != null &&
            (before == null ||
                DateTime.tryParse(before) == null ||
                beforeId == null ||
                beforeId < 1))) {
      throw const ApiException(
        400,
        'INVALID_PAGINATION',
        'Use a valid activity cursor and page size.',
      );
    }
    final balance = (await db.select(
      '''SELECT COUNT(*) AS memberships, COALESCE(SUM(points_balance), 0) AS balance
      FROM memberships WHERE account_id=?
      ${cafeId == null ? '' : 'AND cafe_id=?'}''',
      [accountId, ?cafeId],
    )).single;
    if (cafeId != null && balance['memberships'] == 0) {
      throw const ApiException(
        404,
        'MEMBERSHIP_NOT_FOUND',
        'You have not joined this cafe.',
      );
    }
    final entries = await db.select(
      '''SELECT p.id, p.type, p.delta, p.description, p.created_at, c.name AS cafe_name
      FROM memberships m JOIN points p ON p.cafe_id=m.cafe_id AND p.membership_id=m.id
      JOIN cafes c ON c.id=m.cafe_id
      WHERE m.account_id=?
      ${cafeId == null ? '' : 'AND m.cafe_id=?'}
      ${cursor == null ? '' : 'AND (p.created_at < ? OR (p.created_at = ? AND p.id < ?))'}
      ORDER BY p.created_at DESC, p.id DESC LIMIT ?''',
      [
        accountId,
        ?cafeId,
        if (cursor != null) ...[before, before, beforeId],
        limit + 1,
      ],
    );
    return _json(200, {
      'pointsBalance': _wholeNumber(balance['balance']),
      'nextCursor': entries.length > limit
          ? '${entries[limit - 1]['created_at']}|${entries[limit - 1]['id']}'
          : null,
      'activity': [
        for (final row in entries.take(limit))
          {
            'id': row['id'],
            'type': row['type'],
            'delta': row['delta'],
            'cafeName': row['cafe_name'],
            'description': row['description'],
            'createdAt': row['created_at'],
          },
      ],
    });
  }

  Future<Response> _redemptionPreview(Request request, int cafeId) async {
    final token = body['token'];
    if (token is! String || token.trim().isEmpty) {
      throw const ApiException(
        400,
        'VALIDATION_ERROR',
        'A reward token is required.',
      );
    }
    final rows = await db.select(
      '''SELECT rr.*, r.is_active, r.points_cost AS current_cost,
      m.points_balance, m.public_member_id FROM redemption_requests rr
      JOIN rewards r ON r.id=rr.reward_id AND r.cafe_id=rr.cafe_id
      JOIN memberships m ON m.id=rr.membership_id AND m.cafe_id=rr.cafe_id
      WHERE rr.token_hash=? AND rr.cafe_id=?''',
      [hashSecret(token.replaceFirst('PHERK_REWARD:', '')), cafeId],
    );
    if (rows.isEmpty) {
      throw const ApiException(
        404,
        'REDEMPTION_NOT_FOUND',
        'Reward code not found for this cafe.',
      );
    }
    final row = rows.first;
    if (row['consumed_at'] != null) {
      throw const ApiException(
        409,
        'QR_ALREADY_USED',
        'This reward code was already used.',
      );
    }
    if (!DateTime.parse(row['expires_at'] as String).isAfter(_clock())) {
      throw const ApiException(
        410,
        'QR_EXPIRED',
        'This reward code has expired.',
      );
    }
    if (row['is_active'] != 1) {
      throw const ApiException(
        409,
        'REWARD_UNAVAILABLE',
        'This reward is currently paused.',
      );
    }
    if (row['current_cost'] != row['points_cost_snapshot']) {
      throw const ApiException(
        409,
        'REWARD_CHANGED',
        'The reward changed. Request a new code.',
      );
    }
    if ((row['points_balance'] as int) < (row['points_cost_snapshot'] as int)) {
      throw const ApiException(
        409,
        'INSUFFICIENT_POINTS',
        'There are not enough points.',
      );
    }
    return _json(200, {
      'redemption': {
        'rewardName': row['reward_name_snapshot'],
        'pointsCost': row['points_cost_snapshot'],
        'memberId': row['public_member_id'],
        'pointsBalance': row['points_balance'],
        'balanceAfter':
            (row['points_balance'] as int) -
            (row['points_cost_snapshot'] as int),
        'expiresAt': row['expires_at'],
      },
    });
  }

  Map<String, Object?> _validateReward(
    Map<String, Object?> body, {
    required bool partial,
  }) {
    const allowed = {'name', 'description', 'pointsCost', 'isActive'};
    final unknown = body.keys.where((key) => !allowed.contains(key));
    if (unknown.isNotEmpty) {
      throw ApiException(
        400,
        'VALIDATION_ERROR',
        'Unsupported field: ${unknown.first}.',
      );
    }
    final fields = <String, String>{};
    final result = <String, Object?>{};

    if (!partial || body.containsKey('name')) {
      final name = body['name'];
      if (name is! String || name.trim().isEmpty) {
        fields['name'] = 'Name is required.';
      } else if (name.trim().length > 120) {
        fields['name'] = 'Name must be 120 characters or fewer.';
      } else {
        result['name'] = name.trim();
      }
    }
    if (body.containsKey('description')) {
      final description = body['description'];
      if (description != null && description is! String) {
        fields['description'] = 'Description must be text.';
      } else if (description is String && description.trim().length > 500) {
        fields['description'] = 'Description must be 500 characters or fewer.';
      } else {
        final normalized = (description as String?)?.trim();
        result['description'] = normalized == null || normalized.isEmpty
            ? null
            : normalized;
      }
    } else if (!partial) {
      result['description'] = null;
    }
    if (!partial || body.containsKey('pointsCost')) {
      final cost = body['pointsCost'];
      if (cost is! int || cost <= 0 || cost > 2147483647) {
        fields['pointsCost'] = 'Points cost must be a positive whole number.';
      } else {
        result['pointsCost'] = cost;
      }
    }
    if (body.containsKey('isActive')) {
      final active = body['isActive'];
      if (active is! bool) {
        fields['isActive'] = 'Status must be true or false.';
      } else {
        result['isActive'] = active;
      }
    }
    if (fields.isNotEmpty) {
      throw ApiException(
        400,
        'VALIDATION_ERROR',
        'Please correct the highlighted fields.',
        fields: fields,
      );
    }
    return result;
  }

  Map<String, Object?> _rewardJson(Row row) => {
    'id': row['id'],
    'cafeId': row['cafe_id'],
    'name': row['name'],
    'description': row['description'],
    'pointsCost': row['points_cost'],
    'isActive': row['is_active'] == 1,
    'createdAt': row['created_at'],
    'updatedAt': row['updated_at'],
  };
}

Future<Map<String, Object?>> _body(Request request) async {
  const limit = 32 * 1024;
  const tooLarge = ApiException(
    413,
    'REQUEST_TOO_LARGE',
    'Request body exceeds 32 KiB.',
  );
  if ((request.contentLength ?? 0) > limit) throw tooLarge;
  final body = BytesBuilder(copy: false);
  await for (final chunk in request.read()) {
    if (body.length + chunk.length > limit) throw tooLarge;
    body.add(chunk);
  }
  final text = utf8.decode(body.takeBytes());
  if (text.trim().isEmpty) return {};
  final decoded = jsonDecode(text);
  if (decoded is! Map<String, dynamic>) throw const FormatException();
  return decoded;
}

Response _json(int status, Object value) => Response(
  status,
  body: jsonEncode(value),
  headers: {
    'content-type': 'application/json; charset=utf-8',
    'cache-control': 'no-store',
  },
);
