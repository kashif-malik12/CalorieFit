import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:image_picker/image_picker.dart';
import 'package:intl/intl.dart';
import '../data/db.dart';
import '../data/models.dart';
import '../services/ai_nutrition_estimator.dart';
import '../services/barcode_service.dart';
import '../services/food_search.dart';
import '../services/food_vision_service.dart';

class FoodScannerScreen extends StatefulWidget {
  final String date;
  final String? defaultMeal;
  final VoidCallback onLogged;

  const FoodScannerScreen({
    super.key,
    required this.date,
    this.defaultMeal,
    required this.onLogged,
  });

  @override
  State<FoodScannerScreen> createState() => _FoodScannerScreenState();
}

class _FoodScannerScreenState extends State<FoodScannerScreen>
    with SingleTickerProviderStateMixin {
  final ImagePicker _picker = ImagePicker();
  static const _barcodeChannel = MethodChannel('com.caloriefit.app/barcode');
  late final AnimationController _scanAnimController;

  XFile? _capturedImage;
  bool _isAnalyzing = false;
  bool _isSaving = false;
  int _estimateRevision = 0;
  String _selectedMeal = 'Lunch';
  double _portionMultiplier = 1.0;

  // Vision detection states
  bool _hasScanned = false;
  bool _isFoodDetected = false;
  bool _isBroadCategory = false;
  bool _isBarcodeMatch = false;
  String? _detectedCategory;
  String? _nonFoodCategory;
  String? _nonFoodMessage;
  double _detectionConfidence = 0.0;
  List<String> _detectedLabels = [];
  List<String> _suggestedMatches = [];
  List<FoodSearchResult> _usdaCandidates = [];
  bool _isSearchingUsda = false;

  AiEstimatedMeal? _estimatedMeal;
  final TextEditingController _dishNameController = TextEditingController();

  final List<Map<String, dynamic>> _quickDishPresets = [
    {
      'name': 'Grilled Chicken Salad',
      'icon': '🥗',
      'query': '150g grilled chicken breast with mixed greens, tomato, cucumber and 1 tbsp olive oil',
    },
    {
      'name': 'Scrambled Eggs & Toast',
      'icon': '🍳',
      'query': '2 scrambled eggs with 1 slice whole wheat toast and butter',
    },
    {
      'name': 'Avocado Toast',
      'icon': '🥑',
      'query': '2 slices toast with 1 mashed avocado and salt and pepper',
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
      'query': '1 cheeseburger with beef patty, cheddar, lettuce and bun',
    },
    {
      'name': 'Pasta Bolognese',
      'icon': '🍝',
      'query': '150g pasta with 100g beef bolognese sauce and parmesan',
    },
    {
      'name': 'Oatmeal & Fruit Bowl',
      'icon': '🥣',
      'query': '50g oatmeal with 1 cup milk, 1 sliced banana and berries',
    },
    {
      'name': 'Steak & Roasted Potatoes',
      'icon': '🥩',
      'query': '200g grilled steak with 150g roasted potatoes and garlic butter',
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
      duration: const Duration(seconds: 2),
    )..repeat(reverse: true);

    // Auto-detect default meal category from current time if not provided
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
  }

  @override
  void dispose() {
    _scanAnimController.dispose();
    _dishNameController.dispose();
    super.dispose();
  }

  Future<void> _pickImage(ImageSource source) async {
    if (_isSaving || _isAnalyzing) return;
    try {
      final picked = await _picker.pickImage(
        source: source,
        maxWidth: 1200,
        maxHeight: 1200,
        imageQuality: 85,
      );

      if (!mounted) return;
      if (picked != null) {
        final revision = ++_estimateRevision;
        setState(() {
          _dishNameController.clear();
          _capturedImage = picked;
          _isAnalyzing = true;
          _hasScanned = true;
          _isFoodDetected = false;
          _isBroadCategory = false;
          _isBarcodeMatch = false;
          _detectedCategory = null;
          _nonFoodCategory = null;
          _nonFoodMessage = null;
          _suggestedMatches = [];
          _usdaCandidates = [];
          _estimatedMeal = null;
        });

        // If the photo shows a packaged product with a barcode, look it up first.
        if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
          final barcodeMeal = await _tryLookupBarcodeFromPhoto(picked.path);
          if (!mounted || revision != _estimateRevision) return;
          if (barcodeMeal != null) {
            setState(() {
              _isAnalyzing = false;
              _isFoodDetected = true;
              _isBarcodeMatch = true;
              _detectionConfidence = 1.0;
              _detectedLabels = [barcodeMeal.barcodeTag];
              _dishNameController.text = barcodeMeal.title;
              _estimatedMeal = barcodeMeal.meal;
            });
            return;
          }
        }

        // Run ML Vision on the captured photo
        final visionResult = await FoodVisionService.instance.analyzeImageFile(
          File(picked.path),
        );

        if (!mounted || revision != _estimateRevision) return;

        setState(() {
          _isAnalyzing = false;
          _detectedLabels = visionResult.allLabels;
          _detectionConfidence = visionResult.confidence;
          _isBroadCategory = visionResult.isBroadCategory;
          _detectedCategory = visionResult.detectedCategory;
          _suggestedMatches = visionResult.suggestedMatches;

          if (visionResult.isFood) {
            _isFoodDetected = true;
            _dishNameController.text = visionResult.isBroadCategory ? '' : visionResult.detectedFoodName ?? '';
          } else {
            _isFoodDetected = false;
            _nonFoodCategory = visionResult.nonFoodCategory ?? 'Non-Food Item';
            _nonFoodMessage = visionResult.message;
            _dishNameController.text = '';
          }
        });

        if (visionResult.isFood && !visionResult.isBroadCategory &&
            visionResult.detectedFoodName != null) {
          await _runEstimation(visionResult.suggestedQuery ?? visionResult.detectedFoodName!);
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isAnalyzing = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Camera error: $e')),
        );
      }
    }
  }

  Future<({String title, String barcodeTag, AiEstimatedMeal meal})?>
      _tryLookupBarcodeFromPhoto(String path) async {
    try {
      final code = await _barcodeChannel.invokeMethod<String>('readPhoto', {
        'path': path,
      });
      if (code == null || !BarcodeService.isProductCode(code)) return null;
      final product = await BarcodeService.instance.lookupBarcode(code);
      if (product == null) return null;
      final title = product.brand.isNotEmpty
          ? '${product.name} (${product.brand})'
          : product.name;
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
          ),
        ],
        confidence: 'High',
        advice: 'Matched product barcode $code (values per 100g). Adjust portion size below if needed.',
      );
      return (title: title, barcodeTag: 'Barcode $code', meal: meal);
    } catch (_) {
      return null;
    }
  }

  Future<void> _runEstimation(String query) async {
    final clean = query.trim();
    if (clean.isEmpty) return;
    final revision = ++_estimateRevision;

    setState(() {
      _isAnalyzing = true;
      _estimatedMeal = null;
      _usdaCandidates = [];
    });
    try {
      var meal = await AiNutritionEstimator.instance.estimateMeal(clean);
      if (meal.items.isEmpty) {
        meal = await _lookupLocalFoodFallback(clean) ?? meal;
      }
      if (!mounted || revision != _estimateRevision) return;
      setState(() {
        _estimatedMeal = meal;
        _isAnalyzing = false;
      });
    } catch (_) {
      if (!mounted || revision != _estimateRevision) return;
      setState(() => _isAnalyzing = false);
    }
  }

  Future<AiEstimatedMeal?> _lookupLocalFoodFallback(String query) async {
    try {
      final matches = await AppDb.instance.getActiveFoods(query: query);
      if (matches.isEmpty) return null;
      final lower = query.toLowerCase();
      final food = matches.firstWhere(
        (f) => f.name.toLowerCase() == lower,
        orElse: () => matches.first,
      );
      final isGramOrMl = food.unit == 'g' || food.unit == 'ml';
      final grams = isGramOrMl && food.baseAmount > 0 ? food.baseAmount : 100.0;
      return AiEstimatedMeal(
        query: query,
        totalCalories: food.calories,
        totalProtein: food.protein,
        totalCarbs: food.carbs,
        totalFat: food.fat,
        totalFiber: food.fiber,
        items: [
          AiMealItem(
            name: food.name,
            estimatedGrams: grams,
            calories: food.calories,
            protein: food.protein,
            carbs: food.carbs,
            fat: food.fat,
          ),
        ],
        confidence: 'High',
        advice: 'Matched "${food.name}" from your local food library.',
      );
    } catch (_) {
      return null;
    }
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
        _usdaCandidates = results.take(5).toList();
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
    setState(() {
      _isFoodDetected = true;
      _isBroadCategory = false;
      _dishNameController.text = res.name;
      _usdaCandidates = [];
      _estimatedMeal = AiEstimatedMeal(
        query: res.name,
        totalCalories: res.calories,
        totalProtein: res.protein,
        totalCarbs: res.carbs,
        totalFat: res.fat,
        totalFiber: res.fiber,
        items: [
          AiMealItem(
            name: res.name,
            estimatedGrams: 100,
            calories: res.calories,
            protein: res.protein,
            carbs: res.carbs,
            fat: res.fat,
          ),
        ],
        confidence: 'High',
        advice: 'Matched via USDA FoodData Central (per 100g). Adjust portion below if needed.',
      );
    });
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
      if (totalGrams <= 0) totalGrams = 200 * mult;

      // Calculate per 100g base nutrition for Food model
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
      final photoPath = _capturedImage?.path;
      final category = _selectedMeal;

      await db.transaction((txn) async {
        final foodId = await appDb.insertFood(food, executor: txn);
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
          imagePath: photoPath,
          notes: 'Scanned via AI Vision Scanner',
          ),
          executor: txn,
        );
      });

      widget.onLogged();

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: Colors.teal.shade700,
            content: Row(
              children: [
                const Icon(Icons.check_circle, color: Colors.white),
                const SizedBox(width: 8),
                Expanded(child: Text('Logged $dishName (${totalKcal.round()} kcal) to $_selectedMeal!')),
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

    return Scaffold(
      appBar: AppBar(
        title: const Row(
          children: [
            Icon(Icons.camera_alt_outlined, size: 22),
            SizedBox(width: 8),
            Text('AI Food Scanner'),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.photo_library_outlined),
            tooltip: 'Pick from Gallery',
            onPressed: () => _pickImage(ImageSource.gallery),
          ),
          IconButton(
            icon: const Icon(Icons.camera_alt_outlined),
            tooltip: 'Take Food Photo',
            onPressed: () => _pickImage(ImageSource.camera),
          ),
        ],
      ),
      body: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Top Camera / Photo Viewfinder
            _buildCameraViewfinder(theme),

            // Analysis & Detection Section
            Padding(
              padding: const EdgeInsets.all(16.0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  // State 1: Non-food alert card
                  if (_hasScanned && !_isAnalyzing && !_isFoodDetected) ...[
                    _buildNonFoodAlertCard(theme),
                    const SizedBox(height: 16),
                  ],

                  // State 2: Food detected banner
                  if (_hasScanned && !_isAnalyzing && _isFoodDetected) ...[
                    _buildFoodVerifiedBanner(theme),
                    if (_suggestedMatches.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildSuggestedMatchesRow(theme),
                    ],
                    const SizedBox(height: 14),
                  ],

                  // Dish Name & Manual Edit Bar
                  Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: _dishNameController,
                          readOnly: _isSaving,
                          onChanged: (_) => setState(() {
                            _estimateRevision++;
                            _estimatedMeal = null;
                            _isAnalyzing = false;
                            _isBarcodeMatch = false;
                            _usdaCandidates = [];
                          }),
                          decoration: InputDecoration(
                            labelText: _isFoodDetected && !_isBroadCategory ? 'Identified Food / Dish' : 'Enter or Refine Food Name',
                            hintText: 'e.g. Chicken Caesar Salad, Pizza, Apple...',
                            prefixIcon: Icon(
                              _isFoodDetected ? Icons.restaurant : Icons.search,
                              color: _isFoodDetected ? Colors.teal : Colors.grey,
                            ),
                            suffixIcon: IconButton(
                              icon: const Icon(Icons.auto_awesome, color: Colors.purple),
                              tooltip: 'Analyze nutrition',
                              onPressed: () {
                                if (_dishNameController.text.trim().isNotEmpty) {
                                  setState(() {
                                    _isFoodDetected = true;
                                  });
                                  _runEstimation(_dishNameController.text);
                                }
                              },
                            ),
                            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                            contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                          ),
                          onSubmitted: (val) {
                            if (val.trim().isNotEmpty) {
                              setState(() => _isFoodDetected = true);
                              _runEstimation(val);
                            }
                          },
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),

                  // Quick Food Presets Carousel
                  const Text(
                    'Or choose a preset dish:',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black54),
                  ),
                  const SizedBox(height: 6),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    child: Row(
                      children: _quickDishPresets.map((preset) {
                        final isSelected = _dishNameController.text == preset['name'];
                        return Padding(
                          padding: const EdgeInsets.only(right: 8.0),
                          child: FilterChip(
                            avatar: Text(preset['icon'] as String, style: const TextStyle(fontSize: 14)),
                            label: Text(preset['name'] as String),
                            selected: isSelected,
                            onSelected: (_) {
                              setState(() {
                                _isFoodDetected = true;
                                _isBroadCategory = false;
                                _isBarcodeMatch = false;
                                _usdaCandidates = [];
                                _dishNameController.text = preset['name'] as String;
                              });
                              _runEstimation(preset['query'] as String);
                            },
                          ),
                        );
                      }).toList(),
                    ),
                  ),
                  const SizedBox(height: 16),

                  // Portion Multiplier Controls (only visible when food is present)
                  if (_isFoodDetected || meal != null) ...[
                    Container(
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(color: theme.colorScheme.outlineVariant.withOpacity(0.5)),
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              const Text(
                                'Portion Size:',
                                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                              ),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                                decoration: BoxDecoration(
                                  color: Colors.teal.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                child: Text(
                                  '${(_portionMultiplier * 100).round()}% Serving',
                                  style: const TextStyle(fontWeight: FontWeight.bold, color: Colors.teal, fontSize: 12),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              _buildPortionChip('0.5x', 0.5, 'Light'),
                              const SizedBox(width: 6),
                              _buildPortionChip('0.75x', 0.75, 'Small'),
                              const SizedBox(width: 6),
                              _buildPortionChip('1.0x', 1.0, 'Regular'),
                              const SizedBox(width: 6),
                              _buildPortionChip('1.25x', 1.25, 'Hearty'),
                              const SizedBox(width: 6),
                              _buildPortionChip('1.5x', 1.5, 'Large'),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],

                  // Nutritional Breakdown Card
                  if (_isAnalyzing)
                    const Center(
                      child: Padding(
                        padding: EdgeInsets.all(28.0),
                        child: Column(
                          children: [
                            CircularProgressIndicator(),
                            SizedBox(height: 12),
                            Text('Checking the photo and estimating nutrition…'),
                          ],
                        ),
                      ),
                    )
                  else if (meal?.items.isEmpty == true) ...[
                    Text(meal!.advice),
                    const SizedBox(height: 10),
                    if (_dishNameController.text.trim().isNotEmpty)
                      OutlinedButton.icon(
                        onPressed: _isSearchingUsda
                            ? null
                            : () => _searchUsdaOnline(_dishNameController.text),
                        icon: _isSearchingUsda
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(strokeWidth: 2),
                              )
                            : const Icon(Icons.public, size: 18),
                        label: Text(
                          _isSearchingUsda
                              ? 'Searching USDA...'
                              : 'Search "${_dishNameController.text.trim()}" on USDA',
                        ),
                      ),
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
                            trailing: const Icon(Icons.add_circle_outline, color: Colors.teal),
                            onTap: () => _selectUsdaResult(cand),
                          ),
                        ),
                    ],
                  ]
                  else if (meal != null && (_isFoodDetected || _dishNameController.text.isNotEmpty)) ...[
                    _buildNutritionSummaryCard(theme, meal, mult),
                    const SizedBox(height: 8),
                    Text(meal.advice),
                    for (final (index, item) in meal.items.indexed)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(item.name),
                        subtitle: Text('About ${(item.estimatedGrams * mult).round()} g'),
                        trailing: IconButton(
                          icon: const Icon(Icons.edit_outlined),
                          tooltip: 'Edit ingredient portion',
                          onPressed: _isSaving ? null : () => _editPortion(meal, index),
                        ),
                      ),
                    const SizedBox(height: 16),

                    // Meal Category Selector
                    const Text(
                      'Log into Meal Slot:',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _buildMealCategoryChip('Breakfast', Icons.wb_sunny_outlined, Colors.amber.shade700),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip('Lunch', Icons.restaurant_outlined, Colors.orange),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip('Dinner', Icons.nights_stay_outlined, Colors.indigo),
                        const SizedBox(width: 8),
                        _buildMealCategoryChip('Snack', Icons.apple_outlined, Colors.teal),
                      ],
                    ),
                    const SizedBox(height: 20),

                    // 1-Tap Log Meal Button
                    ElevatedButton.icon(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.teal.shade700,
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                        elevation: 2,
                      ),
                      icon: _isSaving
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                          : const Icon(Icons.add_task),
                      label: Text(
                        _isSaving
                            ? 'Saving Entry...'
                            : 'Log to $_selectedMeal (${(meal.totalCalories * mult).round()} kcal)',
                        style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
                      ),
                      onPressed: _isSaving ? null : _logFoodEntry,
                    ),
                  ] else if (!_hasScanned) ...[
                    // Empty state before photo is captured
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

  Future<void> _editPortion(AiEstimatedMeal meal, int index) async {
    final item = meal.items[index];
    final multiplier = _portionMultiplier;
    var input = (item.estimatedGrams * multiplier).toStringAsFixed(1);
    final grams = await showDialog<double>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(item.name),
        content: TextFormField(
          initialValue: input,
          onChanged: (value) => input = value,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(labelText: 'Portion (g)'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('Cancel')),
          TextButton(
            onPressed: () {
              final value = double.tryParse(input.trim().replaceAll(',', '.'));
              if (value != null && value.isFinite && value > 0 && value <= 10000) {
                Navigator.pop(context, value);
              }
            },
            child: const Text('Apply'),
          ),
        ],
      ),
    );
    if (!mounted || grams == null || _estimatedMeal != meal) return;
    final items = List<AiMealItem>.of(meal.items);
    items[index] = item.withGrams(grams / multiplier);
    setState(() => _estimatedMeal = AiEstimatedMeal.fromItems(meal.query, items));
  }

  Widget _buildCameraViewfinder(ThemeData theme) {
    final hasPhoto = _capturedImage != null;

    return Container(
      height: 270,
      width: double.infinity,
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Captured Image or Dark Camera Viewfinder Background
          if (hasPhoto && !kIsWeb)
            Image.file(
              File(_capturedImage!.path),
              fit: BoxFit.cover,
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
                      size: 64,
                      color: Colors.white.withOpacity(0.3),
                    ),
                    const SizedBox(height: 10),
                    const Text(
                      'AI Vision Scanner',
                      style: TextStyle(color: Colors.white70, fontSize: 16, fontWeight: FontWeight.bold),
                    ),
                    const SizedBox(height: 4),
                    const Text(
                      'Point camera at food to identify calories & macros',
                      style: TextStyle(color: Colors.white38, fontSize: 12),
                    ),
                  ],
                ),
              ),
            ),

          // Scanning Reticle & Laser Beam (active when analyzing)
          if (_isAnalyzing || !hasPhoto)
            AnimatedBuilder(
              animation: _scanAnimController,
              builder: (context, child) {
                return Positioned(
                  top: 25 + (_scanAnimController.value * 190),
                  left: 30,
                  right: 30,
                  child: Container(
                    height: 2.5,
                    decoration: BoxDecoration(
                      color: Colors.tealAccent,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.tealAccent.withOpacity(0.8),
                          blurRadius: 8,
                          spreadRadius: 2,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),

          // Reticle Frame Boundary
          Center(
            child: Container(
              width: 290,
              height: 200,
              decoration: BoxDecoration(
                border: Border.all(
                  color: _hasScanned && !_isFoodDetected
                      ? Colors.redAccent.withOpacity(0.8)
                      : Colors.white.withOpacity(0.6),
                  width: 2,
                ),
                borderRadius: BorderRadius.circular(20),
              ),
              child: Stack(
                children: [
                  Positioned(
                    top: 10,
                    left: 10,
                    child: Container(width: 20, height: 20, decoration: BoxDecoration(border: Border(top: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3), left: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3)))),
                  ),
                  Positioned(
                    top: 10,
                    right: 10,
                    child: Container(width: 20, height: 20, decoration: BoxDecoration(border: Border(top: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3), right: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3)))),
                  ),
                  Positioned(
                    bottom: 10,
                    left: 10,
                    child: Container(width: 20, height: 20, decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3), left: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3)))),
                  ),
                  Positioned(
                    bottom: 10,
                    right: 10,
                    child: Container(width: 20, height: 20, decoration: BoxDecoration(border: Border(bottom: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3), right: BorderSide(color: _hasScanned && !_isFoodDetected ? Colors.redAccent : Colors.tealAccent, width: 3)))),
                  ),
                ],
              ),
            ),
          ),

          // Bottom Action Floating Pill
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
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                  ),
                  icon: const Icon(Icons.camera_alt, size: 18),
                  label: Text(hasPhoto ? 'Retake Photo' : 'Capture Food Photo'),
                  onPressed: () => _pickImage(ImageSource.camera),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.white,
                    side: const BorderSide(color: Colors.white70),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  ),
                  icon: const Icon(Icons.photo_library, size: 16),
                  label: const Text('Gallery'),
                  onPressed: () => _pickImage(ImageSource.gallery),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildNonFoodAlertCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.red.shade50,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: Colors.red.shade200, width: 1.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: Colors.red.shade100,
                  shape: BoxShape.circle,
                ),
                child: Icon(Icons.no_meals_outlined, color: Colors.red.shade800, size: 24),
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
                        color: Colors.red.shade900,
                      ),
                    ),
                    Text(
                      'Camera detected: ${_nonFoodCategory ?? "Non-food item"}',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: Colors.red.shade700,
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
                'CalorieFit AI Vision only analyzes food dishes, snacks, and beverages. Please retake the photo pointing at food.',
            style: TextStyle(fontSize: 12, color: Colors.red.shade900),
          ),
          if (_detectedLabels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Detected objects: ${_detectedLabels.take(4).join(", ")}',
              style: TextStyle(fontSize: 11, color: Colors.red.shade700, fontStyle: FontStyle.italic),
            ),
          ],
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: ElevatedButton.icon(
                  style: ElevatedButton.styleFrom(
                    backgroundColor: Colors.red.shade700,
                    foregroundColor: Colors.white,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
                  ),
                  icon: const Icon(Icons.camera_alt, size: 16),
                  label: const Text('Retake Food Photo'),
                  onPressed: () => _pickImage(ImageSource.camera),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildFoodVerifiedBanner(ThemeData theme) {
    final isBroad = _isBroadCategory && !_isBarcodeMatch;
    final bgColor = isBroad ? Colors.amber.shade50 : Colors.green.shade50;
    final borderColor = isBroad ? Colors.amber.shade300 : Colors.green.shade200;
    final iconColor = isBroad ? Colors.amber.shade800 : Colors.green.shade700;
    final titleColor = isBroad ? Colors.amber.shade900 : Colors.green.shade900;
    final subColor = isBroad ? Colors.amber.shade800 : Colors.green.shade700;
    final badgeBg = isBroad ? Colors.amber.shade100 : Colors.green.shade100;

    final titleText = _isBarcodeMatch
        ? 'Barcode Product: ${_dishNameController.text}'
        : isBroad
            ? (_dishNameController.text.isEmpty
                ? 'Which food is this?'
                : 'Your selection: ${_dishNameController.text}')
            : 'Food Recognized: ${_dishNameController.text}';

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
            color: iconColor,
            size: 20,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  titleText,
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13, color: titleColor),
                ),
                if (isBroad)
                  Text(
                    _suggestedMatches.isEmpty
                        ? 'Enter the food name below to estimate nutrition.'
                        : 'Choose a suggestion or type the food name below.',
                    style: TextStyle(fontSize: 11, color: subColor),
                  )
                else if (_detectedLabels.isNotEmpty)
                  Text(
                    'Visual tags: ${_detectedLabels.take(3).join(", ")}',
                    style: TextStyle(fontSize: 11, color: subColor),
                  ),
              ],
            ),
          ),
          if (!isBroad)
            Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: badgeBg,
              borderRadius: BorderRadius.circular(6),
            ),
            child: Text(
              '${(_detectionConfidence * 100).round()}% match',
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.bold, color: titleColor),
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
          'Suggestions — tap to estimate nutrition',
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
            return ChoiceChip(
              label: Text(candidate, style: const TextStyle(fontSize: 12)),
              selected: selected,
              onSelected: (_) {
                setState(() {
                  _isFoodDetected = true;
                  _isBarcodeMatch = false;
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

  Widget _buildPreScanGuideCard(ThemeData theme) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceVariant.withOpacity(0.3),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: theme.colorScheme.outlineVariant.withOpacity(0.4)),
      ),
      child: Column(
        children: [
          Icon(Icons.center_focus_strong, size: 36, color: Colors.teal.shade600),
          const SizedBox(height: 10),
          const Text(
            'Ready to Scan Your Meal',
            style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
          ),
          const SizedBox(height: 4),
          const Text(
            'Center the food in a clear photo. Choose a suggested match or enter the food name to estimate nutrition.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: Colors.black54),
          ),
        ],
      ),
    );
  }

  Widget _buildPortionChip(String label, double mult, String subtitle) {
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
              color: isSelected ? Colors.teal : Colors.grey.shade400,
            ),
          ),
          child: Column(
            children: [
              Text(
                label,
                style: TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 12,
                  color: isSelected ? Colors.white : Colors.black87,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  fontSize: 9,
                  color: isSelected ? Colors.white70 : Colors.black54,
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
            color: isSelected ? color : color.withOpacity(0.08),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: color.withOpacity(isSelected ? 1.0 : 0.3)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, size: 16, color: isSelected ? Colors.white : color),
              const SizedBox(width: 4),
              Text(
                category,
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: isSelected ? Colors.white : color,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildNutritionSummaryCard(ThemeData theme, AiEstimatedMeal meal, double mult) {
    final cal = (meal.totalCalories * mult).round();
    final p = (meal.totalProtein * mult).toStringAsFixed(1);
    final c = (meal.totalCarbs * mult).toStringAsFixed(1);
    final f = (meal.totalFat * mult).toStringAsFixed(1);
    final fiber = (meal.totalFiber * mult).toStringAsFixed(1);

    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                const Row(
                  children: [
                    Icon(Icons.local_fire_department, color: Colors.orange, size: 24),
                    SizedBox(width: 6),
                    Text(
                      'AI Nutrition Scan',
                      style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                    ),
                  ],
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                  decoration: BoxDecoration(
                    color: Colors.green.withOpacity(0.15),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(Icons.verified, color: Colors.green, size: 12),
                      SizedBox(width: 4),
                      Text(
                        'Verified Estimate',
                        style: TextStyle(color: Colors.green, fontSize: 11, fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // Macros Ring / Row
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: Container(
                    padding: const EdgeInsets.all(12),
                    decoration: BoxDecoration(
                      color: Colors.orange.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text('Calories', style: TextStyle(fontSize: 11, color: Colors.black54)),
                        Text(
                          '$cal',
                          style: const TextStyle(fontSize: 26, fontWeight: FontWeight.bold, color: Colors.orange),
                        ),
                        const Text('kcal', style: TextStyle(fontSize: 11, color: Colors.black54)),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox('Protein', '${p}g', Colors.blue),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox('Carbs', '${c}g', Colors.teal),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: _buildMacroBox('Fat', '${f}g', Colors.amber.shade800),
                ),
              ],
            ),
            const SizedBox(height: 8),

            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                Text(
                  'Dietary Fiber: ${fiber}g',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade600, fontStyle: FontStyle.italic),
                ),
              ],
            ),
            const Divider(height: 20),

            // Itemized Components Breakdown
            const Text(
              'Identified Dish Ingredients:',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12, color: Colors.black54),
            ),
            const SizedBox(height: 8),
            Column(
              children: meal.items.map((it) {
                final itCal = (it.calories * mult).round();
                final itGrams = (it.estimatedGrams * mult).round();
                return Padding(
                  padding: const EdgeInsets.symmetric(vertical: 4.0),
                  child: Row(
                    children: [
                      const Icon(Icons.circle, size: 6, color: Colors.teal),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          it.name,
                          style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13),
                        ),
                      ),
                      Text(
                        '${itGrams}g • $itCal kcal (P: ${(it.protein * mult).round()}g)',
                        style: const TextStyle(fontSize: 12, color: Colors.black54),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildMacroBox(String label, String value, Color color) {
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: color.withOpacity(0.08),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(fontSize: 10, color: Colors.black54)),
          const SizedBox(height: 4),
          Text(
            value,
            style: TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: color),
          ),
        ],
      ),
    );
  }
}
