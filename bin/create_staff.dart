import 'dart:io';

import 'package:pherkcoffee/backend/database.dart';
import 'package:pherkcoffee/backend/mysql_database.dart';
import 'package:pherkcoffee/backend/staff_accounts.dart';

import 'local_config.dart';

Future<void> main() async {
  MySqlDatabase? database;
  try {
    if (!stdin.hasTerminal) {
      throw const FormatException(
        'Run this command in an interactive terminal.',
      );
    }

    final env = readLocalConfiguration(File('.env'));
    final local = database = openLocalDatabase(env);
    await local.migrate();
    final cafes = await local.transaction(
      (db) => db.select('SELECT id, name FROM cafes ORDER BY name, id'),
    );
    if (cafes.isEmpty) {
      throw const FormatException(
        'Create a café in this database before assigning staff.',
      );
    }

    stdout.writeln('Cafés in ${local.name}');
    final byId = {
      for (final cafe in cafes) cafe['id'] as int: cafe['name'] as String,
    };
    for (final entry in byId.entries) {
      stdout.writeln('  ${entry.key}  ${entry.value}');
    }

    final cafeId = int.tryParse(_prompt('Café ID: ').trim());
    if (cafeId == null || !byId.containsKey(cafeId)) {
      throw const FormatException('Choose one of the listed café IDs.');
    }
    final email = normalizeStaffEmail(_prompt('Staff email: '));
    final account = await local.transaction(
      (db) async => (await db.select(
        'SELECT password_hash IS NOT NULL AS has_password FROM accounts WHERE email=?',
        [email],
      )).singleOrNull,
    );

    final displayName = account == null ? _prompt('Display name: ') : null;
    String? password;
    if (account == null ||
        account['has_password'] == 0 ||
        account['has_password'] == false) {
      password = _prompt('Password: ', secret: true);
      final confirmed = _prompt('Confirm password: ', secret: true);
      if (password != confirmed) {
        throw const FormatException('The passwords do not match.');
      }
    }

    final result = await assignBarista(
      local,
      cafeId: cafeId,
      email: email,
      displayName: displayName,
      password: password,
    );
    stdout.writeln(
      result.assignmentCreated
          ? 'Assigned $email to ${byId[cafeId]} as ${result.role}.'
          : '$email already has ${result.role} access to ${byId[cafeId]}.',
    );
    stdout.writeln(
      result.passwordSet
          ? 'Sign in on PherkCoffee Barista with the password you entered.'
          : 'Sign in on PherkCoffee Barista with the account’s existing password.',
    );
  } on FormatException catch (error) {
    stderr.writeln(error.message);
    exitCode = 2;
  } on DuplicateKey {
    stderr.writeln(
      'An account or assignment was created concurrently. Run the command again.',
    );
    exitCode = 1;
  } catch (_) {
    stderr.writeln(
      'Could not set up the staff account. Verify the customer .env and MySQL connection.',
    );
    exitCode = 1;
  } finally {
    await database?.close();
  }
}

String _prompt(String label, {bool secret = false}) {
  if (!secret) {
    stdout.write(label);
    return stdin.readLineSync() ??
        (throw const FormatException(
          'Cancelled without saving a staff account.',
        ));
  }

  final previous = stdin.echoMode;
  stdin.echoMode = false;
  try {
    stdout.write(label);
    return stdin.readLineSync() ??
        (throw const FormatException(
          'Cancelled without saving a staff account.',
        ));
  } finally {
    stdin.echoMode = previous;
    stdout.writeln();
  }
}
