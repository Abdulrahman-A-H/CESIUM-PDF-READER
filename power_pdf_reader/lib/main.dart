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
  PdfOpenResult? initialDoc;
  try {
    initialDoc = await IntentHandler.getInitialPdfDocument();
  } catch (e) {
    debugPrint('Error getting initial PDF document: $e');
  }

  runApp(
    ProviderScope(
      child: PowerPdfApp(initialDoc: initialDoc),
    ),
  );
}

class PowerPdfApp extends StatefulWidget {
  final PdfOpenResult? initialDoc;

  const PowerPdfApp({super.key, this.initialDoc});

  @override
  State<PowerPdfApp> createState() => _PowerPdfAppState();
}

class _PowerPdfAppState extends State<PowerPdfApp> {
  final GlobalKey<NavigatorState> _navigatorKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    // الاستماع لأي ملفات PDF تفتح أثناء عمل التطبيق
    IntentHandler.listenForIncomingPdf((doc) {
      _openExternalPdf(doc);
    });
  }

  void _openExternalPdf(PdfOpenResult doc) {
    final fileName = doc.name.isNotEmpty
        ? doc.name
        : (File(doc.path).uri.pathSegments.isNotEmpty
            ? File(doc.path).uri.pathSegments.last
            : 'Document.pdf');

    _navigatorKey.currentState?.push(
      MaterialPageRoute(
        builder: (context) => PdfViewerScreen(
          filePath: doc.path,
          fileName: fileName,
          sourceUri: doc.sourceUri,
          isWritable: doc.isWritable,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final doc = widget.initialDoc;
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'CAESIUM PDF Reader',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.darkTheme,
      home: doc != null
          ? PdfViewerScreen(
              filePath: doc.path,
              fileName: doc.name,
              sourceUri: doc.sourceUri,
              isWritable: doc.isWritable,
            )
          : const LandingScreen(),
    );
  }
}
