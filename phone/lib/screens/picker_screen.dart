import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:photo_manager/photo_manager.dart';

import '../core/models.dart';
import '../theme.dart';

/// اختيار الملفات من الجاليري: صور وفيديو، تحديد متعدد، ومعرض ألبومات فوق
/// الشبكة. جوه الألبوم الملفات مجموعات باليوم، وفيه فلتر يوم، وزرار «تحديد
/// الكل» للألبوم وزرار «تحديد اليوم» لكل مجموعة.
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

  /// اليوم المختار في الفلتر، أو null لكل الأيام.
  DateTime? _dayFilter;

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
      _selected.clear();
      _dayFilter = null;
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

  /// بتحمّل باقي صفحات الألبوم (بيانات بس، الصور المصغّرة بتتحمّل لما تظهر).
  Future<void> _loadAll() async {
    final album = _album;
    if (album == null) return;
    while (_hasMore) {
      final items = await album.getAssetListPaged(page: _page, size: 300);
      if (items.isEmpty) {
        _hasMore = false;
        break;
      }
      _page++;
      _assets.addAll(items);
    }
    if (mounted) setState(() {});
  }

  static DateTime _dayKey(DateTime date) => DateTime(date.year, date.month, date.day);

  static String dayLabel(DateTime day) {
    final now = DateTime.now();
    final today = _dayKey(now);
    final value = _dayKey(day);
    if (value == today) return 'النهارده';
    if (value == today.subtract(const Duration(days: 1))) return 'امبارح';
    String two(int v) => v.toString().padLeft(2, '0');
    return '${two(value.day)}-${two(value.month)}-${value.year}';
  }

  /// الأيام الموجودة في الألبوم، الأحدث الأول.
  List<DateTime> get _days {
    final seen = <DateTime>{};
    for (final asset in _assets) {
      seen.add(_dayKey(asset.createDateTime));
    }
    final list = seen.toList()..sort((a, b) => b.compareTo(a));
    return list;
  }

  List<AssetEntity> get _visible {
    final day = _dayFilter;
    if (day == null) return _assets;
    return _assets.where((a) => _dayKey(a.createDateTime) == day).toList();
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

  bool get _allSelected =>
      _assets.isNotEmpty && _assets.every((a) => _selected.contains(a.id));

  /// «تحديد الكل»: بتحمّل كل الألبوم الأول، وبعدين بتحدد كل ملفاته.
  Future<void> _toggleAll() async {
    if (_busy) return;
    if (_allSelected) {
      setState(_selected.clear);
      return;
    }
    setState(() => _busy = true);
    await _loadAll();
    if (!mounted) return;
    setState(() {
      _selected.addAll(_assets.map((a) => a.id));
      _busy = false;
    });
  }

  /// «تحديد اليوم»: كل ملفات يوم واحد.
  Future<void> _selectDay(DateTime day) async {
    if (_busy) return;
    setState(() => _busy = true);
    await _loadAll();
    if (!mounted) return;
    setState(() {
      for (final asset in _assets) {
        if (_dayKey(asset.createDateTime) == day) _selected.add(asset.id);
      }
      _busy = false;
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
    final empty = _loading && _assets.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('الملفات')),
      body: empty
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
                          return _Chip(
                            label: _albumLabel(album),
                            active: active,
                            onTap: () => _selectAlbum(album),
                          );
                        },
                      ),
                    ),
                    if (_days.length > 1)
                      SizedBox(
                        height: 44,
                        child: ListView.separated(
                          scrollDirection: Axis.horizontal,
                          padding: const EdgeInsets.fromLTRB(12, 4, 12, 6),
                          itemCount: _days.length + 1,
                          separatorBuilder: (_, __) => const SizedBox(width: 8),
                          itemBuilder: (context, index) {
                            if (index == 0) {
                              return _Chip(
                                label: 'كل الأيام',
                                active: _dayFilter == null,
                                onTap: () => setState(() => _dayFilter = null),
                              );
                            }
                            final day = _days[index - 1];
                            return _Chip(
                              label: dayLabel(day),
                              active: _dayFilter == day,
                              onTap: () => setState(() => _dayFilter = day),
                            );
                          },
                        ),
                      ),
                    Expanded(child: _grid()),
                  ],
                ),
      bottomNavigationBar: empty || _denied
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
                      child: OutlinedButton(
                        onPressed: _busy || _assets.isEmpty ? null : _toggleAll,
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.green,
                          side: const BorderSide(color: AppColors.line2, width: 1.5),
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                          textStyle: const TextStyle(
                            fontFamily: 'Cairo',
                            fontSize: 14.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        child: Text(_allSelected ? 'إلغاء التحديد' : 'تحديد الكل'),
                      ),
                    ),
                  ),
                  const SizedBox(width: 10),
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

  Widget _grid() {
    final items = _visible;
    // سطور: عنوان يوم، وبعده صفوف من ٣ ملفات.
    final rows = <_Entry>[];
    DateTime? current;
    var buffer = <AssetEntity>[];
    void flush() {
      if (buffer.isEmpty) return;
      rows.add(_Entry.assets(buffer));
      buffer = <AssetEntity>[];
    }

    for (final asset in items) {
      final day = _dayKey(asset.createDateTime);
      if (current == null || day != current) {
        flush();
        current = day;
        rows.add(_Entry.day(day));
      }
      buffer.add(asset);
    }
    flush();

    return ListView.builder(
      controller: _scroll,
      padding: const EdgeInsets.fromLTRB(10, 4, 10, 10),
      itemCount: rows.length,
      itemBuilder: (context, index) {
        final entry = rows[index];
        final day = entry.day;
        if (day != null) {
          return Padding(
            padding: const EdgeInsets.fromLTRB(2, 10, 2, 6),
            child: Row(
              children: [
                Text(
                  dayLabel(day),
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.muted,
                  ),
                ),
                const Spacer(),
                TextButton(
                  onPressed: _busy ? null : () => _selectDay(day),
                  style: TextButton.styleFrom(
                    foregroundColor: AppColors.green,
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    textStyle: const TextStyle(
                      fontFamily: 'Cairo',
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  child: const Text('تحديد اليوم'),
                ),
              ],
            ),
          );
        }
        final group = entry.assets!;
        return Padding(
          padding: const EdgeInsets.only(bottom: 6),
          child: Row(
            children: [
              for (var i = 0; i < 3; i++)
                Expanded(
                  child: Padding(
                    padding: EdgeInsets.only(left: i == 2 ? 0 : 6),
                    child: i < group.length
                        ? AspectRatio(
                            aspectRatio: 1,
                            child: _Tile(
                              asset: group[i],
                              selected: _selected.contains(group[i].id),
                              onTap: () => _toggle(group[i]),
                            ),
                          )
                        : const SizedBox.shrink(),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}

/// سطر في الشبكة: عنوان يوم أو صف ملفات.
class _Entry {
  _Entry.day(DateTime this.day) : assets = null;
  _Entry.assets(List<AssetEntity> this.assets) : day = null;

  final DateTime? day;
  final List<AssetEntity>? assets;
}

class _Chip extends StatelessWidget {
  const _Chip({required this.label, required this.active, required this.onTap});

  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: active ? AppColors.mintBg : Colors.white,
          border: Border.all(color: active ? AppColors.green : AppColors.line),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: active ? AppColors.green : AppColors.muted,
          ),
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
