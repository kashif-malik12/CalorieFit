import 'dart:io';

import 'package:calorie_fit/data/db.dart';
import 'package:calorie_fit/data/models.dart';
import 'package:calorie_fit/services/ai_nutrition_estimator.dart';
import 'package:calorie_fit/services/barcode_service.dart';
import 'package:calorie_fit/services/food_vision_service.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common/sqflite.dart' as common;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('AiNutritionEstimator unit & food upgrades', () {
    test('parses ml, liters, cups, tbsp, and tsp accurately', () async {
      final estimator = AiNutritionEstimator.instance;

      final milk = await estimator.estimateMeal('250ml milk');
      expect(milk.items.single.name, 'MILK');
      expect(milk.items.single.estimatedGrams, closeTo(250, 0.1));
      expect(milk.totalCalories, closeTo(125, 1.0));

      final soda = await estimator.estimateMeal('330 ml cola');
      expect(soda.items.single.name, 'COLA');
      expect(soda.items.single.estimatedGrams, closeTo(330, 0.1));

      final riceTbsp = await estimator.estimateMeal('1 tbsp rice');
      expect(riceTbsp.items.single.name, 'RICE');
      expect(riceTbsp.items.single.estimatedGrams, closeTo(15, 0.1));

      final cupRice = await estimator.estimateMeal('1 cup rice');
      expect(cupRice.items.single.name, 'RICE');
      expect(cupRice.items.single.estimatedGrams, closeTo(150, 0.1));

      final oilTsp = await estimator.estimateMeal('2 tsp olive oil');
      expect(oilTsp.items.single.name, 'OLIVE OIL');
      expect(oilTsp.items.single.estimatedGrams, closeTo(9.33, 0.2));
    });

    test('supports expanded everyday condiments and dishes', () async {
      final estimator = AiNutritionEstimator.instance;

      final hummus = await estimator.estimateMeal('60g hummus with 1 pita');
      expect(hummus.items.map((i) => i.name), containsAll(['HUMMUS', 'PITA']));
      expect(hummus.totalCalories, closeTo(305, 5));

      final shawarma = await estimator.estimateMeal('shawarma');
      expect(shawarma.items.single.name, 'SHAWARMA');
      expect(shawarma.totalProtein, greaterThan(20));

      final bar = await estimator.estimateMeal('1 protein bar');
      expect(bar.items.single.name, 'PROTEIN BAR');
      expect(bar.totalProtein, closeTo(20, 0.1));
    });

    test('preserves exact fiber and source across portion edits', () {
      const item = AiMealItem(
        name: 'Rolled Oats',
        estimatedGrams: 100,
        calories: 375,
        protein: 13,
        carbs: 68,
        fat: 6.5,
        fiber: 10,
      );
      final half = item.withGrams(50);
      expect(half.fiber, closeTo(5, 0.01));
      expect(half.calories, closeTo(187.5, 0.01));
      // Invalid target grams safely returns original item
      expect(item.withGrams(0).estimatedGrams, 100);

      final meal = AiEstimatedMeal.fromItems(
        'Rolled Oats',
        [half],
        source: 'OpenFoodFacts barcode',
      );
      expect(meal.totalFiber, closeTo(5, 0.01));
      expect(meal.source, 'OpenFoodFacts barcode');
    });
  });

  group('Barcode serving size parsing', () {
    test('extracts gram or ml weights from serving_size', () {
      const gProduct = OpenFoodProduct(
        barcode: '12345678',
        name: 'Oats',
        calories: 375,
        protein: 13,
        carbs: 68,
        fat: 6.5,
        servingSize: '1 bowl (45 g)',
      );
      expect(gProduct.parsedServingGrams, 45);

      const mlProduct = OpenFoodProduct(
        barcode: '12345678',
        name: 'Milk',
        calories: 50,
        protein: 3.4,
        carbs: 4.8,
        fat: 1.5,
        servingSize: '250ml',
      );
      expect(mlProduct.parsedServingGrams, 250);

      const unparseable = OpenFoodProduct(
        barcode: '12345678',
        name: 'Crackers',
        calories: 400,
        protein: 8,
        carbs: 70,
        fat: 10,
        servingSize: '2 crackers',
      );
      expect(unparseable.parsedServingGrams, isNull);
    });
  });

  group('FoodVisionService predictDetailed contract', () {
    test('reads candidate scores and top confidence from predictDetailed', () async {
      const channel = MethodChannel('com.caloriefit.app/produce');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() {
        messenger.setMockMethodCallHandler(channel, null);
        debugDefaultTargetPlatformOverride = null;
      });

      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'predictDetailed') {
          return {
            'topIsProduce': true,
            'topScore': 0.74,
            'choices': [
              {'label': 'Apple', 'score': 0.74},
              {'label': 'Pear', 'score': 0.61},
              {'label': 'Peach', 'score': 0.44},
            ],
          };
        }
        return null;
      });

      final result =
          await FoodVisionService.instance.analyzeImageFile(File('pubspec.yaml'));
      expect(result.isFood, isTrue);
      expect(result.isBroadCategory, isTrue);
      expect(result.suggestedMatches, ['Apple', 'Pear', 'Peach']);
      expect(result.candidateScores['Apple'], closeTo(0.74, 0.001));
      expect(result.confidence, closeTo(0.74, 0.001));
    });
  });

  group('AppDb.findMatchingFood deduplication', () {
    late Directory testDb;

    setUpAll(() async {
      sqfliteFfiInit();
      common.databaseFactory = databaseFactoryFfi;
      testDb = await Directory.systemTemp.createTemp('caloriefit-scanner-');
      await databaseFactoryFfi.setDatabasesPath(testDb.path);
    });

    tearDownAll(() async => testDb.delete(recursive: true));

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      await AppDb.instance.resetDb();
    });

    tearDown(() => AppDb.instance.resetDb());

    test('reuses identical food entry and skips mismatched macros', () async {
      const original = Food(
        name: 'Fresh Apple',
        calories: 52,
        protein: 0.3,
        carbs: 14,
        fat: 0.2,
        unit: 'g',
        baseAmount: 100,
      );
      final insertedId = await AppDb.instance.insertFood(original);

      const sameDiffCase = Food(
        name: 'fresh apple',
        calories: 52.2,
        protein: 0.3,
        carbs: 14.1,
        fat: 0.2,
        unit: 'g',
        baseAmount: 100,
      );
      final match = await AppDb.instance.findMatchingFood(sameDiffCase);
      expect(match, isNotNull);
      expect(match!.id, insertedId);

      const differentMacros = Food(
        name: 'Fresh Apple',
        calories: 95,
        protein: 0.5,
        carbs: 25,
        fat: 0.3,
        unit: 'g',
        baseAmount: 100,
      );
      final noMatch = await AppDb.instance.findMatchingFood(differentMacros);
      expect(noMatch, isNull);
    });
  });
}
