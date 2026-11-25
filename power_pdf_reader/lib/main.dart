import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'core/services/intent_handler.dart';
import 'core/theme/app_theme.dart';
import 'features/landing/presentation/landing_screen.dart';
import 'features/pdf_viewer/presentation/pdf_viewer_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // فحص ما إذا تم تشغيل التطبيق لفتح ملف PDF خارجي (من واتساب أو مدير الملفات)
  String? initialPdfPath;
  try {
    initialPdfPath = await IntentHandler.getInitialPdfUri();
  } catch (e) {
    debugPrint('Error getting initial PDF URI: $e');
  }

  runApp(
    ProviderScope(
      child: PowerPdfApp(initialPdfPath: initialPdfPath),
    ),
  );
}

class PowerPdfApp extends StatefulWidget {
  final String? initialPdfPath;

  const PowerPdfApp({super.key, this.initialPdfPath});

  @override
  State<PowerPdfApp> createState() => _PowerPdfAppState();
}

class _PowerPdfAppState extends State<PowerPdfApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    // الاستماع لأي ملفات PDF تفتح أثناء عمل التطبيق
    IntentHandler.listenForIncomingPdf((uri) {
      _openExternalPdf(uri);
    });
  }

  void _openExternalPdf(String path) {
    final file = File(path);
    final fileName = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : 'Document.pdf';

    _navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (context) => PdfViewerScreen(
          filePath: path,
          fileName: fileName,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'Power PDF',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: widget.initialPdfPath != null
          ? PdfViewerScreen(
              filePath: widget.initialPdfPath!,
              fileName: File(widget.initialPdfPath!).uri.pathSegments.last,
            )
          : const LandingScreen(),
    );
  }
}
