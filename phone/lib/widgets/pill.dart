import 'package:flutter/material.dart';

import '../theme.dart';

/// شارة حالة الاتصال بالكمبيوتر.
class StatusPill extends StatelessWidget {
  const StatusPill({super.key, required this.connected, this.searching = false});

  final bool connected;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final text = connected
        ? 'متصل بالكمبيوتر'
        : searching
            ? 'جارٍ البحث عن الكمبيوتر'
            : 'غير متصل بالكمبيوتر';
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: connected ? AppColors.mintBg : const Color(0xFFEEF1EE),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: connected ? AppColors.mint : AppColors.hint,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w700,
              color: connected ? AppColors.green : AppColors.hint,
            ),
          ),
        ],
      ),
    );
  }
}
