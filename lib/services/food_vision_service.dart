import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:google_mlkit_image_labeling/google_mlkit_image_labeling.dart';

/// Dominant color bucket of the food subject inside the scanner reticle.
enum FoodColorHint {
  unknown,
  red,
  orange,
  yellow,
  green,
  bluePurple,
}

/// Structured result from food vision analysis
class FoodVisionResult {
  final bool isFood;
  final String? detectedFoodName;
  final String? nonFoodCategory;
  final double confidence;
  final List<String> allLabels;
  final String message;
  final String? suggestedQuery;
  final bool isBroadCategory;
  final String? detectedCategory;
  final List<String> suggestedMatches;

  const FoodVisionResult({
    required this.isFood,
    this.detectedFoodName,
    this.nonFoodCategory,
    required this.confidence,
    required this.allLabels,
    required this.message,
    this.suggestedQuery,
    this.isBroadCategory = false,
    this.detectedCategory,
    this.suggestedMatches = const [],
  });

  /// Factory for when no food is detected (e.g. carpet, floor, electronics, person)
  factory FoodVisionResult.nonFood({
    required String detectedEntity,
    required double confidence,
    required List<String> labels,
  }) {
    return FoodVisionResult(
      isFood: false,
      nonFoodCategory: detectedEntity,
      confidence: confidence,
      allLabels: labels,
      message: 'No food detected in photo. Detected: $detectedEntity. Please point the camera at a meal, snack, or beverage.',
    );
  }

  /// Factory for when food is recognized
  factory FoodVisionResult.food({
    required String foodName,
    required double confidence,
    required List<String> labels,
    String? query,
    bool isBroadCategory = false,
    String? detectedCategory,
    List<String> suggestedMatches = const [],
  }) {
    return FoodVisionResult(
      isFood: true,
      detectedFoodName: foodName,
      confidence: confidence,
      allLabels: labels,
      message: isBroadCategory && detectedCategory != null
          ? 'Detected $detectedCategory: $foodName'
          : 'Food recognized: $foodName',
      suggestedQuery: query ?? foodName,
      isBroadCategory: isBroadCategory,
      detectedCategory: detectedCategory,
      suggestedMatches: suggestedMatches,
    );
  }

  /// Factory for ambiguous or unidentifiable photo
  factory FoodVisionResult.unclear({List<String> labels = const []}) {
    return FoodVisionResult(
      isFood: false,
      nonFoodCategory: 'Unknown Object',
      confidence: 0.0,
      allLabels: labels,
      message: 'Could not clearly recognize food in this image. Please retake the photo with better lighting or enter the meal name manually.',
    );
  }
}

class _SpecificFoodMapping {
  final String displayName;
  final String query;

  const _SpecificFoodMapping(this.displayName, [String? query])
      : query = query ?? displayName;
}

class FoodVisionService {
  FoodVisionService._();
  static final FoodVisionService instance = FoodVisionService._();

  // Strict non-food entity keywords detected by vision labelers
  static const Set<String> _kStrictNonFoodKeywords = {
    'carpet', 'rug', 'floor', 'flooring', 'tile', 'wood', 'hardwood',
    'laminate flooring', 'textile', 'mat', 'linoleum', 'ceiling', 'wall',
    'furniture', 'table', 'desk', 'chair', 'couch', 'sofa', 'bed',
    'room', 'interior design', 'door', 'window', 'curtain', 'shelf',
    'person', 'human', 'face', 'hair', 'hand', 'arm', 'clothing', 't-shirt',
    'shirt', 'pants', 'trousers', 'shoe', 'footwear', 'sneakers', 'glasses',
    'electronics', 'gadget', 'computer', 'laptop', 'mobile phone', 'phone',
    'screen', 'display', 'keyboard', 'mouse', 'television', 'audio',
    'dog', 'cat', 'animal', 'carnivore', 'mammal', 'pet',
    'car', 'vehicle', 'automotive', 'wheel', 'tire', 'road',
    'paper', 'book', 'pen', 'pencil', 'box', 'cardboard', 'plastic bag',
    'concrete', 'asphalt', 'brick', 'metal', 'iron', 'steel',
    'sky', 'cloud', 'building', 'selfie',
  };

  // Botanical / outdoor keywords that frequently co-occur with fresh produce
  // (e.g. a carrot with leafy tops or fresh herbs). Only reject as non-food
  // when no food or produce label is present.
  static const Set<String> _kBotanicalKeywords = {
    'plant', 'houseplant', 'flower', 'flora', 'tree', 'grass',
    'twig', 'branch', 'petal', 'leaf',
  };

  // Specific food keywords mapped to friendly presentation names & nutrition queries.
  // Matched longest-term-first using whole-word boundaries so "pineapple" never
  // matches "apple" and "hot dog" never matches "dog".
  static const Map<String, _SpecificFoodMapping> _kSpecificFoodNames = {
    'caesar salad': _SpecificFoodMapping('Chicken Caesar Salad', 'chicken salad'),
    'cheeseburger': _SpecificFoodMapping('Cheeseburger', 'cheeseburger'),
    'french fries': _SpecificFoodMapping('Crispy French Fries', 'french fries'),
    'scrambled eggs': _SpecificFoodMapping('Scrambled Eggs & Toast', 'scrambled eggs and toast'),
    'sweet potato': _SpecificFoodMapping('Sweet Potato', '100g sweet potato'),
    'carrot cake': _SpecificFoodMapping('Carrot Cake', 'carrot cake'),
    'orange juice': _SpecificFoodMapping('Fresh Orange Juice', 'orange juice'),
    'peanut butter': _SpecificFoodMapping('Peanut Butter', 'peanut butter'),
    'bell pepper': _SpecificFoodMapping('Bell Pepper', '100g bell pepper'),
    'ice cream': _SpecificFoodMapping('Ice Cream Scoop', 'ice cream'),
    'fried rice': _SpecificFoodMapping('Egg Fried Rice', 'fried rice and egg'),
    'hot dog': _SpecificFoodMapping('Hot Dog', 'hot dog'),
    'hotdog': _SpecificFoodMapping('Hot Dog', 'hot dog'),
    'cheesecake': _SpecificFoodMapping('Cheesecake', 'cheesecake'),
    'eggplant': _SpecificFoodMapping('Eggplant', '100g eggplant'),
    'pineapple': _SpecificFoodMapping('Fresh Pineapple', '100g pineapple'),
    'watermelon': _SpecificFoodMapping('Fresh Watermelon', '100g watermelon'),
    'strawberry': _SpecificFoodMapping('Fresh Strawberries', '100g strawberry'),
    'blueberry': _SpecificFoodMapping('Fresh Blueberries', '100g blueberry'),
    'pomegranate': _SpecificFoodMapping('Fresh Pomegranate', '100g pomegranate'),
    'cauliflower': _SpecificFoodMapping('Steamed Cauliflower', '100g cauliflower'),
    'spaghetti': _SpecificFoodMapping('Spaghetti Bolognese', 'pasta and beef'),
    'hamburger': _SpecificFoodMapping('Beef Burger', 'burger'),
    'croissant': _SpecificFoodMapping('Butter Croissant', 'croissant'),
    'cappuccino': _SpecificFoodMapping('Cappuccino', 'cappuccino'),
    'cucumber': _SpecificFoodMapping('Fresh Cucumber', '100g cucumber'),
    'broccoli': _SpecificFoodMapping('Steamed Broccoli', '100g broccoli'),
    'mushroom': _SpecificFoodMapping('Fresh Mushrooms', '100g mushroom'),
    'zucchini': _SpecificFoodMapping('Fresh Zucchini', '100g zucchini'),
    'sandwich': _SpecificFoodMapping('Deli Sandwich', 'sandwich'),
    'omelette': _SpecificFoodMapping('Cheese & Herb Omelette', 'omelette'),
    'smoothie': _SpecificFoodMapping('Fruit Smoothie', 'smoothie'),
    'chocolate': _SpecificFoodMapping('Dark Chocolate', 'chocolate'),
    'couscous': _SpecificFoodMapping('Couscous', '100g couscous'),
    'pasteles': _SpecificFoodMapping('Pasteles', 'pasteles'),
    'espresso': _SpecificFoodMapping('Espresso', 'espresso'),
    'porridge': _SpecificFoodMapping('Warm Porridge', 'oatmeal'),
    'baguette': _SpecificFoodMapping('French Baguette', 'baguette'),
    'avocado': _SpecificFoodMapping('Fresh Avocado', '100g avocado'),
    'oatmeal': _SpecificFoodMapping('Oatmeal & Fruit Bowl', 'oatmeal'),
    'pancake': _SpecificFoodMapping('Pancakes with Syrup', 'pancake'),
    'lasagna': _SpecificFoodMapping('Beef Lasagna', 'lasagna'),
    'burrito': _SpecificFoodMapping('Burrito', 'burrito'),
    'chicken': _SpecificFoodMapping('Grilled Chicken Breast', '150g chicken'),
    'poultry': _SpecificFoodMapping('Roasted Chicken', '150g chicken'),
    'seafood': _SpecificFoodMapping('Seafood Dish', '150g fish'),
    'spinach': _SpecificFoodMapping('Fresh Spinach', '100g spinach'),
    'lettuce': _SpecificFoodMapping('Crisp Lettuce', '100g lettuce'),
    'cabbage': _SpecificFoodMapping('Fresh Cabbage', '100g cabbage'),
    'carrot': _SpecificFoodMapping('Fresh Carrot', '100g carrot'),
    'tomato': _SpecificFoodMapping('Fresh Tomatoes', '100g tomato'),
    'potato': _SpecificFoodMapping('Baked Potato', 'potato'),
    'banana': _SpecificFoodMapping('Fresh Banana', 'banana'),
    'orange': _SpecificFoodMapping('Fresh Orange', 'orange'),
    'cereal': _SpecificFoodMapping('Breakfast Cereal with Milk', 'cereal and milk'),
    'waffle': _SpecificFoodMapping('Belgian Waffle', 'waffle'),
    'pastry': _SpecificFoodMapping('Fresh Pastry', 'pastry'),
    'gelato': _SpecificFoodMapping('Gelato', 'gelato'),
    'coffee': _SpecificFoodMapping('Brewed Coffee', 'coffee'),
    'yogurt': _SpecificFoodMapping('Greek Yogurt', 'yogurt'),
    'cheese': _SpecificFoodMapping('Artisan Cheese', 'cheese'),
    'cookie': _SpecificFoodMapping('Chocolate Chip Cookie', 'cookie'),
    'shrimp': _SpecificFoodMapping('Steamed Shrimp', '100g shrimp'),
    'salmon': _SpecificFoodMapping('Baked Salmon & Greens', '150g salmon'),
    'burger': _SpecificFoodMapping('Beef Cheeseburger', 'burger'),
    'noodle': _SpecificFoodMapping('Noodle Bowl', 'noodles'),
    'noodles': _SpecificFoodMapping('Noodle Bowl', 'noodles'),
    'muffin': _SpecificFoodMapping('Muffin', 'muffin'),
    'donut': _SpecificFoodMapping('Donut', 'donut'),
    'bagel': _SpecificFoodMapping('Bagel', 'bagel'),
    'onion': _SpecificFoodMapping('Fresh Onion', '100g onion'),
    'garlic': _SpecificFoodMapping('Garlic', '100g onion'),
    'mango': _SpecificFoodMapping('Fresh Mango', '100g mango'),
    'lemon': _SpecificFoodMapping('Fresh Lemon', '100g lemon'),
    'grape': _SpecificFoodMapping('Fresh Grapes', '100g grapes'),
    'peach': _SpecificFoodMapping('Fresh Peach', '100g peach'),
    'apple': _SpecificFoodMapping('Fresh Whole Apple', 'apple'),
    'berry': _SpecificFoodMapping('Mixed Berries', '100g berries'),
    'berries': _SpecificFoodMapping('Mixed Berries', '100g berries'),
    'pizza': _SpecificFoodMapping('Pizza Slice', 'pizza'),
    'salad': _SpecificFoodMapping('Mixed Garden Salad', 'salad'),
    'fries': _SpecificFoodMapping('French Fries', 'fries'),
    'pasta': _SpecificFoodMapping('Italian Pasta', 'pasta'),
    'ramen': _SpecificFoodMapping('Ramen Soup', 'ramen'),
    'sushi': _SpecificFoodMapping('Assorted Sushi', 'sushi'),
    'steak': _SpecificFoodMapping('Grilled Beef Steak', '150g steak'),
    'bento': _SpecificFoodMapping('Bento Meal Box', 'bento'),
    'curry': _SpecificFoodMapping('Chicken Curry with Rice', 'curry and rice'),
    'bread': _SpecificFoodMapping('Whole Grain Bread', 'bread'),
    'toast': _SpecificFoodMapping('Toasted Bread', 'toast'),
    'latte': _SpecificFoodMapping('Caffè Latte', 'latte'),
    'juice': _SpecificFoodMapping('Fresh Fruit Juice', 'juice'),
    'bacon': _SpecificFoodMapping('Crispy Bacon', '2 bacon'),
    'sausage': _SpecificFoodMapping('Sausage', 'sausage'),
    'taco': _SpecificFoodMapping('Tacos', 'taco'),
    'wrap': _SpecificFoodMapping('Wrap', 'wrap'),
    'beef': _SpecificFoodMapping('Roast Beef', '150g beef'),
    'fish': _SpecificFoodMapping('Grilled Fish Fillet', '150g fish'),
    'soup': _SpecificFoodMapping('Warm Vegetable Soup', 'soup'),
    'stew': _SpecificFoodMapping('Hearty Beef Stew', 'stew'),
    'rice': _SpecificFoodMapping('Steamed Rice', 'rice'),
    'tofu': _SpecificFoodMapping('Tofu', '100g tofu'),
    'corn': _SpecificFoodMapping('Sweet Corn', '100g corn'),
    'pear': _SpecificFoodMapping('Fresh Pear', '100g pear'),
    'kiwi': _SpecificFoodMapping('Fresh Kiwi', '100g kiwi'),
    'cake': _SpecificFoodMapping('Slice of Cake', 'cake'),
    'cola': _SpecificFoodMapping('Cola Soda', 'cola'),
    'wine': _SpecificFoodMapping('Wine', 'wine'),
    'milk': _SpecificFoodMapping('Milk', 'milk'),
    'egg': _SpecificFoodMapping('Scrambled Eggs', '2 eggs'),
    'pho': _SpecificFoodMapping('Pho Noodle Soup', 'pho'),
    'pie': _SpecificFoodMapping('Slice of Pie', 'pie'),
    'tea': _SpecificFoodMapping('Green Tea', 'tea'),
    'dessert': _SpecificFoodMapping('Sweet Dessert', 'cake'),
  };

  static final List<String> _kSortedSpecificKeys = _kSpecificFoodNames.keys.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  static final List<String> _kSortedStrictNonFoodKeys = _kStrictNonFoodKeywords.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  static final List<String> _kSortedBotanicalKeys = _kBotanicalKeywords.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  // General food category keywords
  static const Set<String> _kGeneralFoodCategories = {
    'food', 'dish', 'cuisine', 'meal', 'produce', 'vegetable', 'fruit',
    'tableware', 'serveware', 'plate', 'platter', 'bowl', 'finger food',
    'fast food', 'junk food', 'comfort food', 'baked goods', 'dairy',
    'meat', 'beverage', 'drink', 'snack', 'breakfast', 'lunch', 'dinner',
    'supper', 'recipe', 'ingredient', 'eating', 'cup', 'alcohol',
  };

  static final List<String> _kSortedGeneralKeys = _kGeneralFoodCategories.toList()
    ..sort((a, b) => b.length.compareTo(a.length));

  /// Analyzes an image file using on-device ML Kit image labeling.
  /// If [labelsOverride] is provided (useful for tests), it bypasses ML Kit channel invocation.
  Future<FoodVisionResult> analyzeImageFile(
    File imageFile, {
    List<ImageLabel>? labelsOverride,
    FoodColorHint? colorHintOverride,
  }) async {
    if (!imageFile.existsSync() && labelsOverride == null) {
      return FoodVisionResult.unclear();
    }

    List<ImageLabel> labels = [];

    if (labelsOverride != null) {
      labels = labelsOverride;
    } else {
      ImageLabeler? labeler;
      try {
        labeler = ImageLabeler(
          options: ImageLabelerOptions(confidenceThreshold: 0.35),
        );
        final inputImage = InputImage.fromFilePath(imageFile.path);
        labels = await labeler.processImage(inputImage);
      } catch (e) {
        debugPrint('ML Kit image labeling error: $e');
        // Graceful fallback if ML Kit is unavailable
        return FoodVisionResult.unclear();
      } finally {
        await labeler?.close();
      }
    }

    FoodColorHint colorHint = colorHintOverride ?? FoodColorHint.unknown;
    if (colorHintOverride == null && imageFile.existsSync()) {
      final preliminary = classifyLabels(labels);
      if (preliminary.isFood && preliminary.isBroadCategory) {
        colorHint = await _detectColorHint(imageFile);
      }
    }

    return classifyLabels(labels, colorHint: colorHint);
  }

  static bool _matchesKeyword(String text, String keyword) {
    if (text == keyword) return true;
    final pattern = RegExp('(?:^|[^a-z])${RegExp.escape(keyword)}(?:\$|[^a-z])');
    return pattern.hasMatch(text);
  }

  static String? _findBestKeyword(String cleanLabel, List<String> sortedKeys) {
    for (final key in sortedKeys) {
      if (_matchesKeyword(cleanLabel, key)) {
        return key;
      }
    }
    return null;
  }

  /// Classifies detected image labels into Food vs Non-Food with specific naming.
  FoodVisionResult classifyLabels(
    List<ImageLabel> labels, {
    FoodColorHint colorHint = FoodColorHint.unknown,
  }) {
    if (labels.isEmpty) {
      return FoodVisionResult.unclear();
    }

    final allTextLabels = labels.map((l) => l.label).toList();

    ImageLabel? strongestStrictNonFood;
    ImageLabel? strongestBotanicalNonFood;
    ImageLabel? bestSpecificFood;
    _SpecificFoodMapping? matchedSpecific;
    ImageLabel? bestGeneralFood;
    String? bestGeneralKey;

    for (final label in labels) {
      final clean = label.label.trim().toLowerCase();

      // Check specific food first so compound food names ("hot dog", "eggplant",
      // "pineapple") are never misclassified as non-food ("dog", "plant").
      final specificKey = _findBestKeyword(clean, _kSortedSpecificKeys);
      if (specificKey != null) {
        if (bestSpecificFood == null || label.confidence > bestSpecificFood.confidence) {
          bestSpecificFood = label;
          matchedSpecific = _kSpecificFoodNames[specificKey];
        }
        continue;
      }

      final generalKey = _findBestKeyword(clean, _kSortedGeneralKeys);
      if (generalKey != null) {
        if (bestGeneralFood == null || label.confidence > bestGeneralFood.confidence) {
          bestGeneralFood = label;
          bestGeneralKey = generalKey;
        }
        continue;
      }

      final strictNonFood = _findBestKeyword(clean, _kSortedStrictNonFoodKeys);
      if (strictNonFood != null) {
        if (strongestStrictNonFood == null ||
            label.confidence > strongestStrictNonFood.confidence) {
          strongestStrictNonFood = label;
        }
        continue;
      }

      final botanical = _findBestKeyword(clean, _kSortedBotanicalKeys);
      if (botanical != null) {
        if (strongestBotanicalNonFood == null ||
            label.confidence > strongestBotanicalNonFood.confidence) {
          strongestBotanicalNonFood = label;
        }
      }
    }

    // 1. If strict non-food is detected and NO food labels exist:
    if (strongestStrictNonFood != null &&
        bestSpecificFood == null &&
        bestGeneralFood == null) {
      return FoodVisionResult.nonFood(
        detectedEntity: _formatEntityName(strongestStrictNonFood.label),
        confidence: strongestStrictNonFood.confidence,
        labels: allTextLabels,
      );
    }

    // 2. If strict non-food confidence is significantly higher than any weak general hint:
    if (strongestStrictNonFood != null &&
        bestSpecificFood == null &&
        strongestStrictNonFood.confidence > 0.70 &&
        (bestGeneralFood == null || bestGeneralFood.confidence < 0.50)) {
      return FoodVisionResult.nonFood(
        detectedEntity: _formatEntityName(strongestStrictNonFood.label),
        confidence: strongestStrictNonFood.confidence,
        labels: allTextLabels,
      );
    }

    // 3. Avoid letting a weak noisy specific label (e.g. 0.38 Hot dog) override
    // a much stronger produce/category label (e.g. 0.88 Vegetable).
    final weakSpecificOverriddenByGeneral = bestSpecificFood != null &&
        bestGeneralFood != null &&
        bestSpecificFood.confidence < 0.55 &&
        (bestGeneralFood.confidence - bestSpecificFood.confidence) >= 0.20;

    if (bestSpecificFood != null &&
        matchedSpecific != null &&
        !weakSpecificOverriddenByGeneral) {
      return FoodVisionResult.food(
        foodName: matchedSpecific.displayName,
        confidence: bestSpecificFood.confidence,
        labels: allTextLabels,
        query: matchedSpecific.query,
      );
    }

    // 4. Broad produce / dish / beverage category detected (e.g. ML Kit default
    // model outputs "Vegetable", "Fruit", "Food", "Dish", "Cuisine").
    if (bestGeneralFood != null && bestGeneralFood.confidence >= 0.38) {
      return _buildBroadCategoryResult(
        labels: labels,
        allTextLabels: allTextLabels,
        bestGeneralFood: bestGeneralFood,
        bestGeneralKey: bestGeneralKey ?? 'food',
        colorHint: colorHint,
      );
    }

    // 5. Botanical labels ("Plant", "Flora", "Twig") only count as non-food
    // when no produce or food signal was found.
    final fallbackNonFood = strongestStrictNonFood ?? strongestBotanicalNonFood;
    if (fallbackNonFood != null) {
      return FoodVisionResult.nonFood(
        detectedEntity: _formatEntityName(fallbackNonFood.label),
        confidence: fallbackNonFood.confidence,
        labels: allTextLabels,
      );
    }

    // 6. Otherwise unclear
    return FoodVisionResult.unclear(labels: allTextLabels);
  }

  FoodVisionResult _buildBroadCategoryResult({
    required List<ImageLabel> labels,
    required List<String> allTextLabels,
    required ImageLabel bestGeneralFood,
    required String bestGeneralKey,
    required FoodColorHint colorHint,
  }) {
    final lowerLabels = labels.map((l) => l.label.trim().toLowerCase()).toList();
    final hasVegetable = lowerLabels.any((l) => _matchesKeyword(l, 'vegetable'));
    final hasFruit = lowerLabels.any((l) => _matchesKeyword(l, 'fruit'));
    final hasDrink = lowerLabels.any(
      (l) => _matchesKeyword(l, 'beverage') ||
          _matchesKeyword(l, 'drink') ||
          _matchesKeyword(l, 'cup') ||
          _matchesKeyword(l, 'alcohol'),
    );

    if (hasVegetable &&
        (bestGeneralKey == 'vegetable' ||
            bestGeneralKey == 'produce' ||
            bestGeneralKey == 'food' ||
            bestGeneralKey == 'ingredient')) {
      return _vegetableResultForColor(
        confidence: bestGeneralFood.confidence,
        allTextLabels: allTextLabels,
        colorHint: colorHint,
      );
    }

    if (hasFruit &&
        (bestGeneralKey == 'fruit' ||
            bestGeneralKey == 'produce' ||
            bestGeneralKey == 'food' ||
            bestGeneralKey == 'ingredient')) {
      return _fruitResultForColor(
        confidence: bestGeneralFood.confidence,
        allTextLabels: allTextLabels,
        colorHint: colorHint,
      );
    }

    if (bestGeneralKey == 'produce') {
      if (colorHint == FoodColorHint.orange) {
        return _vegetableResultForColor(
          confidence: bestGeneralFood.confidence,
          allTextLabels: allTextLabels,
          colorHint: colorHint,
        );
      }
      return FoodVisionResult.food(
        foodName: 'Fresh Produce',
        confidence: bestGeneralFood.confidence,
        labels: allTextLabels,
        query: '100g mixed vegetables',
        isBroadCategory: true,
        detectedCategory: 'Produce',
        suggestedMatches: const [
          'Carrot',
          'Apple',
          'Banana',
          'Tomato',
          'Broccoli',
          'Cucumber',
          'Orange',
        ],
      );
    }

    if (hasDrink &&
        (bestGeneralKey == 'beverage' ||
            bestGeneralKey == 'drink' ||
            bestGeneralKey == 'cup' ||
            bestGeneralKey == 'alcohol')) {
      return FoodVisionResult.food(
        foodName: 'Beverage / Drink',
        confidence: bestGeneralFood.confidence,
        labels: allTextLabels,
        query: 'coffee',
        isBroadCategory: true,
        detectedCategory: 'Drink',
        suggestedMatches: const [
          'Coffee',
          'Green Tea',
          'Milk',
          'Orange Juice',
          'Smoothie',
          'Cola',
        ],
      );
    }

    return FoodVisionResult.food(
      foodName: 'Prepared Meal / Dish',
      confidence: bestGeneralFood.confidence,
      labels: allTextLabels,
      query: 'chicken, rice and broccoli',
      isBroadCategory: true,
      detectedCategory: 'Meal',
      suggestedMatches: const [
        'Chicken & Rice',
        'Carrot',
        'Mixed Garden Salad',
        'Pasta',
        'Cheeseburger',
        'Pizza',
        'Scrambled Eggs',
      ],
    );
  }

  FoodVisionResult _vegetableResultForColor({
    required double confidence,
    required List<String> allTextLabels,
    required FoodColorHint colorHint,
  }) {
    switch (colorHint) {
      case FoodColorHint.orange:
        return FoodVisionResult.food(
          foodName: 'Carrot',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g carrot',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Carrot',
            'Sweet Potato',
            'Bell Pepper',
            'Tomato',
            'Broccoli',
            'Cucumber',
            'Potato',
          ],
        );
      case FoodColorHint.green:
        return FoodVisionResult.food(
          foodName: 'Broccoli',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g broccoli',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Broccoli',
            'Cucumber',
            'Spinach',
            'Avocado',
            'Lettuce',
            'Carrot',
            'Tomato',
          ],
        );
      case FoodColorHint.red:
        return FoodVisionResult.food(
          foodName: 'Tomato',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g tomato',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Tomato',
            'Bell Pepper',
            'Carrot',
            'Potato',
            'Broccoli',
            'Cucumber',
          ],
        );
      case FoodColorHint.yellow:
        return FoodVisionResult.food(
          foodName: 'Sweet Corn',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g corn',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Corn',
            'Potato',
            'Bell Pepper',
            'Carrot',
            'Broccoli',
          ],
        );
      case FoodColorHint.bluePurple:
        return FoodVisionResult.food(
          foodName: 'Eggplant',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g eggplant',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Eggplant',
            'Onion',
            'Cabbage',
            'Carrot',
            'Broccoli',
          ],
        );
      case FoodColorHint.unknown:
        return FoodVisionResult.food(
          foodName: 'Fresh Vegetable',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g mixed vegetables',
          isBroadCategory: true,
          detectedCategory: 'Vegetable',
          suggestedMatches: const [
            'Carrot',
            'Broccoli',
            'Tomato',
            'Cucumber',
            'Potato',
            'Sweet Potato',
            'Spinach',
            'Onion',
          ],
        );
    }
  }

  FoodVisionResult _fruitResultForColor({
    required double confidence,
    required List<String> allTextLabels,
    required FoodColorHint colorHint,
  }) {
    switch (colorHint) {
      case FoodColorHint.orange:
        return FoodVisionResult.food(
          foodName: 'Orange',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g orange',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Orange',
            'Mango',
            'Apple',
            'Banana',
            'Strawberry',
            'Pineapple',
          ],
        );
      case FoodColorHint.yellow:
        return FoodVisionResult.food(
          foodName: 'Banana',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g banana',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Banana',
            'Pineapple',
            'Lemon',
            'Mango',
            'Apple',
            'Orange',
          ],
        );
      case FoodColorHint.red:
        return FoodVisionResult.food(
          foodName: 'Apple',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g apple',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Apple',
            'Strawberry',
            'Watermelon',
            'Orange',
            'Tomato',
          ],
        );
      case FoodColorHint.green:
        return FoodVisionResult.food(
          foodName: 'Avocado',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g avocado',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Avocado',
            'Apple',
            'Kiwi',
            'Pear',
            'Banana',
          ],
        );
      case FoodColorHint.bluePurple:
        return FoodVisionResult.food(
          foodName: 'Blueberry',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g blueberry',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Blueberry',
            'Grapes',
            'Apple',
            'Strawberry',
            'Banana',
          ],
        );
      case FoodColorHint.unknown:
        return FoodVisionResult.food(
          foodName: 'Fresh Fruit',
          confidence: confidence,
          labels: allTextLabels,
          query: '100g fruit',
          isBroadCategory: true,
          detectedCategory: 'Fruit',
          suggestedMatches: const [
            'Apple',
            'Banana',
            'Orange',
            'Strawberry',
            'Blueberry',
            'Mango',
            'Watermelon',
            'Avocado',
          ],
        );
    }
  }

  /// Samples the center reticle area of [imageFile] to infer the subject's dominant
  /// color family when ML Kit returns only a broad category (Vegetable / Fruit).
  Future<FoodColorHint> _detectColorHint(File imageFile) async {
    ui.Codec? codec;
    ui.Image? image;
    try {
      final bytes = await imageFile.readAsBytes();
      codec = await ui
          .instantiateImageCodec(bytes, targetWidth: 64, targetHeight: 64)
          .timeout(const Duration(seconds: 2));
      final frame = await codec.getNextFrame().timeout(const Duration(seconds: 2));
      image = frame.image;
      final data = await image
          .toByteData(format: ui.ImageByteFormat.rawRgba)
          .timeout(const Duration(seconds: 2));
      if (data == null) return FoodColorHint.unknown;

      return classifyRgbaCenterColor(
        data.buffer.asUint8List(),
        image.width,
        image.height,
      );
    } catch (_) {
      return FoodColorHint.unknown;
    } finally {
      image?.dispose();
      codec?.dispose();
    }
  }

  /// Pure-Dart center-crop RGBA color classifier (exposed for unit testing).
  @visibleForTesting
  static FoodColorHint classifyRgbaCenterColor(
    Uint8List rgba,
    int width,
    int height,
  ) {
    if (width <= 0 || height <= 0 || rgba.length < width * height * 4) {
      return FoodColorHint.unknown;
    }

    final startX = (width * 0.25).floor();
    final endX = (width * 0.75).ceil();
    final startY = (height * 0.25).floor();
    final endY = (height * 0.75).ceil();

    final counts = <FoodColorHint, int>{
      FoodColorHint.red: 0,
      FoodColorHint.orange: 0,
      FoodColorHint.yellow: 0,
      FoodColorHint.green: 0,
      FoodColorHint.bluePurple: 0,
    };

    var sampled = 0;
    var colorful = 0;

    for (var y = startY; y < endY; y++) {
      for (var x = startX; x < endX; x++) {
        sampled++;
        final offset = (y * width + x) * 4;
        final r = rgba[offset] / 255.0;
        final g = rgba[offset + 1] / 255.0;
        final b = rgba[offset + 2] / 255.0;

        final maxC = r > g ? (r > b ? r : b) : (g > b ? g : b);
        final minC = r < g ? (r < b ? r : b) : (g < b ? g : b);
        final delta = maxC - minC;
        if (maxC < 0.18 || delta < 0.12) continue;

        final saturation = delta / maxC;
        if (saturation < 0.28) continue;

        double hue;
        if (maxC == r) {
          hue = 60.0 * (((g - b) / delta) % 6.0);
        } else if (maxC == g) {
          hue = 60.0 * (((b - r) / delta) + 2.0);
        } else {
          hue = 60.0 * (((r - g) / delta) + 4.0);
        }
        if (hue < 0) hue += 360.0;

        colorful++;
        if (hue < 12 || hue >= 340) {
          counts[FoodColorHint.red] = counts[FoodColorHint.red]! + 1;
        } else if (hue < 42) {
          counts[FoodColorHint.orange] = counts[FoodColorHint.orange]! + 1;
        } else if (hue < 72) {
          counts[FoodColorHint.yellow] = counts[FoodColorHint.yellow]! + 1;
        } else if (hue < 168) {
          counts[FoodColorHint.green] = counts[FoodColorHint.green]! + 1;
        } else if (hue >= 200 && hue < 320) {
          counts[FoodColorHint.bluePurple] = counts[FoodColorHint.bluePurple]! + 1;
        }
      }
    }

    if (sampled == 0 || colorful < 12 || (colorful / sampled) < 0.10) {
      return FoodColorHint.unknown;
    }

    FoodColorHint? winner;
    var bestCount = 0;
    for (final entry in counts.entries) {
      if (entry.value > bestCount) {
        bestCount = entry.value;
        winner = entry.key;
      }
    }

    if (winner == null || bestCount < colorful * 0.35) {
      return FoodColorHint.unknown;
    }
    return winner;
  }

  String _formatEntityName(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('carpet') || lower.contains('rug')) {
      return 'Floor Carpet / Rug';
    }
    if (lower.contains('floor')) {
      return 'Floor / Flooring';
    }
    if (lower.contains('furniture') || lower.contains('chair') || lower.contains('table')) {
      return 'Furniture';
    }
    if (lower.contains('electronic') ||
        lower.contains('computer') ||
        lower.contains('laptop') ||
        lower.contains('phone') ||
        lower.contains('screen')) {
      return 'Electronics / Screen';
    }
    if (lower.contains('person') || lower.contains('face') || lower.contains('human')) {
      return 'Person / Face';
    }
    return raw;
  }
}
