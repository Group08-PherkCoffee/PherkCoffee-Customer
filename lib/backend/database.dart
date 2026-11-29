import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

String hashSecret(String value) =>
    sha256.convert(utf8.encode(value)).toString();

String randomHex(int bytes) {
  final random = Random.secure();
  return List.generate(
    bytes,
    (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
  ).join();
}

const accountPasswordRequirements =
    'Use 8–128 characters with a capital letter and a number.';

bool isValidAccountEmail(String email) =>
    email.length <= 254 &&
    RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(email);

bool isValidAccountPassword(Object? password) =>
    password is String &&
    password.length >= 8 &&
    password.length <= 128 &&
    RegExp('[A-Z]').hasMatch(password) &&
    RegExp('[0-9]').hasMatch(password);

String hashPassword(String password, {String? salt, int iterations = 60000}) {
  final actualSalt = salt ?? randomHex(16);
  final key = _pbkdf2(password, actualSalt, iterations);
  return 'pbkdf2-sha256\$$iterations\$$actualSalt\$$key';
}

bool verifyPassword(String password, String encoded) {
  final parts = encoded.split(r'$');
  if (parts.length != 4 || parts[0] != 'pbkdf2-sha256') return false;
  final iterations = int.tryParse(parts[1]);
  if (iterations == null ||
      iterations < 10000 ||
      iterations > 1000000 ||
      !RegExp(r'^(?:[0-9a-f]{2}){1,64}$').hasMatch(parts[2]) ||
      !RegExp(r'^[0-9a-f]{64}$').hasMatch(parts[3])) {
    return false;
  }
  final calculated = hashPassword(
    password,
    salt: parts[2],
    iterations: iterations,
  );
  var different = calculated.length ^ encoded.length;
  for (var i = 0; i < min(calculated.length, encoded.length); i++) {
    different |= calculated.codeUnitAt(i) ^ encoded.codeUnitAt(i);
  }
  return different == 0;
}

String _pbkdf2(String password, String saltHex, int iterations) {
  final salt = Uint8List.fromList([
    for (var i = 0; i < saltHex.length; i += 2)
      int.parse(saltHex.substring(i, i + 2), radix: 16),
  ]);
  final input = Uint8List(salt.length + 4)
    ..setAll(0, salt)
    ..setAll(salt.length, const [0, 0, 0, 1]);
  final hmac = Hmac(sha256, utf8.encode(password));
  var u = Uint8List.fromList(hmac.convert(input).bytes);
  final output = Uint8List.fromList(u);
  for (var round = 1; round < iterations; round++) {
    u = Uint8List.fromList(hmac.convert(u).bytes);
    for (var i = 0; i < output.length; i++) {
      output[i] ^= u[i];
    }
  }
  return output.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();
}

typedef Row = Map<String, Object?>;

abstract interface class LoyaltyDatabase {
  Future<T> transaction<T>(Future<T> Function(LoyaltyConnection) action);
  Future<void> ping();
}

abstract interface class LoyaltyConnection {
  Future<List<Row>> select(String sql, [List<Object?> params = const []]);
  Future<List<Row>> selectForUpdate(String sql, List<Object?> params);
  Future<WriteResult> execute(String sql, [List<Object?> params = const []]);
  Future<bool> cafeExists(int cafeId, {required bool lock});
}

Future<int> insertPasswordAccount(
  LoyaltyConnection db, {
  required String name,
  required String email,
  required String password,
}) async {
  final inserted = await db.execute(
    'INSERT INTO accounts(email, display_name, password_hash) VALUES (?, ?, ?)',
    [email, name, hashPassword(password)],
  );
  return inserted.insertId;
}

class WriteResult {
  const WriteResult(this.insertId, this.affectedRows);
  final int insertId;
  final int affectedRows;
}

class DuplicateKey implements Exception {
  const DuplicateKey();
}

// Fixed precision keeps UTC timestamps in chronological string order.
String utcTimestamp(DateTime instant) {
  final value = instant.toUtc().toIso8601String();
  return value.length == 24 ? '${value.substring(0, 23)}000Z' : value;
}
