import 'dart:convert';
import 'dart:io';

import 'package:calorie_fit/data/db.dart';
import 'package:calorie_fit/data/models.dart';
import 'package:calorie_fit/services/barcode_service.dart';
import 'package:calorie_fit/services/food_search.dart';
import 'package:calorie_fit/services/food_vision_service.dart';
import 'package:calorie_fit/services/nutrition_label_parser.dart';
import 'package:calorie_fit/services/visual_memory_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common/sqflite.dart' as common;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('NutritionLabelParser', () {
    test('parses US Nutrition Facts label per serving and normalizes to 100g', () {
      const sample = '''
Nutrition Facts
Serving size 1 bar (45 g)
Calories 210
Total Fat 7g
Saturated Fat 2g
Sodium 180mg
Total Carbohydrate 24g
Dietary Fiber 5g
Total Sugars 6g
Protein 18g
''';
      final parsed = NutritionLabelParser.parse(sample);
      expect(parsed.isUsable, isTrue);
      expect(parsed.isPer100g, isFalse);
      expect(parsed.servingGrams, 45);
      expect(parsed.calories, 210);
      expect(parsed.fat, 7);
      expect(parsed.carbs, 24);
      expect(parsed.fiber, 5);
      expect(parsed.sugar, 6);
      expect(parsed.protein, 18);
      expect(parsed.sodiumMg, 180);

      final per100 = parsed.normalizedPer100g();
      expect(per100.isPer100g, isTrue);
      expect(per100.calories, closeTo(466.7, 0.5));
      expect(per100.protein, closeTo(40.0, 0.1));
    });

    test('parses EU/FR label with kJ fallback, comma decimals, and salt', () {
      const sample = '''
Valeurs nutritionnelles pour 100 g
Energie 1560 kJ
Matières grasses 6,5 g
dont acides gras saturés 1,2 g
Glucides 64,0 g
Fibres 9,5 g
Protéines 13,2 g
Sel 0,25 g
''';
      final parsed = NutritionLabelParser.parse(sample);
      expect(parsed.isPer100g, isTrue);
      expect(parsed.calories, closeTo(1560 / 4.184, 1.0));
      expect(parsed.fat, closeTo(6.5, 0.01));
      expect(parsed.carbs, closeTo(64.0, 0.01));
      expect(parsed.fiber, closeTo(9.5, 0.01));
      expect(parsed.protein, closeTo(13.2, 0.01));
      expect(parsed.sodiumMg, closeTo(100.0, 0.5));
    });
  });

  group('FoodVisionService extra dish labels & embedding', () {
    test('returns CLIP extra dish label and embedding when produce is not top', () async {
      const channel = MethodChannel('com.caloriefit.app/produce');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      final emb = List<double>.filled(512, 0.0);
      emb[0] = 1.0;

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'predictDetailed') {
          return {
            'topIsProduce': false,
            'topScore': 0.78,
            'choices': const [],
            'topExtraLabel': 'Pizza',
            'topExtraKind': 'food',
            'embedding': emb,
          };
        }
        return null;
      });

      final result =
          await FoodVisionService.instance.analyzeImageFile(File('pubspec.yaml'));
      expect(result.isFood, isTrue);
      expect(result.isBroadCategory, isFalse);
      expect(result.detectedFoodName, 'Pizza');
      expect(result.embedding, hasLength(512));
      expect(result.embedding!.first, closeTo(1.0, 1e-6));
    });
  });

  group('Visual memory, offline caches, drafts & photo cleanup', () {
    late Directory testDb;

    setUpAll(() async {
      sqfliteFfiInit();
      common.databaseFactory = databaseFactoryFfi;
      testDb = await Directory.systemTemp.createTemp('caloriefit-phase2-');
      await databaseFactoryFfi.setDatabasesPath(testDb.path);
    });

    tearDownAll(() async => testDb.delete(recursive: true));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppDb.instance.resetDb();
    });

    tearDown(() => AppDb.instance.resetDb());

    test('VisualMemoryService encodes, stores, matches, bumps hits, and clears', () async {
      final embA = List<double>.generate(16, (i) => i == 0 ? 1.0 : 0.0);
      final embNear = List<double>.generate(
        16,
        (i) => i == 0 ? 0.98 : (i == 1 ? 0.19 : 0.0),
      );
      final embFar = List<double>.generate(16, (i) => i == 5 ? 1.0 : 0.0);

      await VisualMemoryService.instance.rememberMeal(
        embedding: embA,
        foodName: 'Morning Oatmeal Bowl',
        calories100: 110,
        protein100: 5,
        carbs100: 18,
        fat100: 2.5,
        fiber100: 3,
        defaultGrams: 280,
      );

      final matches = await VisualMemoryService.instance.findMatches(embNear);
      expect(matches, hasLength(1));
      expect(matches.first.foodName, 'Morning Oatmeal Bowl');
      expect(matches.first.similarity, greaterThan(0.95));

      final miss = await VisualMemoryService.instance.findMatches(embFar);
      expect(miss, isEmpty);

      // Re-logging very similar meal bumps hits instead of duplicating
      await VisualMemoryService.instance.rememberMeal(
        embedding: embA,
        foodName: 'Morning Oatmeal Bowl',
        calories100: 110,
        protein100: 5,
        carbs100: 18,
        fat100: 2.5,
        fiber100: 3,
        defaultGrams: 300,
      );
      final updated = await VisualMemoryService.instance.findMatches(embA);
      expect(updated, hasLength(1));
      expect(updated.first.hits, 2);
      expect(updated.first.defaultGrams, 300);

      await VisualMemoryService.instance.clearAll();
      expect(await VisualMemoryService.instance.findMatches(embA), isEmpty);
    });

    test('barcode_cache serves cached OpenFoodFacts product offline', () async {
      final payload = jsonEncode({
        'status': 1,
        'product': {
          'product_name': 'Cached Granola',
          'brands': 'TestBrand',
          'serving_size': '40 g',
          'nutriments': {
            'energy-kcal_100g': 420,
            'proteins_100g': 10,
            'carbohydrates_100g': 65,
            'fat_100g': 13,
          },
        },
      });
      await AppDb.instance.putCachedBarcode('3017620422003', payload);
      final product = await BarcodeService.fetchProduct('3017620422003');
      expect(product, isNotNull);
      expect(product!.name, 'Cached Granola');
      expect(product.brand, 'TestBrand');
      expect(product.parsedServingGrams, 40);
    });

    test('usda_cache serves cached search results offline', () async {
      const sample = [
        FoodSearchResult(
          name: 'Cached Chicken Breast',
          calories: 165,
          protein: 31,
          carbs: 0,
          fat: 3.6,
        ),
      ];
      await AppDb.instance.putCachedUsdaQuery(
        'chicken breast',
        jsonEncode(sample.map((r) => r.toJson()).toList()),
      );
      final results = await searchFoodsOnline('Chicken   Breast');
      expect(results, hasLength(1));
      expect(results.first.name, 'Cached Chicken Breast');
      expect(results.first.calories, 165);
    });

    test('photo drafts and deleteLog clean up orphaned meal_photos files', () async {
      final photosDir = Directory(p.join(testDb.path, 'meal_photos'));
      await photosDir.create(recursive: true);
      final draftFile = File(p.join(photosDir.path, 'draft_1.jpg'));
      await draftFile.writeAsBytes([1, 2, 3]);

      final draftId = await AppDb.instance.insertPhotoDraft(
        date: '2026-12-25',
        mealLabel: 'Dinner',
        imagePath: draftFile.path,
        note: 'Restaurant plate',
      );
      expect(await AppDb.instance.getPhotoDrafts(), hasLength(1));

      // Attach same file to a log entry; deleting draft must KEEP the file
      final foodId = await AppDb.instance.insertFood(
        const Food(
          name: 'Steak Dinner',
          calories: 250,
          protein: 26,
          carbs: 5,
          fat: 14,
        ),
      );
      final logId = await AppDb.instance.insertLog(
        LogEntry(
          date: '2026-12-25',
          foodId: foodId,
          grams: 200,
          label: 'Dinner',
          foodName: 'Steak Dinner',
          calories100: 250,
          protein100: 26,
          carbs100: 5,
          fat100: 14,
          imagePath: draftFile.path,
        ),
      );

      await AppDb.instance.deletePhotoDraft(draftId);
      expect(await AppDb.instance.getPhotoDrafts(), isEmpty);
      expect(await draftFile.exists(), isTrue);

      // Now deleting the last referencing log MUST clean up the file
      await AppDb.instance.deleteLog(logId);
      expect(await draftFile.exists(), isFalse);
    });
  });
}
