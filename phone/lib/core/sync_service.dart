import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;

import 'discovery.dart';
import 'models.dart';
import 'protocol.dart';

/// اللي التطبيق بيعمله دلوقتي.
enum SyncStatus { idle, searching, connected, sending }

/// بيدير العثور على الكمبيوتر وإرسال الملفات واحد ورا التاني.
class SyncService extends ChangeNotifier {
  SyncService();

  final PcFinder _finder = PcFinder();
  PcInfo? _pc;
  SyncStatus _status = SyncStatus.idle;
  String? _lastError;
  bool _cancelled = false;

  SyncStatus get status => _status;
  PcInfo? get pc => _pc;
  bool get isConnected => _pc != null;
  String? get lastError => _lastError;

  /// بيدوّر على الكمبيوتر ويحاول يفتح اتصال.
  Future<bool> connect() async {
    _status = SyncStatus.searching;
    _lastError = null;
    notifyListeners();

    final found = await _finder.find();
    if (found == null) {
      _pc = null;
      _status = SyncStatus.idle;
      notifyListeners();
      return false;
    }

    try {
      final client = TransferClient(host: found.address, port: found.port);
      await client.connect();
      await client.close();
    } catch (e) {
      _lastError = e.toString();
      _pc = null;
      _status = SyncStatus.idle;
      notifyListeners();
      return false;
    }

    _pc = found;
    _status = SyncStatus.connected;
    notifyListeners();
    return true;
  }

  void cancel() {
    _cancelled = true;
  }

  /// بيبعت الملفات اللي لسه ما اتنقلتش. كل ملف بيتعلّم «تم النقل» بعد
  /// ما الكمبيوتر يأكّد إن الملف كامل.
  Future<void> send({
    required SyncSession session,
    required SyncMode mode,
    int? well,
    int attempts = 3,
  }) async {
    if (_pc == null) {
      final ok = await connect();
      if (!ok) return;
    }
    _cancelled = false;
    _status = SyncStatus.sending;
    _lastError = null;
    notifyListeners();

    for (final item in session.items) {
      if (_cancelled) break;
      if (item.state == ItemState.done) continue;

      item.state = ItemState.sending;
      item.progress = 0;
      item.message = null;
      session.touch();

      var attempt = 0;
      while (attempt < attempts) {
        attempt++;
        TransferClient? client;
        try {
          final pc = _pc;
          if (pc == null) throw SyncError('closed', 'مفيش اتصال');
          client = TransferClient(host: pc.address, port: pc.port);
          await client.connect();
          await client.sendFile(
            item,
            mode: mode,
            well: well,
            onProgress: (value) {
              item.progress = value;
              session.touch();
            },
          );
          item.state = ItemState.done;
          item.progress = 1;
          session.touch();
          break;
        } catch (e) {
          if (attempt >= attempts) {
            item.state = ItemState.failed;
            item.message = e is SyncError ? e.message : e.toString();
            session.touch();
          } else {
            await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
            // لو الشبكة اتغيرت، بندوّر على الكمبيوتر تاني قبل المحاولة الجاية.
            if (attempt == 2) await connect();
          }
        } finally {
          await client?.close();
        }
      }
    }

    _status = _pc == null ? SyncStatus.idle : SyncStatus.connected;
    notifyListeners();
  }

  /// بتبني عنصر من مسار ملف على التليفون.
  static Future<MediaItem?> itemFromPath(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    final stat = await file.stat();
    final name = p.basename(path);
    final ext = p.extension(name).toLowerCase();
    const videoExts = {'.mp4', '.mov', '.3gp', '.mkv', '.avi', '.webm', '.m4v'};
    return MediaItem(
      path: path,
      name: name,
      size: stat.size,
      fileDate: stat.modified,
      isVideo: videoExts.contains(ext),
    );
  }

  static Future<List<MediaItem>> itemsFromPaths(Iterable<String> paths) async {
    final out = <MediaItem>[];
    for (final path in paths) {
      final item = await itemFromPath(path);
      if (item != null) out.add(item);
    }
    return out;
  }

  @override
  void dispose() {
    _finder.stop();
    super.dispose();
  }
}
