import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/session.dart';
import 'core/share_intake.dart';
import 'core/sync_service.dart';
import 'screens/home_screen.dart';
import 'theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const MediaSenderApp());
}

class MediaSenderApp extends StatefulWidget {
  const MediaSenderApp({super.key});

  @override
  State<MediaSenderApp> createState() => _MediaSenderAppState();
}

class _MediaSenderAppState extends State<MediaSenderApp> with WidgetsBindingObserver {
  /// قائمة ذبائح وقائمة آبار منفصلتين، كل واحدة بحالة «تم النقل» بتاعتها.
  final SyncSession _dhabaih = SyncSession();
  final SyncSession _abaar = SyncSession();
  final SyncSession _adahi = SyncSession();

  /// الملفات الجاية من المشاركة، لحد ما يختار ذبائح أو آبار.
  final SyncSession _shared = SyncSession();

  /// عدد الملفات المشاركة، بيظهر فوراً قبل ما الملفات تتحمّل.
  final ValueNotifier<int> _sharedCount = ValueNotifier<int>(0);

  final SyncService _service = SyncService();
  final ShareIntake _shareIntake = ShareIntake();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _startShareIntake();
    // التطبيق مفتوح: الكمبيوتر يشوفه «متصل».
    _service.startPresence();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // في الخلفية مافيش حضور ولا نبضات: التليفون مايتصحّاش على الفاضي.
    if (state == AppLifecycleState.resumed) {
      _service.startPresence();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _service.stopPresence();
    }
  }

  /// لو التطبيق اتفتح من «مشاركة» في الجاليري، العدد يظهر على طول وبعدها
  /// الملفات تتجهّز.
  Future<void> _startShareIntake() async {
    final initial = await _shareIntake.start();
    _ingest(initial);
    _shareIntake.stream.listen(_ingest);
  }

  Future<void> _ingest(List<String> paths) async {
    if (paths.isEmpty) return;
    _sharedCount.value = paths.length;
    final items = await SyncService.itemsFromPaths(paths);
    _shared.addAll(items);
    _sharedCount.value = _shared.count;
    _navigatorKey.currentState?.popUntil((route) => route.isFirst);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _service.stopPresence();
    _shareIntake.dispose();
    _service.dispose();
    _sharedCount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'مزامنة أمة واحدة',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      builder: (context, child) {
        return Directionality(
          textDirection: TextDirection.rtl,
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: HomeScreen(
        dhabaih: _dhabaih,
        abaar: _abaar,
        adahi: _adahi,
        shared: _shared,
        sharedCount: _sharedCount,
        service: _service,
      ),
    );
  }
}
