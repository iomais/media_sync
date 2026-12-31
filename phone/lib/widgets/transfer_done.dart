import 'package:flutter/material.dart';

import '../core/sync_service.dart';
import '../theme.dart';

/// نافذة صغيرة بعد ما النقل يخلص: العدد وزرار «موافق»، مع صوت قصير.
Future<void> showTransferDone(BuildContext context, int count) async {
  await SyncService.chime();
  if (!context.mounted) return;
  await showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (dialog) => _DoneDialog(count: count),
  );
}

class _DoneDialog extends StatelessWidget {
  const _DoneDialog({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: Colors.white,
      insetPadding: const EdgeInsets.symmetric(horizontal: 34),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 24, 20, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 54,
              height: 54,
              decoration: const BoxDecoration(
                color: AppColors.mintBg,
                shape: BoxShape.circle,
              ),
              child: const Icon(Icons.check_rounded, size: 30, color: AppColors.green),
            ),
            const SizedBox(height: 16),
            Text.rich(
              TextSpan(
                children: [
                  const TextSpan(text: 'تم نقل '),
                  TextSpan(
                    text: '$count',
                    style: const TextStyle(
                      fontWeight: FontWeight.w700,
                      color: AppColors.green,
                    ),
                  ),
                  const TextSpan(text: ' ملفات'),
                ],
              ),
              textAlign: TextAlign.center,
              style: const TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w600,
                color: AppColors.ink,
              ),
            ),
            const SizedBox(height: 18),
            SizedBox(
              width: double.infinity,
              height: 48,
              child: FilledButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('موافق'),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
