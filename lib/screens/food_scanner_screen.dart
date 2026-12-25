import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common/sqflite.dart' show getDatabasesPath;
import '../data/db.dart';
import '../data/models.dart';
import '../services/ai_nutrition_estimator.dart';
import '../services/barcode_service.dart';
import '../services/food_search.dart';
import '../services/food_vision_service.dart';
import '../services/nutrition_label_parser.dart';
import '../services/visual_memory_service.dart';

class FoodScannerScreen extends StatefulWidget {
  final String date;
  final String? defaultMeal;
  final VoidCallback onLogged;
  final String? initialImagePath;
  final int? draftId;

  const FoodScannerScreen({
    super.key,
    required this.date,
    this.defaultMeal,
    required this.onLogged,
    this.initialImagePath,
    this.draftId,
  });

  @override
  State<FoodScannerScreen> createState() => _FoodScannerScreenState();
}

class _FoodScannerScreenState extends State<FoodScannerScreen>
    with SingleTickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();
  static const _barcodeChannel = MethodChannel('com.caloriefit.app/barcode');
  static const _ocrChannel = MethodChannel('com.caloriefit.app/ocr');
  late final AnimationController _scanAnimController;

  XFile? _capturedImage;
  bool _isAnalyzing = false;
  bool _isSaving = false;
  bool _isSavingDraft = false;
  bool _isScanningLabel = false;
  String _statusMessage = 'Checking the photo…';
  int _estimateRevision = 0;
  String _selectedMeal = 'Lunch';
  double _portionMultiplier = 1.0;

  // Vision detection states
  bool _hasScanned = false;
  bool _isFoodDetected = false;
  bool _isBroadCategory = false;
  bool _isBarcodeMatch = false;
  double? _barcodeServingGrams;
  String? _detectedCategory;
  String? _nonFoodCategory;
  String? _nonFoodMessage;
  double _detectionConfidence = 0.0;
  List<String> _detectedLabels = [];
  List<String> _suggestedMatches = [];
  Map<String, double> _candidateScores = const {};
  List<double>? _currentEmbedding;
  List<VisualMemoryMatch> _visualMemoryMatches = const [];
  List<FoodSearchResult> _usdaCandidates = [];
  bool _isSearchingUsda = false;
  List<Food> _recentFoods = [];

  AiEstimatedMeal? _estimatedMeal;
  final TextEditingController _dishNameController = TextEditingController();

  final List<Map<String, dynamic>> _quickDishPresets = const [
    {
      'name': 'Grilled Chicken Salad',
      'icon': '🥗',
      'query':
          '150g grilled chicken breast with mixed greens, tomato, cucumber and 1 tbsp olive oil',
    },
    {
      'name': 'Scrambled Eggs & Toast',
      'icon': '🍳',
      'query': '2 scrambled eggs with 1 slice whole wheat toast and butter',
    },
    {
      'name': 'Avocado Toast',
      'icon': '🥑',
      'query': '2 slices toast with 1 mashed avocado',
    },
    {
      'name': 'Salmon, Rice & Veggies',
      'icon': '🐟',
      'query': '150g salmon fillet with 100g white rice and steamed broccoli',
    },
    {
      'name': 'Pepperoni Pizza Slice',
      'icon': '🍕',
      'query': '2 slices pepperoni pizza',
    },
    {
      'name': 'Beef Cheeseburger',
      'icon': '🍔',
      'query': '1 cheeseburger',
    },
    {
      'name': 'Pasta Bolognese',
      'icon': '🍝',
      'query': '150g pasta with 100g beef bolognese sauce and 10g parmesan',
    },
    {
      'name': 'Oatmeal & Fruit Bowl',
      'icon': '🥣',
      'query': '50g oatmeal with 200ml milk, 1 banana and 50g berries',
    },
    {
      'name': 'Steak & Roasted Potatoes',
      'icon': '🥩',
      'query': '200g grilled steak with 150g roasted potatoes and butter',
    },
    {
      'name': 'Greek Yogurt & Berries',
      'icon': '🍓',
      'query': '200g greek yogurt with 50g berries and 1 tbsp honey',
    },
  ];

  @override
  void initState() {
    super.initState();
    _scanAnimController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1600),
    );

    if (widget.defaultMeal != null && widget.defaultMeal!.isNotEmpty) {
      _selectedMeal = widget.defaultMeal!;
    } else {
      final hour = DateTime.now().hour;
      if (hour >= 5 && hour < 11) {
        _selectedMeal = 'Breakfast';
      } else if (hour >= 11 && hour < 16) {
        _selectedMeal = 'Lunch';
      } else if (hour >= 16 && hour < 22) {
        _selectedMeal = 'Dinner';
      } else {
        _selectedMeal = 'Snack';
      }
    }
    _loadRecentFoods();
    if (widget.initialImagePath != null &&
        widget.initialImagePath!.isNotEmpty &&
        !kIsWeb) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _analyzePickedFile(XFile(widget.initialImagePath!));
        }
      });
    }
  }

  Future<void> _loadRecentFoods() async {
    try {
      final recents = await AppDb.instance.getRecentFoods(limit: 6);
      if (!mounted) return;
      setState(() => _recentFoods = recents);
    } catch (_) {
      // Non-critical convenience strip
    }
  }

  @override
  void dispose() {
    _scanAnimController.dispose();
    _dishNameController.dispose();
    super.dispose();
  }

  void _setAnalyzing(bool active, [String? message]) {
    if (active && !_scanAnimController.isAnimating) {
      _scanAnimController.repeat(reverse: true);
    } else if (!active && _scanAnimController.isAnimating) {
      _scanAnimController.stop();
      _scanAnimController.reset();
    }
    _isAnalyzing = active;
    if (message != null) _statusMessage = message;
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_isSaving || _isAnalyzing) return;
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1600,
        maxHeight: 1600,
        imageQuality: 88,
      );

      if (!mounted || picked == null) return;
      await _analyzePickedFile(picked);
    } catch (e) {
      if (mounted) {
        setState(() => _setAnalyzing(false));
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Camera error: $e')),
        );
      }
    }
  }

  Future<void> _analyzePickedFile(XFile picked) async {
    final revision = ++_estimateRevision;
    setState(() {
      _dishNameController.clear();
      _capturedImage = picked;
      _setAnalyzing(true, 'Analyzing photo…');
      _hasScanned = true;
      _isFoodDetected = false;
      _isBroadCategory = false;
      _isBarcodeMatch = false;
      _barcodeServingGrams = null;
      _detectedCategory = null;
      _nonFoodCategory = null;
      _nonFoodMessage = null;
      _suggestedMatches = [];
      _candidateScores = const {};
      _currentEmbedding = null;
      _visualMemoryMatches = const [];
      _usdaCandidates = [];
      _estimatedMeal = null;
      _portionMultiplier = 1.0;
    });

    final imageFile = File(picked.path);

    // Run barcode detection and food vision in parallel on Android so
    // non-barcode food photos never pay serial waiting time.
    final barcodeCodeFuture =
        (!kIsWeb && defaultTargetPlatform == TargetPlatform.android)
            ? _readBarcodeCode(picked.path)
            : Future<String?>.value(null);
    final visionFuture = FoodVisionService.instance.analyzeImageFile(imageFile);

    final barcodeCode = await barcodeCodeFuture;
    if (!mounted || revision != _estimateRevision) return;

    if (barcodeCode != null && BarcodeService.isProductCode(barcodeCode)) {
      setState(() {
        _statusMessage = 'Barcode detected — looking up product…';
      });
      final barcodeMeal = await _fetchBarcodeMeal(barcodeCode);
      if (!mounted || revision != _estimateRevision) return;
      if (barcodeMeal != null) {
        setState(() {
          _setAnalyzing(false);
          _isFoodDetected = true;
          _isBarcodeMatch = true;
          _barcodeServingGrams = barcodeMeal.servingGrams;
          _detectionConfidence = 1.0;
          _detectedLabels = [barcodeMeal.barcodeTag];
          _dishNameController.text = barcodeMeal.title;
          _estimatedMeal = barcodeMeal.meal;
        });
        return;
      }
    }

    final visionResult = await visionFuture;
    if (!mounted || revision != _estimateRevision) return;

    List<VisualMemoryMatch> memoryMatches = const [];
    final emb = visionResult.embedding;
    if (emb != null && emb.isNotEmpty) {
      memoryMatches = await VisualMemoryService.instance.findMatches(emb);
      if (!mounted || revision != _estimateRevision) return;
    }

    setState(() {
      _setAnalyzing(false);
      _detectedLabels = visionResult.allLabels;
      _detectionConfidence = visionResult.confidence;
      _isBroadCategory = visionResult.isBroadCategory;
      _detectedCategory = visionResult.detectedCategory;
      _suggestedMatches = visionResult.suggestedMatches;
      _candidateScores = visionResult.candidateScores;
      _currentEmbedding = emb;
      _visualMemoryMatches = memoryMatches;

      if (visionResult.isFood) {
        _isFoodDetected = true;
        _dishNameController.text = visionResult.isBroadCategory
            ? ''
            : (visionResult.detectedFoodName ?? '');
      } else {
        _isFoodDetected = false;
        _nonFoodCategory = visionResult.nonFoodCategory ?? 'Non-Food Item';
        _nonFoodMessage = visionResult.message;
        _dishNameController.text = '';
      }
    });

    if (visionResult.isFood &&
        !visionResult.isBroadCategory &&
        visionResult.detectedFoodName != null) {
      await _runEstimation(
        visionResult.suggestedQuery ?? visionResult.detectedFoodName!,
      );
    }
  }

  void _selectVisualMemoryMatch(VisualMemoryMatch match) {
    final grams = match.defaultGrams > 0 ? match.defaultGrams : 100.0;
    final factor = grams / 100.0;
    setState(() {
      _hasScanned = true;
      _isFoodDetected = true;
      _isBroadCategory = false;
      _isBarcodeMatch = false;
      _barcodeServingGrams = null;
      _portionMultiplier = 1.0;
      _usdaCandidates = [];
      _dishNameController.text = match.foodName;
      _estimatedMeal = AiEstimatedMeal.fromItems(
        match.foodName,
        [
          AiMealItem(
            name: match.foodName,
            estimatedGrams: grams,
            calories: match.calories100 * factor,
            protein: match.protein100 * factor,
            carbs: match.carbs100 * factor,
            fat: match.fat100 * factor,
            fiber: match.fiber100 * factor,
          ),
        ],
        confidence: 'High',
        source: 'Your visual memory',
        advice:
            'Matched a meal you previously logged (${(match.similarity * 100).round()}% similar). Adjust grams if needed.',
      );
    });
  }

  Future<void> _scanNutritionLabel({String? existingPath}) async {
    if (_isSaving || _isAnalyzing || _isScanningLabel) return;
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Nutrition label OCR is available on Android devices.'),
        ),
      );
      return;
    }
    try {
      String? path = existingPath;
      if (path == null) {
        final picked = await _picker.pickImage(
          source: ImageSource.camera,
          maxWidth: 1800,
          maxHeight: 1800,
          imageQuality: 92,
        );
        if (!mounted || picked == null) return;
        path = picked.path;
        setState(() {
          _capturedImage = picked;
          _hasScanned = true;
        });
      }
      setState(() {
        _isScanningLabel = true;
        _setAnalyzing(true, 'Reading nutrition label (offline OCR)…');
      });
      final rawText = await _ocrChannel.invokeMethod<String>('readText', {
        'path': path,
      });
      if (!mounted) return;
      setState(() {
        _isScanningLabel = false;
        _setAnalyzing(false);
      });
      if (rawText == null || rawText.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No text found on photo. Try a closer, well-lit shot of the nutrition table.'),
          ),
        );
        return;
      }
      final parsed = NutritionLabelParser.parse(rawText).normalizedPer100g();
      await _showOcrReviewDialog(parsed);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isScanningLabel = false;
        _setAnalyzing(false);
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Label scan failed: $e')),
      );
    }
  }

  Future<void> _showOcrReviewDialog(ParsedNutritionLabel parsed) async {
    final nameCtrl = TextEditingController(text: _dishNameController.text.trim());
    final kcalCtrl = TextEditingController(
      text: parsed.calories?.toStringAsFixed(0) ?? '',
    );
    final pCtrl = TextEditingController(
      text: parsed.protein?.toStringAsFixed(1) ?? '0',
    );
    final cCtrl = TextEditingController(
      text: parsed.carbs?.toStringAsFixed(1) ?? '0',
    );
    final fCtrl = TextEditingController(
      text: parsed.fat?.toStringAsFixed(1) ?? '0',
    );
    final fiberCtrl = TextEditingController(
      text: parsed.fiber?.toStringAsFixed(1) ?? '0',
    );
    final gramsCtrl = TextEditingController(
      text: (parsed.servingGrams ?? 100).toStringAsFixed(0),
    );

    double numOrZero(String s) =>
        double.tryParse(s.trim().replaceAll(',', '.')) ?? 0.0;

    final applied = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Review scanned label (per 100 g)'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                controller: nameCtrl,
                decoration: const InputDecoration(
                  labelText: 'Product name',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: kcalCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'kcal / 100g',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: gramsCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Serving (g)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: pCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Protein (g)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: cCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Carbs (g)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: TextField(
                      controller: fCtrl,
                      keyboardType:
                          const TextInputType.numberWithOptions(decimal: true),
                      decoration: const InputDecoration(
                        labelText: 'Fat (g)',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: fiberCtrl,
                keyboardType:
                    const TextInputType.numberWithOptions(decimal: true),
                decoration: const InputDecoration(
                  labelText: 'Fiber (g / 100g)',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
              ),
              if (!parsed.isUsable) ...[
                const SizedBox(height: 8),
                Text(
                  'Some values could not be read automatically — please fill in missing fields.',
                  style: TextStyle(
                    fontSize: 11,
                    color: Theme.of(ctx).colorScheme.error,
                  ),
                ),
              ],
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Use values'),
          ),
        ],
      ),
    );

    if (applied == true && mounted) {
      final kcal100 = numOrZero(kcalCtrl.text);
      final p100 = numOrZero(pCtrl.text);
      final c100 = numOrZero(cCtrl.text);
      final f100 = numOrZero(fCtrl.text);
      final fiber100 = numOrZero(fiberCtrl.text);
      final grams = numOrZero(gramsCtrl.text).clamp(1.0, 5000.0);
      final scale = grams / 100.0;
      final name = nameCtrl.text.trim().isEmpty
          ? 'Scanned product'
          : nameCtrl.text.trim();
      setState(() {
        _hasScanned = true;
        _isFoodDetected = true;
        _isBroadCategory = false;
        _isBarcodeMatch = false;
        _barcodeServingGrams = null;
        _portionMultiplier = 1.0;
        _dishNameController.text = name;
        _estimatedMeal = AiEstimatedMeal.fromItems(
          name,
          [
            AiMealItem(
              name: name,
              estimatedGrams: grams,
              calories: kcal100 * scale,
              protein: p100 * scale,
              carbs: c100 * scale,
              fat: f100 * scale,
              fiber: fiber100 * scale,
            ),
          ],
          confidence: 'High',
          source: 'Nutrition label (OCR)',
          advice:
              'Read offline from nutrition label and scaled to ${grams.round()} g. Double-check numbers before saving.',
        );
      });
    }

    nameCtrl.dispose();
    kcalCtrl.dispose();
    pCtrl.dispose();
    cCtrl.dispose();
    fCtrl.dispose();
    fiberCtrl.dispose();
    gramsCtrl.dispose();
  }

  Future<void> _saveDraftForLater() async {
    final image = _capturedImage;
    if (image == null || _isSavingDraft || _isSaving) return;
    setState(() => _isSavingDraft = true);
    try {
      final persisted = await _persistMealPhoto(image.path);
      if (persisted == null) {
        if (mounted) {
          setState(() => _isSavingDraft = false);
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('Could not save draft photo.')),
          );
        }
        return;
      }
      await AppDb.instance.insertPhotoDraft(
        date: widget.date,
        mealLabel: _selectedMeal,
        imagePath: persisted,
        note: _dishNameController.text.trim().isEmpty
            ? null
            : _dishNameController.text.trim(),
      );
      widget.onLogged();
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: Colors.teal.shade700,
          content: Text(
            'Saved photo draft for $_selectedMeal. Finish it anytime in Visual Meal Journal.',
          ),
        ),
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() => _isSavingDraft = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save draft: $e')),
        );
      }
    }
  }

  Future<String?> _readBarcodeCode(String path) async {
    try {
      return await _barcodeChannel.invokeMethod<String>('readPhoto', {
        'path': path,
      });
    } catch (_) {
      return null;
    }
  }

  Future<({String title, String barcodeTag, double? servingGrams, AiEstimatedMeal meal})?>
      _fetchBarcodeMeal(String code) async {
    try {
      final product = await BarcodeService.instance.lookupBarcode(
        code,
        timeout: const Duration(seconds: 5),
      );
      if (product == null) return null;
      final title = product.brand.isNotEmpty
          ? '${product.name} (${product.brand})'
          : product.name;
      final servingGrams = product.parsedServingGrams;
      final meal = AiEstimatedMeal(
        query: title,
        totalCalories: product.calories,
        totalProtein: product.protein,
        totalCarbs: product.carbs,
        totalFat: product.fat,
        totalFiber: product.fiber,
        items: [
          AiMealItem(
            name: title,
            estimatedGrams: 100,
            calories: product.calories,
            protein: product.protein,
            carbs: product.carbs,
            fat: product.fat,
            fiber: product.fiber,
          ),
        ],
        confidence: 'High',
        source: 'OpenFoodFacts barcode',
        advice: servingGrams != null
            ? 'Barcode $code (per 100g). Label lists serving: ${product.servingSize}.'
            : 'Barcode $code (values per 100g). Adjust portion size below.',
      );
      return (
        title: title,
        barcodeTag: 'Barcode $code',
        servingGrams: servingGrams,
        meal: meal,
      );
    } catch (_) {
      return null;
    }
  }

  bool _looksLikeMultiIngredientQuery(String query) {
    final lower = query.toLowerCase();
    return lower.contains(',') ||
        lower.contains(' with ') ||
        lower.contains(' and ') ||
        lower.contains(' et ') ||
        RegExp(r'\b\d+(?:[.,]\d+)?\s*(?:g|kg|ml|l|oz|cup|tbsp|tsp)\b')
            .hasMatch(lower);
  }

  Future<void> _runEstimation(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    final revision = ++_estimateRevision;

    setState(() {
      _setAnalyzing(true, 'Estimating nutrition…');
      _estimatedMeal = null;
      _usdaCandidates = [];
      _barcodeServingGrams = null;
      _portionMultiplier = 1.0;
    });
    try {
      AiEstimatedMeal? meal;
      if (!_looksLikeMultiIngredientQuery(clean)) {
        meal = await _lookupLocalFood(clean, exactOnly: true);
      }
      meal ??= await AiNutritionEstimator.instance.estimateMeal(clean);
      if (meal.items.isEmpty) {
        meal = await _lookupLocalFood(clean, exactOnly: false) ?? meal;
      }
      if (!mounted || revision != _estimateRevision) return;
      setState(() {
        _estimatedMeal = meal;
        _setAnalyzing(false);
      });
    } catch (_) {
      if (!mounted || revision != _estimateRevision) return;
      setState(() => _setAnalyzing(false));
    }
  }

  AiMealItem _foodToMealItem(Food food, {double? overrideGrams}) {
    final isGramOrMl = food.unit == 'g' || food.unit == 'ml';
    final baseGrams = isGramOrMl && food.baseAmount > 0 ? food.baseAmount : 100.0;
    final grams = overrideGrams ?? baseGrams;
    final scale = baseGrams > 0 ? grams / baseGrams : 1.0;
    return AiMealItem(
      name: food.name,
      estimatedGrams: grams,
      calories: food.calories * scale,
      protein: food.protein * scale,
      carbs: food.carbs * scale,
      fat: food.fat * scale,
      fiber: food.fiber * scale,
    );
  }

  Future<AiEstimatedMeal?> _lookupLocalFood(
    String query, {
    required bool exactOnly,
  }) async {
    try {
      final matches = await AppDb.instance.getActiveFoods(query: query);
      if (matches.isEmpty) return null;
      final lower = query.trim().toLowerCase();
      Food? food;
      for (final m in matches) {
        if (m.name.trim().toLowerCase() == lower) {
          food = m;
          break;
        }
      }
      if (food == null) {
        if (exactOnly) return null;
        food = matches.first;
      }
      final item = _foodToMealItem(food);
      return AiEstimatedMeal.fromItems(
        query,
        [item],
        confidence: 'High',
        source: food.isSystem ? 'Built-in food library' : 'Your food library',
        advice:
            'Matched "${food.name}" from your local food library. Adjust grams below if needed.',
      );
    } catch (_) {
      return null;
    }
  }

  void _selectRecentFood(Food food) {
    final item = _foodToMealItem(food);
    setState(() {
      _hasScanned = true;
      _isFoodDetected = true;
      _isBroadCategory = false;
      _isBarcodeMatch = false;
      _barcodeServingGrams = null;
      _usdaCandidates = [];
      _portionMultiplier = 1.0;
      _dishNameController.text = food.name;
      _estimatedMeal = AiEstimatedMeal.fromItems(
        food.name,
        [item],
        confidence: 'High',
        source: food.isSystem ? 'Built-in food library' : 'Your food library',
        advice: 'Loaded from recent meals. Adjust portion if needed.',
      );
    });
  }

  Future<void> _searchUsdaOnline(String query) async {
    final clean = query.trim();
    if (clean.isEmpty || _isSearchingUsda) return;
    setState(() {
      _isSearchingUsda = true;
      _usdaCandidates = [];
    });
    try {
      final results = await searchFoodsOnline(clean);
      if (!mounted) return;
      setState(() {
        _usdaCandidates = results.take(6).toList();
        _isSearchingUsda = false;
      });
      if (results.isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No USDA matches found for "$clean".')),
        );
      }
    } catch (e) {
      if (!mounted) return;
      setState(() => _isSearchingUsda = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('$e')),
      );
    }
  }

  void _selectUsdaResult(FoodSearchResult res) {
    final item = AiMealItem(
      name: res.name,
      estimatedGrams: 100,
      calories: res.calories,
      protein: res.protein,
      carbs: res.carbs,
      fat: res.fat,
      fiber: res.fiber,
    );
    setState(() {
      _isFoodDetected = true;
      _isBroadCategory = false;
      _isBarcodeMatch = false;
      _barcodeServingGrams = null;
      _portionMultiplier = 1.0;
      _dishNameController.text = res.name;
      _usdaCandidates = [];
      _estimatedMeal = AiEstimatedMeal.fromItems(
        res.name,
        [item],
        confidence: 'High',
        source: 'USDA FoodData Central',
        advice: 'Values per 100g from USDA FoodData Central. Adjust portion below.',
      );
    });
  }

  Future<void> _showAddIngredientSheet() async {
    final currentMeal = _estimatedMeal;
    if (currentMeal == null || _isSaving) return;

    final addedItem = await showModalBottomSheet<AiMealItem>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => _AddIngredientSheet(
        foodToMealItem: _foodToMealItem,
      ),
    );

    if (!mounted || addedItem == null) return;
    // Scale incoming item inversely by current portion multiplier so displayed
    // weight matches what the user picked.
    final normalizedItem = _portionMultiplier > 0 && _portionMultiplier != 1.0
        ? addedItem.withGrams(addedItem.estimatedGrams / _portionMultiplier)
        : addedItem;
    final items = [...currentMeal.items, normalizedItem];
    setState(() {
      _estimatedMeal = AiEstimatedMeal.fromItems(
        currentMeal.query,
        items,
        confidence: 'Estimated',
        source: currentMeal.source,
        advice: 'Combined meal items. Adjust individual grams before logging.',
      );
    });
  }

  void _removeItem(AiEstimatedMeal meal, int index) {
    if (_isSaving || meal.items.length <= 1) return;
    final items = List<AiMealItem>.of(meal.items)..removeAt(index);
    setState(() {
      _estimatedMeal = AiEstimatedMeal.fromItems(
        meal.query,
        items,
        confidence: meal.confidence,
        source: meal.source,
        advice: meal.advice,
      );
    });
  }

  Future<void> _editPortion(AiEstimatedMeal meal, int index) async {
    final item = meal.items[index];
    final multiplier = _portionMultiplier;
    final controller = TextEditingController(
      text: (item.estimatedGrams * multiplier).toStringAsFixed(1),
    );
    final grams = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.name),
        content: TextField(
          controller: controller,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(
            labelText: 'Portion (g)',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              final value = double.tryParse(
                controller.text.trim().replaceAll(',', '.'),
              );
              if (value != null &&
                  value.isFinite &&
                  value > 0 &&
                  value <= 10000) {
                Navigator.pop(context, value);
              }
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    controller.dispose();
    if (!mounted || grams == null || _estimatedMeal != meal) return;
    final items = List<AiMealItem>.of(meal.items);
    items[index] = item.withGrams(grams / multiplier);
    setState(() {
      _estimatedMeal = AiEstimatedMeal.fromItems(
        meal.query,
        items,
        confidence: meal.confidence,
        source: meal.source,
        advice: meal.advice,
      );
    });
  }

  /// Copies a temporary picker cache photo into app-owned storage so Android
  /// cache eviction does not erase images from the Meal Photo Journal.
  Future<String?> _persistMealPhoto(String? tempPath) async {
    if (kIsWeb || tempPath == null || tempPath.isEmpty) return null;
    try {
      final source = File(tempPath);
      if (!await source.exists()) return null;
      final dbDir = await getDatabasesPath();
      final photosDir = Directory(p.join(dbDir, 'meal_photos'));
      if (!await photosDir.exists()) {
        await photosDir.create(recursive: true);
      }
      final ext = p.extension(tempPath).toLowerCase();
      final safeExt = (ext == '.png' || ext == '.webp' || ext == '.jpeg')
          ? ext
          : '.jpg';
      final destPath = p.join(
        photosDir.path,
        'meal_${DateTime.now().millisecondsSinceEpoch}$safeExt',
      );
      await source.copy(destPath);
      return destPath;
    } catch (_) {
      return null;
    }
  }

  Future<void> _logFoodEntry() async {
    final meal = _estimatedMeal;
    final dishName = _dishNameController.text.trim();

    if (dishName.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please specify a meal name to log')),
      );
      return;
    }

    if (meal == null || meal.items.isEmpty || _isSaving) return;

    setState(() => _isSaving = true);

    try {
      final mult = _portionMultiplier;

      final totalKcal = meal.totalCalories * mult;
      final totalP = meal.totalProtein * mult;
      final totalC = meal.totalCarbs * mult;
      final totalF = meal.totalFat * mult;
      final totalFiber = meal.totalFiber * mult;

      double totalGrams = 0;
      for (final it in meal.items) {
        totalGrams += (it.estimatedGrams > 0 ? it.estimatedGrams : 100) * mult;
      }
      if (totalGrams <= 0) totalGrams = 100 * mult;

      final factor = totalGrams > 0 ? (100.0 / totalGrams) : 1.0;
      final cal100 = totalKcal * factor;
      final p100 = totalP * factor;
      final c100 = totalC * factor;
      final f100 = totalF * factor;
      final fiber100 = totalFiber * factor;

      final food = Food(
        name: dishName,
        calories: cal100,
        protein: p100,
        carbs: c100,
        fat: f100,
        fiber: fiber100,
        unit: 'g',
        baseAmount: 100,
        isSystem: false,
      );

      final timeStr = DateFormat('HH:mm').format(DateTime.now());
      final appDb = AppDb.instance;
      final db = await appDb.db;
      final rawPhotoPath = _capturedImage?.path;
      final alreadyPersisted =
          rawPhotoPath != null && rawPhotoPath.contains('${p.separator}meal_photos${p.separator}');
      final persistedPhotoPath = alreadyPersisted
          ? rawPhotoPath
          : await _persistMealPhoto(rawPhotoPath);
      final category = _selectedMeal;
      final note = 'Logged via Photo Scanner (${meal.source})';

      await db.transaction((txn) async {
        final existing = await appDb.findMatchingFood(food, executor: txn);
        final foodId = existing?.id ?? await appDb.insertFood(food, executor: txn);
        await appDb.insertLog(
          LogEntry(
            date: widget.date,
            foodId: foodId,
            grams: totalGrams,
            unit: 'g',
            baseAmount: 100,
            label: category,
            time: timeStr,
            foodName: dishName,
            calories100: cal100,
            protein100: p100,
            carbs100: c100,
            fat100: f100,
            fiber100: fiber100,
            imagePath: persistedPhotoPath,
            notes: note,
          ),
          executor: txn,
        );
        if (widget.draftId != null) {
          await txn.delete(
            'photo_drafts',
            where: 'id = ?',
            whereArgs: [widget.draftId],
          );
        }
      });

      if (_currentEmbedding != null && _currentEmbedding!.isNotEmpty) {
        await VisualMemoryService.instance.rememberMeal(
          embedding: _currentEmbedding!,
          foodName: dishName,
          calories100: cal100,
          protein100: p100,
          carbs100: c100,
          fat100: f100,
          fiber100: fiber100,
          defaultGrams: totalGrams,
        );
      }

      widget.onLogged();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.teal.shade700,
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Logged $dishName (${totalKcal.round()} kcal) to $_selectedMeal!',
                  ),
                ),
              ],
            ),
          ),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to log meal: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final meal = _estimatedMeal;
    final mult = _portionMultiplier;
    final queryText = _dishNameController.text.trim();

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.camera_alt_outlined, size: 22),
            SizedBox(width: 8),
            Text('Photo Food Scanner'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            tooltip: 'Pick from Gallery',
            onPressed: _isAnalyzing || _isSaving
                ? null
                : () => _pickImage(ImageSource.gallery),
          ),
          IconButton(
            icon: const Icon(Icons.camera_alt_outlined),
            tooltip: 'Take Food Photo',
            onPressed: _isAnalyzing || _isSaving
                ? null
                : () => _pickImage(ImageSource.camera),
          ),
          PopupMenuButton<String>(
            tooltip: 'More options',
            onSelected: (value) async {
              final messenger = ScaffoldMessenger.of(context);
              if (value == 'ocr') {
                await _scanNutritionLabel();
              } else if (value == 'clear_memory') {
                await VisualMemoryService.instance.clearAll();
                if (!mounted) return;
                setState(() => _visualMemoryMatches = const []);
                messenger.showSnackBar(
                  const SnackBar(
                    content: Text('Cleared saved visual meal memory.'),
                  ),
                );
              }
            },
            itemBuilder: (_) => const [
              PopupMenuItem(
                value: 'ocr',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.document_scanner_outlined),
                  title: Text('Scan Nutrition Label (OCR)'),
                ),
              ),
              PopupMenuItem(
                value: 'clear_memory',
                child: ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.delete_sweep_outlined),
                  title: Text('Clear visual memory'),
                ),
              ),
            ],
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _buildCameraViewfinder(theme),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Wrap(
                spacing: 8,
                runSpacing: 6,
                children: [
                  OutlinedButton.icon(
                    onPressed: _isAnalyzing || _isSaving || _isScanningLabel
                        ? null
                        : () => _scanNutritionLabel(
                              existingPath: _capturedImage?.path,
                            ),
                    icon: const Icon(Icons.document_scanner_outlined, size: 17),
                    label: Text(
                      _capturedImage == null
                          ? 'Scan nutrition label'
                          : 'Read label from photo',
                    ),
                  ),
                  if (_capturedImage != null && widget.draftId == null)
                    OutlinedButton.icon(
                      onPressed: _isSavingDraft || _isSaving
                          ? null
                          : _saveDraftForLater,
                      icon: _isSavingDraft
                          ? const SizedBox(
                              width: 14,
                              height: 14,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.bookmark_add_outlined, size: 17),
                      label: const Text('Save draft for later'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_hasScanned &&
                      !_isAnalyzing &&
                      _visualMemoryMatches.isNotEmpty) ...[
                    _buildVisualMemoryBanner(theme),
                    const SizedBox(height: 12),
                  ],

                  if (_hasScanned && !_isAnalyzing && !_isFoodDetected) ...[
                    _buildNonFoodAlertCard(theme),
                    const SizedBox(height: 16),
                  ],

                  if (_hasScanned && !_isAnalyzing && _isFoodDetected) ...[
                    _buildFoodVerifiedBanner(theme),
                    if (_suggestedMatches.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildSuggestedMatchesRow(theme),
                    ],
                    const SizedBox(height: 14),
                  ],

                  // Dish name editor — renaming preserves current macro breakdown
                  TextField(
                    controller: _dishNameController,
                    readOnly: _isSaving,
                    onChanged: (_) => setState(() {
                      _isBarcodeMatch = false;
                    }),
                    decoration: InputDecoration(
                      labelText: _isFoodDetected && !_isBroadCategory
                          ? 'Food / Dish Name'
                          : 'Enter or Refine Food Name',
                      hintText: 'e.g. Chicken salad, 2 eggs, pasta…',
                      prefixIcon: Icon(
                        _isFoodDetected ? Icons.restaurant : Icons.search,
                        color: _isFoodDetected
                            ? Colors.teal
                            : theme.colorScheme.onSurfaceVariant,
                      ),
                      suffixIcon: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (queryText.isNotEmpty)
                            IconButton(
                              icon: const Icon(Icons.clear, size: 18),
                              tooltip: 'Clear',
                              onPressed: _isSaving
                                  ? null
                                  : () => setState(() {
                                        _estimateRevision++;
                                        _dishNameController.clear();
                                        _estimatedMeal = null;
                                        _usdaCandidates = [];
                                        _barcodeServingGrams = null;
                                        _isBarcodeMatch = false;
                                      }),
                            ),
                          IconButton(
                            icon: const Icon(
                              Icons.auto_awesome,
                              color: Colors.purple,
                            ),
                            tooltip: 'Estimate from name',
                            onPressed: _isSaving || queryText.isEmpty
                                ? null
                                : () {
                                    setState(() {
                                      _isFoodDetected = true;
                                      _isBroadCategory = false;
                                    });
                                    _runEstimation(queryText);
                                  },
                          ),
                        ],
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 12,
                      ),
                    ),
                    onSubmitted: (val) {
                      if (val.trim().isNotEmpty) {
                        setState(() {
                          _isFoodDetected = true;
                          _isBroadCategory = false;
                        });
                        _runEstimation(val);
                      }
                    },
                  ),

                  // Online USDA lookup stays accessible whenever text is entered
                  if (queryText.isNotEmpty && !_isAnalyzing) ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton.icon(
                        onPressed: _isSearchingUsda
                            ? null
                            : () => _searchUsdaOnline(queryText),
                        icon: _isSearchingUsda
                            ? const SizedBox(
                                width: 15,
                                height: 15,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.public, size: 17),
                        label: Text(
                          _isSearchingUsda
                              ? 'Searching USDA…'
                              : 'Search "$queryText" on USDA (online)',
                        ),
                      ),
                    ),
                  ],

                  if (_usdaCandidates.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    for (final cand in _usdaCandidates)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            cand.name,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                          subtitle: Text(cand.macroSummary),
                          trailing: const Icon(
                            Icons.add_circle_outline,
                            color: Colors.teal,
                          ),
                          onTap: () => _selectUsdaResult(cand),
                        ),
                      ),
                  ],

                  const SizedBox(height: 12),

                  if (!_hasScanned && _recentFoods.isNotEmpty) ...[
                    Text(
                      'Recent foods (1-tap reuse):',
                      style: theme.textTheme.labelMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 6),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _recentFoods.map((food) {
                          return Padding(
                            padding: const EdgeInsets.only(right: 8.0),
                            child: ActionChip(
                              avatar: const Icon(Icons.history, size: 16),
                              label: Text(food.name),
                              onPressed: () => _selectRecentFood(food),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                    const SizedBox(height: 12),
                  ],

                  Text(
                    'Or choose a preset dish:',
                    style: theme.textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _quickDishPresets.map((preset) {
                        final isSelected =
                            _dishNameController.text == preset['name'];
                        return Padding(
                          padding: const EdgeInsets.only(right: 8.0),
                          child: FilterChip(
                            avatar: Text(
                              preset['icon'] as String,
                              style: const TextStyle(fontSize: 14),
                            ),
                            label: Text(preset['name'] as String),
                            selected: isSelected,
                            onSelected: (_) {
                              setState(() {
                                _hasScanned = true;
                                _isFoodDetected = true;
                                _isBroadCategory = false;
                                _isBarcodeMatch = false;
                                _barcodeServingGrams = null;
                                _usdaCandidates = [];
                                _dishNameController.text =
                                    preset['name'] as String;
                              });
                              _runEstimation(preset['query'] as String);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Portion controls
                  if (meal != null && meal.items.isNotEmpty) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: theme.colorScheme.outlineVariant
                              .withValues(alpha: 0.6),
                        ),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Portion Size:',
                                style: TextStyle(
                                  fontWeight: FontWeight.bold,
                                  fontSize: 13,
                                ),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.teal.withValues(alpha: 0.16),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${(_portionMultiplier * 100).round()}% Serving',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.bold,
                                    color: Colors.teal,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              _buildPortionChip(theme, '0.5x', 0.5, 'Light'),
                              const SizedBox(width: 6),
                              _buildPortionChip(theme, '0.75x', 0.75, 'Small'),
                              const SizedBox(width: 6),
                              _buildPortionChip(theme, '1.0x', 1.0, 'Regular'),
                              const SizedBox(width: 6),
                              _buildPortionChip(theme, '1.25x', 1.25, 'Hearty'),
                              const SizedBox(width: 6),
                              _buildPortionChip(theme, '1.5x', 1.5, 'Large'),
                            ],
                          ),
                          if (_isBarcodeMatch &&
                              _barcodeServingGrams != null &&
                              (_barcodeServingGrams! - 100).abs() > 1) ...[
                            const SizedBox(height: 8),
                            ActionChip(
                              avatar: const Icon(
                                Icons.straighten,
                                size: 16,
                              ),
                              label: Text(
                                'Use label serving (${_barcodeServingGrams!.round()} g)',
                              ),
                              onPressed: () {
                                setState(() {
                                  _portionMultiplier =
                                      (_barcodeServingGrams! / 100.0)
                                          .clamp(0.05, 10.0);
                                });
                              },
                            ),
                          ],
                          const SizedBox(height: 8),
                          Slider(
                            value: _portionMultiplier.clamp(0.25, 3.0),
                            min: 0.25,
                            max: 3.0,
                            divisions: 22,
                            label:
                                '${(_portionMultiplier * 100).round()}% (${(meal.items.fold(0.0, (s, i) => s + i.estimatedGrams) * _portionMultiplier).round()} g)',
                            onChanged: _isSaving
                                ? null
                                : (val) =>
                                    setState(() => _portionMultiplier = val),
                          ),
                          _buildPortionAnchors(theme, meal),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  if (_isAnalyzing)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(28.0),
                        child: Column(
                          children: [
                            const CircularProgressIndicator(),
                            const SizedBox(height: 12),
                            Text(_statusMessage),
                          ],
                        ),
                      ),
                    )
                  else if (meal?.items.isEmpty == true) ...[
                    Text(
                      meal!.advice,
                      style: TextStyle(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ] else if (meal != null &&
                      (_isFoodDetected || queryText.isNotEmpty)) ...[
                    _buildNutritionSummaryCard(theme, meal, mult),
                    const SizedBox(height: 8),
                    Text(
                      meal.advice,
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Items on this plate (${meal.items.length})',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        TextButton.icon(
                          onPressed: _isSaving ? null : _showAddIngredientSheet,
                          icon: const Icon(Icons.add, size: 18),
                          label: const Text('Add item'),
                        ),
                      ],
                    ),
                    for (final (index, item) in meal.items.indexed)
                      Card(
                        margin: const EdgeInsets.only(bottom: 6),
                        elevation: 0,
                        color: theme.colorScheme.surfaceContainerHighest
                            .withValues(alpha: 0.35),
                        child: ListTile(
                          dense: true,
                          title: Text(
                            item.name,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                          subtitle: Text(
                            '${(item.estimatedGrams * mult).round()} g • '
                            '${(item.calories * mult).round()} kcal • '
                            'P ${(item.protein * mult).round()}g / '
                            'C ${(item.carbs * mult).round()}g / '
                            'F ${(item.fat * mult).round()}g',
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                icon: const Icon(Icons.edit_outlined, size: 20),
                                tooltip: 'Edit portion (g)',
                                onPressed: _isSaving
                                    ? null
                                    : () => _editPortion(meal, index),
                              ),
                              if (meal.items.length > 1)
                                IconButton(
                                  icon: const Icon(
                                    Icons.close,
                                    size: 18,
                                  ),
                                  tooltip: 'Remove item',
                                  onPressed: _isSaving
                                      ? null
                                      : () => _removeItem(meal, index),
                                ),
                            ],
                          ),
                        ),
                      ),
                    const SizedBox(height: 14),

                    const Text(
                      'Log into Meal Slot:',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 13,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _buildMealCategoryChip(
                          'Breakfast',
                          Icons.wb_sunny_outlined,
                          Colors.amber.shade700,
                        ),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip(
                          'Lunch',
                          Icons.restaurant_outlined,
                          Colors.orange,
                        ),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip(
                          'Dinner',
                          Icons.nights_stay_outlined,
                          Colors.indigo,
                        ),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip(
                          'Snack',
                          Icons.apple_outlined,
                          Colors.teal,
                        ),
                      ],
                    ),
                    const SizedBox(height: 20),

                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                        elevation: 2,
                      ),
                      icon: _isSaving
                          ? const SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(
                                color: Colors.white,
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(Icons.add_task),
                      label: Text(
                        _isSaving
                            ? 'Saving Entry…'
                            : 'Log to $_selectedMeal (${(meal.totalCalories * mult).round()} kcal)',
                        style: const TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      onPressed: _isSaving ? null : _logFoodEntry,
                    ),
                  ] else if (!_hasScanned) ...[
                    _buildPreScanGuideCard(theme),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildCameraViewfinder(ThemeData theme) {
    final hasPhoto = _capturedImage != null;

    return Container(
      height: 260,
      width: double.infinity,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasPhoto && !kIsWeb)
            Image.file(
              File(_capturedImage!.path),
              fit: BoxFit.cover,
              errorBuilder: (_, _, _) => const Center(
                child: Icon(
                  Icons.broken_image_outlined,
                  color: Colors.white54,
                  size: 48,
                ),
              ),
            )
          else
            Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                  colors: [Color(0xFF0F172A), Color(0xFF1E293B)],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.fastfood_outlined,
                      size: 60,
                      color: Colors.white.withValues(alpha: 0.35),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'Photo Food Scanner',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Snap a meal, produce item, or packaged barcode',
                      style: TextStyle(color: Colors.white54, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),

          // Scan bar runs only during active analysis to avoid idle battery drain.
          if (_isAnalyzing)
            AnimatedBuilder(
              animation: _scanAnimController,
              builder: (context, child) {
                return Positioned(
                  top: 25 + (_scanAnimController.value * 185),
                  left: 30,
                  right: 30,
                  child: Container(
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: Colors.tealAccent,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.tealAccent.withValues(alpha: 0.8),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

          if (!hasPhoto || _isAnalyzing)
            Center(
              child: Container(
                width: 280,
                height: 185,
                decoration: BoxDecoration(
                  border: Border.all(
                    color: _hasScanned && !_isFoodDetected && !_isAnalyzing
                        ? Colors.redAccent.withValues(alpha: 0.8)
                        : Colors.white.withValues(alpha: 0.5),
                    width: 2,
                  ),
                  borderRadius: BorderRadius.circular(20),
                ),
              ),
            ),

          Positioned(
            bottom: 12,
            left: 16,
            right: 16,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.tealAccent.shade700,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.camera_alt, size: 18),
                  label: Text(hasPhoto ? 'Retake Photo' : 'Take Photo'),
                  onPressed: _isAnalyzing || _isSaving
                      ? null
                      : () => _pickImage(ImageSource.camera),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    backgroundColor: Colors.black.withValues(alpha: 0.35),
                    side: const BorderSide(color: Colors.white70),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(24),
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 10,
                    ),
                  ),
                  icon: const Icon(Icons.photo_library, size: 16),
                  label: const Text('Gallery'),
                  onPressed: _isAnalyzing || _isSaving
                      ? null
                      : () => _pickImage(ImageSource.gallery),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNonFoodAlertCard(ThemeData theme) {
    final colorScheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: colorScheme.error.withValues(alpha: 0.5),
          width: 1.5,
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: colorScheme.error.withValues(alpha: 0.15),
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  Icons.no_meals_outlined,
                  color: colorScheme.error,
                  size: 24,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No Food Detected in Photo',
                      style: TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 15,
                        color: colorScheme.onErrorContainer,
                      ),
                    ),
                    Text(
                      'Detected: ${_nonFoodCategory ?? "Non-food item"}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: colorScheme.error,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            _nonFoodMessage ??
                'Please retake the photo pointing at food, or type the meal name below.',
            style: TextStyle(
              fontSize: 12,
              color: colorScheme.onErrorContainer,
            ),
          ),
          if (_detectedLabels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Visual tags: ${_detectedLabels.take(4).join(", ")}',
              style: TextStyle(
                fontSize: 11,
                color: colorScheme.onErrorContainer.withValues(alpha: 0.8),
                fontStyle: FontStyle.italic,
              ),
            ),
          ],
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: colorScheme.error,
                foregroundColor: colorScheme.onError,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(10),
                ),
              ),
              icon: const Icon(Icons.camera_alt, size: 16),
              label: const Text('Retake Food Photo'),
              onPressed: () => _pickImage(ImageSource.camera),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFoodVerifiedBanner(ThemeData theme) {
    final isDark = theme.brightness == Brightness.dark;
    final isBroad = _isBroadCategory && !_isBarcodeMatch;
    final accent = isBroad ? Colors.amber : Colors.teal;
    final bgColor = isDark
        ? accent.withValues(alpha: 0.16)
        : (isBroad ? Colors.amber.shade50 : Colors.green.shade50);
    final borderColor = accent.withValues(alpha: 0.5);
    final titleColor = isDark
        ? accent.shade200
        : (isBroad ? Colors.amber.shade900 : Colors.green.shade900);
    final subColor = isDark
        ? theme.colorScheme.onSurfaceVariant
        : (isBroad ? Colors.amber.shade800 : Colors.green.shade700);

    final titleText = _isBarcodeMatch
        ? 'Barcode Match: ${_dishNameController.text}'
        : isBroad
            ? (_dishNameController.text.isEmpty
                ? 'Which food is this?'
                : 'Selected: ${_dishNameController.text}')
            : 'Detected: ${_dishNameController.text}';

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: borderColor),
      ),
      child: Row(
        children: [
          Icon(
            _isBarcodeMatch
                ? Icons.qr_code_2
                : isBroad
                    ? Icons.tips_and_updates_outlined
                    : Icons.check_circle,
            color: accent.shade600,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titleText,
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: titleColor,
                  ),
                ),
                if (isBroad)
                  Text(
                    _suggestedMatches.isEmpty
                        ? 'Enter the food name below to estimate nutrition.'
                        : 'Tap a suggestion below or type the exact dish name.',
                    style: TextStyle(fontSize: 11, color: subColor),
                  )
                else if (_detectedLabels.isNotEmpty)
                  Text(
                    'Tags: ${_detectedLabels.take(3).join(", ")}',
                    style: TextStyle(fontSize: 11, color: subColor),
                  ),
              ],
            ),
          ),
          if (!isBroad && _detectionConfidence > 0)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                '${(_detectionConfidence * 100).round()}% match',
                style: TextStyle(
                  fontSize: 10,
                  fontWeight: FontWeight.bold,
                  color: titleColor,
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSuggestedMatchesRow(ThemeData theme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Top visual matches — tap to estimate nutrition',
          style: TextStyle(
            fontSize: 11,
            fontWeight: FontWeight.w600,
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 6,
          runSpacing: 4,
          children: _suggestedMatches.map((candidate) {
            final selected = _dishNameController.text.trim().toLowerCase() ==
                candidate.toLowerCase();
            final score = _candidateScores[candidate];
            final label = score != null && score > 0
                ? '$candidate · ${(score * 100).round()}%'
                : candidate;
            return ChoiceChip(
              label: Text(label, style: const TextStyle(fontSize: 12)),
              selected: selected,
              onSelected: (_) {
                setState(() {
                  _isFoodDetected = true;
                  _isBarcodeMatch = false;
                  _barcodeServingGrams = null;
                  _dishNameController.text = candidate;
                });
                final query = _detectedCategory == 'Produce'
                    ? '100g $candidate'
                    : candidate;
                _runEstimation(query);
              },
            );
          }).toList(),
        ),
      ],
    );
  }

  Widget _buildVisualMemoryBanner(ThemeData theme) {
    final accent = Colors.indigo;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.auto_fix_high, size: 18, color: accent.shade400),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Looks like a meal you logged before',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 13,
                    color: theme.brightness == Brightness.dark
                        ? accent.shade200
                        : accent.shade900,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _visualMemoryMatches.map((m) {
              final kcal =
                  (m.calories100 * (m.defaultGrams > 0 ? m.defaultGrams : 100) / 100)
                      .round();
              return ActionChip(
                avatar: const Icon(Icons.history, size: 16),
                label: Text(
                  '${m.foodName} · ${(m.similarity * 100).round()}% · $kcal kcal',
                  style: const TextStyle(fontSize: 12),
                ),
                onPressed: () => _selectVisualMemoryMatch(m),
              );
            }).toList(),
          ),
        ],
      ),
    );
  }

  Widget _buildPortionAnchors(ThemeData theme, AiEstimatedMeal meal) {
    final baseGrams =
        meal.items.fold(0.0, (sum, it) => sum + it.estimatedGrams);
    if (baseGrams <= 0) return const SizedBox.shrink();
    final lower = _dishNameController.text.toLowerCase();
    final List<({String label, double grams})> anchors;
    if (RegExp(r'oil|butter|mayo|honey|pesto|dressing|syrup|jam|peanut butter|sauce|tahini|ghee')
        .hasMatch(lower)) {
      anchors = const [
        (label: '1 tsp (~5g)', grams: 5),
        (label: '1 tbsp (~14g)', grams: 14),
        (label: '2 tbsp (~28g)', grams: 28),
      ];
    } else if (RegExp(r'milk|juice|smoothie|coffee|tea|latte|cola|soda|water|soup|shake')
        .hasMatch(lower)) {
      anchors = const [
        (label: '100 ml', grams: 100),
        (label: '1 cup (240 ml)', grams: 240),
        (label: 'Can (330 ml)', grams: 330),
        (label: 'Bottle (500 ml)', grams: 500),
      ];
    } else if (RegExp(r'chicken|steak|beef|salmon|fish|turkey|pork|shrimp|tofu|tuna')
        .hasMatch(lower)) {
      anchors = const [
        (label: '1 palm (~100g)', grams: 100),
        (label: '1.5 palms (~150g)', grams: 150),
        (label: '2 palms (~200g)', grams: 200),
      ];
    } else {
      anchors = const [
        (label: 'Small (~100g)', grams: 100),
        (label: 'Medium (~150g)', grams: 150),
        (label: 'Large (~220g)', grams: 220),
      ];
    }
    return Wrap(
      spacing: 6,
      runSpacing: 4,
      children: anchors
          .map(
            (a) => ActionChip(
              label: Text(a.label, style: const TextStyle(fontSize: 11)),
              visualDensity: VisualDensity.compact,
              onPressed: () {
                setState(() {
                  _portionMultiplier =
                      (a.grams / baseGrams).clamp(0.1, 10.0);
                });
              },
            ),
          )
          .toList(),
    );
  }

  Widget _buildPreScanGuideCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerHighest
            .withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: theme.colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
      ),
      child: Column(
        children: [
          Icon(
            Icons.center_focus_strong,
            size: 36,
            color: Colors.teal.shade500,
          ),
          const SizedBox(height: 10),
          const Text(
            'Ready to Log Faster',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 4),
          Text(
            'Take a clear photo of a meal, fruit/vegetable, or barcode. Review each item and grams before saving. Offline estimates stay on your device; USDA and barcode lookups connect only when used.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 12,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortionChip(
    ThemeData theme,
    String label,
    double mult,
    String subtitle,
  ) {
    final isSelected = (_portionMultiplier - mult).abs() < 0.05;
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _portionMultiplier = mult),
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? Colors.teal : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(
              color: isSelected
                  ? Colors.teal
                  : theme.colorScheme.outlineVariant,
            ),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: isSelected
                      ? Colors.white
                      : theme.colorScheme.onSurface,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 9,
                  color: isSelected
                      ? Colors.white70
                      : theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildMealCategoryChip(String category, IconData icon, Color color) {
    final isSelected = _selectedMeal.toLowerCase() == category.toLowerCase();
    return Expanded(
      child: InkWell(
        onTap: () => setState(() => _selectedMeal = category),
        borderRadius: BorderRadius.circular(10),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            color: isSelected ? color : color.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: color.withValues(alpha: isSelected ? 1.0 : 0.35),
            ),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 15, color: isSelected ? Colors.white : color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  category,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: isSelected ? Colors.white : color,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNutritionSummaryCard(
    ThemeData theme,
    AiEstimatedMeal meal,
    double mult,
  ) {
    final cal = (meal.totalCalories * mult).round();
    final p = (meal.totalProtein * mult).toStringAsFixed(1);
    final c = (meal.totalCarbs * mult).toStringAsFixed(1);
    final f = (meal.totalFat * mult).toStringAsFixed(1);
    final fiber = (meal.totalFiber * mult).toStringAsFixed(1);
    final isVerifiedExternal = meal.source.contains('barcode') ||
        meal.source.contains('USDA') ||
        meal.source.contains('library');
    final badgeColor = isVerifiedExternal ? Colors.teal : Colors.amber.shade700;

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.local_fire_department,
                  color: Colors.orange,
                  size: 22,
                ),
                const SizedBox(width: 6),
                const Expanded(
                  child: Text(
                    'Nutrition Breakdown',
                    style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15),
                  ),
                ),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: badgeColor.withValues(alpha: 0.14),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    meal.source,
                    style: TextStyle(
                      color: badgeColor,
                      fontSize: 10,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.1),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Calories',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                        Text(
                          '$cal',
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.bold,
                            color: Colors.orange,
                          ),
                        ),
                        Text(
                          'kcal',
                          style: TextStyle(
                            fontSize: 11,
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox(theme, 'Protein', '${p}g', Colors.blue),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox(theme, 'Carbs', '${c}g', Colors.teal),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox(
                    theme,
                    'Fat',
                    '${f}g',
                    Colors.amber.shade700,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerRight,
              child: Text(
                'Dietary Fiber: ${fiber}g',
                style: TextStyle(
                  fontSize: 11,
                  color: theme.colorScheme.onSurfaceVariant,
                  fontStyle: FontStyle.italic,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMacroBox(
    ThemeData theme,
    String label,
    String value,
    Color color,
  ) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: color,
            ),
          ),
        ],
      ),
    );
  }
}

class _AddIngredientSheet extends StatefulWidget {
  final AiMealItem Function(Food food, {double? overrideGrams}) foodToMealItem;

  const _AddIngredientSheet({required this.foodToMealItem});

  @override
  State<_AddIngredientSheet> createState() => _AddIngredientSheetState();
}

class _AddIngredientSheetState extends State<_AddIngredientSheet> {
  final TextEditingController _queryController = TextEditingController();
  bool _searchingUsda = false;
  List<Food> _localMatches = [];
  List<FoodSearchResult> _usdaMatches = [];
  String? _statusNote;

  static const _quickExtras = [
    '1 tbsp olive oil',
    '1 tbsp butter',
    '1 tbsp mayo',
    '1 tbsp honey',
    '30g cheese',
    '1 slice bread',
    '1 egg',
    '100g rice',
  ];

  @override
  void dispose() {
    _queryController.dispose();
    super.dispose();
  }

  Future<void> _onQueryChanged(String value) async {
    final clean = value.trim();
    if (clean.length < 2) {
      setState(() {
        _localMatches = [];
        _usdaMatches = [];
        _statusNote = null;
      });
      return;
    }
    try {
      final matches = await AppDb.instance.getActiveFoods(query: clean);
      if (!mounted || _queryController.text.trim() != clean) return;
      setState(() => _localMatches = matches.take(5).toList());
    } catch (_) {
      // Ignore DB lookup errors while typing
    }
  }

  Future<void> _addFromHeuristic(String text) async {
    final clean = text.trim();
    if (clean.isEmpty) return;
    final meal = await AiNutritionEstimator.instance.estimateMeal(clean);
    if (!mounted) return;
    if (meal.items.isEmpty) {
      setState(() {
        _statusNote =
            'No local match for "$clean". Try searching USDA online below.';
      });
      return;
    }
    if (meal.items.length == 1) {
      Navigator.of(context).pop(meal.items.first);
      return;
    }
    // Combine multi-word heuristic input into one single reviewable plate line item
    final totalGrams = meal.items.fold(0.0, (s, i) => s + i.estimatedGrams);
    Navigator.of(context).pop(
      AiMealItem(
        name: clean,
        estimatedGrams: totalGrams > 0 ? totalGrams : 100,
        calories: meal.totalCalories,
        protein: meal.totalProtein,
        carbs: meal.totalCarbs,
        fat: meal.totalFat,
        fiber: meal.totalFiber,
      ),
    );
  }

  Future<void> _searchUsda() async {
    final clean = _queryController.text.trim();
    if (clean.isEmpty || _searchingUsda) return;
    setState(() {
      _searchingUsda = true;
      _usdaMatches = [];
      _statusNote = null;
    });
    try {
      final results = await searchFoodsOnline(clean);
      if (!mounted) return;
      setState(() {
        _usdaMatches = results.take(5).toList();
        _searchingUsda = false;
        if (results.isEmpty) {
          _statusNote = 'No USDA matches found for "$clean".';
        }
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _searchingUsda = false;
        _statusNote = '$e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    final query = _queryController.text.trim();

    return Padding(
      padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + bottomInset),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Add item to plate',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _queryController,
              autofocus: true,
              onChanged: _onQueryChanged,
              onSubmitted: _addFromHeuristic,
              decoration: InputDecoration(
                hintText: 'e.g. 1 tbsp olive oil, 150ml milk, hummus…',
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                ),
                suffixIcon: IconButton(
                  icon: const Icon(Icons.add_circle, color: Colors.teal),
                  tooltip: 'Add estimate',
                  onPressed: () => _addFromHeuristic(query),
                ),
              ),
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: _quickExtras
                  .map(
                    (extra) => ActionChip(
                      label: Text(extra, style: const TextStyle(fontSize: 12)),
                      onPressed: () => _addFromHeuristic(extra),
                    ),
                  )
                  .toList(),
            ),
            if (query.isNotEmpty) ...[
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: _searchingUsda ? null : _searchUsda,
                icon: _searchingUsda
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.public, size: 17),
                label: Text(
                  _searchingUsda
                      ? 'Searching USDA…'
                      : 'Search "$query" on USDA (online)',
                ),
              ),
            ],
            if (_statusNote != null) ...[
              const SizedBox(height: 8),
              Text(
                _statusNote!,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.onSurfaceVariant,
                ),
              ),
            ],
            if (_localMatches.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'From your food library',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              for (final food in _localMatches)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(food.name),
                  subtitle: Text(
                    '${food.calories.round()} kcal / ${food.baseAmount.round()} ${food.unit}',
                  ),
                  trailing: const Icon(Icons.add, color: Colors.teal),
                  onTap: () => Navigator.of(context)
                      .pop(widget.foodToMealItem(food)),
                ),
            ],
            if (_usdaMatches.isNotEmpty) ...[
              const SizedBox(height: 10),
              Text(
                'USDA FoodData Central (per 100g)',
                style: Theme.of(context).textTheme.labelSmall,
              ),
              for (final cand in _usdaMatches)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    cand.name,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(cand.macroSummary),
                  trailing: const Icon(Icons.add, color: Colors.teal),
                  onTap: () => Navigator.of(context).pop(
                    AiMealItem(
                      name: cand.name,
                      estimatedGrams: 100,
                      calories: cand.calories,
                      protein: cand.protein,
                      carbs: cand.carbs,
                      fat: cand.fat,
                      fiber: cand.fiber,
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}
