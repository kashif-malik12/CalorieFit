// lib/data/db.dart

import 'dart:convert';
import 'dart:io' show File;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/services.dart' show rootBundle;
import 'package:path/path.dart' as p;

import 'package:sqflite_common/sqflite.dart';

import '../settings/target_settings.dart';
import 'models.dart';

class MacroTargets {
  final int calories;
  final int protein;
  final int carbs;
  final int fat;
  final int fiber;
  final int sugar;
  final int sodium;
  final int cholesterol;
  final int saturatedFat;
  final int transFat;

  const MacroTargets({
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.fiber = 30,
    this.sugar = 50,
    this.sodium = 2300,
    this.cholesterol = 300,
    this.saturatedFat = 20,
    this.transFat = 0,
  });
}

class SystemTemplatePreviewItem {
  final String name;
  final double amount;
  final String unit;
  final double baseAmount;

  final double caloriesPerBase;
  final double proteinPerBase;
  final double carbsPerBase;
  final double fatPerBase;

  const SystemTemplatePreviewItem({
    required this.name,
    required this.amount,
    required this.unit,
    required this.baseAmount,
    required this.caloriesPerBase,
    required this.proteinPerBase,
    required this.carbsPerBase,
    required this.fatPerBase,
  });

  double get calories =>
      caloriesPerBase * amount / (baseAmount <= 0 ? 1 : baseAmount);
  double get protein =>
      proteinPerBase * amount / (baseAmount <= 0 ? 1 : baseAmount);
  double get carbs =>
      carbsPerBase * amount / (baseAmount <= 0 ? 1 : baseAmount);
  double get fat => fatPerBase * amount / (baseAmount <= 0 ? 1 : baseAmount);
}

class SystemTemplatePreview {
  final MealTemplate template;
  final List<SystemTemplatePreviewItem> items;

  const SystemTemplatePreview({required this.template, required this.items});

  DayTotals get totals {
    double c = 0, p = 0, cb = 0, f = 0;
    for (final it in items) {
      c += it.calories;
      p += it.protein;
      cb += it.carbs;
      f += it.fat;
    }
    return DayTotals(calories: c, protein: p, carbs: cb, fat: f);
  }
}

class TemplateWithTotals {
  final MealTemplate template;
  final DayTotals totals;

  const TemplateWithTotals({required this.template, required this.totals});
}

class TemplateWithTotalsPreview {
  final MealTemplate template;
  final DayTotals totals;
  final String ingredientsPreview;
  final int itemCount;

  const TemplateWithTotalsPreview({
    required this.template,
    required this.totals,
    required this.ingredientsPreview,
    required this.itemCount,
  });
}

class AppDb {
  AppDb._();
  static final AppDb instance = AppDb._();

  static const _dbFileName = 'calorie_counter_local.db';

  Database? _db;
  Future<Database>? _opening;

  Future<Database> get db async {
    final existing = _db;
    if (existing != null) return existing;

    final opening = _opening;
    if (opening != null) return opening;

    _opening = _open();
    final opened = await _opening!;
    _db = opened;
    _opening = null;
    return opened;
  }

  Future<String> _resolveDbPath() async {
    if (kIsWeb) return _dbFileName;

    final basePath = await databaseFactory.getDatabasesPath();
    if (basePath.isEmpty) return _dbFileName;
    return p.join(basePath, _dbFileName);
  }

  Future<bool> _hasColumn(Database db, String table, String column) async {
    final info = await db.rawQuery('PRAGMA table_info($table);');
    return info.any((r) => (r['name'] as String) == column);
  }

  Future<void> _ensureAllTablesAndColumns(Database db) async {
    await _createSchema(db);

    // Idempotent creation of all extension tables
    await db.execute('''
      CREATE TABLE IF NOT EXISTS food_servings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        food_id INTEGER NOT NULL REFERENCES foods(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        grams REAL NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_food_servings_food ON food_servings(food_id);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS questions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        author_name TEXT NOT NULL,
        is_random_name INTEGER NOT NULL DEFAULT 0,
        question TEXT NOT NULL,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open'
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_questions_created ON questions(created_at DESC);',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS question_replies (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        question_id INTEGER NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
        reply_text TEXT NOT NULL,
        admin_name TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_question_replies_qid ON question_replies(question_id);',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS question_notifications (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        question_id INTEGER NOT NULL,
        message TEXT NOT NULL,
        is_read INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_question_notifs_user ON question_notifications(user_id, is_read);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS water_logs (
        date TEXT PRIMARY KEY,
        amount_ml INTEGER NOT NULL DEFAULT 0,
        target_ml INTEGER NOT NULL DEFAULT 2000
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS weight_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        weight REAL NOT NULL,
        unit TEXT NOT NULL DEFAULT 'kg',
        notes TEXT,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_weight_logs_date ON weight_logs(date DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS fasting_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        protocol TEXT NOT NULL,
        target_hours REAL NOT NULL,
        start_time TEXT NOT NULL,
        end_time TEXT,
        is_completed INTEGER NOT NULL DEFAULT 0,
        notes TEXT
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_fasting_sessions_start ON fasting_sessions(start_time DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS exercise_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        activity_name TEXT NOT NULL,
        duration_minutes INTEGER NOT NULL,
        calories_burned REAL NOT NULL,
        steps INTEGER NOT NULL DEFAULT 0,
        notes TEXT
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_exercise_logs_date ON exercise_logs(date DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS barcode_cache (
        barcode TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS usda_cache (
        query_key TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS meal_visual_memory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        food_name TEXT NOT NULL,
        calories_100 REAL NOT NULL,
        protein_100 REAL NOT NULL,
        carbs_100 REAL NOT NULL,
        fat_100 REAL NOT NULL,
        fiber_100 REAL NOT NULL DEFAULT 0,
        default_grams REAL NOT NULL DEFAULT 100,
        embedding_b64 TEXT NOT NULL,
        hits INTEGER NOT NULL DEFAULT 1,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS photo_drafts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        meal_label TEXT NOT NULL,
        image_path TEXT NOT NULL,
        note TEXT,
        created_at_ms INTEGER NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_photo_drafts_created ON photo_drafts(created_at_ms DESC);',
    );

    Future<void> addCol(String table, String col, String def) async {
      try {
        if (!await _hasColumn(db, table, col)) {
          await db.execute('ALTER TABLE $table ADD COLUMN $col $def;');
        }
      } catch (_) {}
    }

    await addCol('foods', 'unit', "TEXT NOT NULL DEFAULT 'g'");
    await addCol('foods', 'base_amount', "REAL NOT NULL DEFAULT 100");
    await addCol('foods', 'is_system', "INTEGER NOT NULL DEFAULT 0");
    await addCol('foods', 'category', "TEXT");
    await addCol('foods', 'system_key', "TEXT");
    await addCol('foods', 'is_active', "INTEGER NOT NULL DEFAULT 1");
    await addCol('foods', 'seed_version', "INTEGER NOT NULL DEFAULT 1");
    await addCol('foods', 'cholesterol', "REAL NOT NULL DEFAULT 0");
    await addCol('foods', 'saturated_fat', "REAL NOT NULL DEFAULT 0");
    await addCol('foods', 'trans_fat', "REAL NOT NULL DEFAULT 0");
    await addCol('foods', 'is_favorite', "INTEGER NOT NULL DEFAULT 0");

    await addCol('log_entries', 'time', "TEXT");
    await addCol('log_entries', 'label', "TEXT");
    await addCol('log_entries', 'unit', "TEXT DEFAULT 'g'");
    await addCol('log_entries', 'base_amount', "REAL DEFAULT 100");
    await addCol('log_entries', 'food_name', "TEXT");
    await addCol('log_entries', 'calories_100', "REAL");
    await addCol('log_entries', 'protein_100', "REAL");
    await addCol('log_entries', 'carbs_100', "REAL");
    await addCol('log_entries', 'fat_100', "REAL");
    await addCol('log_entries', 'fiber_100', "REAL");
    await addCol('log_entries', 'sugar_100', "REAL");
    await addCol('log_entries', 'sodium_100', "REAL");
    await addCol('log_entries', 'cholesterol_100', "REAL");
    await addCol('log_entries', 'saturated_fat_100', "REAL");
    await addCol('log_entries', 'trans_fat_100', "REAL");
    await addCol('log_entries', 'entry_type', "TEXT NOT NULL DEFAULT 'food'");
    await addCol('log_entries', 'manual_name', "TEXT");
    await addCol('log_entries', 'manual_kcal', "REAL");
    await addCol('log_entries', 'manual_protein', "REAL");
    await addCol('log_entries', 'manual_carbs', "REAL");
    await addCol('log_entries', 'manual_fat', "REAL");
    await addCol('log_entries', 'manual_fiber', "REAL");
    await addCol('log_entries', 'manual_sugar', "REAL");
    await addCol('log_entries', 'manual_sodium', "REAL");
    await addCol('log_entries', 'manual_cholesterol', "REAL");
    await addCol('log_entries', 'manual_saturated_fat', "REAL");
    await addCol('log_entries', 'manual_trans_fat', "REAL");
    await addCol('log_entries', 'notes', "TEXT");
    await addCol('log_entries', 'image_path', "TEXT");

    await addCol('day_targets', 'fiber_target', "INTEGER NOT NULL DEFAULT 30");
    await addCol('day_targets', 'sugar_target', "INTEGER NOT NULL DEFAULT 50");
    await addCol('day_targets', 'sodium_target', "INTEGER NOT NULL DEFAULT 2300");
    await addCol('day_targets', 'cholesterol_target', "INTEGER NOT NULL DEFAULT 300");
    await addCol('day_targets', 'saturated_fat_target', "INTEGER NOT NULL DEFAULT 20");
    await addCol('day_targets', 'trans_fat_target', "INTEGER NOT NULL DEFAULT 0");
    await addCol('day_targets', 'source', "TEXT DEFAULT 'manual'");
    await addCol('day_targets', 'calculator_json', "TEXT");

    await addCol('meal_templates', 'is_system', "INTEGER NOT NULL DEFAULT 0");
    await addCol('meal_templates', 'system_key', "TEXT");
    await addCol('meal_templates', 'is_active', "INTEGER NOT NULL DEFAULT 1");
    await addCol('meal_templates', 'seed_version', "INTEGER NOT NULL DEFAULT 1");
  }

  Future<void> repairDatabase() async {
    try {
      final d = await db;
      await _ensureAllTablesAndColumns(d);
      await ensureSystemSeeded(d);
    } catch (_) {}
  }

  Future<Database> _open() async {
    final path = await _resolveDbPath();

    final d = await databaseFactory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 21,
        onConfigure: (db) async {
          if (!kIsWeb) {
            await db.execute('PRAGMA foreign_keys = ON;');
          }
        },
        onCreate: (db, version) async {
          await _createSchema(db);
          await _ensureAllTablesAndColumns(db);
        },
        onUpgrade: (db, oldVersion, newVersion) async {
          await _ensureAllTablesAndColumns(db);
        },
      ),
    );

    // Guaranteed self-healing check on every launch
    await _ensureAllTablesAndColumns(d);
    await ensureSystemSeeded(d);

    return d;
  }

  Future<void> _createSchema(Database db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS foods (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,

        calories REAL NOT NULL,
        protein REAL NOT NULL,
        carbs REAL NOT NULL,
        fat REAL NOT NULL,

        fiber REAL NOT NULL DEFAULT 0,
        sugar REAL NOT NULL DEFAULT 0,
        sodium REAL NOT NULL DEFAULT 0,
        cholesterol REAL NOT NULL DEFAULT 0,
        saturated_fat REAL NOT NULL DEFAULT 0,
        trans_fat REAL NOT NULL DEFAULT 0,

        unit TEXT NOT NULL DEFAULT 'g',
        base_amount REAL NOT NULL DEFAULT 100,

        is_system INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        category TEXT,
        system_key TEXT,
        seed_version INTEGER NOT NULL DEFAULT 1,
        is_favorite INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS log_entries (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        food_id INTEGER,
        grams REAL NOT NULL,

        unit TEXT DEFAULT 'g',
        base_amount REAL DEFAULT 100,

        time TEXT,
        label TEXT,

        food_name TEXT,
        calories_100 REAL,
        protein_100 REAL,
        carbs_100 REAL,
        fat_100 REAL,
        fiber_100 REAL,
        sugar_100 REAL,
        sodium_100 REAL,
        cholesterol_100 REAL,
        saturated_fat_100 REAL,
        trans_fat_100 REAL,

        entry_type TEXT NOT NULL DEFAULT 'food',
        manual_name TEXT,
        manual_kcal REAL,
        manual_protein REAL,
        manual_carbs REAL,
        manual_fat REAL,
        manual_fiber REAL,
        manual_sugar REAL,
        manual_sodium REAL,
        manual_cholesterol REAL,
        manual_saturated_fat REAL,
        manual_trans_fat REAL,
        notes TEXT
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_log_date ON log_entries(date);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_log_date_time ON log_entries(date, time);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS day_targets (
        date TEXT PRIMARY KEY,
        calories_target INTEGER NOT NULL,
        protein_target INTEGER NOT NULL,
        carbs_target INTEGER NOT NULL,
        fat_target INTEGER NOT NULL,
        fiber_target INTEGER NOT NULL DEFAULT 30,
        sugar_target INTEGER NOT NULL DEFAULT 50,
        sodium_target INTEGER NOT NULL DEFAULT 2300,
        cholesterol_target INTEGER NOT NULL DEFAULT 300,
        saturated_fat_target INTEGER NOT NULL DEFAULT 20,
        trans_fat_target INTEGER NOT NULL DEFAULT 0,
        source TEXT DEFAULT 'manual',
        calculator_json TEXT
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS meal_templates (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        label TEXT NOT NULL,
        created_at TEXT NOT NULL,
        is_system INTEGER NOT NULL DEFAULT 0,
        is_active INTEGER NOT NULL DEFAULT 1,
        system_key TEXT,
        seed_version INTEGER NOT NULL DEFAULT 1
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS meal_template_items (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        template_id INTEGER NOT NULL REFERENCES meal_templates(id) ON DELETE CASCADE,
        food_id INTEGER NOT NULL REFERENCES foods(id) ON DELETE RESTRICT,
        amount REAL NOT NULL,
        unit TEXT NOT NULL,
        base_amount REAL NOT NULL,
        sort_order INTEGER NOT NULL DEFAULT 0
      );
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_meal_templates_label ON meal_templates(label);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_meal_templates_system ON meal_templates(is_system, name);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_meal_items_template ON meal_template_items(template_id, sort_order);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_foods_system_active ON foods(is_system, is_active, name);',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_meal_templates_system_active ON meal_templates(is_system, is_active, name);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS food_servings (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        food_id INTEGER NOT NULL REFERENCES foods(id) ON DELETE CASCADE,
        name TEXT NOT NULL,
        grams REAL NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_food_servings_food ON food_servings(food_id);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS questions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        author_name TEXT NOT NULL,
        is_random_name INTEGER NOT NULL DEFAULT 0,
        question TEXT NOT NULL,
        created_at TEXT NOT NULL,
        status TEXT NOT NULL DEFAULT 'open'
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_questions_created ON questions(created_at DESC);',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS question_replies (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        question_id INTEGER NOT NULL REFERENCES questions(id) ON DELETE CASCADE,
        reply_text TEXT NOT NULL,
        admin_name TEXT NOT NULL,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_question_replies_qid ON question_replies(question_id);',
    );
    await db.execute('''
      CREATE TABLE IF NOT EXISTS question_notifications (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        user_id TEXT NOT NULL,
        question_id INTEGER NOT NULL,
        message TEXT NOT NULL,
        is_read INTEGER NOT NULL DEFAULT 0,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_question_notifs_user ON question_notifications(user_id, is_read);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS water_logs (
        date TEXT PRIMARY KEY,
        amount_ml INTEGER NOT NULL DEFAULT 0,
        target_ml INTEGER NOT NULL DEFAULT 2000
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS weight_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        weight REAL NOT NULL,
        unit TEXT NOT NULL DEFAULT 'kg',
        notes TEXT,
        created_at TEXT NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_weight_logs_date ON weight_logs(date DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS fasting_sessions (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        protocol TEXT NOT NULL,
        target_hours REAL NOT NULL,
        start_time TEXT NOT NULL,
        end_time TEXT,
        is_completed INTEGER NOT NULL DEFAULT 0,
        notes TEXT
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_fasting_sessions_start ON fasting_sessions(start_time DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS exercise_logs (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        activity_name TEXT NOT NULL,
        duration_minutes INTEGER NOT NULL,
        calories_burned REAL NOT NULL,
        steps INTEGER NOT NULL DEFAULT 0,
        notes TEXT
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_exercise_logs_date ON exercise_logs(date DESC);',
    );

    await db.execute('''
      CREATE TABLE IF NOT EXISTS barcode_cache (
        barcode TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS usda_cache (
        query_key TEXT PRIMARY KEY,
        payload_json TEXT NOT NULL,
        fetched_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS meal_visual_memory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        food_name TEXT NOT NULL,
        calories_100 REAL NOT NULL,
        protein_100 REAL NOT NULL,
        carbs_100 REAL NOT NULL,
        fat_100 REAL NOT NULL,
        fiber_100 REAL NOT NULL DEFAULT 0,
        default_grams REAL NOT NULL DEFAULT 100,
        embedding_b64 TEXT NOT NULL,
        hits INTEGER NOT NULL DEFAULT 1,
        updated_at_ms INTEGER NOT NULL
      );
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS photo_drafts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        date TEXT NOT NULL,
        meal_label TEXT NOT NULL,
        image_path TEXT NOT NULL,
        note TEXT,
        created_at_ms INTEGER NOT NULL
      );
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_photo_drafts_created ON photo_drafts(created_at_ms DESC);',
    );
  }

  // ---------------- SYSTEM SEEDING ----------------

  Future<void> ensureSystemSeeded(Database db) async {
    String norm(String s) =>
        s.toLowerCase().trim().replaceAll(RegExp(r'\s+'), ' ');

    String placeholders(int count) => List.filled(count, '?').join(', ');

    final rawFoods = await rootBundle.loadString('assets/system_foods.json');
    final foods = (jsonDecode(rawFoods) as List).cast<Map<String, dynamic>>();

    final rawTemplates = await rootBundle.loadString(
      'assets/system_templates.json',
    );
    final templates = (jsonDecode(rawTemplates) as List)
        .cast<Map<String, dynamic>>();

    await db.transaction((txn) async {
      final existingFoodRows = await txn.query('foods', where: 'is_system = 1');

      final foodIdBySystemKey = <String, int>{};
      final foodIdByName = <String, int>{};

      for (final row in existingFoodRows) {
        final id = (row['id'] as num?)?.toInt();
        if (id == null) continue;

        final systemKey = (row['system_key'] as String?)?.trim();
        if (systemKey != null && systemKey.isNotEmpty) {
          foodIdBySystemKey[systemKey] = id;
        }

        final name = (row['name'] as String?)?.trim();
        if (name != null && name.isNotEmpty) {
          foodIdByName[norm(name)] = id;
        }
      }

      final matchedFoodIds = <int>{};

      for (final m in foods) {
        final name = (m['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;

        final systemKey = (m['system_key'] ?? '').toString().trim();

        final values = <String, Object?>{
          'name': name,
          'calories': (m['calories'] as num?)?.toDouble() ?? 0,
          'protein': (m['protein'] as num?)?.toDouble() ?? 0,
          'carbs': (m['carbs'] as num?)?.toDouble() ?? 0,
          'fat': (m['fat'] as num?)?.toDouble() ?? 0,
          'fiber': (m['fiber'] as num?)?.toDouble() ?? 0,
          'sugar': (m['sugar'] as num?)?.toDouble() ?? 0,
          'sodium': (m['sodium'] as num?)?.toDouble() ?? 0,
          'cholesterol': (m['cholesterol'] as num?)?.toDouble() ?? 0,
          'saturated_fat': (m['saturated_fat'] as num?)?.toDouble() ?? 0,
          'trans_fat': (m['trans_fat'] as num?)?.toDouble() ?? 0,
          'unit': (m['unit'] ?? 'g').toString(),
          'base_amount': (m['baseAmount'] as num?)?.toDouble() ?? 100,
          'is_system': 1,
          'is_active': 1,
          'category': m['category']?.toString(),
          'system_key': systemKey.isEmpty ? null : systemKey,
          'seed_version': (m['seed_version'] as num?)?.toInt() ?? 1,
        };

        int? id;
        if (systemKey.isNotEmpty) {
          id = foodIdBySystemKey[systemKey];
        }
        id ??= foodIdByName[norm(name)];

        if (id == null) {
          id = await txn.insert('foods', values);
        } else {
          await txn.update('foods', values, where: 'id = ?', whereArgs: [id]);
        }

        matchedFoodIds.add(id);
        if (systemKey.isNotEmpty) {
          foodIdBySystemKey[systemKey] = id;
        }
        foodIdByName[norm(name)] = id;
      }

      if (matchedFoodIds.isEmpty) {
        await txn.update('foods', {'is_active': 0}, where: 'is_system = 1');
      } else {
        final args = matchedFoodIds.toList(growable: false);
        await txn.update(
          'foods',
          {'is_active': 0},
          where: 'is_system = 1 AND id NOT IN (${placeholders(args.length)})',
          whereArgs: args,
        );
      }

      // Propagate fiber/sugar/sodium to user-imported copies (is_system=0)
      // that still have 0 values — preserves any manual edits by the user.
      for (final m in foods) {
        final name = (m['name'] ?? '').toString().trim();
        if (name.isEmpty) continue;
        final fiber = (m['fiber'] as num?)?.toDouble() ?? 0;
        final sugar = (m['sugar'] as num?)?.toDouble() ?? 0;
        final sodium = (m['sodium'] as num?)?.toDouble() ?? 0;
        final cholesterol = (m['cholesterol'] as num?)?.toDouble() ?? 0;
        final saturatedFat = (m['saturated_fat'] as num?)?.toDouble() ?? 0;
        final transFat = (m['trans_fat'] as num?)?.toDouble() ?? 0;
        final key = (m['system_key'] ?? '').toString().trim();

        if (key == 'olive_oil' || key == 'egg_whole' || key == 'dates_medjool') {
          final unit = (m['unit'] ?? 'g').toString();
          final baseAmt = (m['baseAmount'] as num?)?.toDouble() ?? 1;
          final cal = (m['calories'] as num?)?.toDouble() ?? 0;
          final p = (m['protein'] as num?)?.toDouble() ?? 0;
          final c = (m['carbs'] as num?)?.toDouble() ?? 0;
          final f = (m['fat'] as num?)?.toDouble() ?? 0;
          await txn.rawUpdate('''
            UPDATE foods SET
              unit = ?,
              base_amount = ?,
              calories = ?,
              protein = ?,
              carbs = ?,
              fat = ?,
              fiber = ?,
              sugar = ?,
              sodium = ?,
              cholesterol = ?,
              saturated_fat = ?,
              trans_fat = ?
            WHERE is_system = 0 AND (system_key = ? OR name = ?)
          ''', [
            unit,
            baseAmt,
            cal,
            p,
            c,
            f,
            fiber,
            sugar,
            sodium,
            cholesterol,
            saturatedFat,
            transFat,
            key,
            name,
          ]);
        } else {
          await txn.rawUpdate('''
            UPDATE foods SET
              fiber = CASE WHEN fiber = 0 THEN ? ELSE fiber END,
              sugar = CASE WHEN sugar = 0 THEN ? ELSE sugar END,
              sodium = CASE WHEN sodium = 0 THEN ? ELSE sodium END,
              cholesterol = CASE WHEN cholesterol = 0 THEN ? ELSE cholesterol END,
              saturated_fat = CASE WHEN saturated_fat = 0 THEN ? ELSE saturated_fat END,
              trans_fat = CASE WHEN trans_fat = 0 THEN ? ELSE trans_fat END
            WHERE is_system = 0 AND name = ?
          ''', [
            fiber,
            sugar,
            sodium,
            cholesterol,
            saturatedFat,
            transFat,
            name,
          ]);
        }
      }

      final existingTemplateRows = await txn.query(
        'meal_templates',
        where: 'is_system = 1',
      );

      final templateIdBySystemKey = <String, int>{};
      final templateIdByName = <String, int>{};
      final createdAtById = <int, String>{};

      for (final row in existingTemplateRows) {
        final id = (row['id'] as num?)?.toInt();
        if (id == null) continue;

        final systemKey = (row['system_key'] as String?)?.trim();
        if (systemKey != null && systemKey.isNotEmpty) {
          templateIdBySystemKey[systemKey] = id;
        }

        final name = (row['name'] as String?)?.trim();
        if (name != null && name.isNotEmpty) {
          templateIdByName[norm(name)] = id;
        }

        createdAtById[id] =
            (row['created_at'] as String?) ?? DateTime.now().toIso8601String();
      }

      final matchedTemplateIds = <int>{};

      for (final t in templates) {
        final templateName = (t['name'] ?? '').toString().trim();
        if (templateName.isEmpty) continue;

        final label = (t['default_label'] ?? t['label'] ?? 'Custom')
            .toString()
            .trim();
        final systemKey = (t['system_key'] ?? '').toString().trim();

        int? templateId;
        if (systemKey.isNotEmpty) {
          templateId = templateIdBySystemKey[systemKey];
        }
        templateId ??= templateIdByName[norm(templateName)];

        final createdAt = templateId != null
            ? createdAtById[templateId] ?? DateTime.now().toIso8601String()
            : DateTime.now().toIso8601String();

        final values = <String, Object?>{
          'name': templateName,
          'label': label.isEmpty ? 'Custom' : label,
          'created_at': createdAt,
          'is_system': 1,
          'is_active': 1,
          'system_key': systemKey.isEmpty ? null : systemKey,
          'seed_version': (t['seed_version'] as num?)?.toInt() ?? 1,
        };

        if (templateId == null) {
          templateId = await txn.insert('meal_templates', values);
        } else {
          await txn.update(
            'meal_templates',
            values,
            where: 'id = ?',
            whereArgs: [templateId],
          );
        }

        matchedTemplateIds.add(templateId);
        if (systemKey.isNotEmpty) {
          templateIdBySystemKey[systemKey] = templateId;
        }
        templateIdByName[norm(templateName)] = templateId;

        await txn.delete(
          'meal_template_items',
          where: 'template_id = ?',
          whereArgs: [templateId],
        );

        final rawItems = (t['items'] as List? ?? const []);
        var sort = 0;

        for (final rawItem in rawItems) {
          final it = Map<String, dynamic>.from(rawItem as Map);

          final rawFoodName =
              (it['food'] ??
                      it['name'] ??
                      it['foodName'] ??
                      it['item'] ??
                      it['food_name'] ??
                      '')
                  .toString()
                  .trim();

          final foodSystemKey = (it['food_system_key'] ?? '').toString().trim();

          int? foodId;
          if (foodSystemKey.isNotEmpty) {
            foodId = foodIdBySystemKey[foodSystemKey];
          }
          if (foodId == null && rawFoodName.isNotEmpty) {
            foodId = foodIdByName[norm(rawFoodName)];
          }
          if (foodId == null) {
            continue;
          }

          final amount = (it['amount'] as num?)?.toDouble() ?? 1;
          final unit = (it['unit'] ?? 'g').toString().trim();
          final baseAmount =
              (it['baseAmount'] as num?)?.toDouble() ??
              ((unit == 'g' || unit == 'ml') ? 100 : 1);

          await txn.insert('meal_template_items', {
            'template_id': templateId,
            'food_id': foodId,
            'amount': amount,
            'unit': unit.isEmpty ? 'g' : unit,
            'base_amount': baseAmount <= 0 ? 1 : baseAmount,
            'sort_order': sort++,
          });
        }
      }

      if (matchedTemplateIds.isEmpty) {
        await txn.update('meal_templates', {
          'is_active': 0,
        }, where: 'is_system = 1');
      } else {
        final args = matchedTemplateIds.toList(growable: false);
        await txn.update(
          'meal_templates',
          {'is_active': 0},
          where: 'is_system = 1 AND id NOT IN (${placeholders(args.length)})',
          whereArgs: args,
        );
      }
    });

    await seedSystemServings(db);
  }

  // ---------------- FOODS: USER vs SYSTEM ----------------

  Future<List<Food>> getUserFoods({String? query, bool favoritesOnly = false}) async {
    final d = await db;
    final q = query?.trim();
    String whereClause = 'is_system = 0';
    final whereArgs = <dynamic>[];
    if (favoritesOnly) {
      whereClause += ' AND is_favorite = 1';
    }
    if (q != null && q.isNotEmpty) {
      whereClause += ' AND name LIKE ?';
      whereArgs.add('%$q%');
    }
    final rows = await d.query(
      'foods',
      where: whereClause,
      whereArgs: whereArgs.isEmpty ? null : whereArgs,
      orderBy: 'is_favorite DESC, name COLLATE NOCASE ASC',
    );
    return rows.map(Food.fromMap).toList();
  }

  Future<void> toggleFoodFavorite(int foodId, bool isFavorite) async {
    final d = await db;
    await d.update(
      'foods',
      {'is_favorite': isFavorite ? 1 : 0},
      where: 'id = ?',
      whereArgs: [foodId],
    );
  }

  Future<List<Food>> getSystemFoods({String? query}) async {
    final d = await db;
    final q = query?.trim();
    final rows = await d.query(
      'foods',
      where: (q == null || q.isEmpty)
          ? 'is_system = 1 AND is_active = 1'
          : 'is_system = 1 AND is_active = 1 AND name LIKE ?',
      whereArgs: (q == null || q.isEmpty) ? null : ['%$q%'],
      orderBy: 'category COLLATE NOCASE ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(Food.fromMap).toList();
  }

  Future<List<Food>> getActiveFoods({String? query}) async {
    final user = await getUserFoods(query: query);
    final system = await getSystemFoods(query: query);
    return [...user, ...system];
  }

  Future<Food?> getFoodById(int id, {DatabaseExecutor? executor}) async {
    final d = executor ?? await db;
    final rows = await d.query(
      'foods',
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return Food.fromMap(rows.first);
  }

  Future<List<Food>> getRecentFoods({int limit = 6}) async {
    final d = await db;
    final rows = await d.rawQuery('''
      SELECT f.*
      FROM foods f JOIN log_entries l ON l.food_id = f.id
      WHERE f.is_active = 1
      GROUP BY f.id
      ORDER BY MAX(l.date || ' ' || COALESCE(l.time, '')) DESC, MAX(l.id) DESC
      LIMIT ?
    ''', [limit]);
    return rows.map(Food.fromMap).toList();
  }

  Future<int> insertFood(Food food, {DatabaseExecutor? executor}) async {
    final d = executor ?? await db;
    return d.insert('foods', food.toMap());
  }

  /// Finds an existing active food with the same name (case-insensitive) and
  /// nearly identical nutrition per base amount so repeated scans reuse it.
  Future<Food?> findMatchingFood(
    Food target, {
    DatabaseExecutor? executor,
  }) async {
    final d = executor ?? await db;
    final rows = await d.query(
      'foods',
      where: 'is_active = 1 AND LOWER(name) = LOWER(?) AND unit = ?',
      whereArgs: [target.name.trim(), target.unit],
      limit: 5,
    );
    for (final row in rows) {
      final existing = Food.fromMap(row);
      final baseSame = (existing.baseAmount - target.baseAmount).abs() < 0.1;
      final calSame = (existing.calories - target.calories).abs() < 1.5;
      final pSame = (existing.protein - target.protein).abs() < 0.5;
      final cSame = (existing.carbs - target.carbs).abs() < 0.5;
      final fSame = (existing.fat - target.fat).abs() < 0.5;
      if (baseSame && calSame && pSame && cSame && fSame) {
        return existing;
      }
    }
    return null;
  }

  Future<int> updateFood(Food food) async {
    final d = await db;
    return d.update(
      'foods',
      food.toMap(),
      where: 'id = ?',
      whereArgs: [food.id],
    );
  }

  Future<List<String>> getTemplateNamesUsingFood(int foodId) async {
    final d = await db;
    final rows = await d.rawQuery(
      '''
      SELECT DISTINCT t.name
      FROM meal_template_items i
      JOIN meal_templates t ON t.id = i.template_id
      WHERE i.food_id = ? AND t.is_system = 0
      ORDER BY t.name COLLATE NOCASE ASC
      ''',
      [foodId],
    );
    return rows
        .map((row) => (row['name'] as String?)?.trim() ?? '')
        .where((name) => name.isNotEmpty)
        .toList();
  }

  Future<int> deleteFood(int id) async {
    final templateNames = await getTemplateNamesUsingFood(id);
    if (templateNames.isNotEmpty) {
      throw StateError('Food is still used in meal templates');
    }
    final d = await db;
    return d.delete('foods', where: 'id = ?', whereArgs: [id]);
  }

  Future<void> _copyMissingServings({
    required DatabaseExecutor dbx,
    required int sourceFoodId,
    required int targetFoodId,
  }) async {
    final sourceRows = await dbx.query(
      'food_servings',
      where: 'food_id = ?',
      whereArgs: [sourceFoodId],
      orderBy: 'id ASC',
    );

    if (sourceRows.isEmpty) return;

    final targetRows = await dbx.query(
      'food_servings',
      where: 'food_id = ?',
      whereArgs: [targetFoodId],
    );
    final existingNames = targetRows
        .map((row) => ((row['name'] as String?) ?? '').trim().toLowerCase())
        .where((name) => name.isNotEmpty)
        .toSet();

    for (final row in sourceRows) {
      final name = ((row['name'] as String?) ?? '').trim();
      if (name.isEmpty || existingNames.contains(name.toLowerCase())) {
        continue;
      }
      await dbx.insert('food_servings', {
        'food_id': targetFoodId,
        'name': name,
        'grams': ((row['grams'] as num?) ?? 0).toDouble(),
      });
      existingNames.add(name.toLowerCase());
    }
  }

  Future<int> importSystemFoodToUser(int systemFoodId) async {
    final d = await db;

    final sys = await d.query(
      'foods',
      where: 'id = ? AND is_system = 1',
      whereArgs: [systemFoodId],
      limit: 1,
    );
    if (sys.isEmpty) throw Exception('System food not found');

    final name = (sys.first['name'] as String);

    final existingUser = await d.query(
      'foods',
      where: 'is_system = 0 AND name = ?',
      whereArgs: [name],
      limit: 1,
    );
    if (existingUser.isNotEmpty) {
      final existingId = existingUser.first['id'] as int;
      await d.rawUpdate('''
        UPDATE foods SET
          fiber = CASE WHEN fiber = 0 THEN ? ELSE fiber END,
          sugar = CASE WHEN sugar = 0 THEN ? ELSE sugar END,
          sodium = CASE WHEN sodium = 0 THEN ? ELSE sodium END,
          cholesterol = CASE WHEN cholesterol = 0 THEN ? ELSE cholesterol END,
          saturated_fat = CASE WHEN saturated_fat = 0 THEN ? ELSE saturated_fat END,
          trans_fat = CASE WHEN trans_fat = 0 THEN ? ELSE trans_fat END
        WHERE id = ? AND is_system = 0
      ''', [
        (sys.first['fiber'] as num?)?.toDouble() ?? 0,
        (sys.first['sugar'] as num?)?.toDouble() ?? 0,
        (sys.first['sodium'] as num?)?.toDouble() ?? 0,
        (sys.first['cholesterol'] as num?)?.toDouble() ?? 0,
        (sys.first['saturated_fat'] as num?)?.toDouble() ?? 0,
        (sys.first['trans_fat'] as num?)?.toDouble() ?? 0,
        existingId,
      ]);
      await _copyMissingServings(
        dbx: d,
        sourceFoodId: systemFoodId,
        targetFoodId: existingId,
      );
      return existingId;
    }

    final newId = await d.insert('foods', {
      'name': name,
      'calories': sys.first['calories'],
      'protein': sys.first['protein'],
      'carbs': sys.first['carbs'],
      'fat': sys.first['fat'],
      'fiber': sys.first['fiber'],
      'sugar': sys.first['sugar'],
      'sodium': sys.first['sodium'],
      'cholesterol': sys.first['cholesterol'],
      'saturated_fat': sys.first['saturated_fat'],
      'trans_fat': sys.first['trans_fat'],
      'unit': sys.first['unit'],
      'base_amount': sys.first['base_amount'],
      'is_system': 0,
      'category': sys.first['category'],
      'system_key': null,
    });

    await _copyMissingServings(
      dbx: d,
      sourceFoodId: systemFoodId,
      targetFoodId: newId,
    );

    return newId;
  }

  // ---------------- LOG ENTRIES ----------------

  Future<int> insertLog(LogEntry entry, {DatabaseExecutor? executor}) async {
    final d = executor ?? await db;

    if (entry.entryType == 'manual') {
      final e = LogEntry(
        id: entry.id,
        date: entry.date,
        foodId: null,
        grams: entry.grams <= 0 ? 1 : entry.grams,
        unit: entry.unit.trim().isEmpty ? 'g' : entry.unit.trim(),
        baseAmount: entry.baseAmount <= 0 ? 1 : entry.baseAmount,
        time: entry.time,
        label: entry.label,
        entryType: 'manual',
        manualName: entry.manualName?.trim().isEmpty == true
            ? 'Manual item'
            : entry.manualName?.trim(),
        manualKcal: entry.manualKcal ?? 0,
        manualProtein: entry.manualProtein ?? 0,
        manualCarbs: entry.manualCarbs ?? 0,
        manualFat: entry.manualFat ?? 0,
        manualFiber: entry.manualFiber ?? 0,
        manualSugar: entry.manualSugar ?? 0,
        manualSodium: entry.manualSodium ?? 0,
        manualCholesterol: entry.manualCholesterol ?? 0,
        manualSaturatedFat: entry.manualSaturatedFat ?? 0,
        manualTransFat: entry.manualTransFat ?? 0,
      );
      return d.insert('log_entries', e.toMap());
    }

    final hasSnap =
        entry.foodName != null &&
        entry.calories100 != null &&
        entry.protein100 != null &&
        entry.carbs100 != null &&
        entry.fat100 != null &&
        entry.fiber100 != null &&
        entry.sugar100 != null &&
        entry.sodium100 != null &&
        entry.cholesterol100 != null &&
        entry.saturatedFat100 != null &&
        entry.transFat100 != null;

    if (hasSnap) {
      return d.insert('log_entries', entry.toMap());
    }

    if (entry.foodId != null) {
      final f = await getFoodById(entry.foodId!, executor: d);
      if (f != null) {
        final withSnap = LogEntry(
          id: entry.id,
          date: entry.date,
          foodId: entry.foodId,
          grams: entry.grams,
          unit: f.unit,
          baseAmount: f.baseAmount,
          time: entry.time,
          label: entry.label,
          foodName: f.name,
          calories100: f.calories,
          protein100: f.protein,
          carbs100: f.carbs,
          fat100: f.fat,
          fiber100: f.fiber,
          sugar100: f.sugar,
          sodium100: f.sodium,
          cholesterol100: f.cholesterol,
          saturatedFat100: f.saturatedFat,
          transFat100: f.transFat,
          entryType: 'food',
          notes: entry.notes,
          imagePath: entry.imagePath,
        );
        return d.insert('log_entries', withSnap.toMap());
      }
    }

    return d.insert('log_entries', entry.toMap());
  }

  Future<int> insertManualLog({
    required String date,
    required String name,
    required double calories,
    double protein = 0,
    double carbs = 0,
    double fat = 0,
    double fiber = 0,
    double sugar = 0,
    double sodium = 0,
    double cholesterol = 0,
    double saturatedFat = 0,
    double transFat = 0,
    String? time,
    String? label,
    String? notes,
  }) async {
    final entry = LogEntry(
      date: date,
      foodId: null,
      grams: 1,
      unit: 'g',
      baseAmount: 1,
      time: time,
      label: label,
      entryType: 'manual',
      manualName: name,
      manualKcal: calories,
      manualProtein: protein,
      manualCarbs: carbs,
      manualFat: fat,
      manualFiber: fiber,
      manualSugar: sugar,
      manualSodium: sodium,
      manualCholesterol: cholesterol,
      manualSaturatedFat: saturatedFat,
      manualTransFat: transFat,
      notes: notes,
    );
    return insertLog(entry);
  }

  Future<int> deleteLog(int id) async {
    final d = await db;
    String? imagePath;
    if (!kIsWeb) {
      final rows = await d.query(
        'log_entries',
        columns: ['image_path'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        imagePath = rows.first['image_path'] as String?;
      }
    }
    final deleted = await d.delete('log_entries', where: 'id = ?', whereArgs: [id]);
    if (deleted > 0 && imagePath != null && imagePath.isNotEmpty) {
      await _deleteOrphanedMealPhoto(d, imagePath);
    }
    return deleted;
  }

  Future<void> _deleteOrphanedMealPhoto(Database d, String path) async {
    if (kIsWeb || !path.contains('${p.separator}meal_photos${p.separator}')) {
      return;
    }
    try {
      final logRefs = await d.rawQuery(
        'SELECT COUNT(*) as c FROM log_entries WHERE image_path = ?',
        [path],
      );
      final draftRefs = await d.rawQuery(
        'SELECT COUNT(*) as c FROM photo_drafts WHERE image_path = ?',
        [path],
      );
      final logCount = ((logRefs.first['c'] as num?) ?? 0).toInt();
      final draftCount = ((draftRefs.first['c'] as num?) ?? 0).toInt();
      if (logCount == 0 && draftCount == 0) {
        final file = File(path);
        if (await file.exists()) {
          await file.delete();
        }
      }
    } catch (_) {
      // Ignore file cleanup errors
    }
  }

  // ---------------- OFFLINE LOOKUP CACHES ----------------

  Future<Map<String, Object?>?> getCachedBarcode(String barcode) async {
    final d = await db;
    final rows = await d.query(
      'barcode_cache',
      where: 'barcode = ?',
      whereArgs: [barcode.trim()],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  Future<void> putCachedBarcode(String barcode, String payloadJson) async {
    final d = await db;
    await d.insert(
      'barcode_cache',
      {
        'barcode': barcode.trim(),
        'payload_json': payloadJson,
        'fetched_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<Map<String, Object?>?> getCachedUsdaQuery(String query) async {
    final d = await db;
    final key = query.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    final rows = await d.query(
      'usda_cache',
      where: 'query_key = ?',
      whereArgs: [key],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return rows.first;
  }

  Future<void> putCachedUsdaQuery(String query, String payloadJson) async {
    final d = await db;
    final key = query.trim().toLowerCase().replaceAll(RegExp(r'\s+'), ' ');
    await d.insert(
      'usda_cache',
      {
        'query_key': key,
        'payload_json': payloadJson,
        'fetched_at_ms': DateTime.now().millisecondsSinceEpoch,
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------- PERSONAL VISUAL MEMORY ----------------

  Future<List<Map<String, Object?>>> getVisualMemoryRows() async {
    final d = await db;
    return d.query(
      'meal_visual_memory',
      orderBy: 'hits DESC, updated_at_ms DESC',
      limit: 200,
    );
  }

  Future<int> saveVisualMemory({
    required String foodName,
    required double calories100,
    required double protein100,
    required double carbs100,
    required double fat100,
    required double fiber100,
    required double defaultGrams,
    required String embeddingB64,
    int maxEntries = 200,
  }) async {
    final d = await db;
    final id = await d.insert('meal_visual_memory', {
      'food_name': foodName,
      'calories_100': calories100,
      'protein_100': protein100,
      'carbs_100': carbs100,
      'fat_100': fat100,
      'fiber_100': fiber100,
      'default_grams': defaultGrams,
      'embedding_b64': embeddingB64,
      'hits': 1,
      'updated_at_ms': DateTime.now().millisecondsSinceEpoch,
    });
    // Trim oldest low-hit rows beyond maxEntries
    await d.rawDelete(
      '''
      DELETE FROM meal_visual_memory
      WHERE id NOT IN (
        SELECT id FROM meal_visual_memory
        ORDER BY hits DESC, updated_at_ms DESC
        LIMIT ?
      )
      ''',
      [maxEntries],
    );
    return id;
  }

  Future<void> bumpVisualMemoryHit(int id, {double? defaultGrams}) async {
    final d = await db;
    if (defaultGrams != null && defaultGrams > 0) {
      await d.rawUpdate(
        'UPDATE meal_visual_memory SET hits = hits + 1, default_grams = ?, updated_at_ms = ? WHERE id = ?',
        [defaultGrams, DateTime.now().millisecondsSinceEpoch, id],
      );
    } else {
      await d.rawUpdate(
        'UPDATE meal_visual_memory SET hits = hits + 1, updated_at_ms = ? WHERE id = ?',
        [DateTime.now().millisecondsSinceEpoch, id],
      );
    }
  }

  Future<int> clearVisualMemory() async {
    final d = await db;
    return d.delete('meal_visual_memory');
  }

  // ---------------- PHOTO DRAFTS ("SNAP NOW, LOG LATER") ----------------

  Future<int> insertPhotoDraft({
    required String date,
    required String mealLabel,
    required String imagePath,
    String? note,
  }) async {
    final d = await db;
    return d.insert('photo_drafts', {
      'date': date,
      'meal_label': mealLabel,
      'image_path': imagePath,
      'note': note,
      'created_at_ms': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<Map<String, Object?>>> getPhotoDrafts({int limit = 50}) async {
    final d = await db;
    return d.query(
      'photo_drafts',
      orderBy: 'created_at_ms DESC',
      limit: limit,
    );
  }

  Future<int> deletePhotoDraft(int id) async {
    final d = await db;
    String? imagePath;
    if (!kIsWeb) {
      final rows = await d.query(
        'photo_drafts',
        columns: ['image_path'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        imagePath = rows.first['image_path'] as String?;
      }
    }
    final deleted = await d.delete('photo_drafts', where: 'id = ?', whereArgs: [id]);
    if (deleted > 0 && imagePath != null && imagePath.isNotEmpty) {
      await _deleteOrphanedMealPhoto(d, imagePath);
    }
    return deleted;
  }

  Future<List<Map<String, Object?>>> getLogRowsForDate(String date) async {
    final d = await db;
    try {
      return await d.rawQuery(
        '''
        SELECT
          le.id as log_id,
          le.grams,
          COALESCE(le.unit, f.unit, 'g') as unit,
          COALESCE(le.base_amount, f.base_amount, 100) as base_amount,
          le.date,
          le.time,
          le.label,
          le.food_id as food_id,

          le.entry_type as entry_type,
          le.image_path as image_path,
          le.manual_name as manual_name,
          le.manual_kcal as manual_kcal,
          le.manual_protein as manual_protein,
          le.manual_carbs as manual_carbs,
          le.manual_fat as manual_fat,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_name, 'Manual item')
            ELSE COALESCE(le.food_name, f.name)
          END as name,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_kcal, 0)
            ELSE COALESCE(le.calories_100, f.calories)
          END as calories,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_protein, 0)
            ELSE COALESCE(le.protein_100, f.protein)
          END as protein,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_carbs, 0)
            ELSE COALESCE(le.carbs_100, f.carbs)
          END as carbs,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_fat, 0)
            ELSE COALESCE(le.fat_100, f.fat)
          END as fat,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_fiber, 0)
            ELSE COALESCE(le.fiber_100, f.fiber, 0)
          END as fiber,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_sugar, 0)
            ELSE COALESCE(le.sugar_100, f.sugar, 0)
          END as sugar,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_sodium, 0)
            ELSE COALESCE(le.sodium_100, f.sodium, 0)
          END as sodium,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_cholesterol, 0)
            ELSE COALESCE(le.cholesterol_100, f.cholesterol, 0)
          END as cholesterol,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_saturated_fat, 0)
            ELSE COALESCE(le.saturated_fat_100, f.saturated_fat, 0)
          END as saturated_fat,

          CASE
            WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_trans_fat, 0)
            ELSE COALESCE(le.trans_fat_100, f.trans_fat, 0)
          END as trans_fat

        FROM log_entries le
        LEFT JOIN foods f ON f.id = le.food_id
        WHERE le.date = ?
        ORDER BY
          CASE WHEN le.time IS NULL OR le.time = '' THEN 1 ELSE 0 END,
          le.time ASC,
          le.id ASC
      ''',
        [date],
      );
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        return await d.rawQuery(
          '''
          SELECT
            le.id as log_id,
            le.grams,
            COALESCE(le.unit, f.unit, 'g') as unit,
            COALESCE(le.base_amount, f.base_amount, 100) as base_amount,
            le.date,
            le.time,
            le.label,
            le.food_id as food_id,

            le.entry_type as entry_type,
            le.manual_name as manual_name,
            le.manual_kcal as manual_kcal,
            le.manual_protein as manual_protein,
            le.manual_carbs as manual_carbs,
            le.manual_fat as manual_fat,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_name, 'Manual item')
              ELSE COALESCE(le.food_name, f.name)
            END as name,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_kcal, 0)
              ELSE COALESCE(le.calories_100, f.calories)
            END as calories,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_protein, 0)
              ELSE COALESCE(le.protein_100, f.protein)
            END as protein,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_carbs, 0)
              ELSE COALESCE(le.carbs_100, f.carbs)
            END as carbs,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_fat, 0)
              ELSE COALESCE(le.fat_100, f.fat)
            END as fat,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_fiber, 0)
              ELSE COALESCE(le.fiber_100, f.fiber, 0)
            END as fiber,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_sugar, 0)
              ELSE COALESCE(le.sugar_100, f.sugar, 0)
            END as sugar,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_sodium, 0)
              ELSE COALESCE(le.sodium_100, f.sodium, 0)
            END as sodium,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_cholesterol, 0)
              ELSE COALESCE(le.cholesterol_100, f.cholesterol, 0)
            END as cholesterol,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_saturated_fat, 0)
              ELSE COALESCE(le.saturated_fat_100, f.saturated_fat, 0)
            END as saturated_fat,

            CASE
              WHEN le.entry_type = 'manual' THEN COALESCE(le.manual_trans_fat, 0)
              ELSE COALESCE(le.trans_fat_100, f.trans_fat, 0)
            END as trans_fat

          FROM log_entries le
          LEFT JOIN foods f ON f.id = le.food_id
          WHERE le.date = ?
          ORDER BY
            CASE WHEN le.time IS NULL OR le.time = '' THEN 1 ELSE 0 END,
            le.time ASC,
            le.id ASC
        ''',
          [date],
        );
      } catch (_) {
        return const [];
      }
    }
  }

  Future<DayTotals> getTotalsForDate(String date) async {
    final rows = await getLogRowsForDate(date);
    var totals = const DayTotals();

    for (final r in rows) {
      final entryType = (r['entry_type'] as String?) ?? 'food';

      if (entryType == 'manual') {
        totals = totals.addManual(
          caloriesAdd: ((r['calories'] as num?) ?? 0).toDouble(),
          proteinAdd: ((r['protein'] as num?) ?? 0).toDouble(),
          carbsAdd: ((r['carbs'] as num?) ?? 0).toDouble(),
          fatAdd: ((r['fat'] as num?) ?? 0).toDouble(),
          fiberAdd: ((r['fiber'] as num?) ?? 0).toDouble(),
          sugarAdd: ((r['sugar'] as num?) ?? 0).toDouble(),
          sodiumAdd: ((r['sodium'] as num?) ?? 0).toDouble(),
          cholesterolAdd: ((r['cholesterol'] as num?) ?? 0).toDouble(),
          saturatedFatAdd: ((r['saturated_fat'] as num?) ?? 0).toDouble(),
          transFatAdd: ((r['trans_fat'] as num?) ?? 0).toDouble(),
        );
        continue;
      }

      final amount = (r['grams'] as num).toDouble();
      final baseAmount = ((r['base_amount'] as num?) ?? 100).toDouble();

      final food = Food(
        id: r['food_id'] as int?,
        name: (r['name'] as String?) ?? 'Unknown',
        calories: ((r['calories'] as num?) ?? 0).toDouble(),
        protein: ((r['protein'] as num?) ?? 0).toDouble(),
        carbs: ((r['carbs'] as num?) ?? 0).toDouble(),
        fat: ((r['fat'] as num?) ?? 0).toDouble(),
        fiber: ((r['fiber'] as num?) ?? 0).toDouble(),
        sugar: ((r['sugar'] as num?) ?? 0).toDouble(),
        sodium: ((r['sodium'] as num?) ?? 0).toDouble(),
        cholesterol: ((r['cholesterol'] as num?) ?? 0).toDouble(),
        saturatedFat: ((r['saturated_fat'] as num?) ?? 0).toDouble(),
        transFat: ((r['trans_fat'] as num?) ?? 0).toDouble(),
        unit: (r['unit'] as String?) ?? 'g',
        baseAmount: baseAmount,
        isSystem: false,
        category: null,
      );

      totals = totals.addScaledFood(food, amount);
    }

    return totals;
  }

  // ---------------- TARGETS ----------------

  Future<MacroTargets> getTargetsForDate(String date) async {
    final d = await db;
    final rows = await d.query(
      'day_targets',
      where: 'date = ?',
      whereArgs: [date],
      limit: 1,
    );

    if (rows.isNotEmpty) {
      final r = rows.first;
      return MacroTargets(
        calories: (r['calories_target'] as num).toInt(),
        protein: (r['protein_target'] as num).toInt(),
        carbs: (r['carbs_target'] as num).toInt(),
        fat: (r['fat_target'] as num).toInt(),
        fiber: (r['fiber_target'] as num?)?.toInt() ?? 30,
        sugar: (r['sugar_target'] as num?)?.toInt() ?? 50,
        sodium: (r['sodium_target'] as num?)?.toInt() ?? 2300,
        cholesterol: (r['cholesterol_target'] as num?)?.toInt() ?? 300,
        saturatedFat: (r['saturated_fat_target'] as num?)?.toInt() ?? 20,
        transFat: (r['trans_fat_target'] as num?)?.toInt() ?? 0,
      );
    }

    return MacroTargets(
      calories: await TargetSettings.getCalories(),
      protein: await TargetSettings.getProtein(),
      carbs: await TargetSettings.getCarbs(),
      fat: await TargetSettings.getFat(),
      fiber: await TargetSettings.getFiber(),
      sugar: await TargetSettings.getSugar(),
      sodium: await TargetSettings.getSodium(),
      cholesterol: await TargetSettings.getCholesterol(),
      saturatedFat: await TargetSettings.getSaturatedFat(),
      transFat: await TargetSettings.getTransFat(),
    );
  }

  Future<void> setTargetsForDate(
    String date,
    MacroTargets t, {
    String source = 'manual',
    String? calculatorJson,
  }) async {
    final d = await db;
    await d.insert('day_targets', {
      'date': date,
      'calories_target': t.calories,
      'protein_target': t.protein,
      'carbs_target': t.carbs,
      'fat_target': t.fat,
      'fiber_target': t.fiber,
      'sugar_target': t.sugar,
      'sodium_target': t.sodium,
      'cholesterol_target': t.cholesterol,
      'saturated_fat_target': t.saturatedFat,
      'trans_fat_target': t.transFat,
      'source': source,
      'calculator_json': calculatorJson,
    }, conflictAlgorithm: ConflictAlgorithm.replace);
  }

  Future<void> clearTargetsForDate(String date) async {
    final d = await db;
    await d.delete('day_targets', where: 'date = ?', whereArgs: [date]);
  }

  // ---------------- TEMPLATES (USER + SYSTEM) ----------------

  Future<int> createMealTemplate({
    required String name,
    required String label,
    String? createdAt,
  }) async {
    final d = await db;
    return d.insert('meal_templates', {
      'name': name.trim(),
      'label': label.trim(),
      'created_at': createdAt ?? DateTime.now().toIso8601String(),
      'is_system': 0,
      'system_key': null,
    });
  }

  Future<int> duplicateUserMealTemplate(
    int templateId, {
    String? newName,
    String? newLabel,
  }) async {
    final d = await db;

    return d.transaction((txn) async {
      final rows = await txn.query(
        'meal_templates',
        where: 'id = ? AND is_system = 0',
        whereArgs: [templateId],
        limit: 1,
      );
      if (rows.isEmpty) {
        throw Exception('Template not found');
      }

      final source = MealTemplate.fromMap(rows.first);
      final existingRows = await txn.query(
        'meal_templates',
        columns: ['name'],
        where: 'is_system = 0',
      );
      final existingNames = existingRows
          .map((row) => ((row['name'] as String?) ?? '').trim().toLowerCase())
          .where((name) => name.isNotEmpty)
          .toSet();

      final baseName = (newName?.trim().isNotEmpty == true)
          ? newName!.trim()
          : source.name;
      final resolvedName = _buildUniqueTemplateCopyName(
        baseName: baseName,
        existingNames: existingNames,
      );

      final duplicatedTemplateId = await txn.insert('meal_templates', {
        'name': resolvedName,
        'label': (newLabel?.trim().isNotEmpty == true)
            ? newLabel!.trim()
            : source.label,
        'created_at': DateTime.now().toIso8601String(),
        'is_system': 0,
        'system_key': null,
      });

      final itemRows = await txn.query(
        'meal_template_items',
        where: 'template_id = ?',
        whereArgs: [templateId],
        orderBy: 'sort_order ASC, id ASC',
      );

      for (final row in itemRows) {
        await txn.insert('meal_template_items', {
          'template_id': duplicatedTemplateId,
          'food_id': row['food_id'],
          'amount': row['amount'],
          'unit': row['unit'],
          'base_amount': row['base_amount'],
          'sort_order': row['sort_order'],
        });
      }

      return duplicatedTemplateId;
    });
  }

  String _buildUniqueTemplateCopyName({
    required String baseName,
    required Set<String> existingNames,
  }) {
    final trimmedBase = baseName.trim().isEmpty ? 'Template' : baseName.trim();
    final preferred = '$trimmedBase (Copy)';
    if (!existingNames.contains(preferred.toLowerCase())) {
      return preferred;
    }

    var index = 2;
    while (true) {
      final candidate = '$trimmedBase (Copy $index)';
      if (!existingNames.contains(candidate.toLowerCase())) {
        return candidate;
      }
      index++;
    }
  }

  Future<void> deleteMealTemplate(int templateId) async {
    final d = await db;
    await d.delete(
      'meal_template_items',
      where: 'template_id = ?',
      whereArgs: [templateId],
    );
    await d.delete('meal_templates', where: 'id = ?', whereArgs: [templateId]);
  }

  Future<void> updateMealTemplateDetails({
    required int templateId,
    required String name,
    required String label,
  }) async {
    final d = await db;
    await d.update(
      'meal_templates',
      {
        'name': name.trim(),
        'label': label.trim().isEmpty ? 'Breakfast' : label.trim(),
      },
      where: 'id = ? AND is_system = 0',
      whereArgs: [templateId],
    );
  }

  Future<List<MealTemplate>> getUserMealTemplates({String? label}) async {
    final d = await db;
    final l = label?.trim();
    final rows = await d.query(
      'meal_templates',
      where: (l == null || l.isEmpty)
          ? 'is_system = 0'
          : 'is_system = 0 AND label = ?',
      whereArgs: (l == null || l.isEmpty) ? null : [l],
      orderBy: 'label COLLATE NOCASE ASC, name COLLATE NOCASE ASC',
    );
    return rows.map(MealTemplate.fromMap).toList();
  }

  Future<MealTemplate?> getMealTemplateById(int templateId) async {
    final d = await db;
    final rows = await d.query(
      'meal_templates',
      where: 'id = ?',
      whereArgs: [templateId],
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MealTemplate.fromMap(rows.first);
  }

  Future<MealTemplate?> getUserMealTemplateByExactName(String name) async {
    final d = await db;
    final trimmed = name.trim();
    if (trimmed.isEmpty) return null;
    final rows = await d.query(
      'meal_templates',
      where: 'is_system = 0 AND name = ?',
      whereArgs: [trimmed],
      orderBy: 'id DESC',
      limit: 1,
    );
    if (rows.isEmpty) return null;
    return MealTemplate.fromMap(rows.first);
  }

  Future<List<MealTemplate>> getSystemMealTemplates({String? query}) async {
    final d = await db;
    final q = query?.trim();

    final rows = await d.query(
      'meal_templates',
      where: (q == null || q.isEmpty)
          ? 'is_system = 1 AND is_active = 1'
          : 'is_system = 1 AND is_active = 1 AND (name LIKE ? OR label LIKE ?)',
      whereArgs: (q == null || q.isEmpty) ? null : ['%$q%', '%$q%'],
      orderBy: 'label COLLATE NOCASE ASC, name COLLATE NOCASE ASC',
    );

    return rows.map(MealTemplate.fromMap).toList();
  }

  Future<List<TemplateWithTotals>> getUserMealTemplatesWithTotals({
    String? label,
  }) async {
    final d = await db;
    final l = label?.trim();

    final rows = await d.rawQuery('''
    SELECT
      t.id,
      t.name,
      t.label,
      t.created_at,
      t.is_system,
      t.system_key,

      COALESCE(SUM(COALESCE(f.calories, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_calories,
      COALESCE(SUM(COALESCE(f.protein, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_protein,
      COALESCE(SUM(COALESCE(f.carbs, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_carbs,
      COALESCE(SUM(COALESCE(f.fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_fat,
      COALESCE(SUM(COALESCE(f.fiber, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_fiber,
      COALESCE(SUM(COALESCE(f.sugar, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_sugar,
      COALESCE(SUM(COALESCE(f.sodium, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_sodium,
      COALESCE(SUM(COALESCE(f.cholesterol, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_cholesterol,
      COALESCE(SUM(COALESCE(f.saturated_fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_saturated_fat,
      COALESCE(SUM(COALESCE(f.trans_fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_trans_fat
    FROM meal_templates t
    LEFT JOIN meal_template_items i ON i.template_id = t.id
    LEFT JOIN foods f ON f.id = i.food_id
    WHERE t.is_system = 0
      ${l == null || l.isEmpty ? '' : 'AND t.label = ?'}
    GROUP BY t.id, t.name, t.label, t.created_at, t.is_system, t.system_key
    ORDER BY t.label COLLATE NOCASE ASC, t.name COLLATE NOCASE ASC
  ''', l == null || l.isEmpty ? [] : [l]);

    return rows.map((r) {
      final template = MealTemplate.fromMap({
        'id': r['id'],
        'name': r['name'],
        'label': r['label'],
        'created_at': r['created_at'],
        'is_system': r['is_system'],
        'system_key': r['system_key'],
      });

      final totals = DayTotals(
        calories: ((r['total_calories'] as num?) ?? 0).toDouble(),
        protein: ((r['total_protein'] as num?) ?? 0).toDouble(),
        carbs: ((r['total_carbs'] as num?) ?? 0).toDouble(),
        fat: ((r['total_fat'] as num?) ?? 0).toDouble(),
        fiber: ((r['total_fiber'] as num?) ?? 0).toDouble(),
        sugar: ((r['total_sugar'] as num?) ?? 0).toDouble(),
        sodium: ((r['total_sodium'] as num?) ?? 0).toDouble(),
        cholesterol: ((r['total_cholesterol'] as num?) ?? 0).toDouble(),
        saturatedFat:
            ((r['total_saturated_fat'] as num?) ?? 0).toDouble(),
        transFat: ((r['total_trans_fat'] as num?) ?? 0).toDouble(),
      );

      return TemplateWithTotals(template: template, totals: totals);
    }).toList();
  }

  Future<List<TemplateWithTotals>> getSystemMealTemplatesWithTotals({
    String? query,
    String? label,
  }) async {
    final d = await db;
    final q = query?.trim();
    final l = label?.trim();

    final args = <Object?>[];
    final whereParts = <String>['t.is_system = 1', 't.is_active = 1'];

    if (l != null && l.isNotEmpty) {
      whereParts.add('t.label = ?');
      args.add(l);
    }

    if (q != null && q.isNotEmpty) {
      whereParts.add('(t.name LIKE ? OR t.label LIKE ?)');
      args.add('%$q%');
      args.add('%$q%');
    }

    final rows = await d.rawQuery('''
    SELECT
      t.id,
      t.name,
      t.label,
      t.created_at,
      t.is_system,
      t.system_key,

      COALESCE(SUM(COALESCE(f.calories, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_calories,
      COALESCE(SUM(COALESCE(f.protein, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_protein,
      COALESCE(SUM(COALESCE(f.carbs, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_carbs,
      COALESCE(SUM(COALESCE(f.fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_fat,
      COALESCE(SUM(COALESCE(f.fiber, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_fiber,
      COALESCE(SUM(COALESCE(f.sugar, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_sugar,
      COALESCE(SUM(COALESCE(f.sodium, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_sodium,
      COALESCE(SUM(COALESCE(f.cholesterol, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_cholesterol,
      COALESCE(SUM(COALESCE(f.saturated_fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_saturated_fat,
      COALESCE(SUM(COALESCE(f.trans_fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_trans_fat
    FROM meal_templates t
    LEFT JOIN meal_template_items i ON i.template_id = t.id
    LEFT JOIN foods f ON f.id = i.food_id
    WHERE ${whereParts.join(' AND ')}
    GROUP BY t.id, t.name, t.label, t.created_at, t.is_system, t.system_key
    ORDER BY t.label COLLATE NOCASE ASC, t.name COLLATE NOCASE ASC
  ''', args);

    return rows.map((r) {
      final template = MealTemplate.fromMap({
        'id': r['id'],
        'name': r['name'],
        'label': r['label'],
        'created_at': r['created_at'],
        'is_system': r['is_system'],
        'system_key': r['system_key'],
      });

      final totals = DayTotals(
        calories: ((r['total_calories'] as num?) ?? 0).toDouble(),
        protein: ((r['total_protein'] as num?) ?? 0).toDouble(),
        carbs: ((r['total_carbs'] as num?) ?? 0).toDouble(),
        fat: ((r['total_fat'] as num?) ?? 0).toDouble(),
        fiber: ((r['total_fiber'] as num?) ?? 0).toDouble(),
        sugar: ((r['total_sugar'] as num?) ?? 0).toDouble(),
        sodium: ((r['total_sodium'] as num?) ?? 0).toDouble(),
        cholesterol: ((r['total_cholesterol'] as num?) ?? 0).toDouble(),
        saturatedFat:
            ((r['total_saturated_fat'] as num?) ?? 0).toDouble(),
        transFat: ((r['total_trans_fat'] as num?) ?? 0).toDouble(),
      );

      return TemplateWithTotals(template: template, totals: totals);
    }).toList();
  }

  Future<int> addMealTemplateItem({
    required int templateId,
    required int foodId,
    required double amount,
    required String unit,
    required double baseAmount,
    int sortOrder = 0,
  }) async {
    final d = await db;
    return d.insert('meal_template_items', {
      'template_id': templateId,
      'food_id': foodId,
      'amount': amount,
      'unit': unit.trim().isEmpty ? 'g' : unit.trim(),
      'base_amount': baseAmount <= 0 ? 1 : baseAmount,
      'sort_order': sortOrder,
    });
  }

  Future<void> deleteMealTemplateItem(int itemId) async {
    final d = await db;
    await d.delete('meal_template_items', where: 'id = ?', whereArgs: [itemId]);
  }

  Future<void> updateMealTemplateItem({
    required int itemId,
    required double amount,
    int? foodId,
    String? unit,
    double? baseAmount,
  }) async {
    final d = await db;
    await d.update(
      'meal_template_items',
      {
        'amount': amount,
        if (foodId != null) 'food_id': foodId,
        if (unit != null) 'unit': unit.trim().isEmpty ? 'g' : unit.trim(),
        if (baseAmount != null) 'base_amount': baseAmount <= 0 ? 1 : baseAmount,
      },
      where: 'id = ?',
      whereArgs: [itemId],
    );
  }

  Future<List<MealTemplateItem>> getMealTemplateItems(int templateId) async {
    final d = await db;
    final rows = await d.query(
      'meal_template_items',
      where: 'template_id = ?',
      whereArgs: [templateId],
      orderBy: 'sort_order ASC, id ASC',
    );
    return rows.map(MealTemplateItem.fromMap).toList();
  }

  Future<List<Map<String, Object?>>> getMealTemplateItemsJoined(
    int templateId,
  ) async {
    final d = await db;
    return d.rawQuery(
      '''
      SELECT
        i.id,
        i.template_id,
        i.food_id,
        i.amount,
        i.unit,
        i.base_amount,
        i.sort_order,
        f.name as food_name,
        f.calories,
        f.protein,
        f.carbs,
        f.fat,
        f.fiber,
        f.sugar,
        f.sodium,
        f.cholesterol,
        f.saturated_fat,
        f.trans_fat,
        f.base_amount as food_base_amount,
        f.unit as food_unit
      FROM meal_template_items i
      LEFT JOIN foods f ON f.id = i.food_id
      WHERE i.template_id = ?
      ORDER BY i.sort_order ASC, i.id ASC
    ''',
      [templateId],
    );
  }

  Future<List<TemplateWithTotalsPreview>>
  getSystemMealTemplatesWithTotalsPreview({
    String? query,
    String? label,
  }) async {
    final d = await db;
    final q = query?.trim();
    final l = label?.trim();

    final args = <Object?>[];
    final whereParts = <String>['t.is_system = 1', 't.is_active = 1'];

    if (l != null && l.isNotEmpty) {
      whereParts.add('t.label = ?');
      args.add(l);
    }

    if (q != null && q.isNotEmpty) {
      whereParts.add('(t.name LIKE ? OR t.label LIKE ?)');
      args.add('%$q%');
      args.add('%$q%');
    }

    final rows = await d.rawQuery('''
    SELECT
      t.id,
      t.name,
      t.label,
      t.created_at,
      t.is_system,
      t.system_key,

      COALESCE(SUM(COALESCE(f.calories, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_calories,
      COALESCE(SUM(COALESCE(f.protein, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_protein,
      COALESCE(SUM(COALESCE(f.carbs, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_carbs,
      COALESCE(SUM(COALESCE(f.fat, 0) * i.amount / CASE WHEN i.base_amount <= 0 THEN 1 ELSE i.base_amount END), 0) as total_fat,
      COUNT(i.id) as item_count,
      COALESCE(GROUP_CONCAT(
        CASE
          WHEN i.id IN (
            SELECT ii.id
            FROM meal_template_items ii
            WHERE ii.template_id = t.id
            ORDER BY ii.sort_order ASC, ii.id ASC
            LIMIT 3
          )
          THEN
            printf('%s %s %s',
              CASE
                WHEN CAST(i.amount AS INTEGER) = i.amount THEN CAST(i.amount AS INTEGER)
                ELSE ROUND(i.amount, 1)
              END,
              COALESCE(NULLIF(i.unit, ''), COALESCE(f.unit, 'g')),
              COALESCE(f.name, 'Unknown')
            )
        END,
        ' | '
      ), 'No items') as ingredients_preview
    FROM meal_templates t
    LEFT JOIN meal_template_items i ON i.template_id = t.id
    LEFT JOIN foods f ON f.id = i.food_id
    WHERE ${whereParts.join(' AND ')}
    GROUP BY t.id, t.name, t.label, t.created_at, t.is_system, t.system_key
    ORDER BY t.label COLLATE NOCASE ASC, t.name COLLATE NOCASE ASC
  ''', args);

    return rows.map((r) {
      final template = MealTemplate.fromMap({
        'id': r['id'],
        'name': r['name'],
        'label': r['label'],
        'created_at': r['created_at'],
        'is_system': r['is_system'],
        'system_key': r['system_key'],
      });

      final totals = DayTotals(
        calories: ((r['total_calories'] as num?) ?? 0).toDouble(),
        protein: ((r['total_protein'] as num?) ?? 0).toDouble(),
        carbs: ((r['total_carbs'] as num?) ?? 0).toDouble(),
        fat: ((r['total_fat'] as num?) ?? 0).toDouble(),
      );

      return TemplateWithTotalsPreview(
        template: template,
        totals: totals,
        ingredientsPreview:
            ((r['ingredients_preview'] as String?) ?? 'No items').trim(),
        itemCount: ((r['item_count'] as num?) ?? 0).toInt(),
      );
    }).toList();
  }

  Future<SystemTemplatePreview> getSystemTemplatePreview(
    int systemTemplateId,
  ) async {
    final d = await db;

    final tRows = await d.query(
      'meal_templates',
      where: 'id = ? AND is_system = 1 AND is_active = 1',
      whereArgs: [systemTemplateId],
      limit: 1,
    );
    if (tRows.isEmpty) throw Exception('System template not found');

    final template = MealTemplate.fromMap(tRows.first);

    final iRows = await d.rawQuery(
      '''
      SELECT
        i.id as id,
        i.template_id,
        i.food_id,
        i.amount,
        i.unit,
        i.base_amount,
        i.sort_order,
        f.name as food_name,
        f.calories as calories,
        f.protein as protein,
        f.carbs as carbs,
        f.fat as fat,
        f.base_amount as food_base_amount,
        f.unit as food_unit
      FROM meal_template_items i
      JOIN foods f ON f.id = i.food_id
      WHERE i.template_id = ?
      ORDER BY i.sort_order ASC, i.id ASC
    ''',
      [systemTemplateId],
    );

    final items = <SystemTemplatePreviewItem>[];
    for (final r in iRows) {
      final name = (r['food_name'] as String?) ?? 'Unknown';
      final amount = ((r['amount'] as num?) ?? 0).toDouble();

      final unit =
          (r['unit'] as String?) ?? ((r['food_unit'] as String?) ?? 'g');
      final baseAmount =
          ((r['base_amount'] as num?) ?? (r['food_base_amount'] as num?) ?? 100)
              .toDouble();

      items.add(
        SystemTemplatePreviewItem(
          name: name,
          amount: amount,
          unit: unit,
          baseAmount: baseAmount,
          caloriesPerBase: ((r['calories'] as num?) ?? 0).toDouble(),
          proteinPerBase: ((r['protein'] as num?) ?? 0).toDouble(),
          carbsPerBase: ((r['carbs'] as num?) ?? 0).toDouble(),
          fatPerBase: ((r['fat'] as num?) ?? 0).toDouble(),
        ),
      );
    }

    return SystemTemplatePreview(template: template, items: items);
  }

  Future<int> importSystemTemplateToUser({
    required int systemTemplateId,
    required String newLabel,
    String? newName,
  }) async {
    final d = await db;

    final tRows = await d.query(
      'meal_templates',
      where: 'id = ? AND is_system = 1',
      whereArgs: [systemTemplateId],
      limit: 1,
    );
    if (tRows.isEmpty) throw Exception('System template not found');
    final sysT = MealTemplate.fromMap(tRows.first);

    final userTemplateId = await d.insert('meal_templates', {
      'name': (newName?.trim().isNotEmpty == true)
          ? newName!.trim()
          : sysT.name,
      'label': newLabel.trim().isEmpty ? sysT.label : newLabel.trim(),
      'created_at': DateTime.now().toIso8601String(),
      'is_system': 0,
      'system_key': null,
    });

    final items = await d.query(
      'meal_template_items',
      where: 'template_id = ?',
      whereArgs: [systemTemplateId],
      orderBy: 'sort_order ASC, id ASC',
    );

    var sort = 0;
    for (final r in items) {
      final systemFoodId = (r['food_id'] as num).toInt();
      final userFoodId = await importSystemFoodToUser(systemFoodId);

      await d.insert('meal_template_items', {
        'template_id': userTemplateId,
        'food_id': userFoodId,
        'amount': (r['amount'] as num).toDouble(),
        'unit': r['unit'],
        'base_amount': (r['base_amount'] as num).toDouble(),
        'sort_order': sort++,
      });
    }

    return userTemplateId;
  }

  Future<void> addTemplateToDate({
    required int templateId,
    required String date,
    String? time,
    String? labelOverride,
  }) async {
    final d = await db;

    final templateRows = await d.query(
      'meal_templates',
      where: 'id = ?',
      whereArgs: [templateId],
      limit: 1,
    );

    if (templateRows.isEmpty) {
      throw Exception('Template not found');
    }

    final template = MealTemplate.fromMap(templateRows.first);
    final joined = await getMealTemplateItemsJoined(templateId);

    if (joined.isEmpty) return;

    double calories = 0;
    double protein = 0;
    double carbs = 0;
    double fat = 0;
    double fiber = 0;
    double sugar = 0;
    double sodium = 0;
    double cholesterol = 0;
    double saturatedFat = 0;
    double transFat = 0;

    for (final row in joined) {
      final amount = ((row['amount'] as num?) ?? 0).toDouble();
      final baseAmount = ((row['base_amount'] as num?) ?? 1).toDouble();
      final safeBase = baseAmount <= 0 ? 1.0 : baseAmount;
      final factor = amount / safeBase;

      calories += (((row['calories'] as num?) ?? 0).toDouble()) * factor;
      protein += (((row['protein'] as num?) ?? 0).toDouble()) * factor;
      carbs += (((row['carbs'] as num?) ?? 0).toDouble()) * factor;
      fat += (((row['fat'] as num?) ?? 0).toDouble()) * factor;
      fiber += (((row['fiber'] as num?) ?? 0).toDouble()) * factor;
      sugar += (((row['sugar'] as num?) ?? 0).toDouble()) * factor;
      sodium += (((row['sodium'] as num?) ?? 0).toDouble()) * factor;
      cholesterol += (((row['cholesterol'] as num?) ?? 0).toDouble()) * factor;
      saturatedFat +=
          (((row['saturated_fat'] as num?) ?? 0).toDouble()) * factor;
      transFat += (((row['trans_fat'] as num?) ?? 0).toDouble()) * factor;
    }

    await insertManualLog(
      date: date,
      name: template.name,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
      sugar: sugar,
      sodium: sodium,
      cholesterol: cholesterol,
      saturatedFat: saturatedFat,
      transFat: transFat,
      time: time,
      label: (labelOverride?.trim().isNotEmpty == true)
          ? labelOverride!.trim()
          : template.label,
    );
  }

  Future<void> reseedSystemTemplates() async {
    final d = await db;

    await d.transaction((txn) async {
      await txn.delete(
        'meal_template_items',
        where:
            'template_id IN (SELECT id FROM meal_templates WHERE is_system = 1)',
      );

      await txn.delete('meal_templates', where: 'is_system = 1');

      await txn.delete('foods', where: 'is_system = 1');
    });

    await ensureSystemSeeded(d);
  }

  Future<void> reseedSystemLibrary() async {
    final d = await db;

    await d.transaction((txn) async {
      // delete template items
      await txn.delete(
        'meal_template_items',
        where:
            'template_id IN (SELECT id FROM meal_templates WHERE is_system = 1)',
      );

      // delete system templates
      await txn.delete('meal_templates', where: 'is_system = 1');

      // delete system foods
      await txn.delete('foods', where: 'is_system = 1');
    });

    // seed again
    await ensureSystemSeeded(d);
  }
  // ---------------- RETENTION ----------------

  Future<int> purgeDataOlderThanDays(int days) async {
    final d = await db;

    final cutoff = DateTime.now().subtract(Duration(days: days));
    final cutoffStr =
        '${cutoff.year.toString().padLeft(4, '0')}-${cutoff.month.toString().padLeft(2, '0')}-${cutoff.day.toString().padLeft(2, '0')}';

    final deletedLogs = await d.delete(
      'log_entries',
      where: 'date < ?',
      whereArgs: [cutoffStr],
    );
    await d.delete('day_targets', where: 'date < ?', whereArgs: [cutoffStr]);
    return deletedLogs;
  }

  // ---------------- RESET / CLOSE ----------------

  Future<void> resetDb() async {
    final d = _db;
    _db = null;
    _opening = null;
    await d?.close();

    if (kIsWeb) {
      final dbi = await db;
      await dbi.execute('DROP TABLE IF EXISTS log_entries;');
      await dbi.execute('DROP TABLE IF EXISTS foods;');
      await dbi.execute('DROP TABLE IF EXISTS day_targets;');
      await dbi.execute('DROP TABLE IF EXISTS meal_template_items;');
      await dbi.execute('DROP TABLE IF EXISTS meal_templates;');
      await _createSchema(dbi);
      await ensureSystemSeeded(dbi);
      return;
    }

    final path = await _resolveDbPath();
    await databaseFactory.deleteDatabase(path);
  }

  Future<void> close() async {
    final d = _db;
    _db = null;
    _opening = null;
    await d?.close();
  }

  // ---------------- FOOD SERVINGS ----------------

  Future<List<FoodServing>> getFoodServings(int foodId) async {
    final d = await db;
    final rows = await d.query(
      'food_servings',
      where: 'food_id = ?',
      whereArgs: [foodId],
      orderBy: 'id ASC',
    );
    return rows.map(FoodServing.fromMap).toList();
  }

  Future<int> addFoodServing({
    required int foodId,
    required String name,
    required double grams,
  }) async {
    final d = await db;
    return d.insert('food_servings', {
      'food_id': foodId,
      'name': name.trim(),
      'grams': grams,
    });
  }

  Future<void> deleteFoodServing(int id) async {
    final d = await db;
    await d.delete('food_servings', where: 'id = ?', whereArgs: [id]);
  }

  /// Seeds common serving sizes for system foods. Safe to call multiple times.
  Future<void> seedSystemServings(Database d) async {
    // Map of system_key → list of (name, amountInBaseUnit)
    const seeds = <String, List<(String, double)>>{
      'egg_whole':          [('1 Small', 0.8), ('1 Medium', 0.9), ('1 Large', 1.0), ('1 Extra Large', 1.1), ('2 Large', 2.0)],
      'olive_oil':          [('1 tsp', 0.33), ('1 tbsp', 1.0), ('2 tbsp', 2.0)],
      'butter':             [('1 tsp', 4.7), ('1 tbsp', 14.2)],
      'peanut_butter':      [('1 tbsp', 16), ('2 tbsp', 32)],
      'almonds':            [('10 almonds', 12), ('1 oz (~23)', 28)],
      'walnuts':            [('7 halves', 28)],
      'dates_medjool':      [('1 date', 1.0), ('2 dates', 2.0), ('3 dates', 3.0), ('5 dates', 5.0)],
      'oats':               [('½ cup dry', 40), ('1 cup dry', 80)],
      'milk_whole':         [('½ cup', 120), ('1 cup', 240)],
      'milk_skim':          [('½ cup', 120), ('1 cup', 240)],
      'bread_white':        [('1 slice', 30), ('2 slices', 60)],
      'bread_whole':        [('1 slice', 30), ('2 slices', 60)],
      'greek_yogurt_nonfat':[('½ cup', 122), ('1 cup', 245)],
      'greek_yogurt_full':  [('½ cup', 122), ('1 cup', 245)],
      'cheddar_cheese':     [('1 slice', 28), ('1 oz', 28)],
      'cottage_cheese':     [('½ cup', 113), ('1 cup', 226)],
      'rice_white_cooked':  [('½ cup', 93), ('1 cup', 186)],
      'rice_brown_cooked':  [('½ cup', 98), ('1 cup', 195)],
      'potato_boiled':      [('1 small', 100), ('1 medium', 150)],
    };

    final updateKeys = {'egg_whole', 'olive_oil', 'dates_medjool'};

    for (final entry in seeds.entries) {
      final key = entry.key;
      final servings = entry.value;

      // Find food by system_key
      final rows = await d.query(
        'foods',
        columns: ['id'],
        where: 'system_key = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isEmpty) continue;
      final foodId = rows.first['id'] as int;

      if (updateKeys.contains(key)) {
        await d.delete('food_servings', where: 'food_id = ?', whereArgs: [foodId]);
      } else {
        // Skip if this food already has servings
        final existing = await d.query(
          'food_servings',
          where: 'food_id = ?',
          whereArgs: [foodId],
          limit: 1,
        );
        if (existing.isNotEmpty) continue;
      }

      for (final s in servings) {
        await d.insert('food_servings', {
          'food_id': foodId,
          'name': s.$1,
          'grams': s.$2,
        });
      }

      // If this is one of our updated foods, also update user-imported copies with these servings
      if (updateKeys.contains(key)) {
        final userFoods = await d.query(
          'foods',
          columns: ['id'],
          where: 'is_system = 0 AND system_key = ?',
          whereArgs: [key],
        );
        for (final uf in userFoods) {
          final ufId = uf['id'] as int;
          await d.delete('food_servings', where: 'food_id = ?', whereArgs: [ufId]);
          for (final s in servings) {
            await d.insert('food_servings', {
              'food_id': ufId,
              'name': s.$1,
              'grams': s.$2,
            });
          }
        }
      }
    }
  }

  // ---------------- QUESTIONS & ANSWERS MODULE ----------------

  Future<List<Map<String, dynamic>>> getQuestionsWithReplies() async {
    final d = await db;
    final qRows = await d.query('questions', orderBy: 'id DESC');
    final result = <Map<String, dynamic>>[];
    for (final q in qRows) {
      final qId = q['id'] as int;
      final replies = await d.query(
        'question_replies',
        where: 'question_id = ?',
        whereArgs: [qId],
        orderBy: 'id ASC',
      );
      result.add({
        ...q,
        'replies': replies,
      });
    }
    return result;
  }

  Future<int> insertQuestion({
    required String userId,
    required String authorName,
    required bool isRandomName,
    required String question,
  }) async {
    final d = await db;
    return d.insert('questions', {
      'user_id': userId,
      'author_name': authorName.trim(),
      'is_random_name': isRandomName ? 1 : 0,
      'question': question.trim(),
      'created_at': DateTime.now().toIso8601String(),
      'status': 'open',
    });
  }

  Future<int> insertQuestionReply({
    required int questionId,
    required String replyText,
    required String adminName,
    required String targetUserId,
    required String questionPreview,
  }) async {
    final d = await db;
    final replyId = await d.insert('question_replies', {
      'question_id': questionId,
      'reply_text': replyText.trim(),
      'admin_name': adminName.trim(),
      'created_at': DateTime.now().toIso8601String(),
    });

    await d.update(
      'questions',
      {'status': 'answered'},
      where: 'id = ?',
      whereArgs: [questionId],
    );

    // Generate notification for user who asked
    final preview = questionPreview.length > 35
        ? '${questionPreview.substring(0, 35)}...'
        : questionPreview;
    await d.insert('question_notifications', {
      'user_id': targetUserId,
      'question_id': questionId,
      'message': '$adminName replied to: "$preview"',
      'is_read': 0,
      'created_at': DateTime.now().toIso8601String(),
    });

    return replyId;
  }

  Future<List<Map<String, Object?>>> getNotificationsForUser(String userId) async {
    final d = await db;
    return d.query(
      'question_notifications',
      where: 'user_id = ?',
      whereArgs: [userId],
      orderBy: 'id DESC',
    );
  }

  Future<int> getUnreadNotificationCount(String userId) async {
    final d = await db;
    final res = await d.rawQuery(
      'SELECT COUNT(*) as cnt FROM question_notifications WHERE user_id = ? AND is_read = 0',
      [userId],
    );
    return (res.first['cnt'] as num?)?.toInt() ?? 0;
  }

  Future<void> markNotificationAsRead(int notificationId) async {
    final d = await db;
    await d.update(
      'question_notifications',
      {'is_read': 1},
      where: 'id = ?',
      whereArgs: [notificationId],
    );
  }

  Future<void> markAllNotificationsAsRead(String userId) async {
    final d = await db;
    await d.update(
      'question_notifications',
      {'is_read': 1},
      where: 'user_id = ?',
      whereArgs: [userId],
    );
  }

  // ---------------- WATER TRACKING ----------------

  Future<WaterLog> getWaterLog(String date) async {
    final d = await db;
    try {
      final rows = await d.query('water_logs', where: 'date = ?', whereArgs: [date]);
      if (rows.isEmpty) {
        return WaterLog(date: date, amountMl: 0, targetMl: 2000);
      }
      return WaterLog.fromMap(rows.first);
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        final rows = await d.query('water_logs', where: 'date = ?', whereArgs: [date]);
        if (rows.isEmpty) {
          return WaterLog(date: date, amountMl: 0, targetMl: 2000);
        }
        return WaterLog.fromMap(rows.first);
      } catch (_) {
        return WaterLog(date: date, amountMl: 0, targetMl: 2000);
      }
    }
  }

  Future<void> updateWaterAmount(String date, int deltaMl) async {
    final d = await db;
    final current = await getWaterLog(date);
    final newAmount = (current.amountMl + deltaMl).clamp(0, 20000);
    await d.insert(
      'water_logs',
      {'date': date, 'amount_ml': newAmount, 'target_ml': current.targetMl},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<void> setWaterTarget(String date, int targetMl) async {
    final d = await db;
    final current = await getWaterLog(date);
    await d.insert(
      'water_logs',
      {'date': date, 'amount_ml': current.amountMl, 'target_ml': targetMl},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ---------------- WEIGHT TRACKING ----------------

  Future<List<WeightLog>> getWeightLogs({int limit = 50}) async {
    final d = await db;
    try {
      final rows = await d.query('weight_logs', orderBy: 'date DESC, id DESC', limit: limit);
      return rows.map(WeightLog.fromMap).toList();
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        final rows = await d.query('weight_logs', orderBy: 'date DESC, id DESC', limit: limit);
        return rows.map(WeightLog.fromMap).toList();
      } catch (_) {
        return const [];
      }
    }
  }

  Future<WeightLog?> getLatestWeightLog() async {
    final d = await db;
    final rows = await d.query('weight_logs', orderBy: 'date DESC, id DESC', limit: 1);
    if (rows.isEmpty) return null;
    return WeightLog.fromMap(rows.first);
  }

  Future<int> insertWeightLog({
    required String date,
    required double weight,
    String unit = 'kg',
    String? notes,
  }) async {
    final d = await db;
    return d.insert('weight_logs', {
      'date': date,
      'weight': weight,
      'unit': unit,
      'notes': notes,
      'created_at': DateTime.now().toIso8601String(),
    });
  }

  Future<int> deleteWeightLog(int id) async {
    final d = await db;
    return d.delete('weight_logs', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------- COPY YESTERDAY'S LOG ----------------

  Future<int> copyEntriesFromDate({
    required String sourceDate,
    required String targetDate,
  }) async {
    final d = await db;
    final rows = await d.query('log_entries', where: 'date = ?', whereArgs: [sourceDate]);
    int copiedCount = 0;
    for (final r in rows) {
      final map = Map<String, Object?>.from(r);
      map.remove('id');
      map['date'] = targetDate;
      await d.insert('log_entries', map);
      copiedCount++;
    }
    return copiedCount;
  }

  // ---------------- STREAKS & WEEKLY SUMMARY ----------------

  Future<int> getStreakCount() async {
    try {
      final d = await db;
      final rows = await d.rawQuery(
        'SELECT DISTINCT date FROM log_entries ORDER BY date DESC',
      );
      if (rows.isEmpty) return 0;
      final dates = rows.map((r) => r['date'] as String).toSet();
      final now = DateTime.now();
      String fmt(DateTime dt) =>
          "${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}";
      final todayStr = fmt(now);
      final yesterdayStr = fmt(now.subtract(const Duration(days: 1)));

      if (!dates.contains(todayStr) && !dates.contains(yesterdayStr)) {
        return 0;
      }

      var checkDate = dates.contains(todayStr) ? now : now.subtract(const Duration(days: 1));
      int streak = 0;

      while (true) {
        final s = fmt(checkDate);
        if (dates.contains(s)) {
          streak++;
          checkDate = checkDate.subtract(const Duration(days: 1));
        } else {
          break;
        }
      }
      return streak;
    } catch (_) {
      return 0;
    }
  }

  Future<List<Map<String, dynamic>>> getWeeklySummary(String endDateStr) async {
    final end = DateTime.tryParse(endDateStr) ?? DateTime.now();
    String fmt(DateTime dt) =>
        "${dt.year.toString().padLeft(4, '0')}-${dt.month.toString().padLeft(2, '0')}-${dt.day.toString().padLeft(2, '0')}";
    final result = <Map<String, dynamic>>[];

    for (int i = 6; i >= 0; i--) {
      final d = end.subtract(Duration(days: i));
      final dStr = fmt(d);
      final totals = await getTotalsForDate(dStr);
      final targets = await getTargetsForDate(dStr);
      result.add({
        'date': dStr,
        'calories': totals.calories.round(),
        'targetCalories': targets.calories,
        'protein': totals.protein.round(),
        'carbs': totals.carbs.round(),
        'fat': totals.fat.round(),
      });
    }
    return result;
  }

  // ---------------- INTERMITTENT FASTING ----------------

  Future<FastingSession?> getActiveFastingSession() async {
    final d = await db;
    try {
      final rows = await d.query(
        'fasting_sessions',
        where: 'end_time IS NULL AND is_completed = 0',
        orderBy: 'start_time DESC',
        limit: 1,
      );
      if (rows.isEmpty) return null;
      return FastingSession.fromMap(rows.first);
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        final rows = await d.query(
          'fasting_sessions',
          where: 'end_time IS NULL AND is_completed = 0',
          orderBy: 'start_time DESC',
          limit: 1,
        );
        if (rows.isEmpty) return null;
        return FastingSession.fromMap(rows.first);
      } catch (_) {
        return null;
      }
    }
  }

  Future<List<FastingSession>> getRecentFastingSessions({int limit = 20}) async {
    final d = await db;
    try {
      final rows = await d.query(
        'fasting_sessions',
        orderBy: 'start_time DESC',
        limit: limit,
      );
      return rows.map(FastingSession.fromMap).toList();
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        final rows = await d.query(
          'fasting_sessions',
          orderBy: 'start_time DESC',
          limit: limit,
        );
        return rows.map(FastingSession.fromMap).toList();
      } catch (_) {
        return const [];
      }
    }
  }

  Future<int> startFastingSession({
    required String protocol,
    required double targetHours,
    String? notes,
  }) async {
    final d = await db;
    final active = await getActiveFastingSession();
    if (active?.id != null) {
      await endFastingSession(active!.id!, isCompleted: false);
    }
    return d.insert('fasting_sessions', {
      'protocol': protocol,
      'target_hours': targetHours,
      'start_time': DateTime.now().toIso8601String(),
      'end_time': null,
      'is_completed': 0,
      'notes': notes,
    });
  }

  Future<void> endFastingSession(int id, {bool isCompleted = true}) async {
    final d = await db;
    await d.update(
      'fasting_sessions',
      {
        'end_time': DateTime.now().toIso8601String(),
        'is_completed': isCompleted ? 1 : 0,
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> cancelFastingSession(int id) async {
    final d = await db;
    await d.delete('fasting_sessions', where: 'id = ?', whereArgs: [id]);
  }

  // ---------------- EXERCISE & ACTIVITY LOGGING ----------------

  Future<List<ExerciseLog>> getExerciseLogsForDate(String date) async {
    final d = await db;
    try {
      final rows = await d.query(
        'exercise_logs',
        where: 'date = ?',
        whereArgs: [date],
        orderBy: 'id ASC',
      );
      return rows.map(ExerciseLog.fromMap).toList();
    } catch (_) {
      try {
        await _ensureAllTablesAndColumns(d);
        final rows = await d.query(
          'exercise_logs',
          where: 'date = ?',
          whereArgs: [date],
          orderBy: 'id ASC',
        );
        return rows.map(ExerciseLog.fromMap).toList();
      } catch (_) {
        return const [];
      }
    }
  }

  Future<double> getTotalExerciseCaloriesForDate(String date) async {
    try {
      final logs = await getExerciseLogsForDate(date);
      double sum = 0.0;
      for (final l in logs) {
        sum += l.caloriesBurned;
      }
      return sum;
    } catch (_) {
      return 0.0;
    }
  }

  Future<int> getTotalStepsForDate(String date) async {
    try {
      final logs = await getExerciseLogsForDate(date);
      int sum = 0;
      for (final l in logs) {
        sum += l.steps;
      }
      return sum;
    } catch (_) {
      return 0;
    }
  }

  Future<int> insertExerciseLog(ExerciseLog log) async {
    final d = await db;
    return d.insert('exercise_logs', log.toMap());
  }

  Future<int> updateExerciseLog(ExerciseLog log) async {
    final d = await db;
    if (log.id == null) return -1;
    return d.update('exercise_logs', log.toMap(), where: 'id = ?', whereArgs: [log.id]);
  }

  Future<void> deleteExerciseLog(int id) async {
    final d = await db;
    await d.delete('exercise_logs', where: 'id = ?', whereArgs: [id]);
  }
}

