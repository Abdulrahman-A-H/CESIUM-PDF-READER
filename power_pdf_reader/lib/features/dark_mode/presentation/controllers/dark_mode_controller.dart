import 'package:flutter_riverpod/flutter_riverpod.dart';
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
  DarkModeNotifier() : super(const DarkModeState());

  void setPreset(DarkModePreset preset) {
    state = state.copyWith(preset: preset);
  }

  /// التبديل السريع بين الوضع الداكن الذكي والوضع العادي
  void toggleQuickDarkMode() {
    if (state.isDarkModeActive) {
      state = state.copyWith(preset: DarkModePreset.off);
    } else {
      state = state.copyWith(preset: DarkModePreset.smartAdaptive);
    }
  }
}

final darkModeProvider = StateNotifierProvider<DarkModeNotifier, DarkModeState>((ref) {
  return DarkModeNotifier();
});
