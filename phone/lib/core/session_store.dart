import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'models.dart';
import 'session.dart';

/// بيحفظ قوائم الإرسال على التليفون، فلو التطبيق اتقفل في نص الدفعة (أو
/// أندرويد قتله) القائمة ترجع زي ما هي لما يتفتح تاني: اللي اتنقل بيفضل
/// «تم النقل» ومايتعادش، واللي فاضل بيرجع مكانه.
class SessionStore {
  SessionStore({@visibleForTesting Directory? directory}) : _dir = directory;

  static const MethodChannel _channel = MethodChannel('media_sender/screen');

  Directory? _dir;

  @visibleForTesting
  static const List<String> sessionNames = ['dhabaih', 'abaar', 'adahi'];

  Future<Directory?> _storageDir() async {
    if (_dir != null) return _dir;
    try {
      final path = await _channel.invokeMethod<String>('storageDir');
      if (path == null || path.isEmpty) return null;
      final dir = Directory('$path/sessions');
      if (!await dir.exists()) await dir.create(recursive: true);
      _dir = dir;
      return dir;
    } catch (_) {
      return null;
    }
  }

  Future<void> save(String name, SyncSession session) async {
    final dir = await _storageDir();
    if (dir == null) return;
    final items = <Map<String, dynamic>>[];
    for (final item in session.items) {
      items.add(<String, dynamic>{
        'path': item.path,
        'name': item.name,
        'size': item.size,
        'date': item.fileDate.millisecondsSinceEpoch,
        'video': item.isVideo,
        'asset': item.assetId,
        'state': item.state.name,
        'progress': item.progress,
        'message': item.message,
        'sha': item.sha256,
      });
    }
    try {
      await File('${dir.path}/$name.json').writeAsString(jsonEncode({'items': items}));
    } catch (_) {
      // مش قادرين نحفظ: القائمة هتتبني من الأول في المرة الجاية.
    }
  }

  Future<List<MediaItem>> load(String name) async {
    final dir = await _storageDir();
    if (dir == null) return const [];
    final file = File('${dir.path}/$name.json');
    try {
      if (!await file.exists()) return const [];
      final data = jsonDecode(await file.readAsString());
      final raw = (data is Map<String, dynamic> ? data['items'] : null) as List<dynamic>?;
      if (raw == null) return const [];
      final out = <MediaItem>[];
      for (final entry in raw) {
        if (entry is! Map<String, dynamic>) continue;
        final path = (entry['path'] ?? '').toString();
        if (path.isEmpty) continue;
        final state = ItemState.values.firstWhere(
          (s) => s.name == entry['state'],
          orElse: () => ItemState.pending,
        );
        out.add(
          MediaItem(
            path: path,
            name: (entry['name'] ?? path.split('/').last).toString(),
            size: (entry['size'] as num?)?.toInt() ?? 0,
            fileDate: DateTime.fromMillisecondsSinceEpoch(
              (entry['date'] as num?)?.toInt() ?? 0,
            ),
            isVideo: entry['video'] == true,
            assetId: entry['asset']?.toString(),
            // اللي كان بيتنقل وقت القفل بيرجع «مستني»، لأنه ماوصلش.
            state: state == ItemState.sending ? ItemState.pending : state,
            progress: state == ItemState.done ? 1 : 0,
            message: entry['message']?.toString(),
          )..sha256 = entry['sha']?.toString(),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }
}
