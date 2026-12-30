import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'protocol.dart';

/// الكمبيوتر اللي اتلقى على الشبكة.
class PcInfo {
  const PcInfo({required this.address, required this.port, required this.name});

  final String address;
  final int port;
  final String name;
}

/// بيدوّر على الكمبيوتر بنفسه على نفس الشبكة، زي برنامج الآبار.
class PcFinder {
  RawDatagramSocket? _socket;
  Timer? _timer;
  bool _running = false;

  /// بتستنى إعلان الكمبيوتر وتبعت سؤال في نفس الوقت. بترجع null لو مفيش كمبيوتر.
  ///
  /// التليفون هو اللي عامل الهوت سبوت، والبث العام (255.255.255.255) ممكن يطلع
  /// على شبكة الموبايل بدل الهوت سبوت، فبنسأل كمان على بث كل شبكة التليفون
  /// شغّالة عليها (x.y.z.255)، وبنسمع إعلان الكمبيوتر على نفس المنفذ.
  Future<PcInfo?> find({Duration timeout = const Duration(seconds: 6)}) async {
    RawDatagramSocket socket;
    try {
      socket = await RawDatagramSocket.bind(
        InternetAddress.anyIPv4,
        kDiscoveryPort,
        reuseAddress: true,
      );
    } catch (_) {
      socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
    }
    socket.broadcastEnabled = true;
    _socket = socket;

    final found = Completer<PcInfo?>();
    final subscription = socket.listen((event) {
      if (event != RawSocketEvent.read) return;
      final datagram = socket.receive();
      if (datagram == null) return;
      final info = _parse(datagram.data, datagram.address.address);
      if (info != null && !found.isCompleted) {
        found.complete(info);
      }
    });

    final probe = Uint8List.fromList(utf8.encode(kDiscoveryProbe));
    Future<void> ask() async {
      final targets = <InternetAddress>[InternetAddress('255.255.255.255')];
      try {
        final interfaces = await NetworkInterface.list(type: InternetAddressType.IPv4);
        for (final interface in interfaces) {
          for (final address in interface.addresses) {
            if (address.isLoopback) continue;
            final parts = address.address.split('.');
            if (parts.length != 4) continue;
            targets.add(InternetAddress('${parts[0]}.${parts[1]}.${parts[2]}.255'));
          }
        }
      } catch (_) {
        // مفيش شبكات مقروءة، هنبعت للبث العام بس.
      }
      for (final target in targets) {
        try {
          socket.send(probe, target, kDiscoveryPort);
        } catch (_) {
          // الشبكة دي مش متاحة، نجرب اللي بعدها.
        }
      }
    }

    await ask();
    final timer = Timer.periodic(const Duration(milliseconds: 900), (_) => ask());

    final result = await found.future.timeout(timeout, onTimeout: () => null);
    timer.cancel();
    await subscription.cancel();
    socket.close();
    _socket = null;
    return result;
  }

  /// بتستنى إعلان الكمبيوتر من غير ما تسأل (لما يكون التطبيق مفتوح).
  Stream<PcInfo> listen({Duration window = const Duration(minutes: 10)}) async* {
    if (_running) return;
    _running = true;
    RawDatagramSocket? socket;
    try {
      final bound = await RawDatagramSocket.bind(InternetAddress.anyIPv4, kDiscoveryPort);
      socket = bound;
      _socket = bound;
      final controller = StreamController<PcInfo>();
      final subscription = bound.listen((event) {
        if (event != RawSocketEvent.read) return;
        final datagram = bound.receive();
        if (datagram == null) return;
        final info = _parse(datagram.data, datagram.address.address);
        if (info != null) controller.add(info);
      });
      _timer = Timer(window, () => controller.close());
      yield* controller.stream;
      await subscription.cancel();
    } catch (_) {
      return;
    } finally {
      socket?.close();
      _socket = null;
      _running = false;
    }
  }

  void stop() {
    _timer?.cancel();
    _socket?.close();
    _socket = null;
    _running = false;
  }

  PcInfo? _parse(List<int> data, String address) {
    final text = utf8.decode(data, allowMalformed: true).trim();
    if (!text.startsWith(kDiscoveryReply)) return null;
    final parts = text.split(RegExp(r'\s+'));
    final port = parts.length > 1 ? int.tryParse(parts[1]) ?? kTcpPort : kTcpPort;
    final name = parts.length > 2 ? parts.sublist(2).join(' ') : '';
    return PcInfo(address: address, port: port, name: name);
  }
}
