import 'dart:async';
import 'dart:io';

import 'package:mysql_client_plus/exception.dart';
import 'package:mysql_client_plus/mysql_client_plus.dart';
import 'package:path/path.dart' as path;
import 'package:pool/pool.dart';

import 'database.dart';

class MySqlDatabase implements LoyaltyDatabase {
  MySqlDatabase({
    required this.host,
    required this.port,
    required this.name,
    required this.user,
    required this.password,
    required this.tls,
    this.caFile,
  });

  final String host, name, user, password;
  final int port;
  final bool tls;
  final String? caFile;
  final _slots = Pool(8, timeout: const Duration(seconds: 15));

  Future<T> _connect<T>(Future<T> Function(MySQLConnection) action) =>
      _slots.withResource(() async {
        final connection = await MySQLConnection.createConnection(
          host: host,
          port: port,
          databaseName: name,
          userName: user,
          password: password,
          secure: tls,
          securityContext: caFile == null
              ? null
              : (SecurityContext(withTrustedRoots: true)
                  ..setTrustedCertificates(caFile!)),
          // MySQL's local installer generates a self-signed certificate.
          onBadCertificate: (_) =>
              caFile == null &&
              (host == '127.0.0.1' || host == 'localhost' || host == '::1'),
          collation: 'utf8mb4_unicode_ci',
        );
        try {
          await connection.connect(timeoutMs: 5000);
          return await action(connection);
        } finally {
          if (connection.connected) await connection.close();
        }
      });

  @override
  Future<void> ping() async {
    await _connect((connection) => connection.execute('SELECT 1'));
  }

  @override
  Future<T> transaction<T>(Future<T> Function(LoyaltyConnection) action) =>
      _connect((connection) async {
        await connection.execute(
          'SET TRANSACTION ISOLATION LEVEL REPEATABLE READ',
        );
        return connection.transactional(
          (connection) => action(_MySqlConnection(connection)),
        );
      });

  Future<void> migrate({String directory = 'migrations'}) => _connect((
    connection,
  ) async {
    final db = _MySqlConnection(connection);
    final lockName = 'pherk-migrations:${hashSecret(name).substring(0, 40)}';
    final lock = await db.select('SELECT GET_LOCK(?, 15) AS acquired', [
      lockName,
    ]);
    if (lock.single['acquired'] != 1) {
      throw StateError(
        'Could not lock the migration directory for this schema.',
      );
    }
    try {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS schema_migrations (
          version INT PRIMARY KEY,
          applied_at TIMESTAMP NOT NULL DEFAULT CURRENT_TIMESTAMP
        ) ENGINE=InnoDB
      ''');
      final migrations =
          Directory(directory)
              .listSync()
              .whereType<File>()
              .where((file) => path.extension(file.path) == '.sql')
              .toList()
            ..sort((first, second) => first.path.compareTo(second.path));
      if (migrations.isEmpty) {
        throw StateError('No MySQL migration files found.');
      }
      for (final file in migrations) {
        final version = int.parse(path.basename(file.path).split('_').first);
        final applied = await db.select(
          'SELECT version FROM schema_migrations WHERE version=?',
          [version],
        );
        if (applied.isNotEmpty) continue;
        // MySQL commits DDL implicitly. Keep each migration safe to replay if
        // startup stops before its version is recorded, and use SQL statements
        // that can be split on semicolons.
        final sql = (await file.readAsLines())
            .where((line) => !line.trimLeft().startsWith('--'))
            .join('\n');
        for (final statement
            in sql
                .split(';')
                .map((sql) => sql.trim())
                .where((sql) => sql.isNotEmpty)) {
          await db.execute(statement);
        }
        await db.execute('INSERT INTO schema_migrations(version) VALUES (?)', [
          version,
        ]);
      }
    } finally {
      await db.select('SELECT RELEASE_LOCK(?)', [lockName]);
    }
  });

  Future<void> close() => _slots.close();
}

class _MySqlConnection implements LoyaltyConnection {
  const _MySqlConnection(this._connection);
  final MySQLConnection _connection;

  Future<IResultSet> _query(String sql, List<Object?> params) async {
    if (params.isEmpty) return _connection.execute(sql);
    final prepared = await _connection.prepare(sql);
    try {
      return await prepared.execute(params);
    } finally {
      await prepared.deallocate();
    }
  }

  @override
  Future<List<Row>> select(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    final results = await _query(sql, params);
    return [for (final row in results.rows) row.typedAssoc()];
  }

  @override
  Future<List<Row>> selectForUpdate(String sql, List<Object?> params) =>
      select('$sql FOR UPDATE', params);

  @override
  Future<WriteResult> execute(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    try {
      final result = await _query(sql, params);
      return WriteResult(
        result.lastInsertID.toInt(),
        result.affectedRows.toInt(),
      );
    } on MySQLServerException catch (error) {
      if (error.errorCode == 1062) throw const DuplicateKey();
      rethrow;
    }
  }

  @override
  Future<bool> cafeExists(int cafeId, {required bool lock}) async {
    final records = await select(
      'SELECT id FROM cafes WHERE id=?${lock ? ' FOR UPDATE' : ''}',
      [cafeId],
    );
    return records.isNotEmpty;
  }
}
