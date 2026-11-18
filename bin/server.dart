import 'dart:io';

import 'package:pherkcoffee/backend/api.dart';
import 'package:pherkcoffee/backend/demo_seed.dart';
import 'package:pherkcoffee/backend/mysql_database.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

Future<void> main(List<String> arguments) async {
  final env = _configuration(File('.env'));
  MySqlDatabase? database;
  try {
    database = MySqlDatabase(
      host: env['PHERK_DB_HOST'] ?? '127.0.0.1',
      port: _number(env, 'PHERK_DB_PORT', 3306, 65535),
      name: _required(env, 'PHERK_DB_NAME'),
      user: _required(env, 'PHERK_DB_USER'),
      password: env['PHERK_DB_PASSWORD'] ?? '',
      tls: env['PHERK_DB_TLS'] != 'false',
      caFile: env['PHERK_DB_CA_FILE'],
    );
    final host = env['PHERK_API_HOST'] ?? '127.0.0.1';
    final port = _number(env, 'PHERK_API_PORT', 8080, 65535);
    final api = LoyaltyApi(
      database,
      allowedOrigins: (env['PHERK_WEB_ORIGINS'] ?? '')
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toSet(),
      rewardLifetime: Duration(
        seconds: _number(env, 'PHERK_REWARD_QR_SECONDS', 300, 3600),
      ),
    );
    await database.migrate();
    if (arguments.contains('--seed-demo')) await seedDemo(database);
    final server = await shelf_io.serve(api.handler, host, port);
    stdout.writeln(
      'PherkCoffee API listening on http://${server.address.host}:${server.port}',
    );

    await ProcessSignal.sigint.watch().first;
    await server.close();
    await database.close();
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    await database?.close();
    exitCode = 1;
  } catch (_) {
    stderr.writeln(
      'Could not start the API. Verify that MySQL is running, the schema exists, and the .env user has access.',
    );
    await database?.close();
    exitCode = 1;
  }
}

Map<String, String> _configuration(File file) {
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

String _required(Map<String, String> env, String key) {
  final value = env[key]?.trim();
  if (value == null || value.isEmpty) {
    throw FormatException(
      'Set $key in the customer .env or process environment.',
    );
  }
  return value;
}

int _number(Map<String, String> env, String key, int fallback, int maximum) {
  final input = env[key];
  if (input == null) return fallback;
  final value = int.tryParse(input);
  if (value == null || value < 1 || value > maximum) {
    throw FormatException('$key must be between 1 and $maximum.');
  }
  return value;
}
