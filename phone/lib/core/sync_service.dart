import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:wakelock_plus/wakelock_plus.dart';

import 'discovery.dart';
import 'models.dart';
import 'protocol.dart';
import 'session.dart';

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
  TransferClient? _client;

  SyncStatus get status => _status;
  PcInfo? get pc => _pc;
  bool get isConnected => _pc != null;

  /// آخر سبب فشل، بيتعرض للمستخدم.
  String? get lastError => _lastError;

  /// بيدوّر على الكمبيوتر ويحاول يفتح اتصال.
  Future<bool> connect() async {
    if (_status == SyncStatus.sending) return _pc != null;
    _status = SyncStatus.searching;
    _lastError = null;
    notifyListeners();

    final found = await _finder.find();
    if (found == null) {
      _pc = null;
      _status = SyncStatus.idle;
      _lastError = 'الكمبيوتر مش موجود على الشبكة';
      notifyListeners();
      return false;
    }

    try {
      final client = TransferClient(host: found.address, port: found.port);
      await client.connect();
      await client.close();
    } catch (e) {
      _lastError = e is SyncError ? e.message : e.toString();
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

  /// بيتأكد إن الكمبيوتر لسه موجود، عشان «متصل بالكمبيوتر» ما يفضلش ظاهر
  /// بعد ما الكمبيوتر يتقفل.
  Future<void> ping() async {
    final pc = _pc;
    if (pc == null || _status == SyncStatus.sending) return;
    try {
      final probe = TransferClient(host: pc.address, port: pc.port);
      await probe.connect();
      await probe.close();
    } catch (_) {
      _pc = null;
      if (_status == SyncStatus.connected) _status = SyncStatus.idle;
      notifyListeners();
    }
  }

  void cancel() {
    _cancelled = true;
    _client?.abort();
  }

  /// بيدوّر على الكمبيوتر من غير ما يغيّر حالة الإرسال.
  Future<PcInfo?> _ensurePc() async {
    if (_pc != null) return _pc;
    final found = await _finder.find();
    if (found == null) return null;
    try {
      final probe = TransferClient(host: found.address, port: found.port);
      await probe.connect();
      await probe.close();
      _pc = found;
    } catch (_) {
      _pc = null;
    }
    return _pc;
  }

  /// بيبعت الملفات اللي لسه ما اتنقلتش للوجهة [doneKey]. كل ملف بيتعلّم
  /// «تم النقل» بعد ما الكمبيوتر يأكّد إن الملف كامل.
  Future<void> send({
    required SyncSession session,
    required SyncMode mode,
    required String doneKey,
    int? well,
    int attempts = 3,
  }) async {
    _cancelled = false;
    _lastError = null;
    _status = SyncStatus.sending;
    notifyListeners();

    try {
      await WakelockPlus.enable();
    } catch (_) {
      // مش مشكلة لو الجهاز مش سامح.
    }

    try {
      final pc = await _ensurePc();
      if (pc == null) {
        _lastError = 'الكمبيوتر مش موجود على الشبكة';
        for (final item in session.items) {
          if (item.isDoneFor(doneKey)) continue;
          item.state = ItemState.failed;
          item.message = _lastError;
        }
        session.touch();
        return;
      }

      for (final item in session.items) {
        if (_cancelled) break;
        if (item.isDoneFor(doneKey)) continue;

        item.state = ItemState.sending;
        item.progress = 0;
        item.message = null;
        session.touch();

        var attempt = 0;
        while (attempt < attempts) {
          if (_cancelled) break;
          attempt++;
          TransferClient? client;
          try {
            final target = await _ensurePc();
            if (target == null) throw SyncError('closed', 'الكمبيوتر مش موجود على الشبكة');
            client = TransferClient(host: target.address, port: target.port);
            _client = client;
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
            item.doneKey = doneKey;
            item.state = ItemState.done;
            item.progress = 1;
            session.touch();
            break;
          } catch (e) {
            final reason = e is SyncError ? e.message : e.toString();
            if (_cancelled) {
              item.state = ItemState.pending;
              item.progress = 0;
              session.touch();
              break;
            }
            if (attempt >= attempts) {
              item.state = ItemState.failed;
              item.message = reason;
              _lastError = reason;
              session.touch();
            } else {
              await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
              if (attempt == 2) _pc = null;
            }
          } finally {
            _client = null;
            await client?.close();
          }
        }
      }
    } finally {
      try {
        await WakelockPlus.disable();
      } catch (_) {}
      _status = _pc == null ? SyncStatus.idle : SyncStatus.connected;
      notifyListeners();
    }
  }

  /// تاريخ الملف من اسمه (IMG_20261230_101500.jpg أو IMG-20261230-WA0001.jpg)
  /// للملفات اللي جاية من المشاركة، لأن نسختها المؤقتة تاريخها وقت المشاركة.
  static DateTime? dateFromName(String name) {
    final match =
        RegExp(r'(20\d{2})(\d{2})(\d{2})(?:[_\- T]?(\d{2})(\d{2})(\d{2}))?').firstMatch(name);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final hour = int.tryParse(match[4] ?? '') ?? 0;
    final minute = int.tryParse(match[5] ?? '') ?? 0;
    final second = int.tryParse(match[6] ?? '') ?? 0;
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    return DateTime(year, month, day, hour, minute, second);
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
      fileDate: dateFromName(name) ?? stat.modified,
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
