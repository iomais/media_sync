import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import 'models.dart';

/// منفذ النقل على الكمبيوتر.
const int kTcpPort = 47821;

/// منفذ البحث عن الكمبيوتر.
const int kDiscoveryPort = 47820;

const String kDiscoveryProbe = 'MSYN?';
const String kDiscoveryReply = 'MSYN!';

/// نسخة البروتوكول.
const int kProtocolVersion = 1;

/// حجم الجزء الواحد.
const int kChunkSize = 1024 * 1024;

const int _kHello = 0x01;
const int _kHelloOk = 0x81;
const int _kBegin = 0x02;
const int _kBeginOk = 0x82;
const int _kChunk = 0x03;
const int _kChunkOk = 0x83;
const int _kEnd = 0x04;
const int _kEndOk = 0x84;
const int _kError = 0x85;
const int _kPing = 0x05;
const int _kPong = 0x86;
const int _kQueue = 0x06;
const int _kBatchEnd = 0x07;

class SyncError implements Exception {
  SyncError(this.code, this.message);

  final String code;
  final String message;

  @override
  String toString() => 'SyncError($code): $message';
}

/// نتيجة قبول ملف على الكمبيوتر.
class BeginResult {
  BeginResult({required this.offset, required this.alreadyDone, required this.destination});

  final int offset;
  final bool alreadyDone;
  final String destination;
}

/// عميل النقل: اتصال واحد لكل ملف، ويكمّل من النقطة اللي وقف عندها.
class TransferClient {
  TransferClient({required this.host, this.port = kTcpPort});

  final String host;
  final int port;

  /// تاريخ الكمبيوتر وقت آخر اتصال (DD-MM-YYYY)، فاضي لو مش معروف.
  String serverDay = '';

  Socket? _socket;
  StreamIterator<List<int>>? _iterator;
  List<int> _buffer = const [];
  int _position = 0;

  /// أقصى وقت نستنى فيه رد من الكمبيوتر على أي رسالة.
  static const Duration replyTimeout = Duration(seconds: 30);

  /// البداية والنهاية الكمبيوتر بيحسب فيهم بصمة الملف، وده بياخد وقت في الفيديو الكبير.
  static const Duration verifyTimeout = Duration(minutes: 10);

  static Future<String> sha256Of(File file) => _sha256OfFile(file);

  /// قطع فوري من غير استنى رد (زرار الإلغاء).
  void abort() {
    try {
      _socket?.destroy();
    } catch (_) {}
    _socket = null;
    _iterator = null;
  }

  Future<void> connect() async {
    final socket = await Socket.connect(host, port, timeout: const Duration(seconds: 8));
    socket.setOption(SocketOption.tcpNoDelay, true);
    _socket = socket;
    _iterator = StreamIterator<List<int>>(socket);
    _buffer = const [];
    _position = 0;

    await _writeJson(_kHello, {
      'version': kProtocolVersion,
      'device': Platform.operatingSystem,
    });
    final (kind, body) = await _readFrame();
    if (kind != _kHelloOk) {
      throw SyncError('hello', utf8.decode(body, allowMalformed: true));
    }
    // تاريخ الكمبيوتر: شاشة الأضاحي بتعرضه عشان اليوم يبقى هو هو.
    try {
      final hello = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
      serverDay = (hello['day'] as String?)?.trim() ?? '';
    } catch (_) {
      serverDay = '';
    }
  }

  Future<void> close() async {
    await _socket?.close();
    _socket = null;
    _iterator = null;
  }

  /// نبضة قصيرة: الكمبيوتر بيرد فورًا، وبيفضل عارف إن التطبيق مفتوح.
  Future<void> ping() async {
    await _writeFrame(_kPing, const <int>[]);
    final (kind, _) = await _readFrame();
    if (kind != _kPong) {
      throw SyncError('ping', 'رد غريب على النبضة');
    }
  }

  /// إبلاغ الكمبيوتر بقائمة الدفعة قبل ما نبدأ، عشان كل الملفات تظهر في
  /// قائمته من الأول («في الانتظار») مش واحد واحد.
  Future<void> sendQueue(List<Map<String, dynamic>> items) async {
    await _writeJson(_kQueue, {'items': items});
  }

  /// الدفعة خلصت: الكمبيوتر بيعرض الملخّص بعدها مرة واحدة.
  Future<void> sendBatchEnd() async {
    await _writeFrame(_kBatchEnd, const <int>[]);
  }

  /// إرسال ملف واحد. [onProgress] بتتنادى من 0 لـ 1.
  Future<void> sendFile(
    MediaItem item, {
    required SyncMode mode,
    int? well,
    String? folder,
    void Function(double progress)? onProgress,
  }) async {
    final file = File(item.path);
    final size = await file.length();
    if (size == 0) {
      throw SyncError('file', 'الملف فارغ');
    }

    final digest = await _sha256OfFile(file);
    item.sha256 = digest;
    final request = <String, dynamic>{
      'transfer_id': await transferIdFor(file, size),
      'target': mode.wire,
      'name': item.name,
      'size': size,
      'sha256': digest,
    };
    switch (mode) {
      case SyncMode.dhabaih:
        request['day'] = item.dayLabel;
      case SyncMode.abaar:
        request['well'] = well;
      case SyncMode.adahi:
        request['folder'] = folder;
        request['day'] = item.batchDay;
    }

    await _writeJson(_kBegin, request);
    final (beginKind, beginBody) = await _readFrame(verifyTimeout);
    if (beginKind == _kError) _throwServer(beginBody);
    if (beginKind != _kBeginOk) {
      throw SyncError('begin', 'رد غير متوقع من الكمبيوتر');
    }
    final begin = _parseBegin(beginBody);
    if (begin.alreadyDone) {
      onProgress?.call(1);
      return;
    }

    var offset = begin.offset;
    final raf = await file.open();
    try {
      await raf.setPosition(offset);
      while (offset < size) {
        final remaining = size - offset;
        final want = remaining < kChunkSize ? remaining : kChunkSize;
        final data = await raf.read(want);
        if (data.isEmpty) {
          throw SyncError('file', 'الملف اتغيّر أثناء النقل');
        }
        final payload = Uint8List(8 + data.length);
        ByteData.view(payload.buffer).setUint64(0, offset, Endian.big);
        payload.setRange(8, payload.length, data);
        await _writeFrame(_kChunk, payload);

        final (chunkKind, chunkBody) = await _readFrame();
        if (chunkKind == _kError) _throwServer(chunkBody);
        if (chunkKind != _kChunkOk) {
          throw SyncError('chunk', 'رد غير متوقع من الكمبيوتر');
        }
        final map = jsonDecode(utf8.decode(chunkBody)) as Map<String, dynamic>;
        offset = (map['offset'] as num).toInt();
        onProgress?.call(size == 0 ? 1 : offset / size);
      }
    } finally {
      await raf.close();
    }

    await _writeFrame(_kEnd, const <int>[]);
    final (endKind, endBody) = await _readFrame(verifyTimeout);
    if (endKind == _kError) _throwServer(endBody);
    if (endKind != _kEndOk) {
      throw SyncError('end', 'رد غير متوقع من الكمبيوتر');
    }
    onProgress?.call(1);
  }

  Future<void> _writeFrame(int kind, List<int> payload) async {
    final socket = _socket;
    if (socket == null) throw SyncError('closed', 'مفيش اتصال');
    final header = Uint8List(5);
    header[0] = kind;
    ByteData.view(header.buffer).setUint32(1, payload.length, Endian.big);
    socket.add(header);
    if (payload.isNotEmpty) socket.add(payload);
    await socket.flush();
  }

  Future<void> _writeJson(int kind, Map<String, dynamic> value) {
    return _writeFrame(kind, utf8.encode(jsonEncode(value)));
  }

  Future<(int, List<int>)> _readFrame([Duration limit = replyTimeout]) async {
    try {
      return await _readFrameRaw().timeout(limit);
    } on TimeoutException {
      throw SyncError('timeout', 'الكمبيوتر مش بيرد');
    }
  }

  Future<(int, List<int>)> _readFrameRaw() async {
    final head = await _take(5);
    final kind = head[0];
    final length = ByteData.view(Uint8List.fromList(head).buffer).getUint32(1, Endian.big);
    if (length > 8 * 1024 * 1024) {
      throw SyncError('frame', 'رد أكبر من الحد');
    }
    final body = length == 0 ? <int>[] : await _take(length);
    return (kind, body);
  }

  Future<List<int>> _take(int count) async {
    await _fill(count);
    final out = _buffer.sublist(_position, _position + count);
    _position += count;
    return out;
  }

  Future<void> _fill(int need) async {
    while (_buffer.length - _position < need) {
      final iterator = _iterator;
      if (iterator == null) throw SyncError('closed', 'مفيش اتصال');
      if (!await iterator.moveNext()) {
        throw SyncError('closed', 'الاتصال اتقطع');
      }
      final rest = _buffer.sublist(_position);
      _buffer = <int>[...rest, ...iterator.current];
      _position = 0;
    }
  }

  void _throwServer(List<int> body) {
    try {
      final map = jsonDecode(utf8.decode(body, allowMalformed: true)) as Map<String, dynamic>;
      throw SyncError(
        (map['code'] ?? 'server').toString(),
        _arabic((map['message'] ?? '').toString()),
      );
    } on SyncError {
      rethrow;
    } catch (_) {
      throw SyncError('server', 'رفض الكمبيوتر الملف');
    }
  }

  static String _arabic(String message) {
    const known = {
      'root folder not set': 'مجلد الحفظ مش متحدد على الكمبيوتر',
      'sha256 mismatch': 'الملف وصل تالف، ابعته تاني',
      'invalid well': 'رقم البئر غلط',
      'missing folder': 'اسم الدفعة مش موجود',
      'empty file': 'الملف فارغ',
      'bad name': 'اسم الملف مش مقبول',
    };
    return known[message] ?? 'الكمبيوتر رفض الملف: $message';
  }

  BeginResult _parseBegin(List<int> body) {
    final map = jsonDecode(utf8.decode(body)) as Map<String, dynamic>;
    return BeginResult(
      offset: (map['offset'] as num?)?.toInt() ?? 0,
      alreadyDone: map['already_done'] == true,
      destination: (map['destination'] ?? '').toString(),
    );
  }

  /// نفس الملف لازم يطلع نفس المعرّف في كل محاولة، عشان الاستكمال يشتغل.
  static Future<String> transferIdFor(File file, int size) async {
    final stat = await file.stat();
    final seed = '${file.path}:$size:${stat.modified.millisecondsSinceEpoch}';
    final digest = sha256.convert(utf8.encode(seed));
    return digest.toString().substring(0, 16);
  }

  static final Map<String, String> _digests = {};

  /// البصمة بتتحسب في isolate (الشاشة ما تهنّجش) ومرة واحدة طول ما الملف ما اتغيّرش.
  static Future<String> _sha256OfFile(File file) async {
    final stat = await file.stat();
    final key = '${file.path}:${stat.size}:${stat.modified.millisecondsSinceEpoch}';
    final cached = _digests[key];
    if (cached != null) return cached;
    final path = file.path;
    return _digests[key] = await Isolate.run(() => _hashFile(File(path)));
  }

  static Future<String> _hashFile(File file) async {
    final collector = _DigestCollector();
    final input = sha256.startChunkedConversion(collector);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    return collector.value.toString();
  }
}

/// بيجمع ناتج البصمة من غير ما نحمّل الملف كله في الذاكرة.
class _DigestCollector implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
