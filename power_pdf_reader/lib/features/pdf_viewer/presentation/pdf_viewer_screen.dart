import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../annotations/presentation/controllers/annotation_controller.dart';
import '../../annotations/presentation/widgets/annotation_overlay.dart';
import '../../dark_mode/domain/page_type_detector.dart';
import '../../dark_mode/domain/dark_mode_filters.dart';
import '../../dark_mode/presentation/controllers/dark_mode_controller.dart';
import '../../dark_mode/presentation/widgets/dark_mode_dialog.dart';
import '../../palette/presentation/widgets/docked_annotation_toolbar.dart';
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

class _PdfViewerScreenState extends ConsumerState<PdfViewerScreen>
    with WidgetsBindingObserver {
  late final PdfViewerController _pdfController;
  PdfDocument? _document;
  int _currentPage = 1;
  int _totalPages = 0;
  bool _isDocumentLoaded = false;
  bool _showToolbar = true;
  PageContentType _currentPageType = PageContentType.scannedRaster;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentPage = widget.initialPage;
    _pdfController = PdfViewerController();

    // تحميل التعليقات والرسومات المحفوظة لهذا الملف فور الفتح
    Future.microtask(() {
      if (mounted) {
        ref.read(annotationProvider.notifier).loadForFile(widget.filePath);
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    PageTypeDetector.clearCache(widget.filePath);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // حفظ تلقائي فوري عند إرسال التطبيق للخلفية أو قفل الشاشة
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive ||
        state == AppLifecycleState.detached) {
      ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: true);
    }
  }

  Future<void> _handleExit() async {
    await ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: true);
    if (mounted) {
      Navigator.of(context).pop();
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
      if (_document != null && pageNumber >= 1 && pageNumber <= _document!.pages.length) {
        final page = _document!.pages[pageNumber - 1];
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _handleExit();
        }
      },
      child: Scaffold(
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
          // مؤشر حالة الحفظ التلقائي الفعلي
          if (annotState.isSaving)
            const Padding(
              padding: EdgeInsets.symmetric(horizontal: 8),
              child: Center(
                child: SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accentAmber),
                ),
              ),
            )
          else if (annotState.annotations.isNotEmpty || annotState.inkStrokes.isNotEmpty)
            Tooltip(
              message: annotState.isDirty ? 'جاري الحفظ...' : 'تم الحفظ تلقائياً',
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 6),
                child: Icon(
                  annotState.isDirty ? Icons.sync_rounded : Icons.cloud_done_rounded,
                  size: 19,
                  color: annotState.isDirty ? AppTheme.accentAmber : const Color(0xFF00E676),
                ),
              ),
            ),

          // زر إظهار/إخفاء شريط أدوات التعديل
          IconButton(
            icon: Icon(
              _showToolbar ? Icons.edit_off_rounded : Icons.edit_note_rounded,
              color: _showToolbar ? AppTheme.accentAmber : Colors.white70,
            ),
            tooltip: _showToolbar ? 'إخفاء شريط الأدوات' : 'إظهار شريط الأدوات',
            onPressed: () => setState(() => _showToolbar = !_showToolbar),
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
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                // 1. عارض الـ PDF مع طبقة الرسم التفاعلية فوق كل صفحة
                ColorFiltered(
                  colorFilter: activeFilter ?? const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                  child: PdfViewer.file(
                    widget.filePath,
                    controller: _pdfController,
                    initialPageNumber: widget.initialPage,
                    params: PdfViewerParams(
                      enableTextSelection: !annotState.isDrawingActive,
                      // دمج طبقة الـ AnnotationOverlay فوق كل صفحة بكسلياً
                      pageOverlaysBuilder: (context, pageRect, page) {
                        return [
                          Positioned.fill(
                            child: AnnotationOverlay(
                              pageNumber: page.pageNumber,
                              pageSizeOnScreen: pageRect.size,
                              originalPdfPageSize: Size(page.width, page.height),
                            ),
                          ),
                        ];
                      },
                      onViewerReady: (document, controller) async {
                        setState(() {
                          _document = document;
                          _totalPages = document.pages.length;
                          _isDocumentLoaded = true;
                        });

                        if (document.pages.isNotEmpty) {
                          final initialIdx = (widget.initialPage - 1).clamp(0, document.pages.length - 1);
                          final type = await PageTypeDetector.detectPageType(
                            documentPath: widget.filePath,
                            page: document.pages[initialIdx],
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
                      _pdfController.goToPage(pageNumber: page);
                    }
                  },
                ),
              ],
            ),
          ),

          // 3. شريط الأدوات الثابت الاحترافي أسفل الشاشة (Docked Toolbar)
          if (_showToolbar) const DockedAnnotationToolbar(),
        ],
      ),
      ),
    );
  }
}
