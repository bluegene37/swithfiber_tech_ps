// Gene - Dec, 11, 2026: persist device-level preferences like staging vs live mode in local SQLite
import '../../constants/app_constants.dart';
import '../../utils/app_environment.dart';
import '../app_database.dart';
import '../sql_values.dart';

class AppPreferencesDao {
  final AppDatabase _db;

  AppPreferencesDao(this._db);

  static const String table = 'app_preferences';
  static const String keyEnvironmentMode = AppConstants.keyAppEnvironmentMode;

  Future<String?> read(String key) async {
    try {
      final row = await _db.getOptional(
        'SELECT value FROM $table WHERE id = ? LIMIT 1',
        [key],
      );
      final value = rowText(row?['value'])?.trim();
      return (value != null && value.isNotEmpty) ? value : null;
    } catch (_) {
      return null;
    }
  }

  Future<void> write(String key, String value) async {
    await _db.execute(
      insertOrReplaceSql(table, const ['id', 'value', 'updated_at']),
      [key, value, dateText(DateTime.now().toUtc())],
    );
  }

  Future<void> delete(String key) async {
    await _db.execute('DELETE FROM $table WHERE id = ?', [key]);
  }

  Future<AppEnvironmentMode?> readEnvironmentMode() async {
    final raw = await read(keyEnvironmentMode);
    if (raw == null || raw.isEmpty) return null;
    return AppEnvironmentMode.parse(raw);
  }

  Future<void> writeEnvironmentMode(AppEnvironmentMode mode) async {
    await write(keyEnvironmentMode, mode.storageValue);
  }
}
