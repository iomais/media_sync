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
  /// الملفات اللي جاية من الجاليري بتتمسح بمعرّف الأصل. الملفات اللي جاية من
  /// المشاركة أصلها في الجاليري، فبندوّر عليه بالاسم ونمسحه هو كمان؛ ولو
  /// ملقيش الأصل، الملف بيفضل في القائمة ومكتوب جنبه إن أصلـه ما اتمسحش،
  /// بدل ما نقول إنه اتحذف وهو لسه موجود.
  Future<void> removeDone() async {
    final done = _items.where((i) => i.isDone).toList();
    final toDelete = <String>[];
    final kept = <MediaItem>[];

    for (final item in done) {
      final id = item.assetId;
      if (id != null) {
        toDelete.add(id);
        continue;
      }
      final found = await _findAssetId(item.name);
      if (found != null) {
        toDelete.add(found);
      } else {
        kept.add(item);
      }
    }

    if (toDelete.isNotEmpty) {
      try {
        await PhotoManager.editor.deleteWithIds(toDelete);
      } catch (_) {
        // ممكن المستخدم يرفض الحذف في نافذة النظام.
      }
    }

    for (final item in done) {
      if (kept.contains(item)) continue;
      final file = File(item.path);
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {
        // الملف المؤقت ممكن يكون اتشال خلاص.
      }
    }

    for (final item in kept) {
      item.message = 'الأصل لسه في الجاليري';
    }

    _items.removeWhere((i) => i.isDone && !kept.contains(i));
    notifyListeners();
  }

  /// بيدوّر على الأصل في الجاليري بالاسم (للملفات الجاية من المشاركة).
  Future<String?> _findAssetId(String name) async {
    try {
      final paths = await PhotoManager.getAssetPathList(
        type: RequestType.common,
        onlyAll: true,
      );
      if (paths.isEmpty) return null;
      final all = paths.first;
      final total = await all.assetCountAsync;
      final end = total > 800 ? 800 : total;
      if (end <= 0) return null;
      final assets = await all.getAssetListRange(start: 0, end: end);
      for (final asset in assets) {
        if ((asset.title ?? '') == name) return asset.id;
      }
    } catch (_) {
      // مش قادرين نقرأ الجاليري، منمسحش حاجة.
    }
    return null;
  }

  void touch() => notifyListeners();
}
