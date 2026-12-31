import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/session.dart';
import '../core/sync_service.dart';
import '../theme.dart';
import '../widgets/sheep_icon.dart';
import 'abaar_screen.dart';
import 'adahi_screen.dart';
import 'dhabaih_screen.dart';
import 'picker_screen.dart';

/// الشاشة الأولى: اختيار ذبائح أو آبار، وحالة الاتصال بالكمبيوتر.
class HomeScreen extends StatefulWidget {
  const HomeScreen({
    super.key,
    required this.dhabaih,
    required this.abaar,
    required this.adahi,
    required this.shared,
    required this.sharedCount,
    required this.service,
  });

  final SyncSession dhabaih;
  final SyncSession abaar;
  final SyncSession adahi;
  final SyncSession shared;
  final ValueNotifier<int> sharedCount;
  final SyncService service;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onService);
    if (!widget.service.isConnected) {
      widget.service.connect();
    }
  }

  @override
  void dispose() {
    widget.service.removeListener(_onService);
    super.dispose();
  }

  void _onService() {
    if (mounted) setState(() {});
  }

  SyncSession _sessionFor(SyncMode mode) => switch (mode) {
        SyncMode.dhabaih => widget.dhabaih,
        SyncMode.abaar => widget.abaar,
        SyncMode.adahi => widget.adahi,
      };

  Future<void> _openPicker(SyncSession target) async {
    final picked = await Navigator.of(context).push<List<MediaItem>>(
      MaterialPageRoute(builder: (_) => const PickerScreen()),
    );
    if (picked == null || picked.isEmpty) return;
    target.addAll(picked);
  }

  Future<void> _openMode(SyncMode mode) async {
    final target = _sessionFor(mode);

    // الملفات المشاركة بتدخل القائمة اللي بيختارها.
    if (widget.shared.count > 0) {
      target.addAll(widget.shared.items);
      widget.shared.clear();
    }

    if (target.isEmpty) {
      await _openPicker(target);
      if (target.isEmpty) return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => switch (mode) {
          SyncMode.dhabaih => DhabaihScreen(session: target, service: widget.service),
          SyncMode.abaar => AbaarScreen(session: target, service: widget.service),
          SyncMode.adahi => AdahiScreen(session: target, service: widget.service),
        },
      ),
    );
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.service.isConnected;
    return Scaffold(
      appBar: AppBar(title: const Text('مزامنة أمة واحدة')),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _StatusPill(
                  connected: connected,
                  searching: widget.service.status == SyncStatus.searching,
                ),
                ValueListenableBuilder<int>(
                  valueListenable: widget.sharedCount,
                  builder: (context, count, _) {
                    if (count <= 0) return const SizedBox.shrink();
                    return _CountPill(count: count);
                  },
                ),
              ],
            ),
            const SizedBox(height: 20),
            _ModeCard(
              label: 'ذبائح',
              icon: const Icon(Icons.photo_library_outlined, size: 30, color: AppColors.green),
              count: widget.dhabaih.count,
              onTap: () => _openMode(SyncMode.dhabaih),
            ),
            const SizedBox(height: 16),
            _ModeCard(
              label: 'آبار',
              icon: const Icon(Icons.water_drop_outlined, size: 30, color: AppColors.green),
              count: widget.abaar.count,
              onTap: () => _openMode(SyncMode.abaar),
            ),
            const SizedBox(height: 16),
            _ModeCard(
              label: 'أضاحي',
              icon: const SheepIcon(size: 38),
              count: widget.adahi.count,
              onTap: () => _openMode(SyncMode.adahi),
            ),
          ],
        ),
      ),
    );
  }
}

class _StatusPill extends StatelessWidget {
  const _StatusPill({required this.connected, required this.searching});

  final bool connected;
  final bool searching;

  @override
  Widget build(BuildContext context) {
    final text = connected
        ? 'متصل بالكمبيوتر'
        : searching
            ? 'جارٍ البحث عن الكمبيوتر'
            : 'غير متصل بالكمبيوتر';
    final bg = connected ? AppColors.mintBg : const Color(0xFFEEF1EE);
    final fg = connected ? AppColors.green : AppColors.hint;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(color: bg, borderRadius: BorderRadius.circular(999)),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: connected ? AppColors.mint : AppColors.hint,
              shape: BoxShape.circle,
              boxShadow: connected
                  ? [BoxShadow(color: AppColors.mint.withValues(alpha: 0.18), spreadRadius: 3)]
                  : null,
            ),
          ),
          const SizedBox(width: 8),
          Text(
            text,
            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700, color: fg),
          ),
        ],
      ),
    );
  }
}

class _CountPill extends StatelessWidget {
  const _CountPill({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
      decoration: BoxDecoration(
        color: Colors.white,
        border: Border.all(color: AppColors.line),
        borderRadius: BorderRadius.circular(999),
      ),
      child: Text(
        '$count ملفات',
        style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({
    required this.label,
    required this.icon,
    required this.count,
    required this.onTap,
  });

  final String label;
  final Widget icon;
  final int count;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.white,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: Container(
          height: 172,
          padding: const EdgeInsets.symmetric(horizontal: 22),
          decoration: BoxDecoration(
            border: Border.all(color: AppColors.line),
            borderRadius: BorderRadius.circular(18),
          ),
          child: Row(
            children: [
              Container(
                width: 62,
                height: 62,
                decoration: BoxDecoration(
                  color: AppColors.mintBg,
                  borderRadius: BorderRadius.circular(17),
                ),
                child: Center(child: icon),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
                ),
              ),
              if (count > 0)
                Padding(
                  padding: const EdgeInsets.only(left: 8),
                  child: Text(
                    '$count',
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.muted,
                    ),
                  ),
                ),
              const Icon(Icons.chevron_left_rounded, color: Color(0xFFAEB9B0), size: 26),
            ],
          ),
        ),
      ),
    );
  }
}
