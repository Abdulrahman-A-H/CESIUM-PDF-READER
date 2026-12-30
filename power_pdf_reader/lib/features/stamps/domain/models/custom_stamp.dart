import '../../../annotations/domain/models/pdf_annotation.dart';

/// تصنيف (Category) لتنظيم الأختام المخصصة
class StampCategory {
  static const String defaultId = 'general';
  static const String defaultName = 'عام';

  final String id;
  final String name;
  final int sortOrder;

  const StampCategory({
    required this.id,
    required this.name,
    this.sortOrder = 0,
  });

  bool get isDefault => id == defaultId;

  StampCategory copyWith({
    String? id,
    String? name,
    int? sortOrder,
  }) {
    return StampCategory(
      id: id ?? this.id,
      name: name ?? this.name,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'sortOrder': sortOrder,
      };

  static StampCategory? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final name = json['name'];
    if (id is! String || id.isEmpty || name is! String || name.trim().isEmpty) {
      return null;
    }
    final sortOrder = json['sortOrder'];
    return StampCategory(
      id: id,
      name: name.trim(),
      sortOrder: sortOrder is num ? sortOrder.toInt() : 0,
    );
  }
}

/// نموذج ختم PNG مخصص محفوظ في مكتبة التطبيق المحلية
class CustomStamp {
  static const double basePdfWidth = 120.0;

  final String id;
  final String categoryId;
  final String name;
  final String fileName;
  final int width;
  final int height;
  final AnnotationBlendMode defaultBlendMode;
  final double defaultOpacity;
  final bool useManualSize;
  final double defaultScale;
  final bool rememberLastSize;
  final double? lastPdfWidth;
  final int sortOrder;
  final DateTime createdAt;

  const CustomStamp({
    required this.id,
    required this.categoryId,
    required this.name,
    required this.fileName,
    required this.width,
    required this.height,
    this.defaultBlendMode = AnnotationBlendMode.normal,
    this.defaultOpacity = 1.0,
    this.useManualSize = false,
    this.defaultScale = 1.0,
    this.rememberLastSize = false,
    this.lastPdfWidth,
    this.sortOrder = 0,
    required this.createdAt,
  });

  double get aspectRatio => height > 0 ? width / height : 1.0;

  double get placementPdfWidth {
    if (rememberLastSize && lastPdfWidth != null && lastPdfWidth! > 0) {
      return lastPdfWidth!;
    }
    if (useManualSize) {
      return basePdfWidth * defaultScale.clamp(0.1, 3.0);
    }
    return basePdfWidth;
  }

  CustomStamp copyWith({
    String? id,
    String? categoryId,
    String? name,
    String? fileName,
    int? width,
    int? height,
    AnnotationBlendMode? defaultBlendMode,
    double? defaultOpacity,
    bool? useManualSize,
    double? defaultScale,
    bool? rememberLastSize,
    double? lastPdfWidth,
    bool clearLastPdfWidth = false,
    int? sortOrder,
    DateTime? createdAt,
  }) {
    return CustomStamp(
      id: id ?? this.id,
      categoryId: categoryId ?? this.categoryId,
      name: name ?? this.name,
      fileName: fileName ?? this.fileName,
      width: width ?? this.width,
      height: height ?? this.height,
      defaultBlendMode: defaultBlendMode ?? this.defaultBlendMode,
      defaultOpacity: defaultOpacity ?? this.defaultOpacity,
      useManualSize: useManualSize ?? this.useManualSize,
      defaultScale: defaultScale ?? this.defaultScale,
      rememberLastSize: rememberLastSize ?? this.rememberLastSize,
      lastPdfWidth:
          clearLastPdfWidth ? null : (lastPdfWidth ?? this.lastPdfWidth),
      sortOrder: sortOrder ?? this.sortOrder,
      createdAt: createdAt ?? this.createdAt,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'categoryId': categoryId,
        'name': name,
        'fileName': fileName,
        'width': width,
        'height': height,
        'defaultBlendMode': defaultBlendMode.name,
        'defaultOpacity': defaultOpacity,
        'useManualSize': useManualSize,
        'defaultScale': defaultScale,
        'rememberLastSize': rememberLastSize,
        if (lastPdfWidth != null) 'lastPdfWidth': lastPdfWidth,
        'sortOrder': sortOrder,
        'createdAt': createdAt.toIso8601String(),
      };

  static CustomStamp? fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final fileName = json['fileName'];
    if (id is! String || id.isEmpty || fileName is! String || fileName.isEmpty) {
      return null;
    }
    final categoryId = json['categoryId'] is String && (json['categoryId'] as String).isNotEmpty
        ? json['categoryId'] as String
        : StampCategory.defaultId;
    final name = json['name'] is String && (json['name'] as String).trim().isNotEmpty
        ? (json['name'] as String).trim()
        : 'ختم';
    final width = json['width'] is num ? (json['width'] as num).toInt() : 256;
    final height = json['height'] is num ? (json['height'] as num).toInt() : 256;
    final rawBlend = json['defaultBlendMode'] as String?;
    final blendMode = AnnotationBlendMode.values.firstWhere(
      (b) => b.name == rawBlend,
      orElse: () => AnnotationBlendMode.normal,
    );
    final rawOpacity = json['defaultOpacity'];
    final opacity = rawOpacity is num ? rawOpacity.toDouble().clamp(0.1, 1.0) : 1.0;
    final useManualSize = json['useManualSize'] == true;
    final rawScale = json['defaultScale'];
    final defaultScale =
        rawScale is num ? rawScale.toDouble().clamp(0.1, 3.0) : 1.0;
    final rememberLastSize = json['rememberLastSize'] == true;
    final rawLastWidth = json['lastPdfWidth'];
    final lastPdfWidth = rawLastWidth is num && rawLastWidth.toDouble() > 0
        ? rawLastWidth.toDouble()
        : null;
    final sortOrder = json['sortOrder'] is num ? (json['sortOrder'] as num).toInt() : 0;
    final createdAt = json['createdAt'] is String
        ? (DateTime.tryParse(json['createdAt'] as String) ?? DateTime.now())
        : DateTime.now();

    return CustomStamp(
      id: id,
      categoryId: categoryId,
      name: name,
      fileName: fileName,
      width: width > 0 ? width : 256,
      height: height > 0 ? height : 256,
      defaultBlendMode: blendMode,
      defaultOpacity: opacity,
      useManualSize: useManualSize,
      defaultScale: defaultScale,
      rememberLastSize: rememberLastSize,
      lastPdfWidth: lastPdfWidth,
      sortOrder: sortOrder,
      createdAt: createdAt,
    );
  }
}

/// لقطة بيانات مكتبة الأختام (التصنيفات + الأختام) بدون بايتات الصور
class StampLibraryData {
  final List<StampCategory> categories;
  final List<CustomStamp> stamps;

  const StampLibraryData({
    required this.categories,
    required this.stamps,
  });

  static StampLibraryData empty() => const StampLibraryData(
        categories: [
          StampCategory(
            id: StampCategory.defaultId,
            name: StampCategory.defaultName,
            sortOrder: 0,
          ),
        ],
        stamps: [],
      );
}
