import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:path/path.dart' as p;
import 'package:photo_manager/photo_manager.dart';

import 'discovery.dart';
import 'presence.dart';
import 'models.dart';
import 'session.dart';
import 'protocol.dart';

/// اللي التطبيق بيعمله دلوقتي.
enum SyncStatus { idle, searching, connected, sending }

/// بيدير العثور على الكمبيوتر وإرسال الملفات واحد ورا التاني.
class SyncService extends ChangeNotifier {
  SyncService() {
    _poll = Timer.periodic(const Duration(seconds: 12), (_) => _refreshPc());
  }

  static const MethodChannel _screen = MethodChannel('media_sender/screen');
  late final Timer _poll;
  Future<PcInfo?>? _finding;
  int _misses = 0;

  final PcFinder _finder = PcFinder();
  late final Presence _presence = Presence(connect: _openPresence);
  bool _disposed = false;
  PcInfo? _pc;
  SyncStatus _status = SyncStatus.idle;
  String? _lastError;
  bool _cancelled = false;
  TransferClient? _client;

  /// تاريخ الكمبيوتر (DD-MM-YYYY) من آخر اتصال ناجح، عشان شاشة الأضاحي تعرضه.
  String? _pcDay;
  String? get pcDay => _pcDay;

  SyncStatus get status => _status;
  PcInfo? get pc => _pc;
  bool get isConnected => _pc != null;
  String? get lastError => _lastError;

  /// حضور التطبيق على الكمبيوتر: «متصل» طول ما هو مفتوح.
  void startPresence() => _presence.start();
  Future<void> stopPresence() => _presence.stop();

  Future<TransferClient?> _openPresence() async {
    final pc = await _ensurePc();
    if (pc == null) return null;
    final client = TransferClient(host: pc.address, port: pc.port);
    await client.connect();
    if (client.serverDay.isNotEmpty && client.serverDay != _pcDay) {
      _pcDay = client.serverDay;
      if (!_disposed) notifyListeners();
    }
    return client;
  }

  /// بيدوّر على الكمبيوتر ويحاول يفتح اتصال.
  Future<bool> connect() async {
    if (_status == SyncStatus.sending) return _pc != null;
    _status = SyncStatus.searching;
    _lastError = null;
    notifyListeners();

    final found = await _find();
    if (found == null) {
      _lastError = 'الكمبيوتر مش موجود على الشبكة';
      _pc = null;
      _status = SyncStatus.idle;
      notifyListeners();
      return false;
    }

    try {
      final client = TransferClient(host: found.address, port: found.port);
      await client.connect();
      if (client.serverDay.isNotEmpty) _pcDay = client.serverDay;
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

  /// بحث واحد بس في نفس الوقت على منفذ الاكتشاف.
  Future<PcInfo?> _find() =>
      _finding ??= _finder.find().whenComplete(() => _finding = null);

  /// بيحدّث حالة الاتصال والتطبيق مفتوح، من غير ما يفتح اتصال TCP.
  Future<void> _refreshPc() async {
    if (_status == SyncStatus.sending || _status == SyncStatus.searching) return;
    final life = WidgetsBinding.instance.lifecycleState;
    if (life != null && life != AppLifecycleState.resumed) return;
    PcInfo? found;
    try {
      found = await _find();
    } catch (_) {
      return;
    }
    if (_status == SyncStatus.sending || _status == SyncStatus.searching) return;
    if (found != null) {
      _misses = 0;
      _pc = found;
      _status = SyncStatus.connected;
    } else if (++_misses >= 2) {
      _pc = null;
      _status = SyncStatus.idle;
    }
    notifyListeners();
  }

  /// صوت قصير لما النقل يخلص.
  static Future<void> chime() async {
    try {
      await _screen.invokeMethod<void>('chime');
    } catch (_) {
      // مش متاحة على المنصة دي.
    }
  }

  Future<void> _keepScreenOn(bool on) async {
    try {
      await _screen.invokeMethod<void>('keepOn', on);
    } catch (_) {
      // مش متاحة على المنصة دي.
    }
  }

  void cancel() {
    _cancelled = true;
    _client?.abort();
  }

  /// بيدوّر على الكمبيوتر من غير ما يغيّر حالة الإرسال.
  Future<PcInfo?> _ensurePc() async {
    if (_pc != null) return _pc;
    final found = await _find();
    if (found == null) return null;
    try {
      final probe = TransferClient(host: found.address, port: found.port);
      await probe.connect();
      if (probe.serverDay.isNotEmpty) _pcDay = probe.serverDay;
      await probe.close();
      _pc = found;
    } catch (_) {
      _pc = null;
    }
    return _pc;
  }

  /// تاريخ الكمبيوتر دلوقتي (مش المتخزن من اتصال قديم)، وإلا تاريخ التليفون.
  Future<String> _batchDay() async {
    TransferClient? client;
    try {
      final pc = await _ensurePc();
      if (pc != null) {
        client = TransferClient(host: pc.address, port: pc.port);
        await client.connect();
        if (client.serverDay.isNotEmpty) _pcDay = client.serverDay;
        if (client.serverDay.isNotEmpty) return client.serverDay;
      }
    } catch (_) {
      // هنستخدم تاريخ التليفون.
    } finally {
      try {
        await client?.close();
      } catch (_) {}
    }
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(now.day)}-${two(now.month)}-${now.year}';
  }

  /// بيبلّغ الكمبيوتر بقائمة الدفعة. لو الكمبيوتر مش عارف الرسالة دي
  /// (نسخة قديمة) بنكمّل عادي من غيرها.
  Future<void> _announceQueue(
    SyncSession session, {
    required SyncMode mode,
    int? well,
    String? folder,
  }) async {
    final items = <Map<String, dynamic>>[];
    for (final item in session.items) {
      if (item.state == ItemState.done) continue;
      final file = File(item.path);
      int size;
      try {
        size = await file.length();
      } catch (_) {
        continue;
      }
      items.add(<String, dynamic>{
        'transfer_id': await TransferClient.transferIdFor(file, size),
        'name': item.name,
        'size': size,
        'target': mode.wire,
        'day': switch (mode) {
          SyncMode.dhabaih => item.dayLabel,
          SyncMode.adahi => item.batchDay,
          SyncMode.abaar => null,
        },
        'well': mode == SyncMode.abaar ? well : null,
        'folder': mode == SyncMode.adahi ? folder : null,
      });
    }
    if (items.isEmpty) return;
    TransferClient? client;
    try {
      final pc = await _ensurePc();
      if (pc == null) return;
      client = TransferClient(host: pc.address, port: pc.port);
      await client.connect();
      await client.sendQueue(items);
    } catch (_) {
      // الكمبيوتر مش هيعرف القائمة، والنقل نفسه مش متأثر.
    } finally {
      try {
        await client?.close();
      } catch (_) {}
    }
  }

  /// بيقول للكمبيوتر إن الدفعة خلصت (نجحت أو فشلت) عشان يعرض الملخّص مرة واحدة.
  Future<void> _announceBatchEnd() async {
    TransferClient? client;
    try {
      final pc = _pc;
      if (pc == null) return;
      client = TransferClient(host: pc.address, port: pc.port);
      await client.connect();
      await client.sendBatchEnd();
    } catch (_) {
      // مش مشكلة: الكمبيوتر عنده مهلة سكات احتياطية.
    } finally {
      try {
        await client?.close();
      } catch (_) {}
    }
  }

  /// بيبعت الملفات اللي لسه ما اتنقلتش. كل ملف بيتعلّم «تم النقل» بعد
  /// ما الكمبيوتر يأكّد إن الملف كامل.
  Future<void> send({
    required SyncSession session,
    required SyncMode mode,
    int? well,
    String? folder,
    int attempts = 3,
  }) async {
    if (_pc == null) {
      final ok = await connect();
      if (!ok) {
        // السبب يتكتب تحت كل ملف مستني.
        for (final item in session.items.where((i) => !i.isDone)) {
          item.state = ItemState.failed;
          item.message = _lastError;
        }
        session.touch();
        return;
      }
    }
    _cancelled = false;
    _status = SyncStatus.sending;
    _lastError = null;
    notifyListeners();
    await _keepScreenOn(true);

    try {
      if (mode == SyncMode.adahi) {
        final day = await _batchDay();
        for (final item in session.items.where((i) => !i.isDone)) {
          item.batchDay ??= day;
        }
      }

      await _announceQueue(session, mode: mode, well: well, folder: folder);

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
            final pc = await _ensurePc();
            if (pc == null) throw SyncError('closed', 'مفيش اتصال');
            client = TransferClient(host: pc.address, port: pc.port);
            _client = client;
            await client.connect();
            await client.sendFile(
              item,
              mode: mode,
              well: well,
              folder: folder,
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
            if (_cancelled) {
              item.state = ItemState.pending;
              item.progress = 0;
              session.touch();
              break;
            }
            if (attempt >= attempts) {
              item.state = ItemState.failed;
              item.message = e is SyncError ? e.message : e.toString();
              session.touch();
            } else {
              await Future<void>.delayed(Duration(milliseconds: 600 * attempt));
              // لو الشبكة اتغيرت، بندوّر على الكمبيوتر تاني قبل المحاولة الجاية.
              if (attempt == 2) _pc = null;
            }
          } finally {
            _client = null;
            try {
              await client?.close();
            } catch (_) {
              // الاتصال مقطوع أصلاً.
            }
          }
        }
      }
    } finally {
      // حتى لو حصل عطل مفاجئ: الشاشة ترجع تنام والحالة ما تعلقش.
      await _keepScreenOn(false);
      if (!_cancelled && session.items.any((i) => i.state == ItemState.failed)) {
        _lastError = 'في ملفات ما اتنقلتش، السبب مكتوب تحت كل ملف';
      }
      _status = _pc == null ? SyncStatus.idle : SyncStatus.connected;
      notifyListeners();
      // بعد ما الحالة تتحدّث: إبلاغ الكمبيوتر إن الدفعة خلصت (مش مستنيينه).
      unawaited(_announceBatchEnd());
    }
  }

  /// تاريخ الملف من اسمه (IMG_20261230_101500.jpg) — للملفات اللي جاية من
  /// المشاركة، لأن نسختها المؤقتة تاريخها بيبقى وقت المشاركة نفسه.
  static DateTime? dateFromName(String name) {
    // أسماء فيها اليوم: IMG-20261230-WA0001.jpg و Screenshot_20261230.png
    final wa = RegExp(r'^(?:(?:IMG|VID)-(?=\d{8}-WA\d)|Screenshot[_\- ](?!\d{8}[_\- ]?\d{6}))'
            r'(20\d{2})-?(\d{2})-?(\d{2})(?!\d)').firstMatch(name);
    if (wa != null) {
      final month = int.parse(wa[2]!);
      final day = int.parse(wa[3]!);
      if (month >= 1 && month <= 12 && day >= 1 && day <= 31) {
        return DateTime(int.parse(wa[1]!), month, day);
      }
    }
    final match = RegExp(r'(20\d{2})(\d{2})(\d{2})[_\- ]?(\d{2})(\d{2})(\d{2})')
        .firstMatch(name);
    if (match == null) return null;
    final year = int.parse(match[1]!);
    final month = int.parse(match[2]!);
    final day = int.parse(match[3]!);
    final hour = int.parse(match[4]!);
    final minute = int.parse(match[5]!);
    final second = int.parse(match[6]!);
    if (month < 1 || month > 12 || day < 1 || day > 31) return null;
    if (hour > 23 || minute > 59 || second > 59) return null;
    return DateTime(year, month, day, hour, minute, second);
  }

  /// بتبني عنصر من مسار ملف على التليفون.
  static Future<MediaItem?> itemFromPath(String path, {Map<String, DateTime>? knownDates}) async {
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
      fileDate: knownDates?[name] ?? dateFromName(name) ?? stat.modified,
      isVideo: videoExts.contains(ext),
    );
  }

  /// تاريخ التصوير من الجاليري لكل الأسماء اللي بنعرفها، بدفعة واحدة.
  /// اسم الملف بيبقى احتياطي بس.
  static Future<Map<String, DateTime>> galleryDates() async {
    final out = <String, DateTime>{};
    try {
      final albums = await PhotoManager.getAssetPathList(type: RequestType.common, onlyAll: true);
      if (albums.isEmpty) return out;
      final all = albums.first;
      final total = await all.assetCountAsync;
      final end = total > 600 ? 600 : total;
      if (end <= 0) return out;
      final assets = await all.getAssetListRange(start: 0, end: end);
      for (final asset in assets) {
        final name = asset.title;
        if (name != null) out[name] = asset.createDateTime;
      }
    } catch (_) {
      // مش قادرين نقرأ الجاليري، هنرجع لاسم الملف.
    }
    return out;
  }

  static Future<List<MediaItem>> itemsFromPaths(Iterable<String> paths) async {
    final dates = await galleryDates();
    final out = <MediaItem>[];
    for (final path in paths) {
      final item = await itemFromPath(path, knownDates: dates);
      if (item != null) out.add(item);
    }
    return out;
  }

  @override
  void dispose() {
    _disposed = true;
    _presence.stop();
    _poll.cancel();
    _finder.stop();
    super.dispose();
  }
}
