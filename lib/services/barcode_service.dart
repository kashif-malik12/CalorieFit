import 'dart:convert';
import 'package:http/http.dart' as http;
import '../data/db.dart';
import '../data/models.dart';

class OpenFoodProduct {
  final String barcode;
  final String name;
  final String brand;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final double fiber;
  final double sugar;
  final double sodium;
  final String servingSize;
  final String? imageUrl;

  const OpenFoodProduct({
    required this.barcode,
    required this.name,
    this.brand = '',
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.fiber = 0,
    this.sugar = 0,
    this.sodium = 0,
    this.servingSize = '100g',
    this.imageUrl,
  });

  double get calories100 => calories;
  double get protein100 => protein;
  double get carbs100 => carbs;
  double get fat100 => fat;

  /// Extracts a plausible gram/ml weight from an OpenFoodFacts `serving_size` string
  /// (e.g. `"30g"`, `"240 ml"`, `"1 bar (45 g)"`). Returns null if unparseable.
  double? get parsedServingGrams {
    final match = RegExp(
      r'(\d+(?:[.,]\d+)?)\s*(g|gr|grams?|ml)\b',
      caseSensitive: false,
    ).firstMatch(servingSize);
    if (match == null) return null;
    final value = double.tryParse(match.group(1)!.replaceAll(',', '.'));
    if (value == null || !value.isFinite || value <= 0 || value > 5000) {
      return null;
    }
    return value;
  }

  Food toFood() {
    final title = brand.isNotEmpty ? '$name ($brand)' : name;
    return Food(
      name: title,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
      sugar: sugar,
      sodium: sodium,
      unit: 'g',
      baseAmount: 100,
      isSystem: false,
    );
  }
}

typedef BarcodeProduct = OpenFoodProduct;

class BarcodeService {
  BarcodeService._();
  static final BarcodeService instance = BarcodeService._();

  Future<OpenFoodProduct?> lookupBarcode(
    String barcode, {
    Duration timeout = const Duration(seconds: 8),
  }) =>
      fetchProduct(barcode, timeout: timeout);

  static bool isProductCode(String code) =>
      RegExp(r'^(?:[0-9]{8}|[0-9]{12,14})$').hasMatch(code.trim());

  static const _kCacheTtlMs = 30 * 24 * 60 * 60 * 1000; // 30 days

  static OpenFoodProduct? _parseProductPayload(
    String barcode,
    Map<String, dynamic> data,
  ) {
    final status = data['status'] as int? ?? 0;
    if (status != 1) return null;

    final product = data['product'] as Map<String, dynamic>? ?? {};
    final nutriments = product['nutriments'] as Map<String, dynamic>? ?? {};

    final name = (product['product_name'] as String?)?.trim() ??
        (product['generic_name'] as String?)?.trim() ??
        'Unknown Product';
    final brand = (product['brands'] as String?)?.trim() ?? '';
    final servingSize = (product['serving_size'] as String?)?.trim() ?? '100g';
    final imageUrl = product['image_front_small_url'] as String?;

    double numVal(dynamic v) {
      if (v is num) return v.toDouble();
      if (v is String) return double.tryParse(v) ?? 0.0;
      return 0.0;
    }

    final calories = numVal(nutriments['energy-kcal_100g'] ??
        nutriments['energy-kcal'] ??
        nutriments['energy-kcal_serving']);
    final protein = numVal(nutriments['proteins_100g'] ?? nutriments['proteins']);
    final carbs =
        numVal(nutriments['carbohydrates_100g'] ?? nutriments['carbohydrates']);
    final fat = numVal(nutriments['fat_100g'] ?? nutriments['fat']);
    final fiber = numVal(nutriments['fiber_100g'] ?? nutriments['fiber']);
    final sugar = numVal(nutriments['sugars_100g'] ?? nutriments['sugars']);
    double sodium = numVal(nutriments['sodium_100g'] ?? nutriments['sodium']);
    if (sodium == 0 && nutriments['salt_100g'] != null) {
      sodium = numVal(nutriments['salt_100g']) * 400; // 1g salt ≈ 400mg sodium
    }

    return OpenFoodProduct(
      barcode: barcode,
      name: name,
      brand: brand,
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
      sugar: sugar,
      sodium: sodium,
      servingSize: servingSize,
      imageUrl: imageUrl,
    );
  }

  static Future<OpenFoodProduct?> fetchProduct(
    String barcode, {
    Duration timeout = const Duration(seconds: 8),
    bool useCache = true,
  }) async {
    final cleanBarcode = barcode.trim();
    if (!isProductCode(cleanBarcode)) return null;

    OpenFoodProduct? staleCached;
    if (useCache) {
      try {
        final cached = await AppDb.instance.getCachedBarcode(cleanBarcode);
        if (cached != null) {
          final jsonStr = cached['payload_json'] as String?;
          final fetchedAt = ((cached['fetched_at_ms'] as num?) ?? 0).toInt();
          if (jsonStr != null && jsonStr.isNotEmpty) {
            final parsed = _parseProductPayload(
              cleanBarcode,
              jsonDecode(jsonStr) as Map<String, dynamic>,
            );
            if (parsed != null) {
              final age = DateTime.now().millisecondsSinceEpoch - fetchedAt;
              if (age < _kCacheTtlMs) return parsed;
              staleCached = parsed;
            }
          }
        }
      } catch (_) {
        // Ignore cache errors (e.g. unit tests without DB).
      }
    }

    final url = Uri.parse(
      'https://world.openfoodfacts.org/api/v2/product/$cleanBarcode.json',
    );

    try {
      final response = await http.get(
        url,
        headers: {'User-Agent': 'CalorieFit - Flutter App - Version 1.10'},
      ).timeout(timeout);

      if (response.statusCode != 200) return staleCached;

      final data = jsonDecode(response.body) as Map<String, dynamic>;
      final parsed = _parseProductPayload(cleanBarcode, data);
      if (parsed != null && useCache) {
        try {
          await AppDb.instance.putCachedBarcode(cleanBarcode, response.body);
        } catch (_) {}
      }
      return parsed ?? staleCached;
    } catch (_) {
      return staleCached;
    }
  }
}
