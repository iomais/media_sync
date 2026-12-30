import 'package:flutter/foundation.dart';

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

  /// حذف الملفات اللي اتنقلت بس، وبعد ما هو يدوس.
  void removeDone() {
    _items.removeWhere((i) => i.isDone);
    notifyListeners();
  }

  void touch() => notifyListeners();
}
