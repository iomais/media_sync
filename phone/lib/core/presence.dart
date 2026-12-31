import 'dart:async';

import 'protocol.dart';

/// اتصال حضور خفيف: التطبيق بيسيب اتصال واحد مفتوح بالكمبيوتر وبيبعت نبضة كل
/// شوية، فالكمبيوتر يبان «متصل» طول ما التطبيق مفتوح، ويرجع «غير متصل» لما
/// التطبيق يتقفل أو الشبكة تقطع. مش بيحمّل حاجة ومش بيصحّي التليفون في الخلفية
/// (بنقفله لما التطبيق يروح للخلفية).
class Presence {
  Presence({
    required this.connect,
    this.interval = const Duration(seconds: 20),
  });

  /// بيفتح اتصال جديد بالكمبيوتر، أو بيرجع null لو الكمبيوتر مش موجود.
  final Future<TransferClient?> Function() connect;
  final Duration interval;

  Timer? _timer;
  TransferClient? _client;
  bool _on = false;
  bool _busy = false;

  bool get isOn => _on;

  void start() {
    if (_on) return;
    _on = true;
    _timer = Timer.periodic(interval, (_) => _pulse());
    _pulse();
  }

  Future<void> stop() async {
    _on = false;
    _timer?.cancel();
    _timer = null;
    final client = _client;
    _client = null;
    try {
      await client?.close();
    } catch (_) {
      // الاتصال مقفول خلاص.
    }
  }

  /// نبضة واحدة بس في نفس الوقت: بتفتح الاتصال لو مقفول، وبعدها بتبعت ping.
  Future<void> _pulse() async {
    if (!_on || _busy) return;
    _busy = true;
    var client = _client;
    try {
      if (client == null) {
        client = await connect();
        if (client == null) return;
        if (!_on) {
          try {
            await client.close();
          } catch (_) {}
          return;
        }
        _client = client;
        return;
      }
      await client.ping();
    } catch (_) {
      if (identical(_client, client)) _client = null;
      try {
        await client?.close();
      } catch (_) {}
    } finally {
      _busy = false;
    }
  }
}
