import 'package:flutter/material.dart';

import '../core/models.dart';
import '../theme.dart';

/// صف ملف في القائمة: الاسم والحجم والحالة (والسبب لو فيه مشكلة).
class FileRow extends StatelessWidget {
  const FileRow({super.key, required this.item, required this.doneHere});

  final MediaItem item;

  /// الملف اتنقل للوجهة المعروضة دلوقتي.
  final bool doneHere;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Row(
        children: [
          Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              color: const Color(0xFFEDF1ED),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Icon(
              item.isVideo ? Icons.play_circle_outline : Icons.image_outlined,
              size: 22,
              color: AppColors.hint,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  item.name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textDirection: TextDirection.ltr,
                  textAlign: TextAlign.right,
                  style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 3),
                Text(
                  item.sizeLabel,
                  textDirection: TextDirection.ltr,
                  style: const TextStyle(fontSize: 11.5, color: AppColors.muted),
                ),
                if (item.state == ItemState.sending)
                  Padding(
                    padding: const EdgeInsets.only(top: 7),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(2),
                      child: LinearProgressIndicator(
                        value: item.progress,
                        minHeight: 4,
                        backgroundColor: const Color(0xFFE9EDE9),
                        valueColor: const AlwaysStoppedAnimation<Color>(AppColors.run),
                      ),
                    ),
                  ),
                if (item.state == ItemState.failed && (item.message ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      item.message!,
                      style: const TextStyle(fontSize: 11, color: AppColors.danger),
                    ),
                  ),
                if (item.state != ItemState.failed && (item.message ?? '').isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 4),
                    child: Text(
                      item.message!,
                      style: const TextStyle(fontSize: 11, color: AppColors.warn),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(width: 10),
          _StateLabel(item: item, doneHere: doneHere),
        ],
      ),
    );
  }
}

class _StateLabel extends StatelessWidget {
  const _StateLabel({required this.item, required this.doneHere});

  final MediaItem item;
  final bool doneHere;

  @override
  Widget build(BuildContext context) {
    if (doneHere) {
      return const Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.check_rounded, size: 15, color: AppColors.mint),
          SizedBox(width: 4),
          Text(
            'تم النقل',
            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.mint),
          ),
        ],
      );
    }
    switch (item.state) {
      case ItemState.sending:
        return const Text(
          'جارٍ النقل',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.warn),
        );
      case ItemState.failed:
        return const Text(
          'لم يتم النقل',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.danger),
        );
      case ItemState.done:
      case ItemState.pending:
        return const Text(
          'لم ينقل',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.hint),
        );
    }
  }
}
