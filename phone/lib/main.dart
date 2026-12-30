import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/models.dart';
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

class _MediaSenderAppState extends State<MediaSenderApp> {
  final SyncSession _session = SyncSession();
  final SyncService _service = SyncService();
  final ShareIntake _shareIntake = ShareIntake();
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    _startShareIntake();
  }

  /// لو التطبيق اتفتح من «مشاركة» في الجاليري، الملفات بتكون جاهزة.
  Future<void> _startShareIntake() async {
    final initial = await _shareIntake.start();
    if (initial.isNotEmpty) {
      _session.addAll(await SyncService.itemsFromPaths(initial));
    }
    _shareIntake.stream.listen((paths) async {
      if (paths.isEmpty) return;
      _session.addAll(await SyncService.itemsFromPaths(paths));
      _navigatorKey.currentState?.popUntil((route) => route.isFirst);
    });
  }

  @override
  void dispose() {
    _shareIntake.dispose();
    _service.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'نقل الوسائط',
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
      home: HomeScreen(session: _session, service: _service),
    );
  }
}
