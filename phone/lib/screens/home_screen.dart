import 'dart:async';

import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/session.dart';
import '../core/sync_service.dart';
import '../theme.dart';
import 'abaar_screen.dart';
import 'dhabaih_screen.dart';
import 'picker_screen.dart';

/// الشاشة الأولى: اختيار ذبائح أو آبار، وحالة الاتصال بالكمبيوتر.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, required this.session, required this.service});

  final SyncSession session;
  final SyncService service;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  Timer? _heartbeat;

  @override
  void initState() {
    super.initState();
    widget.service.addListener(_onService);
    if (!widget.service.isConnected) {
      widget.service.connect();
    }
    _heartbeat = Timer.periodic(
      const Duration(seconds: 12),
      (_) => widget.service.ping(),
    );
  }

  @override
  void dispose() {
    _heartbeat?.cancel();
    widget.service.removeListener(_onService);
    super.dispose();
  }

  void _onService() {
    if (mounted) setState(() {});
  }

  Future<void> _openPicker() async {
    final picked = await Navigator.of(context).push<List<MediaItem>>(
      MaterialPageRoute(builder: (_) => const PickerScreen()),
    );
    if (picked == null || picked.isEmpty) return;
    widget.session.addAll(picked);
  }

  Future<void> _openMode(SyncMode mode) async {
    if (widget.session.isEmpty) {
      await _openPicker();
      if (widget.session.isEmpty) return;
    }
    if (!mounted) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => mode == SyncMode.dhabaih
            ? DhabaihScreen(session: widget.session, service: widget.service)
            : AbaarScreen(session: widget.session, service: widget.service),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final connected = widget.service.isConnected;
    return Scaffold(
      appBar: AppBar(
        title: const Text('نقل الوسائط'),
        actions: [
          IconButton(
            onPressed: _openPicker,
            icon: const Icon(Icons.add_rounded),
            color: AppColors.green,
            tooltip: '',
          ),
          const SizedBox(width: 6),
        ],
      ),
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
                _StatusPill(connected: connected, searching: widget.service.status == SyncStatus.searching),
                if (widget.session.count > 0)
                  _CountPill(count: widget.session.count),
              ],
            ),
            const SizedBox(height: 20),
            _ModeCard(
              label: 'ذبائح',
              icon: Icons.photo_library_outlined,
              onTap: () => _openMode(SyncMode.dhabaih),
            ),
            const SizedBox(height: 16),
            _ModeCard(
              label: 'آبار',
              icon: Icons.water_drop_outlined,
              onTap: () => _openMode(SyncMode.abaar),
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
  const _ModeCard({required this.label, required this.icon, required this.onTap});

  final String label;
  final IconData icon;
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
                child: Icon(icon, size: 30, color: AppColors.green),
              ),
              const SizedBox(width: 18),
              Expanded(
                child: Text(
                  label,
                  style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w700),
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
