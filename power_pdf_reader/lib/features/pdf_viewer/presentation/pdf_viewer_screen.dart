import 'dart:async';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';
import '../../annotations/data/pdf_incremental_saver.dart';
import '../../annotations/presentation/controllers/annotation_controller.dart';
import '../../annotations/presentation/widgets/annotation_overlay.dart';
import '../../dark_mode/domain/page_type_detector.dart';
import '../../dark_mode/domain/dark_mode_filters.dart';
import '../../dark_mode/presentation/controllers/dark_mode_controller.dart';
import '../../dark_mode/presentation/widgets/dark_mode_dialog.dart';
import '../../drawing_engine/domain/stylus_input_filter.dart';
import '../../outline/presentation/widgets/outline_drawer.dart';
import '../../palette/presentation/widgets/docked_annotation_toolbar.dart';
import '../../fast_scroller/presentation/widgets/fast_scroller_thumb.dart';

/// شاشة عارض الـ PDF المتكاملة بمحرك Google PDFium فائق السرعة
/// مع المزامنة الصادقة والمباشرة داخل ملف الـ PDF الأصلي
class PdfViewerScreen extends ConsumerStatefulWidget {
  final String filePath;
  final String fileName;
  final String? sourceUri;
  final bool isWritable;
  final int initialPage;

  const PdfViewerScreen({
    super.key,
    required this.filePath,
    required this.fileName,
    this.sourceUri,
    this.isWritable = true,
    this.initialPage = 1,
  });

  @override
  ConsumerState<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends ConsumerState<PdfViewerScreen>
    with WidgetsBindingObserver {
  final GlobalKey<ScaffoldState> _scaffoldKey = GlobalKey<ScaffoldState>();
  PdfViewerController _pdfController = PdfViewerController();
  PdfDocument? _document;
  List<PdfOutlineNode> _outline = const [];
  bool _isOutlineLoading = false;
  int _totalPages = 0;
  bool _isDocumentLoaded = false;
  bool _showToolbar = true;
  bool _toolbarAtTop = false;
  bool _textSelectionEnabled = false;
  bool _isExiting = false;
  String? _lastViewerFilePath;
  Timer? _recordRecentTimer;
  Timer? _pageTypeTimer;
  late final ValueNotifier<int> _currentPageNotifier;
  final ValueNotifier<PageContentType> _currentPageTypeNotifier =
      ValueNotifier<PageContentType>(PageContentType.scannedRaster);

  int get _currentPage => _currentPageNotifier.value;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _currentPageNotifier = ValueNotifier<int>(widget.initialPage);

    Future.microtask(() {
      if (mounted) {
        ref.read(annotationProvider.notifier).loadForFile(
              widget.filePath,
              sourceUri: widget.sourceUri,
              isWritable: widget.isWritable,
            );
      }
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _recordRecentTimer?.cancel();
    _pageTypeTimer?.cancel();
    _currentPageNotifier.dispose();
    _currentPageTypeNotifier.dispose();
    StylusInputFilter.reset();
    PageTypeDetector.clearCache(widget.filePath);
    final viewerPath = _lastViewerFilePath;
    if (viewerPath != null && viewerPath.contains('cesium_view_')) {
      try {
        final f = File(viewerPath);
        if (f.existsSync()) f.deleteSync();
      } catch (_) {}
    }
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused || state == AppLifecycleState.detached) {
      ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: true);
    } else if (state == AppLifecycleState.inactive) {
      // حفظ المسودة الخفيفة فقط عند إشعارات/نوافذ النظام دون مزامنة ثقيلة مع ملف الـ PDF
      ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: false);
    }
  }

  Future<void> _handleExit() async {
    if (_isExiting) return;
    _isExiting = true;
    try {
      final result = await ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: true);
      if (!mounted) return;

      if (result.success) {
        Navigator.of(context).pop();
        return;
      }

      await _showSaveFailureDialog(
        result.errorMessage ?? 'تعذر حفظ التعديلات داخل ملف الـ PDF الأصلي.',
        errorCode: result.errorCode,
      );
    } finally {
      _isExiting = false;
    }
  }

  Future<void> _manualSaveOrInspect() async {
    final annotState = ref.read(annotationProvider);
    if (annotState.pdfSyncStatus == PdfSyncStatus.error && annotState.pdfSyncError != null) {
      await _showSaveFailureDialog(annotState.pdfSyncError!);
      return;
    }

    final result = await ref.read(annotationProvider.notifier).flushAutoSave(syncToPdf: true);
    if (!mounted) return;

    if (result.success) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            result.modifiedFile
                ? 'تم حفظ التعديلات مباشرة داخل ملف الـ PDF الأصلي'
                : 'الملف الأصلي محدّث بالفعل',
          ),
          duration: const Duration(seconds: 2),
        ),
      );
    } else {
      await _showSaveFailureDialog(
        result.errorMessage ?? 'تعذر حفظ التعديلات داخل ملف الـ PDF الأصلي.',
        errorCode: result.errorCode,
      );
    }
  }

  Future<void> _showSaveFailureDialog(
    String reason, {
    PdfSaveErrorCode errorCode = PdfSaveErrorCode.writeFailed,
  }) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        return AlertDialog(
          title: const Text('تعذر الحفظ في الملف الأصلي'),
          content: Text(
            '$reason\n\n'
            'ملاحظة: ما زالت تعديلاتك محفوظة كمسودة داخل التطبيق، لكنها لم تُكتب بعد داخل ملف الـ PDF الخارجي.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: const Text('البقاء في الملف'),
            ),
            if (errorCode == PdfSaveErrorCode.readOnlyOrPermissionDenied)
              TextButton(
                onPressed: () async {
                  Navigator.of(ctx).pop();
                  final granted = await PermissionService.requestStoragePermission();
                  if (granted && mounted) {
                    ref.read(annotationProvider.notifier).updateWritableStatus(true);
                    await _manualSaveOrInspect();
                  }
                },
                child: const Text('منح صلاحية الذاكرة'),
              ),
            ElevatedButton(
              onPressed: () async {
                Navigator.of(ctx).pop();
                final savedCopy = await ref
                    .read(annotationProvider.notifier)
                    .saveCopyToUserLocation(widget.fileName);
                if (!mounted) return;
                if (savedCopy != null) {
                  await RecentFilesService.recordFileOpened(
                    filePath: savedCopy.path,
                    fileName: savedCopy.name,
                    sourceUri: savedCopy.sourceUri,
                    pageNumber: _currentPage,
                    totalPages: _totalPages,
                  );
                  if (!mounted) return;
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تم حفظ نسخة معدّلة بنجاح')),
                  );
                  Navigator.of(context).pop();
                }
              },
              child: const Text('حفظ نسخة جديدة'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: Colors.redAccent),
              onPressed: () {
                Navigator.of(ctx).pop();
                if (mounted) Navigator.of(context).pop();
              },
              child: const Text('خروج بدون تحديث الـ PDF'),
            ),
          ],
        );
      },
    );
  }

  Future<void> _loadOutline(PdfDocument document) async {
    if (mounted) {
      setState(() => _isOutlineLoading = true);
    }
    try {
      final outline = await document.loadOutline();
      if (!mounted || _document != document) return;
      setState(() {
        _outline = outline;
        _isOutlineLoading = false;
      });
    } catch (_) {
      if (!mounted || _document != document) return;
      setState(() {
        _outline = const [];
        _isOutlineLoading = false;
      });
    }
  }

  void _resetViewerForRecreate() {
    _recordRecentTimer?.cancel();
    _pageTypeTimer?.cancel();
    _pdfController = PdfViewerController();
    _document = null;
    _isDocumentLoaded = false;
  }

  void _jumpToOutlineDest(PdfDest dest) {
    if (!mounted || !_pdfController.isReady) return;
    _pdfController.goToDest(dest);
  }

  /// تحديث الصفحة وفحص نوع محتواها تلقائياً (Scanned vs Vector)
  void _onPageChanged(int? pageNumber) {
    if (pageNumber != null && pageNumber != _currentPage) {
      _currentPageNotifier.value = pageNumber;

      // تأجيل الكتابة على القرص لتجنب تجميد الواجهة أثناء التمرير السريع
      _recordRecentTimer?.cancel();
      _recordRecentTimer = Timer(const Duration(milliseconds: 400), () {
        if (!mounted) return;
        RecentFilesService.recordFileOpened(
          filePath: widget.filePath,
          fileName: widget.fileName,
          sourceUri: widget.sourceUri,
          pageNumber: pageNumber,
          totalPages: _totalPages,
        );
      });

      // تأجيل فحص نوع الصفحة حتى يستقر التمرير
      _pageTypeTimer?.cancel();
      _pageTypeTimer = Timer(const Duration(milliseconds: 150), () async {
        if (!mounted) return;
        final doc = _document;
        if (doc != null && pageNumber >= 1 && pageNumber <= doc.pages.length) {
          final page = doc.pages[pageNumber - 1];
          final type = await PageTypeDetector.detectPageType(
            documentPath: widget.filePath,
            page: page,
          );
          if (mounted && _document == doc && type != _currentPageTypeNotifier.value) {
            _currentPageTypeNotifier.value = type;
          }
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen<int>(
      annotationProvider.select((s) => s.pdfReloadTrigger),
      (prev, next) {
        if (prev != next) {
          _resetViewerForRecreate();
        }
      },
    );
    ref.listen<String?>(
      annotationProvider.select((s) => s.viewerFilePath),
      (prev, next) {
        _lastViewerFilePath = next;
        if (prev != next) {
          _resetViewerForRecreate();
        }
      },
    );
    final pdfReloadTrigger = ref.watch(
      annotationProvider.select((s) => s.pdfReloadTrigger),
    );
    final viewerFilePath = ref.watch(
      annotationProvider.select((s) => s.viewerFilePath),
    );
    final activeViewerPath = viewerFilePath ?? widget.filePath;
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

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop) {
          _handleExit();
        }
      },
      child: Scaffold(
        key: _scaffoldKey,
        resizeToAvoidBottomInset: false,
        backgroundColor: darkModeState.isDarkModeActive
            ? AppTheme.darkBackground
            : const Color(0xFFEBEBEB),
        endDrawer: ValueListenableBuilder<int>(
          valueListenable: _currentPageNotifier,
          builder: (context, currentPage, _) => OutlineDrawer(
            outline: _outline,
            isLoading: _isOutlineLoading,
            currentPage: currentPage,
            onSelectDest: _jumpToOutlineDest,
          ),
        ),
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
                ValueListenableBuilder<int>(
                  valueListenable: _currentPageNotifier,
                  builder: (context, currentPage, _) {
                    return ValueListenableBuilder<PageContentType>(
                      valueListenable: _currentPageTypeNotifier,
                      builder: (context, pageType, _) {
                        return Text(
                          'صفحة $currentPage من $_totalPages • ${pageType == PageContentType.scannedRaster ? "ممسوح ضوئياً" : "نص رقمي"}',
                          style: TextStyle(fontSize: 11, color: Colors.white.withOpacity(0.6)),
                        );
                      },
                    );
                  },
                ),
            ],
          ),
          actions: [
            _SyncIndicatorButton(onPressed: _manualSaveOrInspect),
            IconButton(
              icon: Icon(
                _textSelectionEnabled
                    ? Icons.text_fields_rounded
                    : Icons.text_fields_outlined,
                color: _textSelectionEnabled ? AppTheme.accentBlue : Colors.white70,
              ),
              tooltip: _textSelectionEnabled
                  ? 'إيقاف تحديد النص (لتحسين التمرير والتكبير)'
                  : 'تفعيل تحديد النص',
              onPressed: () => setState(() {
                _textSelectionEnabled = !_textSelectionEnabled;
                _resetViewerForRecreate();
              }),
            ),
            if (_isDocumentLoaded)
              IconButton(
                icon: Icon(
                  Icons.toc_rounded,
                  color: _outline.isNotEmpty ? Colors.white : Colors.white60,
                ),
                tooltip: 'الفهرس التفاعلي',
                onPressed: () => _scaffoldKey.currentState?.openEndDrawer(),
              ),
            IconButton(
              icon: Icon(
                _showToolbar ? Icons.edit_off_rounded : Icons.edit_note_rounded,
                color: _showToolbar ? AppTheme.accentAmber : Colors.white70,
              ),
              tooltip: _showToolbar ? 'إخفاء شريط الأدوات' : 'إظهار شريط الأدوات',
              onPressed: () => setState(() => _showToolbar = !_showToolbar),
            ),
            IconButton(
              icon: Icon(
                darkModeState.isDarkModeActive
                    ? Icons.dark_mode_rounded
                    : Icons.dark_mode_outlined,
                color: darkModeState.isDarkModeActive ? Colors.amber : Colors.white70,
              ),
              tooltip: 'الوضع الداكن الذكي',
              onPressed: () => DarkModeDialog.show(context),
            ),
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
                    child: ValueListenableBuilder<int>(
                      valueListenable: _currentPageNotifier,
                      builder: (context, currentPage, _) => Text(
                        '$currentPage / $_totalPages',
                        style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
        body: Stack(
          children: [
            (() {
              final viewer = PdfViewer.file(
                activeViewerPath,
                key: ValueKey('pdf_${activeViewerPath}_${pdfReloadTrigger}_$_textSelectionEnabled'),
                controller: _pdfController,
                initialPageNumber: _currentPage > 0 ? _currentPage : widget.initialPage,
                params: PdfViewerParams(
                  annotationRenderingMode:
                      PdfAnnotationRenderingMode.annotationAndForms,
                  enableTextSelection: _textSelectionEnabled,
                  panEnabled: true,
                  scaleEnabled: true,
                  minScale: 0.5,
                  maxScale: 8.0,
                  pageOverlaysBuilder: (context, pageRect, page) {
                    return [
                      Positioned.fill(
                        child: AnnotationOverlay(
                          key: ValueKey('annot_overlay_${page.pageNumber}'),
                          pageNumber: page.pageNumber,
                          pageSizeOnScreen: pageRect.size,
                          originalPdfPageSize: Size(page.width, page.height),
                        ),
                      ),
                    ];
                  },
                  onViewerReady: (document, controller) async {
                    if (!mounted) return;
                    setState(() {
                      _document = document;
                      _totalPages = document.pages.length;
                      _isDocumentLoaded = true;
                    });

                    _loadOutline(document);

                    if (document.pages.isNotEmpty) {
                      final initialIdx =
                          (_currentPage - 1).clamp(0, document.pages.length - 1);
                      final type = await PageTypeDetector.detectPageType(
                        documentPath: widget.filePath,
                        page: document.pages[initialIdx],
                      );
                      if (mounted) {
                        _currentPageTypeNotifier.value = type;
                      }
                    }
                  },
                  onPageChanged: _onPageChanged,
                ),
              );
              // ترك أحداث الإصبع (التمرير والتكبير والتصغير) تمر بحرية كاملة لـ PdfViewer،
              // بينما يتم عزل الكتابة بالقلم وحجب راحة اليد داخل طبقة AnnotationOverlay فقط.
              return ValueListenableBuilder<PageContentType>(
                valueListenable: _currentPageTypeNotifier,
                child: viewer,
                builder: (context, pageType, child) {
                  final activeFilter = DarkModeFilters.getFilterForPage(
                    preset: darkModeState.preset,
                    pageType: pageType,
                  );
                  return ColorFiltered(
                    colorFilter: activeFilter ??
                        const ColorFilter.mode(Colors.transparent, BlendMode.dst),
                    child: child,
                  );
                },
              );
            })(),
            Positioned.fill(
              child: ValueListenableBuilder<int>(
                valueListenable: _currentPageNotifier,
                builder: (context, currentPage, _) => Stack(
                  children: [
                    FastScrollerThumb(
                      currentPage: currentPage,
                      totalPages: _totalPages,
                      onJumpToPage: (page, {bool animate = true}) {
                        if (_pdfController.isReady && page >= 1 && page <= _totalPages) {
                          _pdfController.goToPage(
                            pageNumber: page,
                            anchor: PdfPageAnchor.top,
                            duration: animate ? const Duration(milliseconds: 200) : Duration.zero,
                          );
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
            if (_showToolbar)
              Align(
                alignment: _toolbarAtTop
                    ? Alignment.topCenter
                    : Alignment.bottomCenter,
                child: DockedAnnotationToolbar(
                  isAtTop: _toolbarAtTop,
                  onTogglePosition: () =>
                      setState(() => _toolbarAtTop = !_toolbarAtTop),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SyncIndicatorButton extends ConsumerWidget {
  final VoidCallback onPressed;

  const _SyncIndicatorButton({required this.onPressed});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final (isSaving, pdfSyncStatus, pdfSyncError) = ref.watch(
      annotationProvider.select(
        (s) => (s.isSaving, s.pdfSyncStatus, s.pdfSyncError),
      ),
    );

    if (isSaving || pdfSyncStatus == PdfSyncStatus.saving) {
      return const Padding(
        padding: EdgeInsets.symmetric(horizontal: 8),
        child: Center(
          child: SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(strokeWidth: 2, color: AppTheme.accentAmber),
          ),
        ),
      );
    }

    switch (pdfSyncStatus) {
      case PdfSyncStatus.savedToPdf:
        return IconButton(
          icon: const Icon(Icons.cloud_done_rounded, size: 20, color: Color(0xFF00E676)),
          tooltip: 'تم الحفظ فعلياً داخل ملف الـ PDF',
          onPressed: onPressed,
        );
      case PdfSyncStatus.draftOnly:
        return IconButton(
          icon: const Icon(Icons.sync_rounded, size: 20, color: AppTheme.accentAmber),
          tooltip: 'محفوظ كمسودة — سيُحفظ في الـ PDF عند الخروج (اضغط للحفظ الآن)',
          onPressed: onPressed,
        );
      case PdfSyncStatus.error:
        return IconButton(
          icon: const Icon(Icons.warning_amber_rounded, size: 21, color: Colors.redAccent),
          tooltip: pdfSyncError ?? 'تعذر الحفظ في ملف الـ PDF الأصلي',
          onPressed: onPressed,
        );
      case PdfSyncStatus.idle:
      case PdfSyncStatus.saving:
        return const SizedBox.shrink();
    }
  }
}
