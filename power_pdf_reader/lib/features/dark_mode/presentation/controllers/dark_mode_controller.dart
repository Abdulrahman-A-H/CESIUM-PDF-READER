import 'dart:async';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../../domain/page_type_detector.dart';

/// حالة إعدادات الوضع الداكن
class DarkModeState {
  final DarkModePreset preset;
  final bool isSmartEnabled;

  const DarkModeState({
    this.preset = DarkModePreset.off,
    this.isSmartEnabled = true,
  });

  bool get isDarkModeActive => preset != DarkModePreset.off;

  DarkModeState copyWith({
    DarkModePreset? preset,
    bool? isSmartEnabled,
  }) {
    return DarkModeState(
      preset: preset ?? this.preset,
      isSmartEnabled: isSmartEnabled ?? this.isSmartEnabled,
    );
  }
}

/// متحكم إدارة الوضع الداكن
class DarkModeNotifier extends StateNotifier<DarkModeState> {
  static const String _keyPreset = 'cesium_dark_mode_preset_v1';
  bool _presetModifiedInSession = false;

  DarkModeNotifier() : super(const DarkModeState()) {
    _loadPreset();
  }

  Future<void> _loadPreset() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (!mounted || _presetModifiedInSession) return;
      final savedName = prefs.getString(_keyPreset);
      if (savedName == null) return;
      for (final preset in DarkModePreset.values) {
        if (preset.name == savedName) {
          state = state.copyWith(preset: preset);
          break;
        }
      }
    } catch (_) {}
  }

  Future<void> _savePreset(DarkModePreset preset) async {
    _presetModifiedInSession = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_keyPreset, preset.name);
    } catch (_) {}
  }

  void setPreset(DarkModePreset preset) {
    state = state.copyWith(preset: preset);
    unawaited(_savePreset(preset));
  }

  /// التبديل السريع بين الوضع الداكن الذكي والوضع العادي
  void toggleQuickDarkMode() {
    if (state.isDarkModeActive) {
      setPreset(DarkModePreset.off);
    } else {
      setPreset(DarkModePreset.smartAdaptive);
    }
  }
}

final darkModeProvider = StateNotifierProvider<DarkModeNotifier, DarkModeState>((ref) {
  return DarkModeNotifier();
});
