import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../annotations/domain/models/pdf_annotation.dart';
import '../data/stamp_storage_service.dart';
import '../domain/models/custom_stamp.dart';
import 'controllers/stamp_controller.dart';

/// شاشة إدارة الأختام المخصصة (التصنيفات، الاستيراد، إعادة الترتيب، التصدير/الاستيراد كـ .cstamps)
class StampManagerScreen extends ConsumerStatefulWidget {
  const StampManagerScreen({super.key});

  static Future<void> open(BuildContext context) {
    return Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const StampManagerScreen()),
    );
  }

  @override
  ConsumerState<StampManagerScreen> createState() => _StampManagerScreenState();
}

class _StampManagerScreenState extends ConsumerState<StampManagerScreen> {
  String _selectedCatId = StampCategory.defaultId;
  bool _isBusy = false;

  Future<void> _addCategory() async {
    final name = await _promptText(
      title: 'تصنيف جديد',
      hint: 'مثال: توقيعات، مراجعة، شعارات',
    );
    if (name == null || name.trim().isEmpty) return;
    final cat = await ref.read(stampLibraryProvider.notifier).addCategory(name);
    if (mounted) {
      setState(() => _selectedCatId = cat.id);
    }
  }

  Future<void> _renameCategory(StampCategory cat) async {
    final name = await _promptText(
      title: 'إعادة تسمية التصنيف',
      hint: 'اسم التصنيف',
      initial: cat.name,
    );
    if (name == null || name.trim().isEmpty) return;
    await ref.read(stampLibraryProvider.notifier).renameCategory(cat.id, name);
  }

  Future<void> _deleteCategory(StampCategory cat) async {
    if (cat.isDefault) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف التصنيف'),
        content: Text(
          'سيتم حذف تصنيف "${cat.name}" ونقل أي أختام بداخله إلى التصنيف العام.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await ref.read(stampLibraryProvider.notifier).deleteCategory(cat.id);
    if (mounted && _selectedCatId == cat.id) {
      setState(() => _selectedCatId = StampCategory.defaultId);
    }
  }

  Future<void> _importPngs() async {
    setState(() => _isBusy = true);
    final res = await ref
        .read(stampLibraryProvider.notifier)
        .importPngFiles(categoryId: _selectedCatId);
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (res.added == 0 && res.failed == 0) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.failed > 0
              ? 'تمت إضافة ${res.added} ختم، وتعذر قراءة ${res.failed}'
              : 'تمت إضافة ${res.added} ختم بنجاح',
        ),
      ),
    );
  }

  Future<void> _exportPack() async {
    setState(() => _isBusy = true);
    final res = await ref.read(stampLibraryProvider.notifier).exportPack();
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (res.cancelled) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'تم تصدير ${res.count} ختم إلى ملف .cstamps بنجاح'
              : 'تعذر التصدير: ${res.error ?? "خطأ غير معروف"}',
        ),
      ),
    );
  }

  Future<void> _importPack() async {
    setState(() => _isBusy = true);
    final res =
        await ref.read(stampLibraryProvider.notifier).importPackFromFile();
    if (!mounted) return;
    setState(() => _isBusy = false);

    if (res.cancelled) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          res.success
              ? 'تم الدمج: +${res.addedStamps} ختم، +${res.addedCategories} تصنيف (تخطي ${res.skippedStamps} مكرر)'
              : 'تعذر الاستيراد: ${res.error ?? "خطأ غير معروف"}',
        ),
      ),
    );
  }

  Future<void> _editStamp(CustomStamp stamp, List<StampCategory> categories) async {
    final updated = await showDialog<CustomStamp>(
      context: context,
      builder: (_) => _EditStampDialog(stamp: stamp, categories: categories),
    );
    if (updated != null) {
      await ref.read(stampLibraryProvider.notifier).updateStamp(updated);
    }
  }

  Future<void> _deleteStamp(CustomStamp stamp) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('حذف الختم'),
        content: Text('هل تريد حذف الختم "${stamp.name}" من المكتبة؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: Colors.redAccent),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('حذف'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(stampLibraryProvider.notifier).deleteStamp(stamp.id);
    }
  }

  Future<String?> _promptText({
    required String title,
    required String hint,
    String initial = '',
  }) async {
    final ctrl = TextEditingController(text: initial);
    final res = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: InputDecoration(
            hintText: hint,
            border: const OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('إلغاء'),
          ),
          ElevatedButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text.trim()),
            child: const Text('حفظ'),
          ),
        ],
      ),
    );
    ctrl.dispose();
    return res;
  }

  @override
  Widget build(BuildContext context) {
    final state = ref.watch(stampLibraryProvider);
    final activeCatExists =
        state.categories.any((c) => c.id == _selectedCatId);
    final effectiveCatId =
        activeCatExists ? _selectedCatId : StampCategory.defaultId;
    final catStamps = state.stampsInCategory(effectiveCatId);
    final activeCat =
        state.categories.firstWhere((c) => c.id == effectiveCatId);

    return Scaffold(
      appBar: AppBar(
        title: const Text('مدير الأختام (Stamps)'),
        actions: [
          IconButton(
            tooltip: 'تصدير حزمة الأختام (.cstamps)',
            icon: const Icon(Icons.file_upload_outlined),
            onPressed: _isBusy ? null : _exportPack,
          ),
          IconButton(
            tooltip: 'استيراد حزمة الأختام (.cstamps)',
            icon: const Icon(Icons.file_download_outlined),
            onPressed: _isBusy ? null : _importPack,
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: _isBusy ? null : _importPngs,
        icon: const Icon(Icons.add_photo_alternate_outlined),
        label: const Text('إضافة PNG'),
      ),
      body: Column(
        children: [
          if (_isBusy) const LinearProgressIndicator(minHeight: 2),
          // شريط التصنيفات
          Container(
            height: 56,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: ListView(
              scrollDirection: Axis.horizontal,
              children: [
                for (final cat in state.categories) ...[
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 4),
                    child: ChoiceChip(
                      label: Text(
                        '${cat.name} (${state.stampsInCategory(cat.id).length})',
                      ),
                      selected: cat.id == effectiveCatId,
                      onSelected: (_) =>
                          setState(() => _selectedCatId = cat.id),
                    ),
                  ),
                ],
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: ActionChip(
                    avatar: const Icon(Icons.create_new_folder_outlined, size: 18),
                    label: const Text('تصنيف جديد'),
                    onPressed: _addCategory,
                  ),
                ),
              ],
            ),
          ),
          // أزرار تعديل/حذف التصنيف الحالي إن لم يكن العام
          if (!activeCat.isDefault)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 2),
              child: Row(
                children: [
                  Text(
                    'تصنيف: ${activeCat.name}',
                    style: const TextStyle(color: Colors.white70, fontSize: 12),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () => _renameCategory(activeCat),
                    icon: const Icon(Icons.edit_outlined, size: 16),
                    label: const Text('تسمية'),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
                    onPressed: () => _deleteCategory(activeCat),
                    icon: const Icon(Icons.delete_outline, size: 16),
                    label: const Text('حذف'),
                  ),
                ],
              ),
            ),
          const Divider(height: 1),
          Expanded(
            child: state.isLoading
                ? const Center(child: CircularProgressIndicator())
                : catStamps.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.approval_outlined,
                              size: 56,
                              color: Colors.white24,
                            ),
                            const SizedBox(height: 12),
                            const Text(
                              'لا توجد أختام في هذا التصنيف',
                              style: TextStyle(color: Colors.white70),
                            ),
                            const SizedBox(height: 6),
                            const Text(
                              'اضغط "إضافة PNG" لتحميل ختم أو مجموعة أختام',
                              style: TextStyle(color: Colors.white38, fontSize: 12),
                            ),
                          ],
                        ),
                      )
                    : ReorderableListView.builder(
                        padding: const EdgeInsets.fromLTRB(12, 8, 12, 88),
                        itemCount: catStamps.length,
                        onReorder: (oldIndex, newIndex) => ref
                            .read(stampLibraryProvider.notifier)
                            .reorderStampsInCategory(
                              effectiveCatId,
                              oldIndex,
                              newIndex,
                            ),
                        itemBuilder: (context, index) {
                          final stamp = catStamps[index];
                          return Card(
                            key: ValueKey(stamp.id),
                            margin: const EdgeInsets.symmetric(vertical: 4),
                            child: ListTile(
                              leading: _StampThumbnail(fileName: stamp.fileName),
                              title: Text(
                                stamp.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                              subtitle: Text(
                                '${stamp.width}×${stamp.height} • ${stamp.defaultBlendMode.name.toUpperCase()} • ${(stamp.defaultOpacity * 100).round()}%',
                                style: const TextStyle(fontSize: 11),
                              ),
                              trailing: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    icon: const Icon(Icons.tune_rounded, size: 20),
                                    tooltip: 'تعديل الإعدادات الافتراضية',
                                    onPressed: () =>
                                        _editStamp(stamp, state.categories),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.delete_outline,
                                      size: 20,
                                      color: Colors.redAccent,
                                    ),
                                    tooltip: 'حذف',
                                    onPressed: () => _deleteStamp(stamp),
                                  ),
                                  const Icon(Icons.drag_handle_rounded,
                                      color: Colors.white38),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
          ),
        ],
      ),
    );
  }
}

class _StampThumbnail extends StatelessWidget {
  final String fileName;
  const _StampThumbnail({required this.fileName});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<File>(
      future: StampStorageService.getStampFile(fileName),
      builder: (context, snapshot) {
        return Container(
          width: 48,
          height: 48,
          padding: const EdgeInsets.all(4),
          decoration: BoxDecoration(
            color: const Color(0xFFEEEEEE),
            borderRadius: BorderRadius.circular(8),
          ),
          child: snapshot.hasData
              ? Image.file(snapshot.data!, fit: BoxFit.contain)
              : const SizedBox.shrink(),
        );
      },
    );
  }
}

class _EditStampDialog extends StatefulWidget {
  final CustomStamp stamp;
  final List<StampCategory> categories;

  const _EditStampDialog({
    required this.stamp,
    required this.categories,
  });

  @override
  State<_EditStampDialog> createState() => _EditStampDialogState();
}

class _EditStampDialogState extends State<_EditStampDialog> {
  late final TextEditingController _nameCtrl;
  late String _categoryId;
  late AnnotationBlendMode _blendMode;
  late double _opacity;
  late bool _useManualSize;
  late double _defaultScale;
  late bool _rememberLastSize;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(text: widget.stamp.name);
    _categoryId = widget.stamp.categoryId;
    _blendMode = widget.stamp.defaultBlendMode;
    _opacity = widget.stamp.defaultOpacity;
    _useManualSize = widget.stamp.useManualSize;
    _defaultScale = widget.stamp.defaultScale.clamp(0.1, 3.0);
    _rememberLastSize = widget.stamp.rememberLastSize;
  }

  @override
  void dispose() {
    _nameCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('إعدادات الختم'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(
                labelText: 'الاسم',
                border: OutlineInputBorder(),
              ),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              value: widget.categories.any((c) => c.id == _categoryId)
                  ? _categoryId
                  : StampCategory.defaultId,
              decoration: const InputDecoration(
                labelText: 'التصنيف',
                border: OutlineInputBorder(),
              ),
              items: widget.categories
                  .map((c) => DropdownMenuItem(value: c.id, child: Text(c.name)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _categoryId = v);
              },
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<AnnotationBlendMode>(
              value: _blendMode,
              decoration: const InputDecoration(
                labelText: 'وضع المزج الافتراضي (Blend Mode)',
                border: OutlineInputBorder(),
              ),
              items: AnnotationBlendMode.values
                  .map((b) => DropdownMenuItem(value: b, child: Text(b.label)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _blendMode = v);
              },
            ),
            const SizedBox(height: 12),
            Text('الشفافية الافتراضية: ${(_opacity * 100).round()}%'),
            Slider(
              value: _opacity.clamp(0.1, 1.0),
              min: 0.1,
              max: 1.0,
              onChanged: (v) => setState(() => _opacity = v),
            ),
            const Divider(height: 16),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('تثبيت حجم يدوي'),
              subtitle: const Text('إدراج الختم دائمًا بنسبة محددة'),
              value: _useManualSize,
              onChanged: (val) => setState(() {
                _useManualSize = val;
                if (val) _rememberLastSize = false;
              }),
            ),
            if (_useManualSize) ...[
              Text('الحجم اليدوي: ${(_defaultScale * 100).round()}%'),
              Slider(
                value: _defaultScale.clamp(0.1, 3.0),
                min: 0.1,
                max: 3.0,
                divisions: 29,
                label: '${(_defaultScale * 100).round()}%',
                onChanged: (v) => setState(() => _defaultScale = v),
              ),
            ],
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('تذكر آخر حجم'),
              subtitle: Text(
                widget.stamp.lastPdfWidth != null
                    ? 'آخر عرض محفوظ: ${(widget.stamp.lastPdfWidth! / CustomStamp.basePdfWidth * 100).round()}%'
                    : 'حفظ الحجم تلقائيًا عند تصغير/تكبير الختم',
              ),
              value: _rememberLastSize,
              onChanged: (val) => setState(() {
                _rememberLastSize = val;
                if (val) _useManualSize = false;
              }),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('إلغاء'),
        ),
        ElevatedButton(
          onPressed: () {
            final name = _nameCtrl.text.trim();
            Navigator.of(context).pop(
              widget.stamp.copyWith(
                name: name.isEmpty ? widget.stamp.name : name,
                categoryId: _categoryId,
                defaultBlendMode: _blendMode,
                defaultOpacity: _opacity,
                useManualSize: _useManualSize,
                defaultScale: _defaultScale,
                rememberLastSize: _rememberLastSize,
              ),
            );
          },
          child: const Text('حفظ'),
        ),
      ],
    );
  }
}
