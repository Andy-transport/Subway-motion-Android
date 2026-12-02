import 'package:flutter/material.dart';

/// Glass design tokens (2026-12-02, HyperOS-style glass system).
///
/// Single source of truth: Subway-Tools `web/glass-tokens.json`.
/// This file is a hand mirror of that JSON (same values) — keep in
/// sync when the JSON changes. Web side: `web/styles/variables.css`
/// (inlined into the offline page by `web/build_offline.py` step I3).
///
/// Note: Flutter's blur sigma and CSS `blur()` px are not strictly
/// the same unit; the values below were matched by eye on the spec
/// table and need a final on-device calibration (see report).
abstract final class GlassTokens {
  static const Color primary = Color(0xFF3478F6);
  static const Color background = Color(0xFFF1F3F8);
  static const Color text = Color(0xFF252A35);
  static const Color secondaryText = Color(0xFF858C9B);

  /// Normal glass fill opacity (Flutter) / --glass-bg alpha (CSS).
  static const double glassOpacity = 0.36;

  /// Glass border opacity (Flutter) / --glass-border alpha (CSS).
  static const double glassBorderOpacity = 0.48;

  static const double cardRadius = 22;
  static const double searchRadius = 18;
  static const double panelRadius = 26;

  static const double cardBlur = 16;
  static const double searchBlur = 14;
  static const double panelBlur = 22;

  /// Bottom tab bar blur (spec range 16-22; mid value).
  static const double barBlur = 18;
}
