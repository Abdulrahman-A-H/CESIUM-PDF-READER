import 'dart:convert';

/// نموذج بيانات معلومات ملف الـ PDF وحالته الأخيرة
class PdfFileInfo {
  final String path;
  final String name;
  final String? sourceUri;
  final int sizeInBytes;
  final DateTime lastOpened;
  final int lastPageNumber;
  final int totalPages;

  const PdfFileInfo({
    required this.path,
    required this.name,
    this.sourceUri,
    required this.sizeInBytes,
    required this.lastOpened,
    this.lastPageNumber = 1,
    this.totalPages = 0,
  });

  /// تحويل الحجم إلى صيغة مقروءة (KB / MB)
  String get formattedSize {
    if (sizeInBytes < 1024) return '$sizeInBytes B';
    if (sizeInBytes < 1024 * 1024) {
      return '${(sizeInBytes / 1024).toStringAsFixed(1)} KB';
    }
    return '${(sizeInBytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  Map<String, dynamic> toMap() {
    return {
      'path': path,
      'name': name,
      'sourceUri': sourceUri,
      'sizeInBytes': sizeInBytes,
      'lastOpened': lastOpened.millisecondsSinceEpoch,
      'lastPageNumber': lastPageNumber,
      'totalPages': totalPages,
    };
  }

  factory PdfFileInfo.fromMap(Map<String, dynamic> map) {
    return PdfFileInfo(
      path: map['path'] ?? '',
      name: map['name'] ?? '',
      sourceUri: map['sourceUri'] as String?,
      sizeInBytes: map['sizeInBytes'] ?? 0,
      lastOpened: DateTime.fromMillisecondsSinceEpoch(map['lastOpened'] ?? 0),
      lastPageNumber: map['lastPageNumber'] ?? 1,
      totalPages: map['totalPages'] ?? 0,
    );
  }

  String toJson() => json.encode(toMap());

  factory PdfFileInfo.fromJson(String source) =>
      PdfFileInfo.fromMap(json.decode(source));

  PdfFileInfo copyWith({
    String? path,
    String? name,
    String? sourceUri,
    int? sizeInBytes,
    DateTime? lastOpened,
    int? lastPageNumber,
    int? totalPages,
  }) {
    return PdfFileInfo(
      path: path ?? this.path,
      name: name ?? this.name,
      sourceUri: sourceUri ?? this.sourceUri,
      sizeInBytes: sizeInBytes ?? this.sizeInBytes,
      lastOpened: lastOpened ?? this.lastOpened,
      lastPageNumber: lastPageNumber ?? this.lastPageNumber,
      totalPages: totalPages ?? this.totalPages,
    );
  }
}
