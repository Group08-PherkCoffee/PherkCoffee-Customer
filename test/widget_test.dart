import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pherkcoffee/app/full_app.dart';
import 'package:pherkcoffee/core/api_client.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));
  testWidgets('opens Discover first and protects the My cafés destination', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(320, 700));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(PherkCoffeeApplication(api: _api(joined: true)));
    await tester.pumpAndSettle();
    final nav = tester.widget<NavigationBar>(find.byType(NavigationBar));
    expect(
      nav.destinations.cast<NavigationDestination>().map((item) => item.label),
      ['Discover', 'My cafés', 'Activity', 'Account'],
    );
    expect(nav.selectedIndex, 0);
    final photo = find.byWidgetPredicate(
      (widget) => widget is AspectRatio && widget.aspectRatio == 16 / 9,
    );
    expect(photo, findsWidgets);
    await tester.tap(find.widgetWithText(NavigationDestination, 'My cafés'));
    await tester.pumpAndSettle();
    expect(find.text('Sign in to continue'), findsOneWidget);
    expect(find.text('24 pts'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a guest can browse, sign in, join and show a member QR', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 790));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _api();
    await _openCafe(tester, api);
    expect(find.text('Free iced latte'), findsOneWidget);
    expect(find.text('Join to earn points'), findsOneWidget);

    await tester.tap(find.text('Sign in to join'));
    await tester.pumpAndSettle();
    expect(find.text('Demo Cashier'), findsNothing);
    expect(find.text('Demo Manager'), findsNothing);
    await tester.enterText(find.byType(TextField).first, 'guest@example.test');
    await tester.enterText(find.byType(TextField).last, 'Coffee123!');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Show member QR'));
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);
    expect(find.text('Member ID · M1028'), findsOneWidget);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.text('Counter purchase'), findsOneWidget);
    await tester.tap(find.text('Load older activity'));
    await tester.pumpAndSettle();
    expect(find.text('Older reward'), findsOneWidget);
  });

  testWidgets('sign-up can retry when the API becomes reachable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var attempts = 0;
    final api = ApiClient(
      Uri.parse('http://test.invalid'),
      httpClient: MockClient((request) async {
        Map<String, Object> data;
        switch ((request.method, request.url.path)) {
          case ('GET', '/api/v1/cafes'):
            data = {'cafes': []};
          case ('POST', '/api/v1/accounts'):
            expect(jsonDecode(request.body)['name'], 'New Customer');
            if (++attempts == 1) {
              throw http.ClientException('Connection refused');
            }
            data = {
              'account': {'id': 1},
            };
          case ('POST', '/api/v1/sessions'):
            expect(attempts, 2);
            data = {
              'token': 'customer-session',
              'user': {'id': 1, 'name': 'New Customer'},
            };
          default:
            throw StateError(
              'Unexpected request ${request.method} ${request.url.path}',
            );
        }
        return http.Response(jsonEncode(data), 200);
      }),
    );

    await tester.pumpWidget(PherkCoffeeApplication(api: api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('New to PherkCoffee? Create an account'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('customer-auth-name')),
      'New Customer',
    );
    await tester.enterText(
      find.byKey(const Key('customer-auth-email')),
      'guest@example.test',
    );
    await tester.enterText(
      find.byKey(const Key('customer-auth-password')),
      'Coffee123!',
    );
    final create = find.widgetWithText(FilledButton, 'Create account');
    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not reach the PherkCoffee API'),
      findsOneWidget,
    );

    await tester.ensureVisible(create);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch to dark mode'), findsNothing);
    expect(find.text('Sign in'), findsNothing);
    expect(api.token, 'customer-session');
  });

  testWidgets('activity filter, stats and account edits work in light mode', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(375, 760));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(PherkCoffeeApplication(api: _api(joined: true)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'guest@example.test');
    await tester.enterText(find.byType(TextField).last, 'Coffee123!');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Activity'));
    await tester.pumpAndSettle();
    expect(find.text('None'), findsOneWidget);
    expect(find.text('24 points across all cafés'), findsOneWidget);
    await tester.tap(find.text('None'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Bloom & Bean'));
    await tester.pumpAndSettle();
    expect(find.text('24 points'), findsOneWidget);

    expect(find.text('Account'), findsOneWidget);
    await tester.tap(find.byTooltip('Account & Statistics'));
    await tester.pumpAndSettle();
    expect(find.text('guest@example.test'), findsOneWidget);
    await tester.tap(find.byTooltip('Edit name'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'Updated Customer');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Updated Customer'), findsOneWidget);

    await tester.tap(find.text('Change password'));
    await tester.pumpAndSettle();
    expect(find.text('Old password'), findsOneWidget);
    expect(find.text('New password'), findsOneWidget);
    expect(find.text('Confirm new password'), findsOneWidget);
    final fields = find.byType(TextField);
    expect(tester.getSize(fields.first).width, greaterThan(285));
    final endOfOld = tester.getBottomLeft(fields.at(0)).dy;
    final startOfNew = tester.getTopLeft(fields.at(1)).dy;
    final endOfNew = tester.getBottomLeft(fields.at(1)).dy;
    final startOfConfirmation = tester.getTopLeft(fields.at(2)).dy;
    expect(startOfConfirmation - endOfNew, greaterThan(24));
    expect(startOfNew - endOfOld, greaterThan(startOfConfirmation - endOfNew));
    await tester.enterText(find.byType(TextField).at(0), 'Coffee123!');
    await tester.enterText(find.byType(TextField).at(1), 'Mocha2026!');
    await tester.enterText(find.byType(TextField).at(2), 'Mismatch2026!');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Enter matching new passwords.'), findsOneWidget);
    await tester.enterText(find.byType(TextField).at(2), 'Mocha2026!');
    await tester.tap(find.text('Save'));
    await tester.pumpAndSettle();
    expect(find.text('Password changed'), findsOneWidget);

    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.light,
    );
    expect(find.text('Cafés joined'), findsOneWidget);
  });

  testWidgets('eligible reward produces a QR and shows confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await _openCafe(tester, _api(joined: true));
    await tester.tap(find.byTooltip('Redeem'));
    await tester.pumpAndSettle();
    expect(find.byType(QrImageView), findsOneWidget);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    await tester.pumpAndSettle();
    expect(find.text('Reward redeemed'), findsOneWidget);
    expect(find.byType(QrImageView), findsNothing);
  });
  testWidgets(
    'customer keeps authentication across the 600 logical pixel boundary',
    (tester) async {
      final binding = tester.binding;
      await binding.setSurfaceSize(const Size(800, 844));
      addTearDown(() => binding.setSurfaceSize(null));
      final api = _api();
      await tester.pumpWidget(PherkCoffeeApplication(api: api));
      expect(find.text('Mobile experience only'), findsOneWidget);
      for (final width in [320.0, 390.0, 599.0]) {
        await binding.setSurfaceSize(Size(width, 844));
        await tester.pumpAndSettle();
        expect(find.text('Bloom & Bean'), findsOneWidget);
      }
      await tester.tap(find.text('Sign in'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byType(TextField).first,
        'guest@example.test',
      );
      await tester.enterText(find.byType(TextField).last, 'Coffee123!');
      await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await tester.pumpAndSettle();
      for (final width in [600.0, 820.0, 1280.0]) {
        await binding.setSurfaceSize(Size(width, 844));
        await tester.pumpAndSettle();
        expect(find.text('Mobile experience only'), findsOneWidget);
        expect(find.text('Bloom & Bean'), findsNothing);
      }
      await binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(api.token, 'customer-session');
      expect(find.text('Bloom & Bean'), findsOneWidget);
      expect(find.text('Sign in'), findsNothing);
    },
  );

  testWidgets(
    'reward polls never overlap and refresh immediately on foreground and resize',
    (tester) async {
      final binding = tester.binding;
      await binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => binding.setSurfaceSize(null));
      final inFlight = Completer<http.Response>();
      var checks = 0;
      final api = _api(
        joined: true,
        statusResponse: () async {
          checks++;
          if (checks == 1) return inFlight.future;
          return _statusResponse(checks == 3 ? 'CONFIRMED' : 'PENDING');
        },
      );
      await _openCafe(tester, api);
      await tester.tap(find.byTooltip('Redeem'));
      await tester.pumpAndSettle();
      await tester.pump(const Duration(seconds: 3));
      await tester.pump(const Duration(seconds: 3));
      expect(checks, 1);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      inFlight.complete(_statusResponse('PENDING'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 5));
      expect(checks, 1);
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(checks, 2);
      await binding.setSurfaceSize(const Size(600, 844));
      await tester.pump();
      await tester.pump(const Duration(seconds: 8));
      expect(checks, 2);
      await binding.setSurfaceSize(const Size(390, 844));
      await tester.pumpAndSettle();
      expect(checks, 3);
      expect(find.text('Reward redeemed'), findsOneWidget);
      expect(find.text('Updated balance · 4 points'), findsOneWidget);
      expect(find.byType(QrImageView), findsNothing);
      await tester.pump(const Duration(seconds: 4));
      expect(checks, 3);
    },
  );

  for (final status in ['EXPIRED', 'CAFE_UNAVAILABLE']) {
    testWidgets('status retry stops polling after $status', (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var calls = 0;
      await _openCafe(
        tester,
        _api(
          joined: true,
          statusResponse: () async {
            if (++calls == 1) throw http.ClientException('offline');
            return _statusResponse(status);
          },
        ),
      );
      await tester.tap(find.byTooltip('Redeem'));
      await tester.pumpAndSettle();
      final check = find.text('Check reward status');
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Could not check the reward status'),
        findsOneWidget,
      );
      await tester.ensureVisible(check);
      await tester.tap(check);
      await tester.pumpAndSettle();
      expect(find.byType(QrImageView), findsNothing);
      expect(
        find.text(status == 'EXPIRED' ? 'Code expired' : 'Reward unavailable'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      expect(calls, 2);
    });
  }

  testWidgets('leaving a pending QR route disposes its polling timer', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var calls = 0;
    await _openCafe(
      tester,
      _api(
        joined: true,
        statusResponse: () async {
          calls++;
          return _statusResponse('PENDING');
        },
      ),
    );
    await tester.tap(find.byTooltip('Redeem'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 3));
    expect(calls, 1);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 6));
    expect(calls, 1);
    expect(find.byType(QrImageView), findsNothing);
  });

  testWidgets('a revoked Customer session clears membership context', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final api = _api(revokeMembershipRead: true);
    await tester.pumpWidget(PherkCoffeeApplication(api: api));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sign in'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).first, 'guest@example.test');
    await tester.enterText(find.byType(TextField).last, 'Coffee123!');
    await tester.tap(find.widgetWithText(FilledButton, 'Sign in'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('My cafés'));
    await tester.pumpAndSettle();
    expect(api.token, isNull);
    expect(find.text('Your session expired. Sign in again.'), findsOneWidget);
    expect(find.text('Sign in'), findsOneWidget);
  });

  testWidgets(
    'retains balance and hides join and redemption when a member café expires',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      var available = true;
      await _openCafe(tester, _api(joined: true, available: () => available));
      available = false;
      await tester.tap(find.byTooltip('Refresh café'));
      await tester.pumpAndSettle();
      expect(find.text('Café temporarily unavailable'), findsOneWidget);
      expect(find.text('24'), findsOneWidget);
      expect(find.text('Show member QR'), findsNothing);
      expect(find.byTooltip('Redeem'), findsNothing);
    },
  );
}

Future<void> _openCafe(WidgetTester tester, ApiClient api) async {
  await tester.pumpWidget(PherkCoffeeApplication(api: api));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Bloom & Bean'));
  await tester.tap(find.text('Bloom & Bean'));
  await tester.pumpAndSettle();
}

http.Response _statusResponse(String status) =>
    http.Response(jsonEncode({'status': status}), 200);

ApiClient _api({
  bool joined = false,
  bool Function()? available,
  Future<http.Response> Function()? statusResponse,
  bool revokeMembershipRead = false,
}) => ApiClient(
  Uri.parse('http://test.invalid'),
  httpClient: MockClient((request) async {
    if (revokeMembershipRead && request.url.path == '/api/v1/me/memberships') {
      return http.Response(
        jsonEncode({
          'error': {'code': 'UNAUTHENTICATED', 'message': 'Session expired.'},
        }),
        401,
      );
    }
    final cafe = {
      'id': 1,
      'name': 'Bloom & Bean',
      'location': 'Phnom Penh',
      'isMember': joined,
      'isAvailable': available?.call() ?? true,
      'pointsBalance': joined ? 24 : 0,
    };
    if (request.url.path == '/api/v1/cafes/1/redemption-requests/1' &&
        statusResponse != null) {
      return statusResponse();
    }
    final body = switch ((request.method, request.url.path)) {
      ('GET', '/api/v1/cafes') || ('GET', '/api/v1/me/memberships') => {
        'cafes': [cafe],
      },
      ('GET', '/api/v1/cafes/1') => {'cafe': cafe},
      ('GET', '/api/v1/cafes/1/rewards') => {
        'rewards': [
          {
            'id': 1,
            'name': 'Free iced latte',
            'pointsCost': 20,
            'pointsBalance': cafe['pointsBalance'],
            'eligibility': joined ? 'ELIGIBLE' : 'JOIN_REQUIRED',
          },
        ],
      },
      ('POST', '/api/v1/sessions') => {
        'token': 'customer-session',
        'user': {
          'id': 1,
          'name': 'Customer',
          'email': 'guest@example.test',
          'roles': [
            {'role': 'manager', 'cafeId': 1},
          ],
        },
      },
      ('POST', '/api/v1/cafes/1/membership') => {'isMember': joined = true},
      ('GET', '/api/v1/cafes/1/membership') => {
        'membership': {
          'memberId': 'M1028',
          'qrPayload': 'PHERK_MEMBER:M1028',
          'pointsBalance': 4,
        },
      },
      ('PATCH', '/api/v1/me') => {
        'user': {
          'id': 1,
          'name': jsonDecode(request.body)['name'],
          'email': 'guest@example.test',
        },
      },
      ('POST', '/api/v1/me/password') => {},
      ('GET', '/api/v1/me/statistics') => {
        'cafesJoined': 1,
        'pointsAcquired': 24,
        'rewardsRedeemed': 0,
        'mostLoyalCafe': {'id': 1, 'name': 'Bloom & Bean', 'pointsEarned': 24},
        'mostExpensiveReward': null,
      },
      ('GET', '/api/v1/me/activity') ||
      ('GET', '/api/v1/cafes/1/membership/activity') => {
        'pointsBalance': 24,
        'nextCursor': request.url.queryParameters.isEmpty ? 'next' : null,
        'activity': [
          {
            'description': request.url.queryParameters.isEmpty
                ? 'Counter purchase'
                : 'Older reward',
            'createdAt': '2026-11-18T08:00:00Z',
            'delta': request.url.queryParameters.isEmpty ? 24 : -20,
          },
        ],
      },
      ('POST', '/api/v1/cafes/1/redemption-requests') => {
        'requestId': 1,
        'qrPayload': 'PHERK_REWARD:sample',
        'expiresAt': '2026-11-18T08:05:00Z',
        'serverTime': '2026-11-18T08:00:00Z',
      },
      ('GET', '/api/v1/cafes/1/redemption-requests/1') => {
        'status': 'CONFIRMED',
      },
      _ => throw StateError(
        'Unexpected request ${request.method} ${request.url.path}',
      ),
    };
    return http.Response(
      jsonEncode(body),
      200,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  }),
);
