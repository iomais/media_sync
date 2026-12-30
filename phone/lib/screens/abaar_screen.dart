import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/models.dart';
import '../core/session.dart';
import '../core/sync_service.dart';
import '../theme.dart';
import '../widgets/file_actions.dart';
import '../widgets/file_row.dart';
import 'picker_screen.dart';

/// وضع آبار: رقم البئر بيتكتب وقت الإرسال، وكل دفعة ليها رقمها.
class AbaarScreen extends StatefulWidget {
  const AbaarScreen({super.key, required this.session, required this.service});

  final SyncSession session;
  final SyncService service;

  @override
  State<AbaarScreen> createState() => _AbaarScreenState();
}

class _AbaarScreenState extends State<AbaarScreen> {
  final TextEditingController _wellController = TextEditingController();

  @override
  void initState() {
    super.initState();
    widget.session.addListener(_refresh);
    widget.service.addListener(_refresh);
    _wellController.addListener(_refresh);
  }

  @override
  void dispose() {
    widget.session.removeListener(_refresh);
    widget.service.removeListener(_refresh);
    _wellController.dispose();
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  int? get _well {
    final value = int.tryParse(_wellController.text.trim());
    if (value == null || value <= 0) return null;
    return value;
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
    final well = _well;
    if (well == null) return;
    await widget.service.send(
      session: widget.session,
      mode: SyncMode.abaar,
      well: well,
    );
    _showError();
  }

  @override
  Widget build(BuildContext context) {
    final sending = widget.service.status == SyncStatus.sending;
    final hasDone = widget.session.items.any((i) => i.isDone);
    final well = _well;
    return Scaffold(
      appBar: AppBar(
        title: const Text('آبار'),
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
                    padding: const EdgeInsets.fromLTRB(15, 14, 15, 14),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        const Text(
                          'رقم البئر',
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
                            controller: _wellController,
                            keyboardType: TextInputType.number,
                            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                            textAlign: TextAlign.right,
                            textDirection: TextDirection.ltr,
                            enabled: !sending,
                            style: const TextStyle(
                              fontSize: 24,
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
                          well == null ? 'Media\\Well No.' : 'Media\\Well No.$well',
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
                      : (well == null || widget.session.isEmpty ? null : _send),
                  style: sending
                      ? FilledButton.styleFrom(backgroundColor: AppColors.danger)
                      : null,
                  child: Text(sending ? 'إلغاء' : (well == null ? 'إرسال' : 'إرسال إلى $well')),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
