import 'dart:io';

import 'package:pherkcoffee/backend/mysql_database.dart';

MySqlDatabase openLocalDatabase(Map<String, String> env) => MySqlDatabase(
  host: env['PHERK_DB_HOST'] ?? '127.0.0.1',
  port: intSetting(env, 'PHERK_DB_PORT', 3306, 65535),
  name: _requiredSetting(env, 'PHERK_DB_NAME'),
  user: _requiredSetting(env, 'PHERK_DB_USER'),
  password: env['PHERK_DB_PASSWORD'] ?? '',
  tls: env['PHERK_DB_TLS'] != 'false',
  caFile: env['PHERK_DB_CA_FILE'],
);

Map<String, String> readLocalConfiguration(File file) {
  final config = <String, String>{};
  if (file.existsSync()) {
    for (final line in file.readAsLinesSync()) {
      final separator = line.indexOf('=');
      if (separator <= 0 || line.trimLeft().startsWith('#')) continue;
      config[line.substring(0, separator).trim()] = line.substring(
        separator + 1,
      );
    }
  }
  return {...config, ...Platform.environment};
}

String _requiredSetting(Map<String, String> env, String key) {
  final value = env[key]?.trim();
  if (value == null || value.isEmpty) {
    throw FormatException(
      'Set $key in the customer .env or process environment.',
    );
  }
  return value;
}

int intSetting(Map<String, String> env, String key, int fallback, int maximum) {
  final input = env[key];
  if (input == null) return fallback;
  final value = int.tryParse(input);
  if (value == null || value < 1 || value > maximum) {
    throw FormatException('$key must be between 1 and $maximum.');
  }
  return value;
}
