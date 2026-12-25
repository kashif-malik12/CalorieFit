/// Parses raw OCR text from a packaged food Nutrition Facts / Nutritional
/// Information label (US, UK, EU, FR) completely offline.
class ParsedNutritionLabel {
  final double? calories;
  final double? protein;
  final double? carbs;
  final double? fat;
  final double? fiber;
  final double? sugar;
  final double? sodiumMg;
  final double? servingGrams;
  final bool isPer100g;
  final String rawText;

  const ParsedNutritionLabel({
    this.calories,
    this.protein,
    this.carbs,
    this.fat,
    this.fiber,
    this.sugar,
    this.sodiumMg,
    this.servingGrams,
    this.isPer100g = true,
    required this.rawText,
  });

  bool get hasAnyMacro =>
      calories != null || protein != null || carbs != null || fat != null;

  bool get isUsable => calories != null && (protein != null || carbs != null || fat != null);

  /// Converts parsed values to a per-100g basis when a serving weight is known.
  ParsedNutritionLabel normalizedPer100g() {
    if (isPer100g || servingGrams == null || servingGrams! <= 0) return this;
    final factor = 100.0 / servingGrams!;
    double? scale(double? v) => v == null ? null : v * factor;
    return ParsedNutritionLabel(
      calories: scale(calories),
      protein: scale(protein),
      carbs: scale(carbs),
      fat: scale(fat),
      fiber: scale(fiber),
      sugar: scale(sugar),
      sodiumMg: scale(sodiumMg),
      servingGrams: servingGrams,
      isPer100g: true,
      rawText: rawText,
    );
  }
}

class NutritionLabelParser {
  NutritionLabelParser._();

  static ParsedNutritionLabel parse(String rawText) {
    final normalized = rawText
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .replaceAll('’', "'")
        .replaceAll(' ', ' ');
    final lower = normalized.toLowerCase();

    final hasPer100 = RegExp(
      r'\b(?:per|pour|par|pro)\s*100\s*(?:g|ml)\b|\b100\s*(?:g|ml)\b',
    ).hasMatch(lower);
    final hasPerServing = RegExp(
      r'\b(?:per\s+serving|serving\s+size|portion|par\s+portion|pro\s+portion)\b',
    ).hasMatch(lower);
    final isPer100g = hasPer100 || !hasPerServing;

    final servingGrams = _extractServingGrams(lower);
    final calories = _extractCalories(lower);
    final fat = _extractGrams(
      lower,
      r'(?:total\s+fat|fat|lipides?|mati[eè]res?\s+grasses?|fett|grasas?)',
      excludePrefix: r'(?:saturated|trans|polyunsaturated|monounsaturated|satur[eé]s?)',
    );
    final carbs = _extractGrams(
      lower,
      r'(?:total\s+carbohydrate[s]?|carbohydrates?|carbs?|glucides?|kohlenhydrate|hidratos(?:\s+de\s+carbono)?)',
    );
    final fiber = _extractGrams(
      lower,
      r'(?:dietary\s+fiber|dietary\s+fibre|fiber|fibre[s]?|ballaststoffe)',
    );
    final sugar = _extractGrams(
      lower,
      r'(?:total\s+sugars?|sugars?|sucres?|zucker|az[uú]cares?)',
    );
    final protein = _extractGrams(
      lower,
      r'(?:protein[s]?|prot[eé]ines?|eiwei[sß]|prote[ií]nas?)',
    );
    final sodiumMg = _extractSodiumMg(lower);

    return ParsedNutritionLabel(
      calories: calories,
      protein: protein,
      carbs: carbs,
      fat: fat,
      fiber: fiber,
      sugar: sugar,
      sodiumMg: sodiumMg,
      servingGrams: servingGrams,
      isPer100g: isPer100g,
      rawText: rawText,
    );
  }

  static double? _parseNumber(String? raw) {
    if (raw == null) return null;
    final clean = raw.trim().replaceAll(',', '.');
    final value = double.tryParse(clean);
    if (value == null || !value.isFinite || value < 0) return null;
    return value;
  }

  static double? _extractServingGrams(String lower) {
    final patterns = [
      RegExp(
        r'(?:serving\s+size|portion|per\s+serving|par\s+portion)[^\n]{0,30}?\((\d+(?:[.,]\d+)?)\s*(?:g|gr|ml)\)',
      ),
      RegExp(
        r'(?:serving\s+size|portion|per\s+serving|par\s+portion)[^\n\d]{0,20}(\d+(?:[.,]\d+)?)\s*(?:g|gr|ml)\b',
      ),
    ];
    for (final p in patterns) {
      final m = p.firstMatch(lower);
      final v = _parseNumber(m?.group(1));
      if (v != null && v > 0 && v <= 5000) return v;
    }
    return null;
  }

  static double? _extractCalories(String lower) {
    // 1. Explicit "kcal" near energy/calories or standalone first plausible kcal
    final explicitKcal = RegExp(
      r'(?:calories?|energy|[eé]nergie|brennwert|energ[ií]a)[^\n]{0,40}?(\d{1,4}(?:[.,]\d+)?)\s*kcal\b',
    ).firstMatch(lower);
    if (explicitKcal != null) {
      final v = _parseNumber(explicitKcal.group(1));
      if (v != null && v <= 2000) return v;
    }

    // 2. US "Calories 240" (no unit suffix)
    final usCal = RegExp(
      r'\bcalories?\s*[:\-]?\s*(\d{1,4}(?:[.,]\d+)?)\b',
    ).firstMatch(lower);
    if (usCal != null) {
      final v = _parseNumber(usCal.group(1));
      if (v != null && v <= 2000) return v;
    }

    // 3. Any standalone "NNN kcal"
    final anyKcal = RegExp(r'\b(\d{1,4}(?:[.,]\d+)?)\s*kcal\b').firstMatch(lower);
    if (anyKcal != null) {
      final v = _parseNumber(anyKcal.group(1));
      if (v != null && v <= 2000) return v;
    }

    // 4. Fallback: convert kJ to kcal
    final kj = RegExp(r'\b(\d{2,5}(?:[.,]\d+)?)\s*kj\b').firstMatch(lower);
    if (kj != null) {
      final v = _parseNumber(kj.group(1));
      if (v != null && v <= 9000) return v / 4.184;
    }
    return null;
  }

  static double? _extractGrams(
    String lower,
    String labelPattern, {
    String? excludePrefix,
  }) {
    final lines = lower.split('\n');
    final labelRegex = RegExp('\\b$labelPattern\\b');
    final valueRegex = RegExp(r'(\d+(?:[.,]\d+)?)\s*(g|gr|mg)\b');
    final excludeRegex =
        excludePrefix != null ? RegExp('\\b$excludePrefix\\b') : null;

    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (!labelRegex.hasMatch(line)) continue;
      if (excludeRegex != null && excludeRegex.hasMatch(line)) continue;

      final afterLabel = line.substring(labelRegex.firstMatch(line)!.end);
      final sameLine = valueRegex.firstMatch(afterLabel);
      if (sameLine != null) {
        final raw = _parseNumber(sameLine.group(1));
        if (raw != null) {
          final isMg = sameLine.group(2) == 'mg';
          final grams = isMg ? raw / 1000.0 : raw;
          if (grams <= 500) return grams;
        }
      }

      // Some OCR layouts split the label and value onto consecutive lines.
      if (i + 1 < lines.length) {
        final next = valueRegex.firstMatch(lines[i + 1]);
        if (next != null) {
          final raw = _parseNumber(next.group(1));
          if (raw != null) {
            final isMg = next.group(2) == 'mg';
            final grams = isMg ? raw / 1000.0 : raw;
            if (grams <= 500) return grams;
          }
        }
      }
    }
    return null;
  }

  static double? _extractSodiumMg(String lower) {
    final sodiumMatch = RegExp(
      r'\bsodium\b[^\n]{0,20}?(\d+(?:[.,]\d+)?)\s*(mg|g)\b',
    ).firstMatch(lower);
    if (sodiumMatch != null) {
      final raw = _parseNumber(sodiumMatch.group(1));
      if (raw != null) {
        return sodiumMatch.group(2) == 'g' ? raw * 1000.0 : raw;
      }
    }
    // EU labels report salt (sel/salz/sal) in g: 1g salt ≈ 400mg sodium
    final saltMatch = RegExp(
      r'\b(?:salt|sel|salz|sal)\b[^\n]{0,20}?(\d+(?:[.,]\d+)?)\s*(mg|g)\b',
    ).firstMatch(lower);
    if (saltMatch != null) {
      final raw = _parseNumber(saltMatch.group(1));
      if (raw != null) {
        final saltG = saltMatch.group(2) == 'mg' ? raw / 1000.0 : raw;
        return saltG * 400.0;
      }
    }
    return null;
  }
}
