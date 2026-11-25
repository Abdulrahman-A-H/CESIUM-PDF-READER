import 'package:flutter/services.dart';

/// معالج استقبال ملفات الـ PDF الخارجية (Android Intent Handler)
/// يعمل عند الضغط على ملف PDF في مدير الملفات، الواتساب، أو التحميلات
class IntentHandler {
  static const MethodChannel _channel = MethodChannel('com.powerpdf.reader/intent');

  /// جلب مسار ملف الـ PDF الذي تم فتح التطبيق بسببه (إن وجد)
  static Future<String?> getInitialPdfUri() async {
    try {
      final String? uri = await _channel.invokeMethod<String>('getInitialPdfUri');
      return uri;
    } catch (e) {
      return null;
    }
  }

  /// الاستماع للملفات التي تُفتح أثناء عمل التطبيق في الخلفية
  static void listenForIncomingPdf(Function(String uri) onReceived) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPdfOpened') {
        final String? uri = call.arguments as String?;
        if (uri != null && uri.isNotEmpty) {
          onReceived(uri);
        }
      }
    });
  }
}
