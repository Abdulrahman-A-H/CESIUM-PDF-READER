import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../annotations/domain/models/pdf_annotation.dart';
import '../../annotations/presentation/controllers/annotation_controller.dart';
import '../../annotations/presentation/widgets/annotation_overlay.dart';
import '../../annotations/presentation/widgets/blend_mode_selector_dialog.dart';
import '../../annotations/data/pdf_incremental_saver.dart';
import '../../dark_mode/domain/page_type_detector.dart';
import '../../dark_mode/domain/dark_mode_filters.dart';
import '../../dark_mode/presentation/controllers/dark_mode_controller.dart';
import '../../dark_mode/presentation/widgets/dark_mode_dialog.dart';

/// شاشة عارض الـ PDF مع محرك التظليل المستطيل وأوضاع المزج والحفظ التلقائي والوضع الداكن الذكي
/// ومحرك الأقلام الرقمية وحساسية الضغط ورفض راحة اليد (Apple-like Inking)
class PdfViewerScreen extends ConsumerStatefulWidget {
  final String filePath;
  final String fileName;
  final int initialPage;

  const PdfViewerScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    this.initialPage = 1,
  });

  @override
  ConsumerState<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends ConsumerState<PdfViewerScreen> {
  late final PdfViewerController _pdfController;
  int _currentPage = 1;
  int _totalPages = 0;
  bool _isDocumentLoaded = false;
  String? _errorMessage;
  bool _isAutoSaving = false;
  PageContentType _currentPageType = PageContentType.scannedRaster;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPage;
    _pdfController = PdfViewerController();
  }

  @override
  void dispose() {
    _autoSaveAnnotations();
    PageTypeDetector.clearCache(widget.filePath);
    _pdfController.dispose();
    super.dispose();
  }

  /// تنفيذ الحفظ التلقائي التراكمي في الملف الأصلي
  Future<void> _autoSaveAnnotations() async {
    final state = ref.read(annotationProvider);
    if (state.annotations.isEmpty && state.inkStrokes.isEmpty) return;

    if (mounted) setState(() => _isAutoSaving = true);

    await PdfIncrementalSaver.saveIncrementalAnnotations(
      filePath: widget.filePath,
      newAnnotations: state.annotations,
      newInkStrokes: state.inkStrokes,
    );

    if (mounted) {
      setState(() => _isAutoSaving = false);
    }
  }

  /// تحديث الصفحة وفحص نوع محتواها تلقائياً (Scanned vs Vector)
  void _onPageChanged(int? pageNumber) async {
    if (pageNumber != null && pageNumber != _currentPage) {
      setState(() => _currentPage = pageNumber);

      RecentFilesService.recordFileOpened(
        filePath: widget.filePath,
        fileName: widget.fileName,
        pageNumber: pageNumber,
        totalPages: _totalPages,
      );

      // فحص نوع محتوى الصفحة في الخلفية دون تعطيل واجهة المستخدم
      if (_pdfController.isReady) {
        final page = _pdfController.pages[pageNumber - 1];
        final type = await PageTypeDetector.detectPageType(
          documentPath: widget.filePath,
          page: page,
        );
        if (mounted && type != _currentPageType) {
          setState(() => _currentPageType = type);
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final annotState = ref.watch(annotationProvider);
    final annotNotifier = ref.read(annotationProvider.notifier);
    final darkModeState = ref.watch(darkModeProvider);
    final file = File(widget.filePath);

    if (!file.existsSync()) {
      return Scaffold(
        appBar: AppBar(title: Text(widget.fileName)),
        body: Center(
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.error_outline, size: 64, color: Colors.redAccent),
              const SizedBox(height: 16),
              const Text('الملف غير موجود في المسار المحدد أو تم نقله'),
              const SizedBox(height: 16),
              ElevatedButton(
                onPressed: () => Navigator.pop(context),
                child: const Text('العودة للرئيسية'),
              ),
            ],
          ),
        ),
      );
    }

    final activeFilter = DarkModeFilters.getFilterForPage(
      preset: darkModeState.preset,
      pageType: _currentPageType,
    );

    return Scaffold(
      backgroundColor: darkModeState.isDarkModeActive ? AppTheme.darkBackground : const Color(0xFFEBEBEB),
      appBar: AppBar(
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              widget.fileName,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.bold),
            ),
            if (_isDocumentLoaded)
              Text(
                'صفحة $_currentPage من $_totalPages • ${_currentPageType == PageContentType.scannedRaster ? "ممسوح ضوئياً" : "نص رقمي"}',
                style: TextStyle(fontSize: 11, color: Colors.white.withOpacity(0.6)),
              ),
          ],
        ),
        actions: [
          // مؤشر الحفظ التلقائي
          if (_isAutoSaving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accentAmber),
                ),
              ),
            ),

          // زر الوضع الداكن الذكي
          IconButton(
            icon: Icon(
              darkModeState.isDarkModeActive ? Icons.dark_mode_rounded : Icons.dark_mode_outlined,
              color: darkModeState.isDarkModeActive ? Colors.amber : Colors.white70,
            ),
            tooltip: 'الوضع الداكن الذكي',
            onPressed: () => DarkModeDialog.show(context),
          ),

          // زر التراجع (Undo)
          IconButton(
            icon: const Icon(Icons.undo_rounded),
            tooltip: 'تراجع',
            onPressed: (annotState.annotations.isNotEmpty || annotState.inkStrokes.isNotEmpty)
                ? annotNotifier.undo
                : null,
          ),

          // زر التقدم (Redo)
          IconButton(
            icon: const Icon(Icons.redo_rounded),
            tooltip: 'إعادة',
            onPressed: annotState.undoStack.isNotEmpty ? annotNotifier.redo : null,
          ),

          // عداد الصفحات
          if (_isDocumentLoaded)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppTheme.paletteGray,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    '$_currentPage / $_totalPages',
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
        ],
      ),
      body: Stack(
        children: [
          // عارض الـ PDF مع طبقة الرسم التفاعلية فوق كل صفحة
          ColorFiltered(
            colorFilter: activeFilter ?? const ColorFilter.mode(Colors.transparent, BlendMode.dst),
            child: PdfViewer.file(
              widget.filePath,
              controller: _pdfController,
              params: PdfViewerParams(
                pageNumber: widget.initialPage,
                enableTextSelection: !annotState.isDrawingActive,
                layoutPages: (pages, params) {
                  final height = pages.fold<double>(0.0, (prev, page) => prev + page.height + 12);
                  final maxWidth = pages.fold<double>(0.0, (prev, page) => page.width > prev ? page.width : prev);
                  return PdfPageLayout(
                    pageLayouts: pages.map((page) => Rect.fromLTWH(0, 0, page.width, page.height)).toList(),
                    documentSize: Size(maxWidth, height),
                  );
                },
                // دمج طبقة الـ AnnotationOverlay فوق كل صفحة بكسلياً
                pageOverlayBuilder: (context, pageRect, page) {
                  return AnnotationOverlay(
                    pageNumber: page.pageNumber,
                    pageSizeOnScreen: pageRect.size,
                    originalPdfPageSize: Size(page.width, page.height),
                    onAnnotationCommitted: _autoSaveAnnotations,
                  );
                },
                onDocumentLoaded: (document) async {
                  setState(() {
                    _totalPages = document.pages.length;
                    _isDocumentLoaded = true;
                  });

                  if (document.pages.isNotEmpty) {
                    final type = await PageTypeDetector.detectPageType(
                      documentPath: widget.filePath,
                      page: document.pages.first,
                    );
                    if (mounted) {
                      setState(() => _currentPageType = type);
                    }
                  }
                },
                onPageChanged: _onPageChanged,
              ),
            ),
          ),

          // شريط أدوات الرسم والفرش وأوضاع المزج العائم في أسفل الشاشة
          Positioned(
            left: 12,
            right: 12,
            bottom: 24,
            child: _buildAnnotationToolbar(context, annotState, annotNotifier),
          ),
        ],
      ),
    );
  }

  /// بناء شريط أدوات الفرش والأشكال وأوضاع المزج
  Widget _buildAnnotationToolbar(
    BuildContext context,
    AnnotationState state,
    AnnotationNotifier notifier,
  ) {
    const highlightColors = [
      Color(0xFFFFEB3B), // أصفر نيون
      Color(0xFF00E676), // أخضر زمردي
      Color(0xFF00E5FF), // سماوي ساطع
      Color(0xFFFF5252), // مرجاني
      Color(0xFFE040FB), // بنفسجي
      Colors.white,      // أبيض
    ];

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: AppTheme.paletteGray.withOpacity(0.96),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.45),
            blurRadius: 18,
            offset: const Offset(0, 6),
          ),
        ],
        border: Border.all(color: Colors.white.withOpacity(0.12)),
      ),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // أداة اليد / التصفح العادي
            IconButton(
              icon: Icon(
                Icons.pan_tool_outlined,
                color: !state.isDrawingActive ? AppTheme.accentBlue : Colors.white70,
                size: 22,
              ),
              tooltip: 'تصفح وتكبير حر',
              onPressed: () => notifier.selectTool(null),
            ),

            // قلم الحبر السائل (Fountain Pen - حساسية ضغط)
            IconButton(
              icon: Icon(
                Icons.edit_rounded,
                color: state.activeTool == AnnotationType.fountainPen ? AppTheme.accentAmber : Colors.white70,
                size: 22,
              ),
              tooltip: 'قلم حبر سائل (Fountain Pen)',
              onPressed: () => notifier.selectTool(AnnotationType.fountainPen),
            ),

            // قلم الرصاص (Pencil)
            IconButton(
              icon: Icon(
                Icons.draw_rounded,
                color: state.activeTool == AnnotationType.pencil ? AppTheme.accentAmber : Colors.white70,
                size: 22,
              ),
              tooltip: 'قلم رصاص (Pencil)',
              onPressed: () => notifier.selectTool(AnnotationType.pencil),
            ),

            // أداة التظليل المستطيل (The Rectangular Highlighter)
            IconButton(
              icon: Icon(
                Icons.highlight_alt_rounded,
                color: state.activeTool == AnnotationType.highlightRect ? AppTheme.accentAmber : Colors.white70,
                size: 22,
              ),
              tooltip: 'تظليل مستطيل (Highlighter)',
              onPressed: () => notifier.selectTool(AnnotationType.highlightRect),
            ),

            // أداة الصندوق / المربع الهندسي (Box Tool)
            IconButton(
              icon: Icon(
                Icons.crop_square_rounded,
                color: state.activeTool == AnnotationType.boxShape ? AppTheme.accentBlue : Colors.white70,
                size: 22,
              ),
              tooltip: 'إضافة صندوق (Box)',
              onPressed: () => notifier.selectTool(AnnotationType.boxShape),
            ),

            // الممحاة الذكية (Smart Eraser)
            IconButton(
              icon: Icon(
                Icons.auto_fix_high_rounded,
                color: state.activeTool == AnnotationType.eraser ? Colors.redAccent : Colors.white70,
                size: 22,
              ),
              tooltip: 'ممحاة ذكية (Eraser)',
              onPressed: () => notifier.selectTool(AnnotationType.eraser),
            ),

            const SizedBox(width: 4),
            Container(height: 24, width: 1, color: Colors.white24),
            const SizedBox(width: 6),

            // زر اختيار وضع المزج (Blend Mode Selector Button)
            InkWell(
              onTap: () async {
                final newMode = await BlendModeSelectorDialog.show(
                  context,
                  currentMode: state.activeBlendMode,
                );
                if (newMode != null) {
                  notifier.setBlendMode(newMode);
                }
              },
              borderRadius: BorderRadius.circular(10),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.3),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white.withOpacity(0.1)),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.layers_rounded, size: 15, color: AppTheme.accentAmber),
                    const SizedBox(width: 4),
                    Text(
                      state.activeBlendMode.name.toUpperCase(),
                      style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.bold,
                        color: Colors.white,
                      ),
                    ),
                  ],
                ),
              ),
            ),

            const SizedBox(width: 6),
            Container(height: 24, width: 1, color: Colors.white24),
            const SizedBox(width: 6),

            // لوحة اختيار الألوان السريعة
            ...highlightColors.map((color) {
              final isSelected = state.activeColor.value == color.value;
              return GestureDetector(
                onTap: () => notifier.setColor(color),
                child: Container(
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                    border: isSelected
                        ? Border.all(color: Colors.white, width: 2.2)
                        : Border.all(color: Colors.black26, width: 1),
                  ),
                ),
              );
            }),
          ],
        ),
      ),
    );
  }
}
