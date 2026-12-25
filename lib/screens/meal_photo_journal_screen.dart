import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import '../data/db.dart';
import 'food_scanner_screen.dart';

class MealJournalItem {
  final int id;
  final String date;
  final String time;
  final String mealLabel;
  final String foodName;
  final double grams;
  final double calories;
  final double protein;
  final double carbs;
  final double fat;
  final String? imagePath;
  final bool imageExists;

  const MealJournalItem({
    required this.id,
    required this.date,
    required this.time,
    required this.mealLabel,
    required this.foodName,
    required this.grams,
    required this.calories,
    required this.protein,
    required this.carbs,
    required this.fat,
    this.imagePath,
    this.imageExists = false,
  });
}

class _PhotoDraftItem {
  final int id;
  final String date;
  final String mealLabel;
  final String imagePath;
  final String? note;
  final bool imageExists;

  const _PhotoDraftItem({
    required this.id,
    required this.date,
    required this.mealLabel,
    required this.imagePath,
    this.note,
    required this.imageExists,
  });
}

class MealPhotoJournalScreen extends StatefulWidget {
  const MealPhotoJournalScreen({super.key});

  @override
  State<MealPhotoJournalScreen> createState() => _MealPhotoJournalScreenState();
}

class _MealPhotoJournalScreenState extends State<MealPhotoJournalScreen> {
  List<MealJournalItem> _items = [];
  List<_PhotoDraftItem> _drafts = [];
  bool _isLoading = true;
  String _filterLabel = 'All';

  @override
  void initState() {
    super.initState();
    _loadJournal();
  }

  Future<void> _loadJournal() async {
    setState(() => _isLoading = true);
    final db = await AppDb.instance.db;

    final rows = await db.rawQuery('''
      SELECT id, date, time, label, food_name, manual_name, grams,
             calories_100, manual_kcal,
             protein_100, manual_protein,
             carbs_100, manual_carbs,
             fat_100, manual_fat,
             image_path
      FROM log_entries
      ORDER BY date DESC, time DESC, id DESC
      LIMIT 100
    ''');

    final list = <MealJournalItem>[];
    for (final r in rows) {
      final name = (r['food_name'] as String?) ?? (r['manual_name'] as String?) ?? 'Meal Entry';
      final g = ((r['grams'] as num?) ?? 100).toDouble();
      final factor = g / 100.0;
      final cal = ((r['calories_100'] as num?)?.toDouble() ?? (r['manual_kcal'] as num?)?.toDouble() ?? 0.0) * factor;
      final p = ((r['protein_100'] as num?)?.toDouble() ?? (r['manual_protein'] as num?)?.toDouble() ?? 0.0) * factor;
      final c = ((r['carbs_100'] as num?)?.toDouble() ?? (r['manual_carbs'] as num?)?.toDouble() ?? 0.0) * factor;
      final f = ((r['fat_100'] as num?)?.toDouble() ?? (r['manual_fat'] as num?)?.toDouble() ?? 0.0) * factor;
      final path = r['image_path'] as String?;
      bool exists = false;
      if (!kIsWeb && path != null && path.isNotEmpty) {
        try {
          exists = await File(path).exists();
        } catch (_) {
          exists = false;
        }
      }

      list.add(
        MealJournalItem(
          id: (r['id'] as num).toInt(),
          date: (r['date'] as String?) ?? '',
          time: (r['time'] as String?) ?? '',
          mealLabel: (r['label'] as String?) ?? 'Snack',
          foodName: name,
          grams: g,
          calories: cal,
          protein: p,
          carbs: c,
          fat: f,
          imagePath: path,
          imageExists: exists,
        ),
      );
    }

    final draftRows = await AppDb.instance.getPhotoDrafts();
    final drafts = <_PhotoDraftItem>[];
    for (final dr in draftRows) {
      final path = (dr['image_path'] as String?) ?? '';
      bool exists = false;
      if (!kIsWeb && path.isNotEmpty) {
        try {
          exists = await File(path).exists();
        } catch (_) {
          exists = false;
        }
      }
      drafts.add(
        _PhotoDraftItem(
          id: (dr['id'] as num).toInt(),
          date: (dr['date'] as String?) ?? '',
          mealLabel: (dr['meal_label'] as String?) ?? 'Snack',
          imagePath: path,
          note: dr['note'] as String?,
          imageExists: exists,
        ),
      );
    }

    if (!mounted) return;
    setState(() {
      _items = list;
      _drafts = drafts;
      _isLoading = false;
    });
  }

  Future<void> _deleteDraft(_PhotoDraftItem draft) async {
    await AppDb.instance.deletePhotoDraft(draft.id);
    await _loadJournal();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final filtered = _filterLabel == 'All'
        ? _items
        : _items.where((i) => i.mealLabel.toLowerCase().contains(_filterLabel.toLowerCase())).toList();

    return Scaffold(
      appBar: AppBar(
        title: const Text('Visual Meal Journal'),
      ),
      body: _isLoading
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                // Filter chips
                SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
                  child: Row(
                    children: ['All', 'Breakfast', 'Lunch', 'Dinner', 'Snack'].map((lbl) {
                      final isSelected = _filterLabel == lbl;
                      return Padding(
                        padding: const EdgeInsets.only(right: 8.0),
                        child: ChoiceChip(
                          label: Text(lbl),
                          selected: isSelected,
                          onSelected: (val) {
                            if (val) setState(() => _filterLabel = lbl);
                          },
                        ),
                      );
                    }).toList(),
                  ),
                ),
                const Divider(height: 1),

                // Pending "Snap Now, Log Later" Drafts
                if (_drafts.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                    child: Row(
                      children: [
                        const Icon(Icons.schedule, size: 16, color: Colors.amber),
                        const SizedBox(width: 6),
                        Text(
                          'Pending Photo Drafts (${_drafts.length})',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                  SizedBox(
                    height: 92,
                    child: ListView.builder(
                      scrollDirection: Axis.horizontal,
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      itemCount: _drafts.length,
                      itemBuilder: (ctx, idx) {
                        final d = _drafts[idx];
                        return Card(
                          margin: const EdgeInsets.only(right: 10),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: InkWell(
                            borderRadius: BorderRadius.circular(14),
                            onTap: () async {
                              await Navigator.push(
                                context,
                                MaterialPageRoute(
                                  builder: (_) => FoodScannerScreen(
                                    date: d.date,
                                    defaultMeal: d.mealLabel,
                                    initialImagePath: d.imagePath,
                                    draftId: d.id,
                                    onLogged: _loadJournal,
                                  ),
                                ),
                              );
                              _loadJournal();
                            },
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Row(
                                children: [
                                  if (d.imageExists)
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(10),
                                      child: Image.file(
                                        File(d.imagePath),
                                        width: 58,
                                        height: 58,
                                        cacheWidth: 160,
                                        fit: BoxFit.cover,
                                        errorBuilder: (_, _, _) => const Icon(
                                          Icons.broken_image_outlined,
                                        ),
                                      ),
                                    )
                                  else
                                    Container(
                                      width: 58,
                                      height: 58,
                                      decoration: BoxDecoration(
                                        color: theme.colorScheme.surfaceContainerHighest,
                                        borderRadius: BorderRadius.circular(10),
                                      ),
                                      child: const Icon(Icons.photo_outlined),
                                    ),
                                  const SizedBox(width: 10),
                                  Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        d.note ?? d.mealLabel,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 13,
                                        ),
                                      ),
                                      Text(
                                        '${d.mealLabel} • Tap to finish',
                                        style: TextStyle(
                                          fontSize: 11,
                                          color: theme.hintColor,
                                        ),
                                      ),
                                    ],
                                  ),
                                  IconButton(
                                    icon: const Icon(Icons.close, size: 18),
                                    tooltip: 'Delete draft',
                                    onPressed: () => _deleteDraft(d),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                  const SizedBox(height: 6),
                  const Divider(height: 1),
                ],

                // Journal Timeline List
                Expanded(
                  child: filtered.isEmpty
                      ? Center(
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(Icons.photo_library_outlined, size: 48, color: theme.hintColor),
                              const SizedBox(height: 12),
                              Text(
                                'No meal logs found for this filter.',
                                style: theme.textTheme.bodyMedium?.copyWith(color: theme.hintColor),
                              ),
                            ],
                          ),
                        )
                      : ListView.builder(
                          padding: const EdgeInsets.all(16),
                          itemCount: filtered.length,
                          itemBuilder: (ctx, idx) {
                            final item = filtered[idx];
                            return Card(
                              elevation: 2,
                              margin: const EdgeInsets.only(bottom: 12),
                              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                              child: Padding(
                                padding: const EdgeInsets.all(16.0),
                                child: Row(
                                  children: [
                                    if (item.imageExists && item.imagePath != null)
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(12),
                                        child: Image.file(
                                          File(item.imagePath!),
                                          width: 60,
                                          height: 60,
                                          cacheWidth: 160,
                                          fit: BoxFit.cover,
                                          errorBuilder: (_, _, _) => Container(
                                            width: 60,
                                            height: 60,
                                            decoration: BoxDecoration(
                                              color: _mealColor(item.mealLabel).withAlpha(25),
                                              borderRadius: BorderRadius.circular(12),
                                            ),
                                            child: Icon(
                                              _mealIcon(item.mealLabel),
                                              color: _mealColor(item.mealLabel),
                                              size: 28,
                                            ),
                                          ),
                                        ),
                                      )
                                    else
                                      Container(
                                        width: 60,
                                        height: 60,
                                        decoration: BoxDecoration(
                                          color: _mealColor(item.mealLabel).withAlpha(25),
                                          borderRadius: BorderRadius.circular(12),
                                        ),
                                        child: Icon(
                                          _mealIcon(item.mealLabel),
                                          color: _mealColor(item.mealLabel),
                                          size: 28,
                                        ),
                                      ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Row(
                                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                            children: [
                                              Container(
                                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                                decoration: BoxDecoration(
                                                  color: _mealColor(item.mealLabel).withAlpha(20),
                                                  borderRadius: BorderRadius.circular(6),
                                                ),
                                                child: Text(
                                                  item.mealLabel,
                                                  style: TextStyle(
                                                    fontSize: 10,
                                                    fontWeight: FontWeight.bold,
                                                    color: _mealColor(item.mealLabel),
                                                  ),
                                                ),
                                              ),
                                              Text(
                                                '${item.date.length >= 5 ? item.date.substring(5) : item.date}${item.time.isNotEmpty ? " • ${item.time}" : ""}',
                                                style: TextStyle(fontSize: 11, color: theme.hintColor),
                                              ),
                                            ],
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            item.foodName,
                                            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14),
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                          ),
                                          const SizedBox(height: 4),
                                          Text(
                                            'P: ${item.protein.round()}g • C: ${item.carbs.round()}g • F: ${item.fat.round()}g',
                                            style: TextStyle(fontSize: 11, color: theme.hintColor),
                                          ),
                                        ],
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Column(
                                      crossAxisAlignment: CrossAxisAlignment.end,
                                      children: [
                                        Text(
                                          '${item.calories.round()}',
                                          style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
                                        ),
                                        Text(
                                          'kcal',
                                          style: TextStyle(fontSize: 11, color: theme.hintColor),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
      floatingActionButton: FloatingActionButton.extended(
        backgroundColor: Colors.teal.shade700,
        foregroundColor: Colors.white,
        icon: const Icon(Icons.camera_alt),
        label: const Text('Scan Food Photo'),
        onPressed: () async {
          final todayStr = DateFormat('yyyy-MM-dd').format(DateTime.now());
          await Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => FoodScannerScreen(
                date: todayStr,
                onLogged: _loadJournal,
              ),
            ),
          );
          _loadJournal();
        },
      ),
    );
  }

  Color _mealColor(String label) {
    final l = label.toLowerCase();
    if (l.contains('breakfast')) return Colors.orange;
    if (l.contains('lunch')) return Colors.teal;
    if (l.contains('dinner')) return Colors.indigo;
    return Colors.purple;
  }

  IconData _mealIcon(String label) {
    final l = label.toLowerCase();
    if (l.contains('breakfast')) return Icons.free_breakfast;
    if (l.contains('lunch')) return Icons.lunch_dining;
    if (l.contains('dinner')) return Icons.dinner_dining;
    return Icons.cookie;
  }
}
