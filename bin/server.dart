import 'dart:async';
import 'dart:io';

import 'package:pherkcoffee/backend/api.dart';
import 'package:pherkcoffee/backend/demo_seed.dart';
import 'package:pherkcoffee/backend/mysql_database.dart';
import 'package:shelf/shelf_io.dart' as shelf_io;

import 'local_config.dart';

Future<void> main(List<String> arguments) async {
  final env = readLocalConfiguration(File('.env'));
  MySqlDatabase? database;
  try {
    database = openLocalDatabase(env);
    final host =
        env['PHERK_API_HOST'] ??
        (env.containsKey('PORT') ? '0.0.0.0' : '127.0.0.1');
    final port = intSetting(
      env,
      env.containsKey('PHERK_API_PORT') ? 'PHERK_API_PORT' : 'PORT',
      8080,
      65535,
    );
    final api = LoyaltyApi(
      database,
      allowedOrigins: (env['PHERK_WEB_ORIGINS'] ?? '')
          .split(',')
          .map((value) => value.trim())
          .where((value) => value.isNotEmpty)
          .toSet(),
      rewardLifetime: Duration(
        seconds: intSetting(env, 'PHERK_REWARD_QR_SECONDS', 300, 3600),
      ),
    );
    await database.migrate();
    if (arguments.contains('--seed-demo')) await seedDemo(database);
    final server = await shelf_io.serve(api.handler, host, port);
    stdout.writeln(
      'PherkCoffee API listening on http://${server.address.host}:${server.port}',
    );

    final shutdown = Completer<void>();
    final signals = [
      ProcessSignal.sigint,
      if (!Platform.isWindows) ProcessSignal.sigterm,
    ];
    final subscriptions = [
      for (final signal in signals)
        signal.watch().listen((_) {
          if (!shutdown.isCompleted) shutdown.complete();
        }),
    ];
    await shutdown.future;
    await Future.wait(
      subscriptions.map((subscription) => subscription.cancel()),
    );
    await server.close();
    await database.close();
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    await database?.close();
    exitCode = 1;
  } catch (_) {
    stderr.writeln(
      'Could not start the API. Check MySQL connectivity, TLS trust, schema access and migration permissions.',
    );
    await database?.close();
    exitCode = 1;
  }
}
