import 'package:flutter/services.dart';

/// نتيجة فتح أو اختيار ملف PDF (سواء بمسار مباشر على الذاكرة أو عبر Content URI)
class PdfOpenResult {
  final String path;
  final String name;
  final String? sourceUri;
  final bool isWritable;

  const PdfOpenResult({
    required this.path,
    required this.name,
    this.sourceUri,
    this.isWritable = true,
  });

  factory PdfOpenResult.fromMap(Map<dynamic, dynamic> map) {
    return PdfOpenResult(
      path: map['path'] as String,
      name: (map['name'] as String?) ?? 'Document.pdf',
      sourceUri: map['sourceUri'] as String?,
      isWritable: (map['isWritable'] as bool?) ?? true,
    );
  }
}

/// معالج استقبال وفتح ومزامنة ملفات الـ PDF مع أندرويد (SAF + Intents)
class IntentHandler {
  static const MethodChannel _channel = MethodChannel('com.powerpdf.reader/intent');

  /// جلب بيانات ملف الـ PDF الذي فُتح التطبيق بسببه (إن وجد)
  static Future<PdfOpenResult?> getInitialPdfDocument() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('getInitialPdfDocument');
      if (res == null || res['path'] == null) return null;
      return PdfOpenResult.fromMap(res);
    } catch (e) {
      return null;
    }
  }

  /// الاستماع للملفات التي تُفتح أثناء عمل التطبيق في الخلفية
  static void listenForIncomingPdf(Function(PdfOpenResult doc) onReceived) {
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onPdfOpened' && call.arguments is Map) {
        final doc = PdfOpenResult.fromMap(call.arguments as Map<dynamic, dynamic>);
        onReceived(doc);
      }
    });
  }

  /// فتح مستعرض ملفات أندرويد الرسمي (SAF ACTION_OPEN_DOCUMENT) بصلاحية الكتابة في المكان الأصلي
  static Future<PdfOpenResult?> pickPdfDocument() async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('pickPdfDocument');
      if (res == null || res['path'] == null) return null;
      return PdfOpenResult.fromMap(res);
    } catch (e) {
      return null;
    }
  }

  /// إعادة مزامنة نسخة العمل مع Content URI عند الفتح من سجل الملفات الأخيرة
  static Future<PdfOpenResult?> resolveContentUri(String uri) async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>(
        'resolveContentUri',
        {'uri': uri},
      );
      if (res == null || res['path'] == null) return null;
      return PdfOpenResult.fromMap(res);
    } catch (e) {
      return null;
    }
  }

  /// كتابة ملف الـ PDF المحدّث مباشرة إلى الـ Content URI الأصلي في مدير الملفات
  static Future<({bool success, String? error})> syncFileToContentUri({
    required String localPath,
    required String sourceUri,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('syncFileToContentUri', {
        'localPath': localPath,
        'uri': sourceUri,
      });
      if (ok == true) {
        return (success: true, error: null);
      }
      return (success: false, error: 'تعذر كتابة التعديلات إلى الملف الأصلي');
    } on PlatformException catch (e) {
      return (success: false, error: e.message ?? 'تعذر الكتابة إلى الملف الأصلي');
    } catch (e) {
      return (success: false, error: e.toString());
    }
  }

  /// حفظ نسخة جديدة من الـ PDF المعدّل عبر مستعرض النظام (للملفات المحمية أو القراءة فقط)
  static Future<PdfOpenResult?> saveCopyViaSaf({
    required String localPath,
    required String suggestedName,
  }) async {
    try {
      final res = await _channel.invokeMethod<Map<dynamic, dynamic>>('saveCopyViaSaf', {
        'localPath': localPath,
        'suggestedName': suggestedName,
      });
      if (res == null || res['path'] == null) return null;
      return PdfOpenResult.fromMap(res);
    } catch (e) {
      return null;
    }
  }

  /// وضع أو إزالة علامة التعديلات غير المتزامنة لنسخة العمل المؤقتة (SAF working copy)
  static Future<void> setWorkingCopyDirty(String localPath, bool dirty) async {
    try {
      await _channel.invokeMethod<bool>('setWorkingCopyDirty', {
        'localPath': localPath,
        'dirty': dirty,
      });
    } catch (_) {}
  }
}
