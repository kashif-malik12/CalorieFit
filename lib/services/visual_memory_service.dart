import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';
import '../data/db.dart';

class VisualMemoryMatch {
  final int id;
  final String foodName;
  final double calories100;
  final double protein100;
  final double carbs100;
  final double fat100;
  final double fiber100;
  final double defaultGrams;
  final double similarity;
  final int hits;

  const VisualMemoryMatch({
    required this.id,
    required this.foodName,
    required this.calories100,
    required this.protein100,
    required this.carbs100,
    required this.fat100,
    required this.fiber100,
    required this.defaultGrams,
    required this.similarity,
    required this.hits,
  });
}

/// On-device visual memory matching confirmed meal embeddings locally using
/// cosine similarity. Nothing ever leaves the device.
class VisualMemoryService {
  VisualMemoryService._();
  static final VisualMemoryService instance = VisualMemoryService._();

  static const double kMinMatchSimilarity = 0.80;
  static const int kMaxEntries = 200;

  static String encodeEmbedding(List<double> embedding) {
    final f32 = Float32List(embedding.length);
    for (var i = 0; i < embedding.length; i++) {
      f32[i] = embedding[i];
    }
    return base64Encode(f32.buffer.asUint8List());
  }

  static Float32List? decodeEmbedding(String encoded) {
    try {
      final bytes = base64Decode(encoded);
      if (bytes.isEmpty || bytes.length % 4 != 0) return null;
      return bytes.buffer.asFloat32List(bytes.offsetInBytes, bytes.length ~/ 4);
    } catch (_) {
      return null;
    }
  }

  static double cosineSimilarity(List<double> a, List<double> b) {
    if (a.length != b.length || a.isEmpty) return 0.0;
    double dot = 0.0;
    double normA = 0.0;
    double normB = 0.0;
    for (var i = 0; i < a.length; i++) {
      final x = a[i];
      final y = b[i];
      dot += x * y;
      normA += x * x;
      normB += y * y;
    }
    if (normA <= 0 || normB <= 0) return 0.0;
    return (dot / math.sqrt(normA * normB)).clamp(-1.0, 1.0);
  }

  Future<List<VisualMemoryMatch>> findMatches(
    List<double> embedding, {
    int limit = 3,
    double minSimilarity = kMinMatchSimilarity,
  }) async {
    if (embedding.isEmpty) return const [];
    try {
      final rows = await AppDb.instance.getVisualMemoryRows();
      final matches = <VisualMemoryMatch>[];
      for (final row in rows) {
        final rawVec = row['embedding_b64'] as String?;
        if (rawVec == null || rawVec.isEmpty) continue;
        final stored = decodeEmbedding(rawVec);
        if (stored == null || stored.length != embedding.length) continue;
        final sim = cosineSimilarity(embedding, stored);
        if (sim >= minSimilarity) {
          matches.add(
            VisualMemoryMatch(
              id: (row['id'] as num).toInt(),
              foodName: (row['food_name'] as String?) ?? 'Saved meal',
              calories100: ((row['calories_100'] as num?) ?? 0).toDouble(),
              protein100: ((row['protein_100'] as num?) ?? 0).toDouble(),
              carbs100: ((row['carbs_100'] as num?) ?? 0).toDouble(),
              fat100: ((row['fat_100'] as num?) ?? 0).toDouble(),
              fiber100: ((row['fiber_100'] as num?) ?? 0).toDouble(),
              defaultGrams: ((row['default_grams'] as num?) ?? 100).toDouble(),
              similarity: sim,
              hits: ((row['hits'] as num?) ?? 1).toInt(),
            ),
          );
        }
      }
      matches.sort((a, b) => b.similarity.compareTo(a.similarity));
      return matches.take(limit).toList();
    } catch (_) {
      return const [];
    }
  }

  Future<void> rememberMeal({
    required List<double> embedding,
    required String foodName,
    required double calories100,
    required double protein100,
    required double carbs100,
    required double fat100,
    required double fiber100,
    required double defaultGrams,
  }) async {
    if (embedding.isEmpty || foodName.trim().isEmpty) return;
    try {
      final cleanName = foodName.trim();
      final existing = await findMatches(
        embedding,
        limit: 1,
        minSimilarity: 0.90,
      );
      if (existing.isNotEmpty &&
          existing.first.foodName.toLowerCase() == cleanName.toLowerCase()) {
        await AppDb.instance.bumpVisualMemoryHit(
          existing.first.id,
          defaultGrams: defaultGrams,
        );
        return;
      }
      await AppDb.instance.saveVisualMemory(
        foodName: cleanName,
        calories100: calories100,
        protein100: protein100,
        carbs100: carbs100,
        fat100: fat100,
        fiber100: fiber100,
        defaultGrams: defaultGrams,
        embeddingB64: encodeEmbedding(embedding),
        maxEntries: kMaxEntries,
      );
    } catch (_) {
      // Non-critical learning hook
    }
  }

  Future<void> clearAll() => AppDb.instance.clearVisualMemory();
}
