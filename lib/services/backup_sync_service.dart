import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

import '../data/db.dart';

class CloudSyncConfig {
  final String endpointUrl;
  final String apiKey;
  final bool autoSyncEnabled;
  final String? lastSyncTime;

  const CloudSyncConfig({
    this.endpointUrl = '',
    this.apiKey = '',
    this.autoSyncEnabled = false,
    this.lastSyncTime,
  });
}

class BackupSyncService {
  BackupSyncService._();
  static final BackupSyncService instance = BackupSyncService._();

  static const _kEndpointUrl = 'cloud_sync_endpoint_url';
  static const _kApiKey = 'cloud_sync_api_key';
  static const _kAutoSync = 'cloud_sync_auto_enabled';
  static const _kLastSync = 'cloud_sync_last_time';
  static const _historyTables = [
    'weight_logs',
    'fasting_sessions',
    'exercise_logs',
    'log_entries',
  ];

  Future<CloudSyncConfig> loadConfig() async {
    final prefs = await SharedPreferences.getInstance();
    return CloudSyncConfig(
      endpointUrl: prefs.getString(_kEndpointUrl) ?? '',
      apiKey: prefs.getString(_kApiKey) ?? '',
      autoSyncEnabled: prefs.getBool(_kAutoSync) ?? false,
      lastSyncTime: prefs.getString(_kLastSync),
    );
  }

  Future<void> saveConfig(CloudSyncConfig cfg) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kEndpointUrl, cfg.endpointUrl);
    await prefs.setString(_kApiKey, cfg.apiKey);
    await prefs.setBool(_kAutoSync, cfg.autoSyncEnabled);
    if (cfg.lastSyncTime != null) {
      await prefs.setString(_kLastSync, cfg.lastSyncTime!);
    }
  }

  /// Generates a comprehensive JSON backup string
  Future<String> createFullBackupJson() async {
    final db = await AppDb.instance.db;
    final tables = await db.transaction((txn) async {
      return <String, Object>{
        for (final table in ['water_logs', 'day_targets', ..._historyTables])
          table: table == 'log_entries'
              ? [
                  for (final row in await txn.query(table))
                    Map<String, Object?>.of(row)..remove('image_path'),
                ]
              : await txn.query(table),
        'user_foods': await txn.query('foods', where: 'is_system = 0'),
        'system_foods': await txn.query(
          'foods',
          where:
              'is_system = 1 AND id IN ('
              'SELECT food_id FROM log_entries UNION '
              'SELECT i.food_id FROM meal_template_items i '
              'JOIN meal_templates t ON t.id = i.template_id '
              'WHERE t.is_system = 0)',
        ),
        'templates': await txn.query('meal_templates', where: 'is_system = 0'),
        'template_items': await txn.query(
          'meal_template_items',
          where:
              'template_id IN (SELECT id FROM meal_templates WHERE is_system = 0)',
        ),
        'food_servings': await txn.query(
          'food_servings',
          where: 'food_id IN (SELECT id FROM foods WHERE is_system = 0)',
        ),
      };
    });

    final backupData = {
      'app': 'CalorieFit',
      'version': '2.0.0',
      'created_at': DateTime.now().toIso8601String(),
      'tables': tables,
    };

    return const JsonEncoder.withIndent('  ').convert(backupData);
  }

  /// Restores records from a JSON backup payload
  Future<Map<String, int>> restoreFromJson(String jsonString) async {
    final data = json.decode(jsonString);
    if (data is! Map<String, dynamic> || !data.containsKey('tables')) {
      throw const FormatException('Invalid CalorieFit backup format');
    }

    final db = await AppDb.instance.db;
    final tables = data['tables'] as Map<String, dynamic>;
    final restoredCounts = <String, int>{};

    await db.transaction((txn) async {
      final foodIds = <int, int>{};
      final templateIds = <int, int>{};
      final usedIds = <String, Set<int>>{};
      final columnsByTable = <String, Set<String>>{};

      Iterable<Map<String, Object?>> rows(String table) sync* {
        for (final row in (tables[table] as List? ?? const [])) {
          yield Map<String, Object?>.from(row as Map);
        }
      }

      Future<void> validateColumns(
        String table,
        Map<String, Object?> row,
      ) async {
        final columns = columnsByTable[table] ??= {
          for (final column in await txn.rawQuery('PRAGMA table_info($table)'))
            column['name'] as String,
        };
        if (row.isEmpty || row.keys.any((key) => !columns.contains(key))) {
          throw FormatException('Invalid columns in backup table $table.');
        }
      }

      Future<int> restoreRow(String table, Map<String, Object?> row) async {
        await validateColumns(table, row);
        // A retry should reuse matching records, including when several rows
        // in the same backup intentionally have identical values.
        final used = usedIds.putIfAbsent(table, () => <int>{});
        final matches = await txn.query(
          table,
          columns: ['id'],
          where: row.keys.map((key) => '"$key" IS ?').join(' AND '),
          whereArgs: row.values.toList(),
          orderBy: 'id',
        );
        for (final match in matches) {
          final id = match['id'] as int;
          if (used.add(id)) return id;
        }
        final id = await txn.insert(table, row);
        used.add(id);
        return id;
      }

      for (final table in ['water_logs', 'day_targets']) {
        for (final row in rows(table)) {
          await validateColumns(table, row);
          await txn.insert(
            table,
            row,
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
        if (tables.containsKey(table))
          restoredCounts[table] = rows(table).length;
      }

      for (final row in rows('system_foods')) {
        final sourceId = row.remove('id') as int;
        final key = row['system_key'];
        final matches = key == null
            ? const <Map<String, Object?>>[]
            : await txn.query(
                'foods',
                columns: ['id'],
                where: 'is_system = 1 AND system_key = ?',
                whereArgs: [key],
                limit: 1,
              );
        if (matches.isNotEmpty) {
          foodIds[sourceId] = matches.single['id'] as int;
        } else {
          row['is_system'] = 0;
          row['system_key'] = null;
          foodIds[sourceId] = await restoreRow('foods', row);
        }
      }
      for (final row in rows('user_foods')) {
        final sourceId = row.remove('id') as int?;
        row['is_system'] = 0;
        row['system_key'] = null;
        final id = await restoreRow('foods', row);
        if (sourceId != null) foodIds[sourceId] = id;
      }
      if (tables.containsKey('user_foods')) {
        restoredCounts['user_foods'] = rows('user_foods').length;
      }
      for (final row in rows('templates')) {
        final sourceId = row.remove('id') as int;
        if (row['is_system'] == 1) continue;
        templateIds[sourceId] = await restoreRow('meal_templates', row);
      }
      if (tables.containsKey('templates')) {
        restoredCounts['templates'] = templateIds.length;
      }
      for (final row in rows('template_items')) {
        final templateId = templateIds[row['template_id']];
        if (templateId == null) continue;
        final foodId = foodIds[row['food_id']];
        if (foodId == null) {
          throw const FormatException(
            'A meal template references a food missing from the backup.',
          );
        }
        row.remove('id');
        await restoreRow('meal_template_items', {
          ...row,
          'template_id': templateId,
          'food_id': foodId,
        });
      }
      for (final row in rows('food_servings')) {
        final foodId = foodIds[row['food_id']];
        if (foodId == null) continue;
        row.remove('id');
        await restoreRow('food_servings', {...row, 'food_id': foodId});
      }
      for (final table in _historyTables) {
        for (final row in rows(table)) {
          row.remove('id');
          if (table == 'log_entries') {
            row.remove('image_path');
            row['food_id'] = foodIds[row['food_id']];
          }
          await restoreRow(table, row);
        }
        if (tables.containsKey(table))
          restoredCounts[table] = rows(table).length;
      }
    });

    return restoredCounts;
  }

  /// Syncs current diary state with a remote cloud endpoint
  Future<bool> syncWithCloud({
    required String endpointUrl,
    required String apiKey,
  }) async {
    final uri = Uri.tryParse(endpointUrl.trim());
    if (uri == null ||
        uri.scheme != 'https' ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty) {
      throw const FormatException(
        'Enter an HTTPS backup endpoint without credentials in the URL.',
      );
    }
    final backupPayload = await createFullBackupJson();
    final request = http.Request('POST', uri)
      ..followRedirects = false
      ..headers.addAll({
        'Content-Type': 'application/json',
        if (apiKey.trim().isNotEmpty) 'apikey': apiKey.trim(),
        if (apiKey.trim().isNotEmpty)
          'Authorization': 'Bearer ${apiKey.trim()}',
      })
      ..body = backupPayload;
    final client = http.Client();
    final int statusCode;
    try {
      final response = await client
          .send(request)
          .timeout(const Duration(seconds: 15));
      statusCode = response.statusCode;
    } finally {
      client.close();
    }

    if (statusCode >= 200 && statusCode < 300) {
      final nowStr = DateTime.now().toIso8601String();
      final cfg = await loadConfig();
      await saveConfig(
        CloudSyncConfig(
          endpointUrl: cfg.endpointUrl,
          apiKey: cfg.apiKey,
          autoSyncEnabled: cfg.autoSyncEnabled,
          lastSyncTime: nowStr,
        ),
      );
      return true;
    } else {
      throw Exception('Backup endpoint returned HTTP $statusCode.');
    }
  }
}
