import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path/path.dart' as p;
import '../../../annotations/domain/models/pdf_annotation.dart';
import '../../data/stamp_image_cache.dart';
import '../../data/stamp_storage_service.dart';
import '../../domain/models/custom_stamp.dart';

class StampLibraryState {
  final bool isLoading;
  final List<StampCategory> categories;
  final List<CustomStamp> stamps;
  final String? selectedStampId;
  final String activeCategoryId;

  const StampLibraryState({
    this.isLoading = true,
    this.categories = const [
      StampCategory(
        id: StampCategory.defaultId,
        name: StampCategory.defaultName,
        sortOrder: 0,
      ),
    ],
    this.stamps = const [],
    this.selectedStampId,
    this.activeCategoryId = StampCategory.defaultId,
  });

  CustomStamp? get selectedStamp {
    if (selectedStampId == null) return null;
    for (final s in stamps) {
      if (s.id == selectedStampId) return s;
    }
    return null;
  }

  CustomStamp? findById(String? id) {
    if (id == null) return null;
    for (final s in stamps) {
      if (s.id == id) return s;
    }
    return null;
  }

  List<CustomStamp> stampsInCategory(String categoryId) {
    final list = stamps.where((s) => s.categoryId == categoryId).toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));
    return list;
  }

  StampLibraryState copyWith({
    bool? isLoading,
    List<StampCategory>? categories,
    List<CustomStamp>? stamps,
    String? selectedStampId,
    bool clearSelectedStamp = false,
    String? activeCategoryId,
  }) {
    return StampLibraryState(
      isLoading: isLoading ?? this.isLoading,
      categories: categories ?? this.categories,
      stamps: stamps ?? this.stamps,
      selectedStampId:
          clearSelectedStamp ? null : (selectedStampId ?? this.selectedStampId),
      activeCategoryId: activeCategoryId ?? this.activeCategoryId,
    );
  }
}

class StampLibraryNotifier extends StateNotifier<StampLibraryState> {
  int _idSeed = 0;

  StampLibraryNotifier() : super(const StampLibraryState()) {
    reload();
  }

  String _nextId(String prefix) {
    _idSeed = (_idSeed + 1) & 0xFFFF;
    return '${prefix}_${DateTime.now().microsecondsSinceEpoch}_$_idSeed';
  }

  Future<void> reload() async {
    final data = await StampStorageService.loadLibrary();
    if (!mounted) return;
    final hasActiveCat =
        data.categories.any((c) => c.id == state.activeCategoryId);
    final hasSelectedStamp = state.selectedStampId != null &&
        data.stamps.any((s) => s.id == state.selectedStampId);
    state = state.copyWith(
      isLoading: false,
      categories: data.categories,
      stamps: data.stamps,
      activeCategoryId:
          hasActiveCat ? state.activeCategoryId : StampCategory.defaultId,
      selectedStampId: hasSelectedStamp
          ? state.selectedStampId
          : (data.stamps.isNotEmpty ? data.stamps.first.id : null),
      clearSelectedStamp: !hasSelectedStamp && data.stamps.isEmpty,
    );
  }

  Future<void> _persistIndex(
    List<StampCategory> categories,
    List<CustomStamp> stamps,
  ) async {
    await StampStorageService.saveLibraryIndex(
      StampLibraryData(categories: categories, stamps: stamps),
    );
  }

  void setActiveCategory(String categoryId) {
    if (!state.categories.any((c) => c.id == categoryId)) return;
    state = state.copyWith(activeCategoryId: categoryId);
  }

  void selectStamp(String? stampId) {
    if (stampId == null) {
      state = state.copyWith(clearSelectedStamp: true);
      return;
    }
    state = state.copyWith(selectedStampId: stampId);
  }

  Future<StampCategory> addCategory(String name) async {
    final trimmed = name.trim();
    final nextOrder = state.categories.isEmpty
        ? 0
        : state.categories
                .map((c) => c.sortOrder)
                .reduce((a, b) => a > b ? a : b) +
            1;
    final cat = StampCategory(
      id: _nextId('cat'),
      name: trimmed.isEmpty ? 'تصنيف جديد' : trimmed,
      sortOrder: nextOrder,
    );
    final updated = [...state.categories, cat];
    state = state.copyWith(categories: updated, activeCategoryId: cat.id);
    await _persistIndex(updated, state.stamps);
    return cat;
  }

  Future<void> renameCategory(String categoryId, String newName) async {
    final trimmed = newName.trim();
    if (trimmed.isEmpty) return;
    final updated = state.categories
        .map((c) => c.id == categoryId ? c.copyWith(name: trimmed) : c)
        .toList();
    state = state.copyWith(categories: updated);
    await _persistIndex(updated, state.stamps);
  }

  /// حذف تصنيف مع نقل أي أختام بداخله إلى التصنيف الافتراضي (عام)
  Future<void> deleteCategory(String categoryId) async {
    if (categoryId == StampCategory.defaultId) return;
    final updatedCats = state.categories
        .where((c) => c.id != categoryId)
        .toList();
    final updatedStamps = state.stamps
        .map((s) => s.categoryId == categoryId
            ? s.copyWith(categoryId: StampCategory.defaultId)
            : s)
        .toList();
    state = state.copyWith(
      categories: updatedCats,
      stamps: updatedStamps,
      activeCategoryId: state.activeCategoryId == categoryId
          ? StampCategory.defaultId
          : state.activeCategoryId,
    );
    await _persistIndex(updatedCats, updatedStamps);
  }

  /// استيراد صورة أو مجموعة صور PNG إلى التصنيف المحدد
  Future<({int added, int failed})> importPngFiles({
    required String categoryId,
    AnnotationBlendMode defaultBlendMode = AnnotationBlendMode.normal,
    double defaultOpacity = 1.0,
  }) async {
    final result = await FilePicker.platform.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['png'],
      allowMultiple: true,
      withData: true,
    );
    if (result == null || result.files.isEmpty) {
      return (added: 0, failed: 0);
    }

    final targetCat = state.categories.any((c) => c.id == categoryId)
        ? categoryId
        : StampCategory.defaultId;

    var nextOrder = state.stamps.isEmpty
        ? 0
        : state.stamps.map((s) => s.sortOrder).reduce((a, b) => a > b ? a : b) +
            1;

    final newStamps = <CustomStamp>[];
    int failed = 0;

    for (final pf in result.files) {
      try {
        Uint8List? rawBytes = pf.bytes;
        if ((rawBytes == null || rawBytes.isEmpty) && pf.path != null) {
          rawBytes = await File(pf.path!).readAsBytes();
        }
        if (rawBytes == null || rawBytes.isEmpty) {
          failed++;
          continue;
        }

        final normalized =
            await StampStorageService.normalizeImageToPng(rawBytes);
        if (normalized == null) {
          failed++;
          continue;
        }

        final id = _nextId('st');
        final fileName = await StampStorageService.writeStampPng(
          stampId: id,
          pngBytes: normalized.pngBytes,
        );

        final baseName = p.basenameWithoutExtension(pf.name).trim();
        newStamps.add(
          CustomStamp(
            id: id,
            categoryId: targetCat,
            name: baseName.isEmpty ? 'ختم' : baseName,
            fileName: fileName,
            width: normalized.width,
            height: normalized.height,
            defaultBlendMode: defaultBlendMode,
            defaultOpacity: defaultOpacity.clamp(0.1, 1.0),
            sortOrder: nextOrder++,
            createdAt: DateTime.now(),
          ),
        );
      } catch (_) {
        failed++;
      }
    }

    if (newStamps.isNotEmpty) {
      final updatedStamps = [...state.stamps, ...newStamps];
      state = state.copyWith(
        stamps: updatedStamps,
        selectedStampId: state.selectedStampId ?? newStamps.first.id,
      );
      await _persistIndex(state.categories, updatedStamps);
    }

    return (added: newStamps.length, failed: failed);
  }

  Future<void> updateStamp(CustomStamp updatedStamp) async {
    final updated = state.stamps
        .map((s) => s.id == updatedStamp.id ? updatedStamp : s)
        .toList();
    state = state.copyWith(stamps: updated);
    await _persistIndex(state.categories, updated);
  }

  Future<void> updateLastPdfWidth(String stampId, double pdfWidth) async {
    final target = state.findById(stampId);
    if (target == null || !target.rememberLastSize) return;
    final clamped = pdfWidth.clamp(10.0, 600.0).toDouble();
    if (target.lastPdfWidth != null &&
        (target.lastPdfWidth! - clamped).abs() < 0.5) {
      return;
    }
    await updateStamp(target.copyWith(lastPdfWidth: clamped));
  }

  Future<void> deleteStamp(String stampId) async {
    CustomStamp? target;
    for (final s in state.stamps) {
      if (s.id == stampId) {
        target = s;
        break;
      }
    }
    if (target == null) return;

    final updated = state.stamps.where((s) => s.id != stampId).toList();
    StampImageCache.evict(stampId);
    await StampStorageService.deleteStampFile(target.fileName);

    final nextSelected = state.selectedStampId == stampId
        ? (updated.isNotEmpty ? updated.first.id : null)
        : state.selectedStampId;
    state = state.copyWith(
      stamps: updated,
      selectedStampId: nextSelected,
      clearSelectedStamp: nextSelected == null,
    );
    await _persistIndex(state.categories, updated);
  }

  Future<void> reorderStampsInCategory(
    String categoryId,
    int oldIndex,
    int newIndex,
  ) async {
    final catStamps = state.stampsInCategory(categoryId);
    if (oldIndex < 0 || oldIndex >= catStamps.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= catStamps.length) return;

    final moved = catStamps.removeAt(oldIndex);
    catStamps.insert(newIndex, moved);

    final orderMap = <String, int>{};
    for (int i = 0; i < catStamps.length; i++) {
      orderMap[catStamps[i].id] = i;
    }

    final updated = state.stamps
        .map((s) => orderMap.containsKey(s.id)
            ? s.copyWith(sortOrder: orderMap[s.id])
            : s)
        .toList()
      ..sort((a, b) => a.sortOrder.compareTo(b.sortOrder));

    state = state.copyWith(stamps: updated);
    await _persistIndex(state.categories, updated);
  }

  Future<({bool success, bool cancelled, String? path, int count, String? error})>
      exportPack() {
    return StampStorageService.exportPackToFile(
      StampLibraryData(categories: state.categories, stamps: state.stamps),
    );
  }

  /// استيراد حزمة `.cstamps` بطريقة الدمج الذكي (Merge) مع تخطي المكرر
  Future<({bool success, bool cancelled, int addedStamps, int skippedStamps, int addedCategories, String? error})>
      importPackFromFile() async {
    Uint8List? rawBytes;
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.any,
        allowMultiple: false,
        withData: true,
      );
      if (result == null || result.files.isEmpty) {
        return (
          success: false,
          cancelled: true,
          addedStamps: 0,
          skippedStamps: 0,
          addedCategories: 0,
          error: null,
        );
      }

      rawBytes = result.files.single.bytes;
      if ((rawBytes == null || rawBytes.isEmpty) &&
          result.files.single.path != null) {
        rawBytes = await File(result.files.single.path!).readAsBytes();
      }
    } catch (e) {
      return (
        success: false,
        cancelled: false,
        addedStamps: 0,
        skippedStamps: 0,
        addedCategories: 0,
        error: 'تعذر فتح ملف الحزمة: $e',
      );
    }

    if (rawBytes == null || rawBytes.isEmpty) {
      return (
        success: false,
        cancelled: false,
        addedStamps: 0,
        skippedStamps: 0,
        addedCategories: 0,
        error: 'تعذر قراءة ملف الحزمة.',
      );
    }

    final parsed = StampStorageService.parsePackBytes(rawBytes);
    if (!parsed.success) {
      return (
        success: false,
        cancelled: false,
        addedStamps: 0,
        skippedStamps: 0,
        addedCategories: 0,
        error: parsed.error,
      );
    }

    final existingCatIds = state.categories.map((c) => c.id).toSet();
    final updatedCats = [...state.categories];
    int nextCatOrder = updatedCats.isEmpty
        ? 0
        : updatedCats.map((c) => c.sortOrder).reduce((a, b) => a > b ? a : b) +
            1;
    int addedCats = 0;

    for (final cat in parsed.categories) {
      if (existingCatIds.contains(cat.id)) continue;
      updatedCats.add(cat.copyWith(sortOrder: nextCatOrder++));
      existingCatIds.add(cat.id);
      addedCats++;
    }

    final existingStampIds = state.stamps.map((s) => s.id).toSet();
    final updatedStamps = [...state.stamps];
    int nextStampOrder = updatedStamps.isEmpty
        ? 0
        : updatedStamps.map((s) => s.sortOrder).reduce((a, b) => a > b ? a : b) +
            1;
    int addedStamps = 0;
    int skippedStamps = 0;

    for (final entry in parsed.entries) {
      if (existingStampIds.contains(entry.stamp.id)) {
        skippedStamps++;
        continue;
      }
      final fileName = await StampStorageService.writeStampPng(
        stampId: entry.stamp.id,
        pngBytes: entry.pngBytes,
      );
      final targetCat = existingCatIds.contains(entry.stamp.categoryId)
          ? entry.stamp.categoryId
          : StampCategory.defaultId;
      updatedStamps.add(
        entry.stamp.copyWith(
          fileName: fileName,
          categoryId: targetCat,
          sortOrder: nextStampOrder++,
        ),
      );
      existingStampIds.add(entry.stamp.id);
      addedStamps++;
    }

    state = state.copyWith(
      categories: updatedCats,
      stamps: updatedStamps,
      selectedStampId: state.selectedStampId ??
          (updatedStamps.isNotEmpty ? updatedStamps.first.id : null),
    );
    await _persistIndex(updatedCats, updatedStamps);

    return (
      success: true,
      cancelled: false,
      addedStamps: addedStamps,
      skippedStamps: skippedStamps,
      addedCategories: addedCats,
      error: null,
    );
  }
}

final stampLibraryProvider =
    StateNotifierProvider<StampLibraryNotifier, StampLibraryState>(
  (ref) => StampLibraryNotifier(),
);
