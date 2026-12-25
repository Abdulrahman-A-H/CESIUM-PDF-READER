import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../../../core/theme/app_theme.dart';

enum _PickerTab { grid, ring }

class ColorPickerResult {
  final Color color;
  final double opacity;

  const ColorPickerResult({
    required this.color,
    required this.opacity,
  });
}

/// منتقي الألوان الحديث: شبكة ألوان (Grid) + حلقة (Ring) + شفافية (Checkerboard) + كود HEX + ألوان أخيرة محفوظة
class AdvancedColorPickerSheet extends StatefulWidget {
  final Color initialColor;
  final double initialOpacity;
  final bool showOpacitySlider;
  final double minOpacity;
  final double maxOpacity;
  final bool isHighlighter;

  const AdvancedColorPickerSheet({
    super.key,
    required this.initialColor,
    this.initialOpacity = 1.0,
    this.showOpacitySlider = false,
    this.minOpacity = 0.0,
    this.maxOpacity = 1.0,
    this.isHighlighter = false,
  });

  static Future<ColorPickerResult?> show(
    BuildContext context, {
    required Color initialColor,
    double initialOpacity = 1.0,
    bool showOpacitySlider = false,
    double minOpacity = 0.0,
    double maxOpacity = 1.0,
    bool isHighlighter = false,
  }) {
    return showModalBottomSheet<ColorPickerResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: const Color(0xFF1E1E1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (ctx) {
        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: AdvancedColorPickerSheet(
            initialColor: initialColor,
            initialOpacity: initialOpacity,
            showOpacitySlider: showOpacitySlider,
            minOpacity: minOpacity,
            maxOpacity: maxOpacity,
            isHighlighter: isHighlighter,
          ),
        );
      },
    );
  }

  @override
  State<AdvancedColorPickerSheet> createState() => _AdvancedColorPickerSheetState();
}

class _AdvancedColorPickerSheetState extends State<AdvancedColorPickerSheet> {
  static const String _recentColorsKey = 'cesium_recent_colors_v1';
  static const int _maxRecentColors = 8;

  // مصفوفة ألوان 12×10 شبيهة بمنتقي Apple/GoodNotes (صف رمادي + 9 تدرجات لـ 12 درجة لونية)
  static const int _gridCols = 12;
  static const int _gridRows = 10;
  static final List<Color> _gridColors = _buildSpectrumGrid();

  _PickerTab _tab = _PickerTab.grid;
  late HSVColor _hsv;
  late double _opacity;
  late TextEditingController _hexController;
  final FocusNode _hexFocus = FocusNode();
  bool _hexInvalid = false;
  List<Color> _recentColors = const [];

  static List<Color> _buildSpectrumGrid() {
    final colors = <Color>[];
    // الصف الأول: تدرج رمادي من الأبيض للأسود
    for (int col = 0; col < _gridCols; col++) {
      final v = 1.0 - (col / (_gridCols - 1));
      colors.add(HSVColor.fromAHSV(1.0, 0.0, 0.0, v).toColor());
    }

    // 12 درجة لونية تغطي الطيف بالكامل بنفس ترتيب اللوحات الاحترافية
    const hues = <double>[
      194, // سماوي داكن / تيل
      214, // أزرق
      244, // نيلي
      276, // بنفسجي
      316, // فوشيا / وردي
      358, // أحمر
      16,  // برتقالي محمر
      32,  // برتقالي
      44,  // كهرماني
      56,  // أصفر
      78,  // ليموني
      112, // أخضر
    ];

    // 9 صفوف: من الداكن المشبع بالأعلى إلى الباستيل الفاتح بالأسفل
    const satValues = <(double s, double v)>[
      (0.92, 0.30),
      (0.95, 0.44),
      (0.96, 0.58),
      (0.95, 0.74),
      (0.92, 0.88),
      (0.80, 0.96),
      (0.58, 0.98),
      (0.36, 0.99),
      (0.18, 0.99),
    ];

    for (final (s, v) in satValues) {
      for (final h in hues) {
        colors.add(HSVColor.fromAHSV(1.0, h, s, v).toColor());
      }
    }
    return colors;
  }

  @override
  void initState() {
    super.initState();
    final opaque = widget.initialColor.withOpacity(1.0);
    _hsv = HSVColor.fromColor(opaque);
    _opacity = widget.initialOpacity.clamp(widget.minOpacity, widget.maxOpacity).toDouble();
    _hexController = TextEditingController(text: _colorToHex(opaque));
    _loadRecentColors();
  }

  @override
  void dispose() {
    _hexController.dispose();
    _hexFocus.dispose();
    super.dispose();
  }

  Color get _currentColor => _hsv.toColor();

  String _colorToHex(Color c) {
    final r = c.red.toRadixString(16).padLeft(2, '0');
    final g = c.green.toRadixString(16).padLeft(2, '0');
    final b = c.blue.toRadixString(16).padLeft(2, '0');
    return '$r$g$b'.toUpperCase();
  }

  Color? _parseHex(String raw) {
    var clean = raw.trim().replaceAll('#', '').toUpperCase();
    if (clean.length == 3) {
      clean = '${clean[0]}${clean[0]}${clean[1]}${clean[1]}${clean[2]}${clean[2]}';
    }
    if (clean.length != 6) return null;
    final val = int.tryParse(clean, radix: 16);
    if (val == null) return null;
    return Color(0xFF000000 | val);
  }

  void _syncHexFromColor(Color c) {
    if (_hexFocus.hasFocus) return;
    final hex = _colorToHex(c);
    _hexController.value = TextEditingValue(
      text: hex,
      selection: TextSelection.collapsed(offset: hex.length),
    );
    _hexInvalid = false;
  }

  void _setColor(Color c, {bool updateHexField = true}) {
    final opaque = c.withOpacity(1.0);
    setState(() {
      _hsv = HSVColor.fromColor(opaque);
      _hexInvalid = false;
      if (updateHexField) {
        final hex = _colorToHex(opaque);
        _hexController.value = TextEditingValue(
          text: hex,
          selection: TextSelection.collapsed(offset: hex.length),
        );
      }
    });
  }

  void _setHsv(HSVColor hsv) {
    setState(() {
      _hsv = hsv;
      _syncHexFromColor(hsv.toColor());
    });
  }

  Future<void> _loadRecentColors() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentColorsKey) ?? const [];
      final parsed = saved
          .map((hex) => int.tryParse(hex, radix: 16))
          .whereType<int>()
          .map((val) => Color(0xFF000000 | val))
          .toList();
      if (mounted) {
        setState(() => _recentColors = parsed);
      }
    } catch (_) {}
  }

  Future<void> _saveRecentColor(Color color) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final hex = _colorToHex(color);
      final existing = (prefs.getStringList(_recentColorsKey) ?? const [])
          .where((e) => e.toUpperCase() != hex)
          .toList();
      final updated = [hex, ...existing].take(_maxRecentColors).toList();
      await prefs.setStringList(_recentColorsKey, updated);
    } catch (_) {}
  }

  Future<void> _copyHex() async {
    final hex = '#${_colorToHex(_currentColor)}';
    await Clipboard.setData(ClipboardData(text: hex));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('تم نسخ اللون $hex'),
        duration: const Duration(milliseconds: 1200),
      ),
    );
  }

  Future<void> _pasteHex() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final text = data?.text;
    if (text == null || text.trim().isEmpty) return;
    final parsed = _parseHex(text);
    if (parsed != null) {
      _hexFocus.unfocus();
      _setColor(parsed, updateHexField: true);
    } else {
      setState(() => _hexInvalid = true);
    }
  }

  Future<void> _apply() async {
    final color = _currentColor;
    await _saveRecentColor(color);
    if (!mounted) return;
    Navigator.of(context).pop(
      ColorPickerResult(color: color, opacity: _opacity),
    );
  }

  @override
  Widget build(BuildContext context) {
    final color = _currentColor;

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // مقبض السحب العلوي
            Container(
              width: 38,
              height: 4,
              margin: const EdgeInsets.only(bottom: 14),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.2),
                borderRadius: BorderRadius.circular(2),
              ),
            ),

            // الشريط العلوي: التبديل بين Grid / Ring وزر الإغلاق
            Row(
              children: [
                const SizedBox(width: 36),
                Expanded(
                  child: Center(
                    child: Container(
                      padding: const EdgeInsets.all(3),
                      decoration: BoxDecoration(
                        color: const Color(0xFF333333),
                        borderRadius: BorderRadius.circular(22),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _TabPill(
                            label: 'شبكة (Grid)',
                            isSelected: _tab == _PickerTab.grid,
                            onTap: () => setState(() => _tab = _PickerTab.grid),
                          ),
                          _TabPill(
                            label: 'حلقة (Ring)',
                            isSelected: _tab == _PickerTab.ring,
                            onTap: () => setState(() => _tab = _PickerTab.ring),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 22),
                  visualDensity: VisualDensity.compact,
                  onPressed: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),

            // معاينة حيّة للون على ورقة بيضاء (قلم أو تظليل)
            _LiveColorPreview(
              color: color,
              opacity: widget.showOpacitySlider ? _opacity : 1.0,
              isHighlighter: widget.isHighlighter,
            ),
            const SizedBox(height: 14),

            // جسم منتقي الألوان (Grid أو Ring)
            SizedBox(
              height: 230,
              child: _tab == _PickerTab.grid
                  ? _buildColorGrid(color)
                  : _buildColorRing(),
            ),

            // شريط الشفافية بنمط رقعة الشطرنج (Checkerboard Opacity Slider)
            if (widget.showOpacitySlider) ...[
              const SizedBox(height: 14),
              _CheckerboardOpacitySlider(
                color: color,
                opacity: _opacity,
                minOpacity: widget.minOpacity,
                maxOpacity: widget.maxOpacity,
                onChanged: (val) => setState(() => _opacity = val),
              ),
            ],

            const SizedBox(height: 14),

            // خانة HEX مع النسخ واللصق
            Row(
              children: [
                Container(
                  width: 38,
                  height: 38,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: Colors.white24, width: 1.5),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: TextField(
                    controller: _hexController,
                    focusNode: _hexFocus,
                    maxLength: 7,
                    textDirection: TextDirection.ltr,
                    textCapitalization: TextCapitalization.characters,
                    style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.bold,
                      letterSpacing: 1.2,
                    ),
                    inputFormatters: [
                      FilteringTextInputFormatter.allow(RegExp(r'[#0-9a-fA-F]')),
                    ],
                    decoration: InputDecoration(
                      counterText: '',
                      prefixText: '# ',
                      prefixStyle: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: Colors.white54,
                      ),
                      hintText: 'FFB300',
                      hintStyle: TextStyle(color: Colors.white.withOpacity(0.3)),
                      isDense: true,
                      filled: true,
                      fillColor: AppTheme.darkBackground,
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: _hexInvalid ? Colors.redAccent : Colors.white24,
                        ),
                      ),
                      enabledBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: _hexInvalid ? Colors.redAccent : Colors.white24,
                        ),
                      ),
                      focusedBorder: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(10),
                        borderSide: BorderSide(
                          color: _hexInvalid ? Colors.redAccent : AppTheme.accentAmber,
                          width: 1.4,
                        ),
                      ),
                    ),
                    onChanged: (val) {
                      final parsed = _parseHex(val);
                      if (parsed != null) {
                        _setColor(parsed, updateHexField: false);
                      } else {
                        setState(() => _hexInvalid = val.trim().isNotEmpty);
                      }
                    },
                  ),
                ),
                const SizedBox(width: 6),
                IconButton(
                  icon: const Icon(Icons.copy_rounded, size: 19, color: Colors.white70),
                  tooltip: 'نسخ كود HEX',
                  visualDensity: VisualDensity.compact,
                  onPressed: _copyHex,
                ),
                IconButton(
                  icon: const Icon(Icons.paste_rounded, size: 19, color: Colors.white70),
                  tooltip: 'لصق كود HEX',
                  visualDensity: VisualDensity.compact,
                  onPressed: _pasteHex,
                ),
              ],
            ),

            // الألوان الأخيرة المحفوظة
            if (_recentColors.isNotEmpty) ...[
              const SizedBox(height: 12),
              Row(
                children: [
                  Text(
                    'الأخيرة',
                    style: TextStyle(
                      fontSize: 11,
                      color: Colors.white.withOpacity(0.55),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: _recentColors.map((c) {
                          final isSel = c.value == color.value;
                          return GestureDetector(
                            onTap: () {
                              _hexFocus.unfocus();
                              _setColor(c);
                            },
                            child: Container(
                              margin: const EdgeInsets.only(left: 8),
                              width: 26,
                              height: 26,
                              decoration: BoxDecoration(
                                color: c,
                                shape: BoxShape.circle,
                                border: Border.all(
                                  color: isSel ? AppTheme.accentAmber : Colors.white24,
                                  width: isSel ? 2.4 : 1.0,
                                ),
                              ),
                            ),
                          );
                        }).toList(),
                      ),
                    ),
                  ),
                ],
              ),
            ],

            const SizedBox(height: 16),

            // أزرار الإلغاء والتطبيق
            Row(
              children: [
                Expanded(
                  child: TextButton(
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(
                      'إلغاء',
                      style: TextStyle(color: Colors.white.withOpacity(0.7)),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: AppTheme.accentAmber,
                      foregroundColor: Colors.black,
                      padding: const EdgeInsets.symmetric(vertical: 11),
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(12),
                      ),
                    ),
                    onPressed: _apply,
                    child: const Text(
                      'تطبيق',
                      style: TextStyle(fontWeight: FontWeight.bold),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildColorGrid(Color selectedColor) {
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final height = constraints.maxHeight;

        void pickAt(Offset localPos) {
          final col = ((localPos.dx / width) * _gridCols).floor().clamp(0, _gridCols - 1);
          final row = ((localPos.dy / height) * _gridRows).floor().clamp(0, _gridRows - 1);
          _hexFocus.unfocus();
          _setColor(_gridColors[row * _gridCols + col]);
        }

        return ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: GestureDetector(
            onTapDown: (details) => pickAt(details.localPosition),
            onPanStart: (details) => pickAt(details.localPosition),
            onPanUpdate: (details) => pickAt(details.localPosition),
            child: CustomPaint(
              size: Size(width, height),
              painter: _SpectrumGridPainter(
                colors: _gridColors,
                cols: _gridCols,
                rows: _gridRows,
                selectedColor: selectedColor,
              ),
            ),
          ),
        );
      },
    );
  }

  Widget _buildColorRing() {
    return Center(
      child: _HsvRingPicker(
        hsv: _hsv,
        onChanged: (next) {
          _hexFocus.unfocus();
          _setHsv(next);
        },
      ),
    );
  }
}

class _TabPill extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _TabPill({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.white : Colors.transparent,
          borderRadius: BorderRadius.circular(18),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w600,
            color: isSelected ? Colors.black : Colors.white70,
          ),
        ),
      ),
    );
  }
}

class _LiveColorPreview extends StatelessWidget {
  final Color color;
  final double opacity;
  final bool isHighlighter;

  const _LiveColorPreview({
    required this.color,
    required this.opacity,
    required this.isHighlighter,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 40,
      width: double.infinity,
      padding: const EdgeInsets.symmetric(horizontal: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(10),
      ),
      child: Center(
        child: isHighlighter
            ? Stack(
                alignment: Alignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
                    decoration: BoxDecoration(
                      color: color.withOpacity(opacity),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'معاينة التظليل — Sample Highlight',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: Colors.black87,
                      ),
                    ),
                  ),
                ],
              )
            : Row(
                children: [
                  const Text(
                    'معاينة القلم',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.black54,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Container(
                      height: 5,
                      decoration: BoxDecoration(
                        color: color.withOpacity(opacity),
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ),
                  ),
                ],
              ),
      ),
    );
  }
}

class _SpectrumGridPainter extends CustomPainter {
  final List<Color> colors;
  final int cols;
  final int rows;
  final Color selectedColor;

  _SpectrumGridPainter({
    required this.colors,
    required this.cols,
    required this.rows,
    required this.selectedColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cellW = size.width / cols;
    final cellH = size.height / rows;
    Rect? selectedRect;
    Color? selectedCellColor;

    for (int row = 0; row < rows; row++) {
      for (int col = 0; col < cols; col++) {
        final c = colors[row * cols + col];
        final rect = Rect.fromLTWH(col * cellW, row * cellH, cellW + 0.5, cellH + 0.5);
        canvas.drawRect(rect, Paint()..color = c);
        if (c.value == selectedColor.value) {
          selectedRect = rect;
          selectedCellColor = c;
        }
      }
    }

    if (selectedRect != null && selectedCellColor != null) {
      final isLight = selectedCellColor.computeLuminance() > 0.55;
      canvas.drawRect(
        selectedRect.deflate(1.2),
        Paint()
          ..color = isLight ? Colors.black : Colors.white
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.4,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _SpectrumGridPainter oldDelegate) =>
      oldDelegate.selectedColor.value != selectedColor.value;
}

class _HsvRingPicker extends StatefulWidget {
  final HSVColor hsv;
  final ValueChanged<HSVColor> onChanged;

  const _HsvRingPicker({
    required this.hsv,
    required this.onChanged,
  });

  @override
  State<_HsvRingPicker> createState() => _HsvRingPickerState();
}

enum _RingDragTarget { none, hue, sv }

class _HsvRingPickerState extends State<_HsvRingPicker> {
  _RingDragTarget _dragTarget = _RingDragTarget.none;

  void _handlePointer(Offset pos, Size size, {required bool isStart}) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = math.min(size.width, size.height) / 2;
    const ringThickness = 24.0;
    final innerRadius = outerRadius - ringThickness;
    final svHalf = (innerRadius - 12.0) / math.sqrt2;
    final svRect = Rect.fromCenter(
      center: center,
      width: svHalf * 2,
      height: svHalf * 2,
    );

    if (isStart) {
      final dist = (pos - center).distance;
      if (dist >= innerRadius - 6 && dist <= outerRadius + 6) {
        _dragTarget = _RingDragTarget.hue;
      } else if (svRect.inflate(10).contains(pos)) {
        _dragTarget = _RingDragTarget.sv;
      } else {
        _dragTarget = _RingDragTarget.none;
      }
    }

    if (_dragTarget == _RingDragTarget.hue) {
      final angle = math.atan2(pos.dy - center.dy, pos.dx - center.dx);
      final deg = (angle * 180.0 / math.pi + 360.0) % 360.0;
      widget.onChanged(widget.hsv.withHue(deg));
    } else if (_dragTarget == _RingDragTarget.sv) {
      final s = ((pos.dx - svRect.left) / svRect.width).clamp(0.0, 1.0).toDouble();
      final v = (1.0 - (pos.dy - svRect.top) / svRect.height).clamp(0.0, 1.0).toDouble();
      widget.onChanged(widget.hsv.withSaturation(s).withValue(v));
    }
  }

  @override
  Widget build(BuildContext context) {
    return AspectRatio(
      aspectRatio: 1,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final size = Size(constraints.maxWidth, constraints.maxHeight);
          return GestureDetector(
            onPanStart: (d) => _handlePointer(d.localPosition, size, isStart: true),
            onPanUpdate: (d) => _handlePointer(d.localPosition, size, isStart: false),
            onPanEnd: (_) => _dragTarget = _RingDragTarget.none,
            onTapDown: (d) {
              _handlePointer(d.localPosition, size, isStart: true);
              _dragTarget = _RingDragTarget.none;
            },
            child: CustomPaint(
              size: size,
              painter: _HsvRingPainter(hsv: widget.hsv),
            ),
          );
        },
      ),
    );
  }
}

class _HsvRingPainter extends CustomPainter {
  final HSVColor hsv;

  _HsvRingPainter({required this.hsv});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerRadius = math.min(size.width, size.height) / 2;
    const ringThickness = 24.0;
    final midRadius = outerRadius - ringThickness / 2;
    final innerRadius = outerRadius - ringThickness;

    // حلقة درجات الألوان (Hue Ring)
    const hueColors = [
      Color(0xFFFF0000),
      Color(0xFFFFFF00),
      Color(0xFF00FF00),
      Color(0xFF00FFFF),
      Color(0xFF0000FF),
      Color(0xFFFF00FF),
      Color(0xFFFF0000),
    ];
    final ringPaint = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = ringThickness
      ..shader = const SweepGradient(colors: hueColors).createShader(
        Rect.fromCircle(center: center, radius: midRadius),
      );
    canvas.drawCircle(center, midRadius, ringPaint);

    // مؤشر درجة اللون على الحلقة
    final hueRad = hsv.hue * math.pi / 180.0;
    final hueKnob = Offset(
      center.dx + midRadius * math.cos(hueRad),
      center.dy + midRadius * math.sin(hueRad),
    );
    final pureHueColor = HSVColor.fromAHSV(1.0, hsv.hue, 1.0, 1.0).toColor();
    canvas.drawCircle(hueKnob, 10, Paint()..color = pureHueColor);
    canvas.drawCircle(
      hueKnob,
      10,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.6,
    );

    // مربع التشبع والإضاءة الداخلي (SV Square)
    final svHalf = (innerRadius - 12.0) / math.sqrt2;
    final svRect = Rect.fromCenter(
      center: center,
      width: svHalf * 2,
      height: svHalf * 2,
    );
    final svRRect = RRect.fromRectAndRadius(svRect, const Radius.circular(8));

    canvas.save();
    canvas.clipRRect(svRRect);
    canvas.drawRect(
      svRect,
      Paint()
        ..shader = LinearGradient(
          colors: [Colors.white, pureHueColor],
        ).createShader(svRect),
    );
    canvas.drawRect(
      svRect,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black],
        ).createShader(svRect),
    );
    canvas.restore();

    // مؤشر التشبع والإضاءة
    final svKnob = Offset(
      svRect.left + hsv.saturation * svRect.width,
      svRect.top + (1.0 - hsv.value) * svRect.height,
    );
    final curColor = hsv.toColor();
    final isLight = curColor.computeLuminance() > 0.55;
    canvas.drawCircle(svKnob, 9, Paint()..color = curColor);
    canvas.drawCircle(
      svKnob,
      9,
      Paint()
        ..color = isLight ? Colors.black : Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.4,
    );
  }

  @override
  bool shouldRepaint(covariant _HsvRingPainter oldDelegate) =>
      oldDelegate.hsv != hsv;
}

class _CheckerboardOpacitySlider extends StatelessWidget {
  final Color color;
  final double opacity;
  final double minOpacity;
  final double maxOpacity;
  final ValueChanged<double> onChanged;

  const _CheckerboardOpacitySlider({
    required this.color,
    required this.opacity,
    required this.minOpacity,
    required this.maxOpacity,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 28,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final width = constraints.maxWidth;
                void pick(double dx) {
                  final ratio = (dx / width).clamp(0.0, 1.0).toDouble();
                  onChanged(minOpacity + ratio * (maxOpacity - minOpacity));
                }

                final ratio = ((opacity - minOpacity) /
                        math.max(0.001, maxOpacity - minOpacity))
                    .clamp(0.0, 1.0)
                    .toDouble();

                return GestureDetector(
                  onTapDown: (d) => pick(d.localPosition.dx),
                  onHorizontalDragUpdate: (d) => pick(d.localPosition.dx),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(14),
                    child: CustomPaint(
                      size: Size(width, 28),
                      painter: _CheckerboardSliderPainter(
                        color: color,
                        ratio: ratio,
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
        const SizedBox(width: 10),
        SizedBox(
          width: 40,
          child: Text(
            '${(opacity * 100).round()}%',
            textAlign: TextAlign.end,
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: Colors.white70,
            ),
          ),
        ),
      ],
    );
  }
}

class _CheckerboardSliderPainter extends CustomPainter {
  final Color color;
  final double ratio;

  _CheckerboardSliderPainter({
    required this.color,
    required this.ratio,
  });

  @override
  void paint(Canvas canvas, Size size) {
    const tile = 7.0;
    final lightPaint = Paint()..color = const Color(0xFFD9D9D9);
    final darkPaint = Paint()..color = const Color(0xFF9E9E9E);

    for (double y = 0; y < size.height; y += tile) {
      for (double x = 0; x < size.width; x += tile) {
        final isEven = (((x / tile).floor() + (y / tile).floor()) % 2) == 0;
        canvas.drawRect(
          Rect.fromLTWH(x, y, tile, tile),
          isEven ? lightPaint : darkPaint,
        );
      }
    }

    final gradRect = Offset.zero & size;
    canvas.drawRect(
      gradRect,
      Paint()
        ..shader = LinearGradient(
          colors: [color.withOpacity(0.0), color.withOpacity(1.0)],
        ).createShader(gradRect),
    );

    const thumbR = 11.0;
    final cx = (thumbR + ratio * (size.width - thumbR * 2)).clamp(thumbR, size.width - thumbR);
    final center = Offset(cx, size.height / 2);

    canvas.drawCircle(center, thumbR, Paint()..color = const Color(0xFF3E4042));
    canvas.drawCircle(
      center,
      thumbR,
      Paint()
        ..color = Colors.white.withOpacity(0.85)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.0,
    );
  }

  @override
  bool shouldRepaint(covariant _CheckerboardSliderPainter oldDelegate) =>
      oldDelegate.color.value != color.value || oldDelegate.ratio != ratio;
}
