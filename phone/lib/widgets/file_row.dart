import 'package:flutter/material.dart';

import '../core/models.dart';
import '../theme.dart';

/// صف ملف في القائمة: الاسم والحجم والحالة.
class FileRow extends StatelessWidget {
  const FileRow({super.key, required this.item, this.selected});

  final MediaItem item;

  /// وقت وضع التحديد في القائمة: علامة صح على الملف المختار.
  final bool? selected;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 13),
      child: Row(
        children: [
          if (selected != null) ...[
            Container(
              width: 22,
              height: 22,
              decoration: BoxDecoration(
                color: selected! ? AppColors.green : Colors.white,
                border: Border.all(
                  color: selected! ? AppColors.green : AppColors.line2,
                  width: 1.6,
                ),
                shape: BoxShape.circle,
              ),
              child: selected!
                  ? const Icon(Icons.check_rounded, size: 15, color: Colors.white)
                  : null,
            ),
            const SizedBox(width: 10),
          ],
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
                if (item.state == ItemState.failed && item.message != null)
                  Text(
                    item.message!,
                    style: const TextStyle(fontSize: 11.5, color: AppColors.danger),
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
              ],
            ),
          ),
          const SizedBox(width: 10),
          _StateLabel(item: item),
        ],
      ),
    );
  }
}

class _StateLabel extends StatelessWidget {
  const _StateLabel({required this.item});

  final MediaItem item;

  @override
  Widget build(BuildContext context) {
    switch (item.state) {
      case ItemState.done:
        return const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.check_rounded, size: 15, color: AppColors.mint),
            SizedBox(width: 4),
            Text(
              'تم النقل',
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.mint,
              ),
            ),
          ],
        );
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
      case ItemState.pending:
        return const Text(
          'لم ينقل',
          style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.hint),
        );
    }
  }
}
