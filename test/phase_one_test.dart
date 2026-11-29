import 'dart:io';
import 'package:calorie_fit/data/db.dart';
import 'package:calorie_fit/data/models.dart';
import 'package:calorie_fit/screens/analytics_screen.dart';
import 'package:calorie_fit/screens/onboarding_wizard_screen.dart';
import 'package:calorie_fit/services/ai_nutrition_estimator.dart';
import 'package:calorie_fit/services/backup_sync_service.dart';
import 'package:calorie_fit/services/barcode_service.dart';
import 'package:calorie_fit/settings/target_settings.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite_common/sqflite.dart' as common;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  testWidgets('Analytics has a direct action that opens the weight tracker', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final directory = await tester.runAsync(() async {
      sqfliteFfiInit();
      common.databaseFactory = databaseFactoryFfi;
      final directory = await Directory.systemTemp.createTemp(
        'caloriefit-weight-',
      );
      await databaseFactoryFfi.setDatabasesPath(directory.path);
      await AppDb.instance.db;
      return directory;
    });
    await tester.pumpWidget(const MaterialApp(home: AnalyticsScreen()));
    await tester.tap(find.byTooltip('Log weight'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.text('Weight tracker'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.runAsync(() async {
      await AppDb.instance.resetDb();
      await directory?.delete(recursive: true);
    });
  });

  test(
    'product lookup accepts retail code lengths and rejects arbitrary URLs',
    () {
      expect(BarcodeService.isProductCode('3017620422003'), isTrue);
      expect(BarcodeService.isProductCode('01234565'), isTrue);
      expect(BarcodeService.isProductCode('3017620422003?private=1'), isFalse);
      expect(BarcodeService.isProductCode('123'), isFalse);
    },
  );
  test('weight history converts mixed units without changing saved data', () {
    const prior = WeightLog(
      date: '2026-11-28',
      weight: 154,
      unit: 'lbs',
      createdAt: '',
    );
    expect(prior.inUnit('kg'), closeTo(69.85, 0.02));
    expect(prior.inUnit('lb'), 154);
    expect(prior.toMap()['unit'], 'lbs');
  });

  test(
    'estimator recognizes gram weights and avoids overlapping matches',
    () async {
      final estimate = await AiNutritionEstimator.instance.estimateMeal(
        '150g grilled chicken, 100 g white rice and 1 tbsp olive oil',
      );
      expect(estimate.items.map((item) => item.name), [
        'CHICKEN',
        'RICE',
        'OLIVE OIL',
      ]);
      expect(estimate.items.map((item) => item.estimatedGrams), [150, 100, 14]);
      expect(estimate.totalCalories, closeTo(497.5, 0.1));
      expect(
        (await AiNutritionEstimator.instance.estimateMeal(
          'steak',
        )).items.single.name,
        'STEAK',
      );
      expect(
        (await AiNutritionEstimator.instance.estimateMeal('xyzzy')).items,
        isEmpty,
      );
    },
  );

  test('cloud backup rejects plaintext before opening the database', () async {
    await expectLater(
      BackupSyncService.instance.syncWithCloud(
        endpointUrl: 'http://localhost/backup',
        apiKey: 'test-only',
      ),
      throwsFormatException,
    );
  });

  testWidgets(
    'onboarding can start logging without changing existing targets',
    (tester) async {
      SharedPreferences.setMockInitialValues({'targets_calories': 2150});
      var finished = false;
      await tester.pumpWidget(
        MaterialApp(
          home: OnboardingWizardScreen(onFinished: () => finished = true),
        ),
      );
      await tester.tap(find.text('Start logging'));
      await tester.pumpAndSettle();
      expect(finished, isTrue);
      expect(await OnboardingWizardScreen.isCompleted(), isTrue);
      expect(await TargetSettings.getCalories(), 2150);
    },
  );
}
