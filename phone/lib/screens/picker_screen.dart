import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/models.dart';
import '../theme.dart';

/// اختيار الملفات من الجاليري: صور وفيديو، تحديد متعدد، ومعرض ألبومات فوق الشبكة.
class PickerScreen extends StatefulWidget {
  const PickerScreen({super.key});

  @override
  State<PickerScreen> createState() => _PickerScreenState();
}

class _PickerScreenState extends State<PickerScreen> {
  final List<AssetEntity> _assets = [];
  final Set<String> _selected = <String>{};
  final ScrollController _scroll = ScrollController();

  List<AssetPathEntity> _albums = const [];
  AssetPathEntity? _album;
  int _page = 0;
  bool _hasMore = true;
  bool _loading = true;
  bool _denied = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _scroll.addListener(_maybeLoadMore);
    _init();
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _init() async {
    final permission = await PhotoManager.requestPermissionExtend();
    if (!permission.hasAccess) {
      setState(() {
        _loading = false;
        _denied = true;
      });
      return;
    }
    final albums = await PhotoManager.getAssetPathList(type: RequestType.common);
    if (albums.isEmpty) {
      setState(() => _loading = false);
      return;
    }
    _albums = albums;
    _album = albums.firstWhere(
      (a) => a.isAll,
      orElse: () => albums.first,
    );
    await _loadPage();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _selectAlbum(AssetPathEntity album) async {
    if (album.id == _album?.id) return;
    setState(() {
      _album = album;
      _assets.clear();
      _page = 0;
      _hasMore = true;
      _loading = true;
    });
    await _loadPage();
    if (mounted) setState(() => _loading = false);
  }

  Future<void> _loadPage() async {
    final album = _album;
    if (album == null || !_hasMore) return;
    final items = await album.getAssetListPaged(page: _page, size: 60);
    if (items.isEmpty) {
      _hasMore = false;
      return;
    }
    _page++;
    if (mounted) setState(() => _assets.addAll(items));
  }

  void _maybeLoadMore() {
    if (_scroll.position.pixels >= _scroll.position.maxScrollExtent - 400) {
      _loadPage();
    }
  }

  void _toggle(AssetEntity asset) {
    setState(() {
      if (_selected.contains(asset.id)) {
        _selected.remove(asset.id);
      } else {
        _selected.add(asset.id);
      }
    });
  }

  Future<void> _confirm() async {
    if (_busy) return;
    setState(() => _busy = true);
    final chosen = _assets.where((a) => _selected.contains(a.id)).toList();
    final out = <MediaItem>[];
    for (final asset in chosen) {
      final file = await asset.originFile;
      if (file == null) continue;
      final name = asset.title ?? file.uri.pathSegments.last;
      out.add(
        MediaItem(
          path: file.path,
          name: name,
          size: await file.length(),
          // تاريخ التصوير من الجاليري هو الأساس.
          fileDate: asset.createDateTime,
          isVideo: asset.type == AssetType.video,
          assetId: asset.id,
        ),
      );
    }
    if (!mounted) return;
    Navigator.of(context).pop<List<MediaItem>>(out);
  }

  String _albumLabel(AssetPathEntity album) {
    if (album.isAll) return 'الكل';
    final name = album.name.trim();
    return name.isEmpty ? 'ألبوم' : name;
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('الملفات')),
      body: _loading && _assets.isEmpty
          ? const SizedBox.shrink()
          : _denied
              ? Center(
                  child: TextButton(
                    onPressed: () => PhotoManager.openSetting(),
                    child: const Text('فتح إعدادات الصلاحيات'),
                  ),
                )
              : Column(
                  children: [
                    SizedBox(
                      height: 48,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        itemCount: _albums.length,
                        separatorBuilder: (_, __) => const SizedBox(width: 8),
                        itemBuilder: (context, index) {
                          final album = _albums[index];
                          final active = album.id == _album?.id;
                          return GestureDetector(
                            onTap: () => _selectAlbum(album),
                            child: Container(
                              padding: const EdgeInsets.symmetric(horizontal: 14),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: active ? AppColors.mintBg : Colors.white,
                                border: Border.all(
                                  color: active ? AppColors.green : AppColors.line,
                                ),
                                borderRadius: BorderRadius.circular(999),
                              ),
                              child: Text(
                                _albumLabel(album),
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w700,
                                  color: active ? AppColors.green : AppColors.muted,
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                    Expanded(
                      child: GridView.builder(
                        controller: _scroll,
                        padding: const EdgeInsets.all(10),
                        gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                          crossAxisCount: 3,
                          mainAxisSpacing: 6,
                          crossAxisSpacing: 6,
                        ),
                        itemCount: _assets.length,
                        itemBuilder: (context, index) {
                          final asset = _assets[index];
                          return _Tile(
                            asset: asset,
                            selected: _selected.contains(asset.id),
                            onTap: () => _toggle(asset),
                          );
                        },
                      ),
                    ),
                  ],
                ),
      bottomNavigationBar: _loading && _assets.isEmpty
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
                        onPressed: _selected.isEmpty || _busy ? null : _confirm,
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
  const _Tile({required this.asset, required this.selected, required this.onTap});

  final AssetEntity asset;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final isVideo = asset.type == AssetType.video;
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
        clipBehavior: Clip.antiAlias,
        child: Stack(
          fit: StackFit.expand,
          children: [
            FutureBuilder<Uint8List?>(
              future: asset.thumbnailDataWithSize(const ThumbnailSize(300, 300)),
              builder: (context, snapshot) {
                final bytes = snapshot.data;
                if (bytes == null) {
                  return Center(
                    child: Icon(
                      isVideo ? Icons.play_circle_outline : Icons.image_outlined,
                      size: 26,
                      color: selected ? AppColors.green : const Color(0xFFA3AFA6),
                    ),
                  );
                }
                return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
              },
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
