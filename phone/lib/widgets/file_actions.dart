import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/session.dart';

/// الضغط على ملف: إرساله تاني أو شيله من القائمة (من غير حذف من التليفون).
Future<void> showFileActions(BuildContext context, SyncSession session, MediaItem item) {
  return showModalBottomSheet<void>(
    context: context,
    builder: (sheet) => SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (item.isDone)
            ListTile(
              leading: const Icon(Icons.refresh_rounded),
              title: const Text('إرسال تاني'),
              onTap: () {
                session.resend(item);
                Navigator.of(sheet).pop();
              },
            ),
          ListTile(
            leading: const Icon(Icons.close_rounded),
            title: const Text('شيل من القائمة'),
            onTap: () {
              session.remove(item);
              Navigator.of(sheet).pop();
            },
          ),
        ],
      ),
    ),
  );
}

void showNotice(BuildContext context, String text) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
}
