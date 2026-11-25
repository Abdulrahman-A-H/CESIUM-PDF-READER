import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../annotations/presentation/controllers/annotation_controller.dart';
import '../../annotations/presentation/widgets/annotation_overlay.dart';
import '../../annotations/data/pdf_incremental_saver.dart';
import '../../dark_mode/domain/page_type_detector.dart';
import '../../dark_mode/domain/dark_mode_filters.dart';
import '../../dark_mode/presentation/controllers/dark_mode_controller.dart';
import '../../dark_mode/presentation/widgets/dark_mode_dialog.dart';
import '../../palette/presentation/widgets/floating_tool_palette.dart';
import '../../fast_scroller/presentation/widgets/fast_scroller_thumb.dart';

/// شاشة عارض الـ PDF المتكاملة بمحرك Google PDFium فائق السرعة
/// واللوحة العائمة المجسمة وشريط التمرير السريع والوضع الداكن الذكي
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

      // فحص نوع محتوى الصفحة في الخلفية
      if (_pdfController.isReady && pageNumber <= _pdfController.pages.length) {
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
          // 1. عارض الـ PDF مع طبقة الرسم التفاعلية فوق كل صفحة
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

          // 2. شريط التمرير السريع الذكي على حافة الشاشة (Fast-Scroller Thumb)
          FastScrollerThumb(
            currentPage: _currentPage,
            totalPages: _totalPages,
            onJumpToPage: (page) {
              if (_pdfController.isReady) {
                _pdfController.jumpToPage(page);
              }
            },
          ),

          // 3. لوحة الأدوات العائمة المجسمة الفخمة (The Skeuomorphic Floating Palette)
          const FloatingToolPalette(),
        ],
      ),
    );
  }
}
