/// SQLite `SQLITE_CONSTRAINT` family. Drift surfaces primary-key clashes as
/// `SqliteException(1555)` (`UNIQUE constraint failed: image.gid, image.serialNo`).
const int sqliteConstraint = 19;
const int sqliteConstraintPrimaryKey = 1555;
const int sqliteConstraintUnique = 2067;

bool isSqliteUniqueConstraint(Object error) {
  if (error.toString().contains('UNIQUE constraint failed')) {
    return true;
  }
  try {
    final Object? code = (error as dynamic).extendedResultCode;
    if (code is int) {
      return code == sqliteConstraintPrimaryKey || code == sqliteConstraintUnique || (code & 0xFF) == sqliteConstraint;
    }
  } catch (_) {}
  return false;
}
