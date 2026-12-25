class AiMealItem {
  final String name;
  final double estimatedGrams;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final double fiber;

  const AiMealItem({
    required this.name,
    required this.estimatedGrams,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.fiber = 0.0,
  });

  AiMealItem withGrams(double grams) {
    if (estimatedGrams <= 0 || !grams.isFinite || grams <= 0) {
      return this;
    }
    final scale = grams / estimatedGrams;
    return AiMealItem(
      name: name,
      estimatedGrams: grams,
      calories: calories * scale,
      protein: protein * scale,
      carbs: carbs * scale,
      fat: fat * scale,
      fiber: fiber * scale,
    );
  }
}

class AiEstimatedMeal {
  final String query;
  final double totalCalories;
  final double totalProtein;
  final double totalCarbs;
  final double totalFat;
  final double totalFiber;
  final List<AiMealItem> items;
  final String confidence; // 'High', 'Medium', 'Estimated', 'No match'
  final String advice;
  final String source; // e.g. 'Local estimate', 'Your food library', 'USDA FoodData Central', 'OpenFoodFacts barcode'

  const AiEstimatedMeal({
    required this.query,
    required this.totalCalories,
    required this.totalProtein,
    required this.totalCarbs,
    required this.totalFat,
    this.totalFiber = 0.0,
    required this.items,
    this.confidence = 'High',
    this.advice = '',
    this.source = 'Local estimate',
  });

  factory AiEstimatedMeal.fromItems(
    String query,
    List<AiMealItem> items, {
    String? confidence,
    String? advice,
    String source = 'Local estimate',
  }) {
    final carbs = items.fold(0.0, (sum, item) => sum + item.carbs);
    final explicitFiber = items.fold(0.0, (sum, item) => sum + item.fiber);
    final totalFiber = explicitFiber > 0
        ? explicitFiber
        : (carbs * 0.1).clamp(0.0, 15.0);
    return AiEstimatedMeal(
      query: query,
      totalCalories: items.fold(0.0, (sum, item) => sum + item.calories),
      totalProtein: items.fold(0.0, (sum, item) => sum + item.protein),
      totalCarbs: carbs,
      totalFat: items.fold(0.0, (sum, item) => sum + item.fat),
      totalFiber: totalFiber,
      items: List.unmodifiable(items),
      confidence: confidence ?? (items.isEmpty ? 'No match' : 'Estimated'),
      advice: advice ??
          (items.isEmpty
              ? 'No ingredients matched locally. Try searching USDA or adding items manually.'
              : 'Estimated from local ingredient averages. Add any oil, sauce, or sides and adjust grams before saving.'),
      source: source,
    );
  }
}

class AiNutritionEstimator {
  AiNutritionEstimator._();
  static final AiNutritionEstimator instance = AiNutritionEstimator._();

  // Common ingredient heuristic database for offline natural language parsing
  static final Map<String, Map<String, double>> _ingredientBank = {
    'egg': {'cal_per_unit': 72, 'p': 6.3, 'c': 0.4, 'f': 4.8, 'wt': 50},
    'toast': {'cal_per_unit': 75, 'p': 3.0, 'c': 13.0, 'f': 1.0, 'wt': 30},
    'bread': {'cal_per_unit': 80, 'p': 3.2, 'c': 14.0, 'f': 1.1, 'wt': 35},
    'chicken': {'cal_per_unit': 165, 'p': 31.0, 'c': 0.0, 'f': 3.6, 'wt': 100},
    'rice': {'cal_per_unit': 130, 'p': 2.7, 'c': 28.0, 'f': 0.3, 'wt': 100},
    'oats': {'cal_per_unit': 150, 'p': 5.0, 'c': 27.0, 'f': 3.0, 'wt': 40},
    'oatmeal': {'cal_per_unit': 150, 'p': 5.0, 'c': 27.0, 'f': 3.0, 'wt': 40},
    'banana': {'cal_per_unit': 105, 'p': 1.3, 'c': 27.0, 'f': 0.3, 'wt': 118},
    'apple': {'cal_per_unit': 95, 'p': 0.5, 'c': 25.0, 'f': 0.3, 'wt': 182},
    'avocado': {'cal_per_unit': 160, 'p': 2.0, 'c': 8.5, 'f': 14.7, 'wt': 100},
    'milk': {'cal_per_unit': 120, 'p': 8.0, 'c': 12.0, 'f': 5.0, 'wt': 240},
    'butter': {'cal_per_unit': 100, 'p': 0.1, 'c': 0.1, 'f': 11.5, 'wt': 14},
    'olive oil': {'cal_per_unit': 120, 'p': 0.0, 'c': 0.0, 'f': 14.0, 'wt': 14},
    'oil': {'cal_per_unit': 120, 'p': 0.0, 'c': 0.0, 'f': 14.0, 'wt': 14},
    'beef': {'cal_per_unit': 250, 'p': 26.0, 'c': 0.0, 'f': 17.0, 'wt': 100},
    'steak': {'cal_per_unit': 270, 'p': 28.0, 'c': 0.0, 'f': 18.0, 'wt': 100},
    'fish': {'cal_per_unit': 140, 'p': 22.0, 'c': 0.0, 'f': 5.0, 'wt': 100},
    'salmon': {'cal_per_unit': 208, 'p': 20.0, 'c': 0.0, 'f': 13.0, 'wt': 100},
    'broccoli': {'cal_per_unit': 35, 'p': 2.8, 'c': 7.0, 'f': 0.4, 'wt': 100},
    'potato': {'cal_per_unit': 130, 'p': 3.0, 'c': 30.0, 'f': 0.2, 'wt': 150},
    'salad': {'cal_per_unit': 45, 'p': 1.5, 'c': 8.0, 'f': 0.5, 'wt': 100},
    'pasta': {'cal_per_unit': 200, 'p': 7.0, 'c': 42.0, 'f': 1.0, 'wt': 150},
    'pizza': {'cal_per_unit': 285, 'p': 12.0, 'c': 36.0, 'f': 10.0, 'wt': 107},
    'burger': {'cal_per_unit': 350, 'p': 17.0, 'c': 32.0, 'f': 18.0, 'wt': 150},
    'coffee': {'cal_per_unit': 5, 'p': 0.3, 'c': 0.0, 'f': 0.0, 'wt': 200},
    'tea': {'cal_per_unit': 2, 'p': 0.0, 'c': 0.4, 'f': 0.0, 'wt': 200},
    'yogurt': {'cal_per_unit': 100, 'p': 10.0, 'c': 6.0, 'f': 4.0, 'wt': 150},
    'cheese': {'cal_per_unit': 110, 'p': 7.0, 'c': 1.0, 'f': 9.0, 'wt': 30},
    'almonds': {'cal_per_unit': 160, 'p': 6.0, 'c': 6.0, 'f': 14.0, 'wt': 28},
    'nuts': {'cal_per_unit': 170, 'p': 5.0, 'c': 6.0, 'f': 15.0, 'wt': 28},
    'cheeseburger': {
      'cal_per_unit': 450,
      'p': 25.0,
      'c': 35.0,
      'f': 24.0,
      'wt': 180,
    },
    'sandwich': {
      'cal_per_unit': 320,
      'p': 16.0,
      'c': 35.0,
      'f': 12.0,
      'wt': 160,
    },
    'wrap': {'cal_per_unit': 340, 'p': 18.0, 'c': 38.0, 'f': 12.0, 'wt': 180},
    'taco': {'cal_per_unit': 210, 'p': 11.0, 'c': 18.0, 'f': 10.0, 'wt': 100},
    'burrito': {
      'cal_per_unit': 520,
      'p': 22.0,
      'c': 62.0,
      'f': 20.0,
      'wt': 250,
    },
    'pork': {'cal_per_unit': 240, 'p': 26.0, 'c': 0.0, 'f': 14.0, 'wt': 100},
    'turkey': {'cal_per_unit': 135, 'p': 30.0, 'c': 0.0, 'f': 1.0, 'wt': 100},
    'tuna': {'cal_per_unit': 130, 'p': 28.0, 'c': 0.0, 'f': 1.0, 'wt': 100},
    'shrimp': {'cal_per_unit': 99, 'p': 24.0, 'c': 0.2, 'f': 0.3, 'wt': 100},
    'sushi': {'cal_per_unit': 45, 'p': 2.0, 'c': 8.0, 'f': 0.5, 'wt': 35},
    'noodles': {'cal_per_unit': 190, 'p': 5.0, 'c': 40.0, 'f': 1.0, 'wt': 140},
    'ramen': {'cal_per_unit': 430, 'p': 12.0, 'c': 55.0, 'f': 18.0, 'wt': 350},
    'lasagna': {
      'cal_per_unit': 380,
      'p': 20.0,
      'c': 35.0,
      'f': 18.0,
      'wt': 220,
    },
    'french fries': {
      'cal_per_unit': 312,
      'p': 3.4,
      'c': 41.0,
      'f': 15.0,
      'wt': 100,
    },
    'fries': {'cal_per_unit': 312, 'p': 3.4, 'c': 41.0, 'f': 15.0, 'wt': 100},
    'soup': {'cal_per_unit': 120, 'p': 5.0, 'c': 16.0, 'f': 4.0, 'wt': 240},
    'omelette': {
      'cal_per_unit': 210,
      'p': 14.0,
      'c': 2.0,
      'f': 16.0,
      'wt': 120,
    },
    'bacon': {'cal_per_unit': 43, 'p': 3.0, 'c': 0.1, 'f': 3.3, 'wt': 8},
    'sausage': {'cal_per_unit': 170, 'p': 9.0, 'c': 1.0, 'f': 15.0, 'wt': 50},
    'pancake': {'cal_per_unit': 175, 'p': 4.0, 'c': 28.0, 'f': 5.0, 'wt': 77},
    'waffle': {'cal_per_unit': 218, 'p': 5.9, 'c': 25.0, 'f': 10.6, 'wt': 75},
    'cereal': {'cal_per_unit': 150, 'p': 3.0, 'c': 32.0, 'f': 1.5, 'wt': 40},
    'smoothie': {'cal_per_unit': 210, 'p': 6.0, 'c': 42.0, 'f': 2.0, 'wt': 300},
    // Approximate raw edible portions per 100 g.
    'plum': {'cal_per_unit': 46, 'p': 0.7, 'c': 11.4, 'f': 0.3, 'wt': 100},
    'nectarine': {'cal_per_unit': 44, 'p': 1.1, 'c': 10.6, 'f': 0.3, 'wt': 100},
    'mandarin': {'cal_per_unit': 53, 'p': 0.8, 'c': 13.3, 'f': 0.3, 'wt': 100},
    'papaya': {'cal_per_unit': 43, 'p': 0.5, 'c': 10.8, 'f': 0.3, 'wt': 100},
    'melon': {'cal_per_unit': 34, 'p': 0.8, 'c': 8.2, 'f': 0.2, 'wt': 100},
    'lime': {'cal_per_unit': 30, 'p': 0.7, 'c': 10.5, 'f': 0.2, 'wt': 100},
    'grapefruit': {'cal_per_unit': 42, 'p': 0.8, 'c': 10.7, 'f': 0.1, 'wt': 100},
    'raspberry': {'cal_per_unit': 52, 'p': 1.2, 'c': 11.9, 'f': 0.7, 'wt': 100},
    'cherry': {'cal_per_unit': 63, 'p': 1.1, 'c': 16, 'f': 0.2, 'wt': 100},
    'coconut': {'cal_per_unit': 354, 'p': 3.3, 'c': 15.2, 'f': 33.5, 'wt': 100},
    'passion fruit': {'cal_per_unit': 97, 'p': 2.2, 'c': 23.4, 'f': 0.7, 'wt': 100},
    'fig': {'cal_per_unit': 74, 'p': 0.8, 'c': 19.2, 'f': 0.3, 'wt': 100},
    'dragon fruit': {'cal_per_unit': 57, 'p': 0.4, 'c': 15.2, 'f': 0.1, 'wt': 100},
    'garlic': {'cal_per_unit': 149, 'p': 6.4, 'c': 33.1, 'f': 0.5, 'wt': 100},
    'asparagus': {'cal_per_unit': 20, 'p': 2.2, 'c': 3.9, 'f': 0.1, 'wt': 100},
    'radish': {'cal_per_unit': 16, 'p': 0.7, 'c': 3.4, 'f': 0.1, 'wt': 100},
    'green beans': {'cal_per_unit': 31, 'p': 1.8, 'c': 7, 'f': 0.2, 'wt': 100},
    'pumpkin': {'cal_per_unit': 26, 'p': 1, 'c': 6.5, 'f': 0.1, 'wt': 100},
    'peas': {'cal_per_unit': 81, 'p': 5.4, 'c': 14.5, 'f': 0.4, 'wt': 100},
    'beetroot': {'cal_per_unit': 43, 'p': 1.6, 'c': 9.6, 'f': 0.2, 'wt': 100},
    'leek': {'cal_per_unit': 61, 'p': 1.5, 'c': 14.2, 'f': 0.3, 'wt': 100},
    'ginger': {'cal_per_unit': 80, 'p': 1.8, 'c': 17.8, 'f': 0.8, 'wt': 100},
    'orange': {'cal_per_unit': 62, 'p': 1.2, 'c': 15.4, 'f': 0.2, 'wt': 130},
    'berries': {'cal_per_unit': 60, 'p': 1.0, 'c': 14.0, 'f': 0.5, 'wt': 100},
    'strawberry': {'cal_per_unit': 32, 'p': 0.7, 'c': 7.7, 'f': 0.3, 'wt': 100},
    'blueberry': {'cal_per_unit': 57, 'p': 0.7, 'c': 14.5, 'f': 0.3, 'wt': 100},
    'carrot': {'cal_per_unit': 41, 'p': 0.9, 'c': 9.6, 'f': 0.2, 'wt': 100},
    'tomato': {'cal_per_unit': 18, 'p': 0.9, 'c': 3.9, 'f': 0.2, 'wt': 100},
    'cucumber': {'cal_per_unit': 15, 'p': 0.7, 'c': 3.6, 'f': 0.1, 'wt': 100},
    'spinach': {'cal_per_unit': 23, 'p': 2.9, 'c': 3.6, 'f': 0.4, 'wt': 100},
    'lettuce': {'cal_per_unit': 15, 'p': 1.4, 'c': 2.9, 'f': 0.2, 'wt': 100},
    'cabbage': {'cal_per_unit': 25, 'p': 1.3, 'c': 5.8, 'f': 0.1, 'wt': 100},
    'cauliflower': {'cal_per_unit': 25, 'p': 1.9, 'c': 5.0, 'f': 0.3, 'wt': 100},
    'sweet potato': {'cal_per_unit': 86, 'p': 1.6, 'c': 20.1, 'f': 0.1, 'wt': 100},
    'bell pepper': {'cal_per_unit': 31, 'p': 1.0, 'c': 6.0, 'f': 0.3, 'wt': 100},
    'onion': {'cal_per_unit': 40, 'p': 1.1, 'c': 9.3, 'f': 0.1, 'wt': 100},
    'mushroom': {'cal_per_unit': 22, 'p': 3.1, 'c': 3.3, 'f': 0.3, 'wt': 100},
    'corn': {'cal_per_unit': 86, 'p': 3.3, 'c': 19.0, 'f': 1.4, 'wt': 100},
    'zucchini': {'cal_per_unit': 17, 'p': 1.2, 'c': 3.1, 'f': 0.3, 'wt': 100},
    'eggplant': {'cal_per_unit': 25, 'p': 1.0, 'c': 5.9, 'f': 0.2, 'wt': 100},
    'mango': {'cal_per_unit': 60, 'p': 0.8, 'c': 15.0, 'f': 0.4, 'wt': 100},
    'pineapple': {'cal_per_unit': 50, 'p': 0.5, 'c': 13.1, 'f': 0.1, 'wt': 100},
    'watermelon': {'cal_per_unit': 30, 'p': 0.6, 'c': 7.6, 'f': 0.2, 'wt': 100},
    'grapes': {'cal_per_unit': 69, 'p': 0.7, 'c': 18.1, 'f': 0.2, 'wt': 100},
    'grape': {'cal_per_unit': 69, 'p': 0.7, 'c': 18.1, 'f': 0.2, 'wt': 100},
    'lemon': {'cal_per_unit': 29, 'p': 1.1, 'c': 9.3, 'f': 0.3, 'wt': 100},
    'kiwi': {'cal_per_unit': 61, 'p': 1.1, 'c': 14.7, 'f': 0.5, 'wt': 100},
    'pear': {'cal_per_unit': 57, 'p': 0.4, 'c': 15.2, 'f': 0.1, 'wt': 100},
    'peach': {'cal_per_unit': 39, 'p': 0.9, 'c': 9.5, 'f': 0.3, 'wt': 100},
    'pomegranate': {'cal_per_unit': 83, 'p': 1.7, 'c': 18.7, 'f': 1.2, 'wt': 100},
    'mixed vegetables': {'cal_per_unit': 40, 'p': 1.8, 'c': 8.2, 'f': 0.2, 'wt': 100},
    'vegetable': {'cal_per_unit': 35, 'p': 1.6, 'c': 7.2, 'f': 0.2, 'wt': 100},
    'fruit': {'cal_per_unit': 55, 'p': 0.7, 'c': 14.0, 'f': 0.2, 'wt': 100},
    'tofu': {'cal_per_unit': 76, 'p': 8.0, 'c': 1.9, 'f': 4.8, 'wt': 100},
    'lentils': {'cal_per_unit': 116, 'p': 9.0, 'c': 20.1, 'f': 0.4, 'wt': 100},
    'chickpeas': {'cal_per_unit': 164, 'p': 8.9, 'c': 27.4, 'f': 2.6, 'wt': 100},
    'quinoa': {'cal_per_unit': 120, 'p': 4.4, 'c': 21.3, 'f': 1.9, 'wt': 100},
    'honey': {'cal_per_unit': 64, 'p': 0.1, 'c': 17.3, 'f': 0.0, 'wt': 21},
    'hot dog': {'cal_per_unit': 290, 'p': 11.0, 'c': 24.0, 'f': 17.0, 'wt': 100},
    'hotdog': {'cal_per_unit': 290, 'p': 11.0, 'c': 24.0, 'f': 17.0, 'wt': 100},
    'bento': {'cal_per_unit': 550, 'p': 24.0, 'c': 68.0, 'f': 18.0, 'wt': 350},
    'couscous': {'cal_per_unit': 112, 'p': 3.8, 'c': 23.2, 'f': 0.2, 'wt': 100},
    'pho': {'cal_per_unit': 380, 'p': 22.0, 'c': 48.0, 'f': 10.0, 'wt': 450},
    'pasteles': {'cal_per_unit': 280, 'p': 7.0, 'c': 32.0, 'f': 14.0, 'wt': 140},
    'gelato': {'cal_per_unit': 210, 'p': 4.0, 'c': 25.0, 'f': 10.0, 'wt': 100},
    'carrot cake': {'cal_per_unit': 340, 'p': 4.5, 'c': 42.0, 'f': 17.5, 'wt': 100},
    'cheesecake': {'cal_per_unit': 321, 'p': 5.5, 'c': 25.5, 'f': 22.5, 'wt': 100},
    'cake': {'cal_per_unit': 350, 'p': 4.5, 'c': 52.0, 'f': 14.0, 'wt': 100},
    'pie': {'cal_per_unit': 290, 'p': 3.0, 'c': 38.0, 'f': 14.0, 'wt': 115},
    'croissant': {'cal_per_unit': 231, 'p': 4.7, 'c': 26.0, 'f': 12.0, 'wt': 57},
    'baguette': {'cal_per_unit': 270, 'p': 9.0, 'c': 55.0, 'f': 1.5, 'wt': 100},
    'pastry': {'cal_per_unit': 310, 'p': 5.0, 'c': 36.0, 'f': 16.0, 'wt': 80},
    'donut': {'cal_per_unit': 250, 'p': 3.0, 'c': 30.0, 'f': 13.0, 'wt': 60},
    'muffin': {'cal_per_unit': 320, 'p': 5.5, 'c': 46.0, 'f': 12.5, 'wt': 95},
    'bagel': {'cal_per_unit': 270, 'p': 10.0, 'c': 53.0, 'f': 1.6, 'wt': 105},
    'curry': {'cal_per_unit': 240, 'p': 18.0, 'c': 14.0, 'f': 12.0, 'wt': 200},
    'stew': {'cal_per_unit': 220, 'p': 17.0, 'c': 16.0, 'f': 9.0, 'wt': 240},
    'cola': {'cal_per_unit': 140, 'p': 0.0, 'c': 39.0, 'f': 0.0, 'wt': 355},
    'soda': {'cal_per_unit': 140, 'p': 0.0, 'c': 39.0, 'f': 0.0, 'wt': 355},
    'orange juice': {'cal_per_unit': 112, 'p': 1.7, 'c': 25.8, 'f': 0.5, 'wt': 248},
    'juice': {'cal_per_unit': 110, 'p': 1.0, 'c': 26.0, 'f': 0.2, 'wt': 240},
    'latte': {'cal_per_unit': 120, 'p': 6.0, 'c': 10.0, 'f': 6.0, 'wt': 240},
    'cappuccino': {'cal_per_unit': 90, 'p': 5.0, 'c': 8.0, 'f': 4.5, 'wt': 180},
    'espresso': {'cal_per_unit': 5, 'p': 0.1, 'c': 1.0, 'f': 0.1, 'wt': 30},
    'wine': {'cal_per_unit': 125, 'p': 0.1, 'c': 3.8, 'f': 0.0, 'wt': 148},
    'fried rice': {'cal_per_unit': 245, 'p': 6.5, 'c': 34.0, 'f': 9.0, 'wt': 150},
    'protein shake': {
      'cal_per_unit': 180,
      'p': 30.0,
      'c': 5.0,
      'f': 3.0,
      'wt': 300,
    },
    'peanut butter': {
      'cal_per_unit': 94,
      'p': 4.0,
      'c': 3.0,
      'f': 8.0,
      'wt': 16,
    },
    'cookie': {'cal_per_unit': 140, 'p': 1.5, 'c': 19.0, 'f': 6.5, 'wt': 30},
    'ice cream': {
      'cal_per_unit': 207,
      'p': 3.5,
      'c': 24.0,
      'f': 11.0,
      'wt': 100,
    },
    'chocolate': {'cal_per_unit': 150, 'p': 2.0, 'c': 17.0, 'f': 9.0, 'wt': 30},
    // Common sauces, condiments, dairy, grains, legumes & everyday dishes
    'mayo': {'cal_per_unit': 94, 'p': 0.1, 'c': 0.1, 'f': 10.3, 'wt': 14},
    'mayonnaise': {'cal_per_unit': 94, 'p': 0.1, 'c': 0.1, 'f': 10.3, 'wt': 14},
    'ketchup': {'cal_per_unit': 20, 'p': 0.2, 'c': 4.8, 'f': 0.0, 'wt': 17},
    'dressing': {'cal_per_unit': 75, 'p': 0.2, 'c': 2.5, 'f': 7.5, 'wt': 15},
    'hummus': {'cal_per_unit': 70, 'p': 2.0, 'c': 6.0, 'f': 4.0, 'wt': 30},
    'guacamole': {'cal_per_unit': 50, 'p': 0.6, 'c': 2.6, 'f': 4.4, 'wt': 30},
    'salsa': {'cal_per_unit': 10, 'p': 0.5, 'c': 2.0, 'f': 0.1, 'wt': 30},
    'pesto': {'cal_per_unit': 80, 'p': 1.0, 'c': 1.0, 'f': 8.0, 'wt': 16},
    'sour cream': {'cal_per_unit': 60, 'p': 0.7, 'c': 1.4, 'f': 5.8, 'wt': 30},
    'cream cheese': {'cal_per_unit': 99, 'p': 1.8, 'c': 1.6, 'f': 9.8, 'wt': 29},
    'cottage cheese': {'cal_per_unit': 98, 'p': 11.1, 'c': 3.4, 'f': 4.3, 'wt': 100},
    'feta': {'cal_per_unit': 265, 'p': 14.2, 'c': 4.1, 'f': 21.3, 'wt': 100},
    'mozzarella': {'cal_per_unit': 280, 'p': 22.0, 'c': 2.2, 'f': 20.0, 'wt': 100},
    'parmesan': {'cal_per_unit': 431, 'p': 38.0, 'c': 4.1, 'f': 29.0, 'wt': 100},
    'sugar': {'cal_per_unit': 48, 'p': 0.0, 'c': 12.6, 'f': 0.0, 'wt': 12},
    'jam': {'cal_per_unit': 56, 'p': 0.1, 'c': 13.8, 'f': 0.0, 'wt': 20},
    'syrup': {'cal_per_unit': 52, 'p': 0.0, 'c': 13.4, 'f': 0.0, 'wt': 20},
    'maple syrup': {'cal_per_unit': 52, 'p': 0.0, 'c': 13.4, 'f': 0.0, 'wt': 20},
    'tahini': {'cal_per_unit': 89, 'p': 2.6, 'c': 3.2, 'f': 8.1, 'wt': 15},
    'ghee': {'cal_per_unit': 112, 'p': 0.0, 'c': 0.0, 'f': 12.7, 'wt': 14},
    'tortilla': {'cal_per_unit': 146, 'p': 3.9, 'c': 24.0, 'f': 3.6, 'wt': 45},
    'pita': {'cal_per_unit': 165, 'p': 5.5, 'c': 33.4, 'f': 0.7, 'wt': 60},
    'naan': {'cal_per_unit': 262, 'p': 8.7, 'c': 45.4, 'f': 5.1, 'wt': 90},
    'beans': {'cal_per_unit': 127, 'p': 8.7, 'c': 22.8, 'f': 0.5, 'wt': 100},
    'black beans': {'cal_per_unit': 132, 'p': 8.9, 'c': 23.7, 'f': 0.5, 'wt': 100},
    'edamame': {'cal_per_unit': 122, 'p': 11.9, 'c': 8.9, 'f': 5.2, 'wt': 100},
    'granola': {'cal_per_unit': 210, 'p': 5.0, 'c': 31.0, 'f': 8.0, 'wt': 45},
    'muesli': {'cal_per_unit': 165, 'p': 4.5, 'c': 30.0, 'f': 3.0, 'wt': 45},
    'chips': {'cal_per_unit': 152, 'p': 2.0, 'c': 15.0, 'f': 10.0, 'wt': 28},
    'popcorn': {'cal_per_unit': 110, 'p': 3.0, 'c': 18.0, 'f': 3.5, 'wt': 28},
    'crackers': {'cal_per_unit': 130, 'p': 2.5, 'c': 19.0, 'f': 5.0, 'wt': 30},
    'protein bar': {'cal_per_unit': 210, 'p': 20.0, 'c': 22.0, 'f': 7.0, 'wt': 60},
    'shawarma': {'cal_per_unit': 430, 'p': 26.0, 'c': 40.0, 'f': 18.0, 'wt': 260},
    'falafel': {'cal_per_unit': 333, 'p': 13.3, 'c': 31.8, 'f': 17.8, 'wt': 100},
    'kebab': {'cal_per_unit': 360, 'p': 24.0, 'c': 28.0, 'f': 17.0, 'wt': 220},
    'biryani': {'cal_per_unit': 290, 'p': 11.0, 'c': 36.0, 'f': 11.0, 'wt': 200},
    'fried chicken': {'cal_per_unit': 290, 'p': 22.0, 'c': 11.0, 'f': 18.0, 'wt': 120},
    'quesadilla': {'cal_per_unit': 420, 'p': 18.0, 'c': 34.0, 'f': 24.0, 'wt': 180},
    'grilled cheese': {'cal_per_unit': 380, 'p': 14.0, 'c': 30.0, 'f': 23.0, 'wt': 130},
    'mac and cheese': {'cal_per_unit': 310, 'p': 11.0, 'c': 36.0, 'f': 13.0, 'wt': 200},
    'pad thai': {'cal_per_unit': 380, 'p': 14.0, 'c': 52.0, 'f': 13.0, 'wt': 250},
    'bibimbap': {'cal_per_unit': 490, 'p': 22.0, 'c': 68.0, 'f': 14.0, 'wt': 350},
    'dal': {'cal_per_unit': 150, 'p': 8.0, 'c': 20.0, 'f': 4.0, 'wt': 180},
    'water': {'cal_per_unit': 0, 'p': 0.0, 'c': 0.0, 'f': 0.0, 'wt': 250},
    'matcha': {'cal_per_unit': 90, 'p': 5.0, 'c': 9.0, 'f': 3.5, 'wt': 240},
    'chai': {'cal_per_unit': 110, 'p': 4.0, 'c': 15.0, 'f': 3.5, 'wt': 240},
  };

  /// Estimates nutrition locally from an ingredient description.
  Future<AiEstimatedMeal> estimateMeal(String prompt) async {
    final description = prompt.trim();
    if (description.isEmpty) throw ArgumentError('Meal description is empty.');
    return _estimateHeuristic(description);
  }

  AiEstimatedMeal _estimateHeuristic(String prompt) {
    var clean = prompt.toLowerCase();
    const aliases = {
      'pommes de terre': 'potato',
      'pomme de terre': 'potato',
      'huile d[’\u0027]olive': 'olive oil',
      '[œo]ufs?|oeufs?': 'egg',
      'poulet': 'chicken',
      'riz': 'rice',
      'saumon': 'salmon',
      'brocolis?': 'broccoli',
      'pâtes': 'pasta',
      'pommes?': 'apple',
      'bananes?': 'banana',
      'yaourts?': 'yogurt',
      'fromages?': 'cheese',
      'avocats?': 'avocado',
      'lait': 'milk',
      'pain': 'bread',
      'mandarin oranges?|mandarines?|clementines?|tangerines?': 'mandarin',
      'papayes?': 'papaya',
      'carottes?': 'carrot',
      'tomates?': 'tomato',
      'concombres?': 'cucumber',
      '[ée]pinards?': 'spinach',
      'oignons?': 'onion',
      'patates? douces?': 'sweet potato',
      'fraises?': 'strawberry',
      'mangues?': 'mango',
      'past[èe]ques?': 'watermelon',
      'poivrons?': 'bell pepper',
      'champignons?': 'mushroom',
    };
    for (final alias in aliases.entries) {
      clean = clean.replaceAllMapped(
        RegExp(
          '(^|[^a-zà-ÿœ])(?:${alias.key})'
          r'(?=$|[^a-zà-ÿœ])',
        ),
        (match) => '${match[1]}${alias.value}',
      );
    }
    final items = <AiMealItem>[];
    final names = _ingredientBank.keys.toList()
      ..sort((a, b) => b.length.compareTo(a.length));
    final alternatives = names.map(RegExp.escape).join('|');
    final food = RegExp(r'\b(' + alternatives + r')(?:es|s)?\b');
    final quantity = RegExp(
      r'(?:^|[^\w.])(\d+(?:[.,]\d+)?)\s*'
      r'(kilograms?|kg|grams?|g|liters?|litres?|l|milliliters?|millilitres?|ml|ounces?|oz|cups?|tbsp|tablespoons?|tsp|teaspoons?)?'
      r'(?:\s*[a-z]+\s+){0,3}\s*$',
    );
    const liquidItems = {
      'milk', 'juice', 'orange juice', 'smoothie', 'coffee', 'tea',
      'latte', 'cappuccino', 'espresso', 'cola', 'soda', 'wine', 'soup',
      'water', 'matcha', 'chai', 'protein shake', 'yogurt',
    };
    const cupGrainItems = {
      'rice', 'pasta', 'noodles', 'couscous', 'quinoa', 'beans',
      'black beans', 'lentils', 'chickpeas', 'salad', 'berries', 'edamame',
    };
    var previousEnd = 0;
    for (final match in food.allMatches(clean)) {
      final name = match[1]!;
      final data = _ingredientBank[name]!;
      final prefix = clean.substring(previousEnd, match.start);
      previousEnd = match.end;
      final serving = quantity.firstMatch(prefix);
      final amount = double.tryParse((serving?[1] ?? '1').replaceAll(',', '.'));
      if (amount == null || !amount.isFinite || amount <= 0) continue;
      final unit = serving?[2] ?? '';
      final baseWeight = data['wt']!;
      final grams = switch (unit) {
        'kg' || 'kilogram' || 'kilograms' => amount * 1000,
        'g' || 'gram' || 'grams' => amount,
        'l' || 'liter' || 'liters' || 'litre' || 'litres' => amount * 1000,
        'ml' || 'milliliter' || 'milliliters' || 'millilitre' || 'millilitres' => amount,
        'oz' || 'ounce' || 'ounces' => amount * 28.3495,
        'cup' || 'cups' => amount *
            (liquidItems.contains(name)
                ? 240.0
                : cupGrainItems.contains(name)
                    ? 150.0
                    : baseWeight),
        'tbsp' || 'tablespoon' || 'tablespoons' =>
            amount * (baseWeight <= 25 ? baseWeight : 15.0),
        'tsp' || 'teaspoon' || 'teaspoons' =>
            amount * (baseWeight <= 25 ? baseWeight / 3 : 5.0),
        _ => amount * baseWeight,
      };
      if (!grams.isFinite || grams > 10000) continue;
      final scale = grams / baseWeight;
      final count = unit.isEmpty && amount > 1
          ? '${amount.toStringAsFixed(0)} '
          : '';
      items.add(
        AiMealItem(
          name: '$count${name.toUpperCase()}',
          estimatedGrams: grams,
          calories: data['cal_per_unit']! * scale,
          protein: data['p']! * scale,
          carbs: data['c']! * scale,
          fat: data['f']! * scale,
        ),
      );
    }
    return AiEstimatedMeal.fromItems(prompt, items);
  }
}
