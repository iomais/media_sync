import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import 'models.dart';

/// كل الملفات المختارة في الجلسة، مع حالتها.
class SyncSession extends ChangeNotifier {
  final List<MediaItem> _items = [];

  List<MediaItem> get items => List.unmodifiable(_items);
  int get count => _items.length;
  int get doneCount => _items.where((i) => i.isDone).length;
  bool get isEmpty => _items.isEmpty;

  void addAll(Iterable<MediaItem> items) {
    for (final item in items) {
      final exists = _items.any((i) => i.path == item.path);
      if (!exists) _items.add(item);
    }
    notifyListeners();
  }

  void remove(MediaItem item) {
    _items.remove(item);
    notifyListeners();
  }

  void clear() {
    _items.clear();
    notifyListeners();
  }

  /// حذف الملفات اللي اتنقلت من التليفون نفسه، وبعد ما هو يدوس.
  /// الملفات اللي ما اتنقلتش مبتتمسحش أبداً.
  ///
  /// الملفات اللي جاية من الجاليري بتتمسح من الجاليري نفسه (بمعرّف الأصل)،
  /// واللي جاية من المشاركة بتتمسح من مكانها المؤقت.
  Future<void> removeDone() async {
    final done = _items.where((i) => i.isDone).toList();

    final ids = done.map((i) => i.assetId).whereType<String>().toList();
    if (ids.isNotEmpty) {
      try {
        await PhotoManager.editor.deleteWithIds(ids);
      } catch (_) {
        // ممكن المستخدم يرفض الحذف في نافذة النظام.
      }
    }

    for (final item in done.where((i) => i.assetId == null)) {
      try {
        final file = File(item.path);
        if (await file.exists()) await file.delete();
      } catch (_) {
        // الملف ممكن يكون اتشال خلاص.
      }
    }

    _items.removeWhere((i) => i.isDone);
    notifyListeners();
  }

  void touch() => notifyListeners();
}
