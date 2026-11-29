import 'database.dart';

class StaffAccountSetup {
  const StaffAccountSetup({
    required this.role,
    required this.assignmentCreated,
    required this.passwordSet,
  });

  final String role;
  final bool assignmentCreated;
  final bool passwordSet;
}

/// Called by an operator with access to the shared database configuration.
Future<StaffAccountSetup> assignBarista(
  LoyaltyDatabase database, {
  required int cafeId,
  required String email,
  String? displayName,
  String? password,
}) {
  final address = normalizeStaffEmail(email);
  return database.transaction((db) async {
    if (!await db.cafeExists(cafeId, lock: true)) {
      throw const FormatException('No café exists with that ID.');
    }

    final account = (await db.selectForUpdate(
      'SELECT id, password_hash FROM accounts WHERE email=?',
      [address],
    )).singleOrNull;
    final int accountId;
    final passwordSet = account == null || account['password_hash'] == null;
    if (passwordSet && !isValidAccountPassword(password)) {
      throw const FormatException(accountPasswordRequirements);
    }

    if (account == null) {
      final name = displayName?.trim();
      if (name == null || name.length < 2 || name.length > 120) {
        throw const FormatException(
          'Enter a name between 2 and 120 characters.',
        );
      }
      accountId = await insertPasswordAccount(
        db,
        name: name,
        email: address,
        password: password!,
      );
    } else {
      accountId = account['id'] as int;
      if (passwordSet) {
        await db.execute('UPDATE accounts SET password_hash=? WHERE id=?', [
          hashPassword(password!),
          accountId,
        ]);
      }
    }

    final assignment = (await db.select(
      'SELECT role, is_active FROM staff WHERE cafe_id=? AND account_id=?',
      [cafeId, accountId],
    )).singleOrNull;
    if (assignment?['is_active'] == 0) {
      throw const FormatException('This staff assignment was deactivated.');
    }
    if (assignment == null) {
      await db.execute(
        "INSERT INTO staff(cafe_id, account_id, role) VALUES (?, ?, 'staff')",
        [cafeId, accountId],
      );
    }
    return StaffAccountSetup(
      role: assignment?['role'] as String? ?? 'staff',
      assignmentCreated: assignment == null,
      passwordSet: passwordSet,
    );
  });
}

String normalizeStaffEmail(String email) {
  final address = email.trim().toLowerCase();
  if (!isValidAccountEmail(address)) {
    throw const FormatException('Enter a valid email address.');
  }
  return address;
}
