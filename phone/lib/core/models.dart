/// بيانات الملف والوضع. ملفات نضيفة من غير أي اعتماد على Flutter،
/// عشان تتنقل وتتجرّب لوحدها.
library;

/// الوضع: ذبائح أو آبار.
enum SyncMode { dhabaih, abaar }

/// حالة الملف في القائمة.
enum ItemState { pending, sending, done, failed }

/// مفتاح الوجهة اللي الملف اتنقل لها.
String dhabaihKey() => 'dhabaih';

String abaarKey(int well) => 'abaar:$well';

class MediaItem {
  MediaItem({
    required this.path,
    required this.name,
    required this.size,
    required this.fileDate,
    required this.isVideo,
    this.assetId,
    this.state = ItemState.pending,
    this.progress = 0,
    this.message,
    this.doneKey,
  });

  /// مسار الملف اللي بيتبعت. لما الملف مختار من الجاليري، ده الملف الأصلي.
  final String path;
  final String name;
  final int size;

  /// تاريخ الملف الحقيقي (من الجاليري، أو من اسم الملف)، هو اللي بيحدد
  /// مجلد اليوم في ذبائح.
  final DateTime fileDate;
  final bool isVideo;

  /// معرّف الأصل في الجاليري. موجود لما الملف مختار من الجاليري، وبيكون
  /// null للملفات اللي جاية من المشاركة.
  final String? assetId;

  ItemState state;
  double progress;
  String? message;

  /// الوجهة اللي الملف اتنقل لها فعلاً (ذبائح، أو بئر معيّن).
  /// ملف اتنقل لبئر 251 لسه محتاج يتنقل لبئر 312.
  String? doneKey;

  bool get isDone => doneKey != null;

  bool isDoneFor(String key) => doneKey == key;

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
