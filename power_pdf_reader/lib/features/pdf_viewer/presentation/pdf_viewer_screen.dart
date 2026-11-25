import 'dart:io';
import 'package:flutter/material.dart';
import 'package:pdfrx/pdfrx.dart';
import '../../../core/services/recent_files_service.dart';
import '../../../core/theme/app_theme.dart';

/// شاشة عارض الـ PDF المعتمدة على محرك Google PDFium فائق السرعة عبر حزمة `pdfrx`
class PdfViewerScreen extends StatefulWidget {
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
  State<PdfViewerScreen> createState() => _PdfViewerScreenState();
}

class _PdfViewerScreenState extends State<PdfViewerScreen> {
  late final PdfViewerController _pdfController;
  int _currentPage = 1;
  int _totalPages = 0;
  bool _isDocumentLoaded = false;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    _currentPage = widget.initialPage;
    _pdfController = PdfViewerController();
  }

  @override
  void dispose() {
    _pdfController.dispose();
    super.dispose();
  }

  /// تحديث رقم الصفحة الأخيرة في قاعدة البيانات عند تقليب الصفحات
  void _onPageChanged(int? pageNumber) {
    if (pageNumber != null && pageNumber != _currentPage) {
      setState(() => _currentPage = pageNumber);

      RecentFilesService.recordFileOpened(
        filePath: widget.filePath,
        fileName: widget.fileName,
        pageNumber: pageNumber,
        totalPages: _totalPages,
      );
    }
  }

  @override
  Widget build(BuildContext context) {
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

    return Scaffold(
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
                'صفحة $_currentPage من $_totalPages',
                style: TextStyle(fontSize: 12, color: Colors.white.withOpacity(0.6)),
              ),
          ],
        ),
        actions: [
          // عداد الصفحات السريع
          if (_isDocumentLoaded)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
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
          // عارض الـ PDF الأصلي بمحرك Google PDFium عالي الأداء
          PdfViewer.file(
            widget.filePath,
            controller: _pdfController,
            params: PdfViewerParams(
              // البدء من الصفحة الأخيرة التي وقف عندها القارئ
              pageNumber: widget.initialPage,
              // تمكين الرندر فائق النعومة
              enableTextSelection: true,
              layoutPages: (pages, params) {
                // تصفح رأسي مستمر فائق السلاسة (Continuous Vertical Scroll)
                final height = pages.fold<double>(0.0, (prev, page) => prev + page.height + 12);
                final maxWidth = pages.fold<double>(0.0, (prev, page) => page.width > prev ? page.width : prev);
                return PdfPageLayout(
                  pageLayouts: pages.map((page) => Rect.fromLTWH(0, 0, page.width, page.height)).toList(),
                  documentSize: Size(maxWidth, height),
                );
              },
              onDocumentLoaded: (document) {
                setState(() {
                  _totalPages = document.pages.length;
                  _isDocumentLoaded = true;
                });
              },
              onPageChanged: _onPageChanged,
              onViewerReady: (document, controller) {
                // جاهزية العارض
              },
            ),
          ),

          // مؤشر التحميل الأولي الخفيف
          if (!_isDocumentLoaded && _errorMessage == null)
            const Center(
              child: CircularProgressIndicator(),
            ),

          // رسالة الخطأ في حال تعذر فتح المستند
          if (_errorMessage != null)
            Center(
              child: Container(
                padding: const EdgeInsets.all(20),
                margin: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppTheme.darkSurface,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.red.withOpacity(0.4)),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.warning_amber_rounded, size: 48, color: Colors.redAccent),
                    const SizedBox(height: 12),
                    Text(
                      _errorMessage!,
                      textAlign: TextAlign.center,
                      style: const TextStyle(fontSize: 14),
                    ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}
