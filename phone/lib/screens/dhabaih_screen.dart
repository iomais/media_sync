import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/session.dart';
import '../core/sync_service.dart';
import '../theme.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_row.dart';
import 'picker_screen.dart';

/// وضع ذبائح: الملفات بتنزل في مجلد يوم كل ملف.
class DhabaihScreen extends StatefulWidget {
  const DhabaihScreen({super.key, required this.session, required this.service});

  final SyncSession session;
  final SyncService service;

  @override
  State<DhabaihScreen> createState() => _DhabaihScreenState();
}

class _DhabaihScreenState extends State<DhabaihScreen> {
  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    widget.service.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.session.removeListener(_refresh);
    widget.service.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  Future<void> _addFiles() async {
    final picked = await Navigator.of(context).push<List<MediaItem>>(
      MaterialPageRoute(builder: (_) => const PickerScreen()),
    );
    if (picked == null || picked.isEmpty) return;
    widget.session.addAll(picked);
  }

  Future<void> _removeDone() async {
    final kept = await widget.session.removeDone();
    if (mounted && kept > 0) {
      showNotice(context, '$kept ملفات ما اتمسحتش من التليفون');
    }
  }

  void _showError() {
    final error = widget.service.lastError;
    if (mounted && error != null) showNotice(context, error);
  }

  Future<void> _send() async {
    await widget.service.send(session: widget.session, mode: SyncMode.dhabaih);
    _showError();
  }

  /// الأيام اللي هتتعمل، لو الملفات كلها في يوم واحد بنعرضه.
  String get _folderLabel {
    final days = <String>{};
    for (final item in widget.session.items) {
      days.add(item.dayLabel);
    }
    if (days.isEmpty) return '';
    if (days.length == 1) return days.first;
    final first = days.first;
    return '$first و${days.length - 1} أيام أخرى';
  }

  @override
  Widget build(BuildContext context) {
    final sending = widget.service.status == SyncStatus.sending;
    final hasDone = widget.session.items.any((i) => i.isDone);
    return Scaffold(
      appBar: AppBar(
        title: const Text('ذبائح'),
        actions: [
          IconButton(
            onPressed: sending ? null : _addFiles,
            icon: const Icon(Icons.add_rounded),
            color: AppColors.green,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              decoration: BoxDecoration(
                color: Colors.white,
                border: Border.all(color: AppColors.line),
                borderRadius: BorderRadius.circular(16),
              ),
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
                    child: Row(
                      children: [
                        const Icon(Icons.folder_outlined, size: 20, color: AppColors.green),
                        const SizedBox(width: 12),
                        const Text(
                          'المجلد',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.muted,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          _folderLabel,
                          textDirection: TextDirection.ltr,
                          style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 2),
              child: Text(
                'الملفات',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: AppColors.muted,
                ),
              ),
            ),
            const SizedBox(height: 6),
            Expanded(
              child: Container(
                decoration: BoxDecoration(
                  color: Colors.white,
                  border: Border.all(color: AppColors.line),
                  borderRadius: BorderRadius.circular(16),
                ),
                clipBehavior: Clip.antiAlias,
                child: ListView.separated(
                  padding: EdgeInsets.zero,
                  itemCount: widget.session.items.length,
                  separatorBuilder: (_, __) => const Divider(
                    height: 1,
                    thickness: 1,
                    color: Color(0xFFEDF2ED),
                  ),
                  itemBuilder: (context, index) {
                    final item = widget.session.items[index];
                    return InkWell(
                      onTap: sending
                          ? null
                          : () => showFileActions(context, widget.session, item),
                      child: FileRow(item: item),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: Container(
        height: 86,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: const BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: AppColors.line)),
        ),
        child: Row(
          children: [
            if (hasDone)
              Expanded(
                child: SizedBox(
                  height: 52,
                  child: OutlinedButton(
                    onPressed: sending ? null : _removeDone,
                    style: OutlinedButton.styleFrom(
                      foregroundColor: AppColors.danger,
                      side: const BorderSide(color: Color(0xFFEFD2D2), width: 1.5),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14),
                      ),
                      textStyle: const TextStyle(
                        fontFamily: 'Cairo',
                        fontSize: 15.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    child: const Text('حذف المنقول'),
                  ),
                ),
              ),
            if (hasDone) const SizedBox(width: 10),
            Expanded(
              flex: hasDone ? 1 : 2,
              child: SizedBox(
                height: 52,
                child: FilledButton(
                  onPressed: sending
                      ? widget.service.cancel
                      : (widget.session.isEmpty ? null : _send),
                  style: sending
                      ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
                      : null,
                  child: Text(sending ? 'إلغاء' : 'إرسال'),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
