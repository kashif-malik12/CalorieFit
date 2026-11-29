import 'dart:convert';
import 'dart:io';

import 'package:calorie_fit/data/db.dart';
import 'package:calorie_fit/services/backup_sync_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common/sqflite.dart' as common;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final backup = BackupSyncService.instance;
  late Directory testDb;

  setUpAll(() async {
    sqfliteFfiInit();
    common.databaseFactory = databaseFactoryFfi;
    testDb = await Directory.systemTemp.createTemp('caloriefit-backup-');
    await databaseFactoryFfi.setDatabasesPath(testDb.path);
  });
  tearDownAll(() async => testDb.delete(recursive: true));
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    await AppDb.instance.resetDb();
  });
  tearDown(() => AppDb.instance.resetDb());

  Map<String, Object?> food(String name) => {
    'name': name,
    'calories': 140,
    'protein': 12,
    'carbs': 20,
    'fat': 2,
  };

  test(
    'backup restores linked templates and history without duplicating on retry',
    () async {
      var db = await AppDb.instance.db;
      final foodId = await db.insert('foods', food('Test yoghurt'));
      final templateId = await db.insert('meal_templates', {
        'name': 'Test breakfast',
        'label': 'Breakfast',
        'created_at': '2026-11-29',
      });
      final systemFood = (await db.query(
        'foods',
        where: 'is_system = 1',
        limit: 1,
      )).single;
      for (final id in [foodId, systemFood['id']]) {
        await db.insert('meal_template_items', {
          'template_id': templateId,
          'food_id': id,
          'amount': 100,
          'unit': 'g',
          'base_amount': 100,
        });
      }
      await db.insert('food_servings', {
        'food_id': foodId,
        'name': 'One pot',
        'grams': 125,
      });
      await db.insert('log_entries', {
        'date': '2026-11-29',
        'food_id': foodId,
        'food_name': 'Test yoghurt',
        'grams': 100,
        'image_path': '/old-phone/cache/meal.jpg',
      });
      await db.insert('fasting_sessions', {
        'protocol': '16:8',
        'target_hours': 16,
        'start_time': '2026-11-28T18:00:00',
      });
      await db.insert('exercise_logs', {
        'date': '2026-11-29',
        'activity_name': 'Walk',
        'duration_minutes': 20,
        'calories_burned': 60,
      });

      final json = await backup.createFullBackupJson();
      expect(json, isNot(contains('/old-phone/')));
      await AppDb.instance.resetDb();
      db = await AppDb.instance.db;
      final occupiedId = await db.insert('foods', food('Another food'));
      await backup.restoreFromJson(json);
      await backup.restoreFromJson(json);

      final restoredFood = (await db.query(
        'foods',
        where: 'name = ?',
        whereArgs: ['Test yoghurt'],
      )).single;
      final restoredId = restoredFood['id'];
      expect(restoredId, isNot(occupiedId));
      final restoredTemplate = (await db.query(
        'meal_templates',
        where: 'name = ?',
        whereArgs: ['Test breakfast'],
      )).single;
      final items = await db.query(
        'meal_template_items',
        where: 'template_id = ?',
        whereArgs: [restoredTemplate['id']],
      );
      expect(items, hasLength(2));
      expect(items.map((item) => item['food_id']), contains(restoredId));
      final systemId = items.singleWhere(
        (item) => item['food_id'] != restoredId,
      )['food_id'];
      final restoredSystemFood = (await db.query(
        'foods',
        where: 'id = ?',
        whereArgs: [systemId],
      )).single;
      expect(restoredSystemFood['system_key'], systemFood['system_key']);
      expect(
        (await db.query(
          'food_servings',
          where: 'food_id = ?',
          whereArgs: [restoredId],
        )).single['grams'],
        125,
      );
      expect((await db.query('log_entries')).single['food_id'], restoredId);
      expect(await db.query('fasting_sessions'), hasLength(1));
      expect(await db.query('exercise_logs'), hasLength(1));
    },
  );

  test('legacy backup without newer tables can be restored', () async {
    final json = jsonEncode({
      'app': 'CalorieFit',
      'version': '1.3.0',
      'tables': {
        'user_foods': [
          {...food('Legacy food'), 'id': 9000},
        ],
        'log_entries': [
          {'date': '2026-11-29', 'food_id': 9000, 'grams': 100},
        ],
      },
    });
    await backup.restoreFromJson(json);
    final db = await AppDb.instance.db;
    final log = (await db.query('log_entries')).single;
    final restored = (await db.query(
      'foods',
      where: 'id = ?',
      whereArgs: [log['food_id']],
    )).single;
    expect(restored['name'], 'Legacy food');
  });

  test('invalid backup columns roll back the entire import', () async {
    final json = jsonEncode({
      'tables': {
        'water_logs': [
          {'date': '2026-11-29', 'amount_ml': 250},
        ],
        'user_foods': [
          {...food('Invalid food'), 'unknown_column': 1},
        ],
      },
    });
    await expectLater(backup.restoreFromJson(json), throwsFormatException);
    final db = await AppDb.instance.db;
    expect(await db.query('water_logs'), isEmpty);
    expect(await db.query('foods', where: 'is_system = 0'), isEmpty);
  });
}
