import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import '../theme.dart';

/// اختيار الملفات: بيفتح جاليري التليفون، وبعدها بيعرض اللي اتحدد
/// عشان يشيل منه أو يأكّد.
class PickerScreen extends StatefulWidget {
  const PickerScreen({super.key});

  @override
  State<PickerScreen> createState() => _PickerScreenState();
}

class _PickerScreenState extends State<PickerScreen> {
  final ImagePicker _picker = ImagePicker();
  final Set<String> _selected = <String>{};
  List<XFile> _files = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _pick());
  }

  Future<void> _pick() async {
    try {
      final files = await _picker.pickMultipleMedia();
      if (!mounted) return;
      if (files.isEmpty) {
        Navigator.of(context).pop<List<String>>();
        return;
      }
      setState(() {
        _files = files;
        _selected
          ..clear()
          ..addAll(files.map((f) => f.path));
        _loading = false;
      });
    } catch (_) {
      if (mounted) Navigator.of(context).pop<List<String>>();
    }
  }

  void _toggle(XFile file) {
    setState(() {
      if (_selected.contains(file.path)) {
        _selected.remove(file.path);
      } else {
        _selected.add(file.path);
      }
    });
  }

  bool _isVideo(XFile file) {
    final name = file.name.toLowerCase();
    return name.endsWith('.mp4') ||
        name.endsWith('.mov') ||
        name.endsWith('.3gp') ||
        name.endsWith('.mkv') ||
        name.endsWith('.avi') ||
        name.endsWith('.webm') ||
        name.endsWith('.m4v');
  }

  void _confirm() {
    final ordered = _files
        .where((f) => _selected.contains(f.path))
        .map((f) => f.path)
        .toList();
    Navigator.of(context).pop<List<String>>(ordered);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الملفات'),
        actions: [
          IconButton(
            onPressed: _loading ? null : _pick,
            icon: const Icon(Icons.add_rounded),
            color: AppColors.green,
          ),
          const SizedBox(width: 6),
        ],
      ),
      body: _loading
          ? const SizedBox.shrink()
          : GridView.builder(
              padding: const EdgeInsets.all(10),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3,
                mainAxisSpacing: 6,
                crossAxisSpacing: 6,
              ),
              itemCount: _files.length,
              itemBuilder: (context, index) {
                final file = _files[index];
                final selected = _selected.contains(file.path);
                return _Tile(
                  file: file,
                  selected: selected,
                  isVideo: _isVideo(file),
                  onTap: () => _toggle(file),
                );
              },
            ),
      bottomNavigationBar: _loading
          ? null
          : Container(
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
                      child: FilledButton(
                        onPressed: _selected.isEmpty ? null : _confirm,
                        child: Text('تم (${_selected.length})'),
                      ),
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}

class _Tile extends StatelessWidget {
  const _Tile({
    required this.file,
    required this.selected,
    required this.isVideo,
    required this.onTap,
  });

  final XFile file;
  final bool selected;
  final bool isVideo;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          color: selected ? AppColors.mintBg : const Color(0xFFE9EDE9),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? AppColors.green : Colors.transparent,
            width: 2.5,
          ),
        ),
        child: Stack(
          children: [
            Center(
              child: Icon(
                isVideo ? Icons.play_circle_outline : Icons.image_outlined,
                size: 26,
                color: selected ? AppColors.green : const Color(0xFFA3AFA6),
              ),
            ),
            if (isVideo)
              Positioned(
                bottom: 6,
                left: 6,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: Color(0x6B000000),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.play_arrow_rounded, size: 16, color: Colors.white),
                ),
              ),
            if (selected)
              Positioned(
                top: 5,
                right: 5,
                child: Container(
                  width: 22,
                  height: 22,
                  decoration: const BoxDecoration(
                    color: AppColors.green,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.check_rounded, size: 15, color: Colors.white),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
