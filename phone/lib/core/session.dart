import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:photo_manager/photo_manager.dart';

import 'models.dart';
import 'protocol.dart';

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
  /// الملف المشارك نسخة مؤقتة، فبندوّر على أصله في الجاليري بالاسم والبصمة.
  /// بترجع عدد الملفات اللي أصلها لسه موجود (ما اتلقاش أو الحذف اترفض)،
  /// ودي بتفضل في القائمة.
  Future<int> removeDone() async {
    final done = _items.where((i) => i.isDone).toList();
    final originals = <MediaItem, String>{};
    for (final item in done) {
      try {
        final id = item.assetId ?? await _findOriginal(item);
        if (id != null) originals[item] = id;
      } catch (_) {
        // ما قدرناش ندوّر على الأصل، الملف هيفضل.
      }
    }

    var deleted = <String>{};
    if (originals.isNotEmpty) {
      try {
        deleted = (await PhotoManager.editor.deleteWithIds(originals.values.toList())).toSet();
      } catch (_) {
        // ممكن المستخدم يرفض الحذف في نافذة النظام.
      }
    }

    var kept = 0;
    for (final item in done) {
      if (!deleted.contains(originals[item])) {
        kept++;
        continue;
      }
      if (item.assetId == null) {
        try {
          final copy = File(item.path);
          if (await copy.exists()) await copy.delete();
        } catch (_) {
          // النسخة المؤقتة ممكن تكون اتشالت خلاص.
        }
      }
      _items.remove(item);
    }
    notifyListeners();
    return kept;
  }

  Future<String?> _findOriginal(MediaItem item) async {
    final want = item.sha256;
    if (want == null) return null;
    final permission = await PhotoManager.requestPermissionExtend();
    if (!permission.hasAccess) return null;
    final albums = await PhotoManager.getAssetPathList(type: RequestType.common, onlyAll: true);
    if (albums.isEmpty) return null;
    for (var page = 0;; page++) {
      final assets = await albums.first.getAssetListPaged(page: page, size: 200);
      if (assets.isEmpty) return null;
      for (final asset in assets) {
        if (await asset.titleAsync != item.name) continue;
        final file = await asset.originFile;
        if (file == null || await file.length() != item.size) continue;
        if (await TransferClient.sha256Of(file) == want) return asset.id;
      }
    }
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
