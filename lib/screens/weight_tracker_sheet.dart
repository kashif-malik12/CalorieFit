import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/db.dart';
import '../data/models.dart';
import '../services/app_localization.dart';
import '../settings/target_settings.dart';

// ---------------- WEIGHT TRACKER ----------------

Future<void> showWeightTracker(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
    ),
    builder: (ctx) => const _WeightTrackerSheet(),
  );
}

class _WeightTrackerSheet extends StatefulWidget {
  const _WeightTrackerSheet();

  @override
  State<_WeightTrackerSheet> createState() => _WeightTrackerSheetState();
}

class _WeightTrackerSheetState extends State<_WeightTrackerSheet> {
  final _weightCtrl = TextEditingController();
  final _notesCtrl = TextEditingController();
  String _unit = 'kg';
  final String _date = DateFormat('yyyy-MM-dd').format(DateTime.now());
  List<WeightLog> _logs = [];
  bool _isLoading = true;
  bool _isSaving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _loadLogs();
  }

  Future<void> _loadLogs() async {
    setState(() => _isLoading = true);
    final logs = await AppDb.instance.getWeightLogs();
    final preferredUnit = await TargetSettings.getWeightUnit();
    if (mounted) {
      setState(() {
        _logs = logs;
        _isLoading = false;
        if (_weightCtrl.text.isEmpty) {
          _unit =
              preferredUnit ??
              (logs.isNotEmpty && logs.first.unit != 'kg' ? 'lbs' : 'kg');
        }
      });
    }
  }

  @override
  void dispose() {
    _weightCtrl.dispose();
    _notesCtrl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final weight = double.tryParse(
      _weightCtrl.text.trim().replaceAll(',', '.'),
    );
    if (weight == null || !weight.isFinite || weight <= 0) {
      setState(() => _error = 'invalid_weight'.tr());
      return;
    }
    setState(() {
      _error = null;
      _isSaving = true;
    });
    try {
      final notes = _notesCtrl.text.trim();
      await AppDb.instance.insertWeightLog(
        date: _date,
        weight: weight,
        unit: _unit,
        notes: notes.isEmpty ? null : notes,
      );
      if (!mounted) return;
      _weightCtrl.clear();
      _notesCtrl.clear();
      await _loadLogs();
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not save the weight entry.');
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    WeightLog? latest = _logs.isNotEmpty ? _logs.first : null;
    WeightLog? previous = _logs.length > 1 ? _logs[1] : null;
    double? diff;
    if (latest != null && previous != null) {
      diff = latest.weight - previous.inUnit(latest.unit);
    }

    return Padding(
      padding: EdgeInsets.only(
        left: 20,
        right: 20,
        top: 20,
        bottom: MediaQuery.of(context).viewInsets.bottom + 20,
      ),
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                const Icon(
                  Icons.monitor_weight,
                  color: Colors.purple,
                  size: 28,
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    'weight_tracker'.tr(),
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close),
                  onPressed: () => Navigator.pop(context),
                ),
              ],
            ),
            const SizedBox(height: 12),
            if (latest != null)
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: Colors.purple.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Text(
                          'Latest Weight',
                          style: TextStyle(fontSize: 12, color: Colors.black54),
                        ),
                        Text(
                          '${latest.weight} ${latest.unit}',
                          style: const TextStyle(
                            fontSize: 22,
                            fontWeight: FontWeight.bold,
                            color: Colors.purple,
                          ),
                        ),
                        Text(
                          latest.date,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Colors.black45,
                          ),
                        ),
                      ],
                    ),
                    if (diff != null)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 10,
                          vertical: 6,
                        ),
                        decoration: BoxDecoration(
                          color: diff <= 0
                              ? Colors.green.withValues(alpha: 0.2)
                              : Colors.orange.withValues(alpha: 0.2),
                          borderRadius: BorderRadius.circular(16),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              diff <= 0
                                  ? Icons.arrow_downward
                                  : Icons.arrow_upward,
                              size: 16,
                              color: diff <= 0 ? Colors.green : Colors.orange,
                            ),
                            const SizedBox(width: 4),
                            Text(
                              '${diff.abs().toStringAsFixed(1)} ${latest.unit}',
                              style: TextStyle(
                                fontWeight: FontWeight.bold,
                                color: diff <= 0
                                    ? Colors.green[800]
                                    : Colors.orange[800],
                              ),
                            ),
                          ],
                        ),
                      ),
                  ],
                ),
              ),
            const SizedBox(height: 16),
            const Text(
              'Log Today\'s Weight',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  flex: 3,
                  child: TextField(
                    controller: _weightCtrl,
                    keyboardType: const TextInputType.numberWithOptions(
                      decimal: true,
                    ),
                    decoration: InputDecoration(
                      labelText: 'weight'.tr(),
                      errorText: _error,
                      border: const OutlineInputBorder(),
                      suffixText: _unit,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  flex: 2,
                  child: DropdownButtonFormField<String>(
                    value: _unit,
                    decoration: const InputDecoration(
                      border: OutlineInputBorder(),
                      contentPadding: EdgeInsets.symmetric(horizontal: 10),
                    ),
                    items: const [
                      DropdownMenuItem(value: 'kg', child: Text('kg')),
                      DropdownMenuItem(value: 'lbs', child: Text('lbs')),
                    ],
                    onChanged: _isSaving
                        ? null
                        : (v) async {
                            if (v == null) return;
                            setState(() => _unit = v);
                            await TargetSettings.setWeightUnit(v);
                          },
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _notesCtrl,
              decoration: const InputDecoration(
                labelText: 'Notes (e.g. morning, fasting)',
                border: OutlineInputBorder(),
                prefixIcon: Icon(Icons.note_alt_outlined),
              ),
            ),
            const SizedBox(height: 12),
            FilledButton.icon(
              icon: const Icon(Icons.add),
              label: Text('save_weight'.tr()),
              onPressed: _isSaving || _isLoading ? null : _save,
            ),
            const SizedBox(height: 16),
            const Text(
              'History',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
            ),
            const SizedBox(height: 8),
            if (_isLoading)
              const Center(child: CircularProgressIndicator())
            else if (_logs.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 16),
                child: Center(
                  child: Text(
                    'No weight logs yet. Log your first weight above!',
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: const BoxConstraints(maxHeight: 220),
                child: ListView.separated(
                  shrinkWrap: true,
                  itemCount: _logs.length,
                  separatorBuilder: (context, index) =>
                      const Divider(height: 1),
                  itemBuilder: (_, i) {
                    final item = _logs[i];
                    return ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(
                        '${item.weight} ${item.unit}',
                        style: const TextStyle(fontWeight: FontWeight.bold),
                      ),
                      subtitle: Text(
                        '${item.date}${item.notes != null ? " • ${item.notes}" : ""}',
                      ),
                      trailing: IconButton(
                        icon: const Icon(Icons.delete_outline, size: 18),
                        onPressed: () async {
                          if (item.id != null) {
                            await AppDb.instance.deleteWeightLog(item.id!);
                            await _loadLogs();
                          }
                        },
                      ),
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }
}
