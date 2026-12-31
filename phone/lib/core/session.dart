import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import 'models.dart';

/// كل الملفات المختارة في الجلسة، مع حالتها.
class SyncSession extends ChangeNotifier {
  final List<MediaItem> _items = [];

  /// آخر سبب فشل في الحذف، بيتعرض للمستخدم.
  String? lastDeleteError;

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
  ///
  /// كل الصور والفيديوهات بتتبعت في طلب واحد على طول، عشان نافذة تأكيد
  /// أندرويد تظهر فوراً. بعدها بنمسح النسخ المؤقتة للملفات الجاية من
  /// المشاركة، ولو النظام رفض حذف حاجة بنرجّع السبب.
  ///
  /// بترجع عدد الملفات اللي لسه موجودة على التليفون.
  Future<int> removeDone() async {
    lastDeleteError = null;
    final done = _items.where((i) => i.isDone).toList();
    if (done.isEmpty) return 0;

    final ids = <String>[];
    final shared = <MediaItem>[];
    for (final item in done) {
      final id = item.assetId;
      if (id != null) {
        ids.add(id);
      } else {
        shared.add(item);
      }
    }

    // طلب واحد لكل الأصول (صور وفيديو مع بعض) — من غير أي بحث قبلها.
    var deleted = <String>{};
    String? refusal;
    if (ids.isNotEmpty) {
      try {
        final result = await PhotoManager.editor.deleteWithIds(ids);
        deleted = result.toSet();
      } catch (e) {
        refusal = e.toString();
      }
    }

    var kept = 0;
    for (final item in done) {
      final id = item.assetId;
      if (id != null && !deleted.contains(id)) kept++;
    }

    // النسخ المؤقتة بتاعة المشاركة: بنمسح نسختها، وبعد ما نافذة النظام تخلص
    // بندوّر على أصلها في الجاليري ونمسحه هو كمان.
    final sharedOriginals = <MediaItem, String>{};
    for (final item in shared) {
      try {
        final copy = File(item.path);
        if (await copy.exists()) await copy.delete();
      } catch (_) {
        // النسخة المؤقتة ممكن تكون اتشالت خلاص.
      }
    }
    final found = await _originalsFor(shared);
    sharedOriginals.addAll(found);
    var deletedShared = <String>{};
    if (found.isNotEmpty) {
      try {
        deletedShared = (await PhotoManager.editor.deleteWithIds(found.values.toList())).toSet();
      } catch (e) {
        refusal ??= e.toString();
      }
      kept += found.values.where((id) => !deletedShared.contains(id)).length;
    }

    final gone = <MediaItem>[];
    var missing = 0;
    for (final item in done) {
      final id = item.assetId;
      if (id != null) {
        if (deleted.contains(id)) gone.add(item);
      } else {
        final original = sharedOriginals[item];
        if (original == null) {
          // مش لاقي أصل الملف المشارك في الجاليري: بيفضل في القائمة ومابنقولش
          // إنه اتحذف وهو لسه على التليفون.
          missing++;
          continue;
        }
        if (deletedShared.contains(original)) gone.add(item);
      }
    }
    if (refusal != null) {
      lastDeleteError = 'النظام رفض الحذف';
    } else if (kept > 0) {
      lastDeleteError = 'النظام ما حذفش $kept ملف';
    } else if (missing > 0) {
      lastDeleteError = 'في $missing ملف لسه على التليفون: مش لاقي أصلهم في الجاليري';
    }

    _items.removeWhere(gone.contains);
    notifyListeners();
    return kept;
  }

  /// بيدوّر على أصول الملفات المشاركة في الجاليري، بدفعة واحدة.
  Future<Map<MediaItem, String>> _originalsFor(List<MediaItem> shared) async {
    final out = <MediaItem, String>{};
    if (shared.isEmpty) return out;
    try {
      final albums = await PhotoManager.getAssetPathList(type: RequestType.common, onlyAll: true);
      if (albums.isEmpty) return out;
      final all = albums.first;
      final total = await all.assetCountAsync;
      final end = total > 2000 ? 2000 : total;
      if (end <= 0) return out;
      final assets = await all.getAssetListRange(start: 0, end: end);
      for (final item in shared) {
        for (final asset in assets) {
          if ((asset.title ?? '') != item.name) continue;
          final file = await asset.originFile;
          if (file == null || await file.length() != item.size) continue;
          out[item] = asset.id;
          break;
        }
      }
    } catch (_) {
      // مش قادرين نقرأ الجاليري.
    }
    return out;
  }

  /// يرجّع ملف «تم النقل» لقائمة الإرسال (مثلاً اتبعت لبئر غلط).
  void resend(MediaItem item) {
    item.state = ItemState.pending;
    item.progress = 0;
    item.message = null;
    notifyListeners();
  }

  void touch() => notifyListeners();
}
