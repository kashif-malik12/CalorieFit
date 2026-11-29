class HealthSyncService {
  /// Calculates calories burned from step count based on average walking cadence and weight (approx 0.04 kcal / step).
  double calculateCaloriesFromSteps(int steps, {double weightKg = 70.0}) {
    // Standard estimation: ~0.04 kcal per step for a 70kg individual, adjusted proportionally
    final factor = 0.04 * (weightKg / 70.0);
    return double.parse((steps * factor).toStringAsFixed(1));
  }

  /// Estimates walking distance in kilometers from step count (avg 0.762 meters per step).
  double calculateDistanceKm(int steps) {
    return double.parse(((steps * 0.762) / 1000).toStringAsFixed(2));
  }
}
