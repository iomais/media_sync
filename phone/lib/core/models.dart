/// بيانات الملف والوضع. ملفات نضيفة من غير أي اعتماد على Flutter،
/// عشان تتنقل وتتجرّب لوحدها.
library;

/// الوضع: ذبائح أو آبار.
enum SyncMode { dhabaih, abaar }

/// حالة الملف في القائمة.
enum ItemState { pending, sending, done, failed }

class MediaItem {
  MediaItem({
    required this.path,
    required this.name,
    required this.size,
    required this.fileDate,
    required this.isVideo,
    this.state = ItemState.pending,
    this.progress = 0,
    this.message,
  });

  final String path;
  final String name;
  final int size;

  /// تاريخ الملف نفسه، هو اللي بيحدد مجلد اليوم في ذبائح.
  final DateTime fileDate;
  final bool isVideo;

  ItemState state;
  double progress;
  String? message;

  bool get isDone => state == ItemState.done;

  String get sizeLabel {
    if (size >= 1024 * 1024) {
      return '${(size / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    final kb = (size / 1024).round();
    return '${kb < 1 ? 1 : kb} KB';
  }

  /// يوم الملف بصيغة DD-MM-YYYY.
  String get dayLabel {
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(fileDate.day)}-${two(fileDate.month)}-${fileDate.year}';
  }
}
