import 'dart:async';

import 'package:receive_sharing_intent/receive_sharing_intent.dart';

/// استقبال الملفات اللي اتشاركت من الجاليري.
class ShareIntake {
  StreamSubscription<List<SharedMediaFile>>? _subscription;
  final _controller = StreamController<List<String>>.broadcast();

  Stream<List<String>> get stream => _controller.stream;

  /// بيبدأ يسمع، وبيرجع الملفات اللي التطبيق اتفتح بيها (لو اتفتح من المشاركة).
  Future<List<String>> start() async {
    final initial = await ReceiveSharingIntent.instance.getInitialMedia();
    ReceiveSharingIntent.instance.reset();

    _subscription = ReceiveSharingIntent.instance.getMediaStream().listen(
      (files) {
        final paths = _paths(files);
        if (paths.isNotEmpty) _controller.add(paths);
      },
      onError: (_) {},
    );

    return _paths(initial);
  }

  List<String> _paths(List<SharedMediaFile> files) {
    final out = <String>[];
    for (final file in files) {
      final path = file.path;
      if (path.isEmpty) continue;
      final type = file.type;
      if (type == SharedMediaType.image || type == SharedMediaType.video) {
        out.add(path);
      }
    }
    return out;
  }

  void dispose() {
    _subscription?.cancel();
    _controller.close();
  }
}
