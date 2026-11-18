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
      find.widgetWithText(TextField, 'Name'),
      'New Customer',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Email'),
      'guest@example.test',
    );
    await tester.enterText(
      find.widgetWithText(TextField, 'Password'),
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
    expect(find.byTooltip('Switch to dark mode'), findsOneWidget);
    expect(find.text('Sign in'), findsNothing);
    expect(api.token, 'customer-session');
  });

  testWidgets('activity filter, stats, account edits, and theme are usable', (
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

    await tester.tap(find.byTooltip('Switch to dark mode'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Switch to light mode'), findsOneWidget);
    expect(
      (await SharedPreferences.getInstance()).getBool('customer.darkMode'),
      isTrue,
    );
    expect(find.text('Cafés joined'), findsOneWidget);
  });

  testWidgets('eligible reward produces a QR and shows confirmation', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(1200, 800));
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
}

Future<void> _openCafe(WidgetTester tester, ApiClient api) async {
  await tester.pumpWidget(PherkCoffeeApplication(api: api));
  await tester.pumpAndSettle();
  await tester.ensureVisible(find.text('Bloom & Bean'));
  await tester.tap(find.text('Bloom & Bean'));
  await tester.pumpAndSettle();
}

ApiClient _api({bool joined = false}) => ApiClient(
  Uri.parse('http://test.invalid'),
  httpClient: MockClient((request) async {
    final cafe = {
      'id': 1,
      'name': 'Bloom & Bean',
      'location': 'Phnom Penh',
      'isMember': joined,
      'pointsBalance': joined ? 24 : 0,
    };
    final body = switch ((request.method, request.url.path)) {
      ('GET', '/api/v1/cafes') => {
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
        'membership': {'memberId': 'M1028', 'qrPayload': 'PHERK_MEMBER:M1028'},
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
