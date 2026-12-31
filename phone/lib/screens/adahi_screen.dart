import 'package:flutter/material.dart';

import '../core/models.dart';
import '../core/session.dart';
import '../core/sync_service.dart';
import '../theme.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_row.dart';
import '../widgets/transfer_done.dart';
import 'picker_screen.dart';

/// وضع أضاحي: كل دفعة بتنزل في فولدر لوحدها جوه فولدر تاريخ اليوم على الكمبيوتر،
/// واسم الفولدر بيتكتب هناك وقت الإرسال.
class AdahiScreen extends StatefulWidget {
  const AdahiScreen({super.key, required this.session, required this.service});

  final SyncSession session;
  final SyncService service;

  @override
  State<AdahiScreen> createState() => _AdahiScreenState();
}

class _AdahiScreenState extends State<AdahiScreen> {
  final TextEditingController _nameController = TextEditingController();

  /// وضع التحديد: بيشيل ملف أو أكتر من القائمة قبل الإرسال.
  bool _selecting = false;
  final Set<String> _picked = <String>{};

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    widget.service.addListener(_refresh);
    _nameController.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.session.removeListener(_refresh);
    widget.service.removeListener(_refresh);
    _nameController.dispose();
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
    await widget.session.removeDone();
    final error = widget.session.lastDeleteError;
    if (mounted && error != null) showNotice(context, error);
  }

  void _toggleSelecting() {
    setState(() {
      _selecting = !_selecting;
      _picked.clear();
    });
  }

  void _togglePick(MediaItem item) {
    setState(() {
      if (!_picked.remove(item.path)) _picked.add(item.path);
    });
  }

  void _removePicked() {
    final picked = widget.session.items.where((i) => _picked.contains(i.path)).toList();
    for (final item in picked) {
      widget.session.remove(item);
    }
    setState(() {
      _picked.clear();
      _selecting = false;
    });
  }

  void _showError() {
    final error = widget.service.lastError;
    if (mounted && error != null) showNotice(context, error);
  }

  Future<void> _send() async {
    final before = widget.session.doneCount;
    await widget.service.send(
      session: widget.session,
      mode: SyncMode.adahi,
      folder: _name.isEmpty ? null : _name,
    );
    _showError();
    _announceMoved(before);
  }

  /// اسم الدفعة زي ما هو مكتوب فوق (فاضي = الكمبيوتر يرقّم لوحده).
  String get _name => _nameController.text.trim();

  /// فولدر اليوم اللي الدفعة هتنزل جواه: تاريخ الكمبيوتر لو متصل، وإلا
  /// تاريخ التليفون (الاتنين نفس اليوم).
  String get _dayLabel {
    final pc = widget.service.pcDay;
    if (pc != null && pc.isNotEmpty) return pc;
    final now = DateTime.now();
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(now.day)}-${two(now.month)}-${now.year}';
  }

  /// نافذة صغيرة بعد ما النقل يخلص، بعدد الملفات اللي اتنقلت في الجولة دي.
  void _announceMoved(int before) {
    final moved = widget.session.doneCount - before;
    if (!mounted || moved <= 0) return;
    showTransferDone(context, moved);
  }

  Widget _selectionBar() {
    return Container(
      height: 86,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: const BoxDecoration(
        color: Colors.white,
        border: Border(top: BorderSide(color: AppColors.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton(
                onPressed: _toggleSelecting,
                style: OutlinedButton.styleFrom(
                  foregroundColor: AppColors.muted,
                  side: const BorderSide(color: AppColors.line2, width: 1.5),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontFamily: 'Cairo',
                    fontSize: 15.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                child: const Text('إلغاء'),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            flex: 2,
            child: SizedBox(
              height: 52,
              child: FilledButton(
                onPressed: _picked.isEmpty ? null : _removePicked,
                style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                child: Text('شيل المحدد (${_picked.length})'),
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sending = widget.service.status == SyncStatus.sending;
    final hasDone = widget.session.items.any((i) => i.isDone);
    return Scaffold(
      appBar: AppBar(
        title: const Text('أضاحي'),
        actions: [
          IconButton(
            onPressed: sending ? null : _addFiles,
            icon: const Icon(Icons.add_rounded),
            color: AppColors.green,
          ),
          if (!sending && !widget.session.isEmpty)
            IconButton(
              onPressed: _toggleSelecting,
              icon: Icon(_selecting ? Icons.close_rounded : Icons.checklist_rounded),
              color: _selecting ? AppColors.muted : AppColors.green,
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
                    padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'اسم الدفعة',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.muted,
                          ),
                        ),
                        const SizedBox(height: 7),
                        Container(
                          height: 52,
                          padding: const EdgeInsets.symmetric(horizontal: 14),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFBFCFB),
                            border: Border.all(color: AppColors.line2, width: 1.5),
                            borderRadius: BorderRadius.circular(12),
                          ),
                          child: TextField(
                            controller: _nameController,
                            textAlign: TextAlign.right,
                            enabled: !sending,
                            style: const TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: AppColors.ink,
                            ),
                            decoration: const InputDecoration(
                              border: InputBorder.none,
                              isDense: true,
                              contentPadding: EdgeInsets.symmetric(vertical: 12),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  const Divider(height: 1, thickness: 1, color: Color(0xFFEDF2ED)),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(15, 13, 15, 13),
                    child: Row(
                      children: [
                        const Text(
                          'الوجهة',
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.muted,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          // اسم عربي جوه مسار لاتيني: بنعزله عشان ترتيبه يبان صح.
                          _name.isEmpty
                              ? _dayLabel
                              : '$_dayLabel\\\u2068$_name\u2069',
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
                          : _selecting
                              ? () => _togglePick(item)
                              : () => showFileActions(context, widget.session, item),
                      child: FileRow(
                        item: item,
                        selected: _selecting ? _picked.contains(item.path) : null,
                      ),
                    );
                  },
                ),
              ),
            ),
          ],
        ),
      ),
      bottomNavigationBar: _selecting ? _selectionBar() : Container(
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
                      : (_name.isEmpty || widget.session.isEmpty ? null : _send),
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
