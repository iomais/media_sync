import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/session.dart';
import 'core/session_store.dart';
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
  final SessionStore _store = SessionStore();
  Timer? _saveTimer;
  final ShareIntake _shareIntake = ShareIntake();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _dhabaih.addListener(_scheduleSave);
    _abaar.addListener(_scheduleSave);
    _adahi.addListener(_scheduleSave);
    _startShareIntake();
    _restoreSessions();
    // التطبيق مفتوح: الكمبيوتر يشوفه «متصل».
    _service.startPresence();
  }

  /// قوائم الإرسال بتتحفظ على التليفون، فلو التطبيق اتقفل في نص الدفعة ترجع
  /// زي ما هي لما يتفتح تاني.
  Future<void> _restoreSessions() async {
    for (final name in SessionStore.sessionNames) {
      final session = _sessionByName(name);
      if (session == null) continue;
      final items = await _store.load(name);
      if (items.isEmpty) continue;
      session.addAll(items);
    }
  }

  SyncSession? _sessionByName(String name) => switch (name) {
        'dhabaih' => _dhabaih,
        'abaar' => _abaar,
        'adahi' => _adahi,
        _ => null,
      };

  void _scheduleSave() {
    _saveTimer?.cancel();
    _saveTimer = Timer(const Duration(seconds: 1), _saveSessions);
  }

  Future<void> _saveSessions() async {
    for (final name in SessionStore.sessionNames) {
      final session = _sessionByName(name);
      if (session != null) await _store.save(name, session);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // في الخلفية مافيش حضور ولا نبضات: التليفون مايتصحّاش على الفاضي.
    if (state == AppLifecycleState.resumed) {
      _service.startPresence();
    } else if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      _service.stopPresence();
      // آخر حفظ قبل ما التطبيق يروح للخلفية.
      _saveSessions();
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
    _saveTimer?.cancel();
    _saveSessions();
    _dhabaih.removeListener(_scheduleSave);
    _abaar.removeListener(_scheduleSave);
    _adahi.removeListener(_scheduleSave);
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
