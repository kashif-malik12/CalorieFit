import 'package:flutter/material.dart';
import 'package:intl/intl.dart';

import 'exercise_screen.dart';

class HealthSyncScreen extends StatelessWidget {
  const HealthSyncScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Health Connect')),
      body: ListView(
        padding: const EdgeInsets.all(20),
        children: [
          Text(
            'Connection unavailable',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 12),
          const Text(
            'CalorieFit does not sync with Health Connect in this build. You can add activity and steps manually.',
          ),
          const SizedBox(height: 16),
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: FilledButton.icon(
              icon: const Icon(Icons.directions_walk),
              label: const Text('Log activity'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => ExerciseScreen(
                    date: DateFormat('yyyy-MM-dd').format(DateTime.now()),
                    onUpdated: () {},
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
