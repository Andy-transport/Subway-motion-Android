import 'package:flutter/material.dart';

import 'glass_tokens.dart';

/// HyperOS-style global theme (2026-12-02).
///
/// Light: soft low-saturation background 0xFFF1F3F8, primary
/// 0xFF3478F6, text 0xFF252A35 (per the design spec). Dark keeps the
/// shell's existing background 0xFF0C0F16 so the WebView background
/// colour, the scaffold and the page never disagree.
///
/// Deliberately minimal: the app has no AppBar and no Material cards
/// (the UI is a WebView + the custom native tab bar), so only the
/// palette + scaffold background are themed here. Glass geometry
/// (radii / blur / opacity) lives in [GlassTokens] and is applied by
/// [GlassSurface] and the web CSS classes.
abstract final class HyperTheme {
  static const Color background = GlassTokens.background;
  static const Color primary = GlassTokens.primary;
  static const Color text = GlassTokens.text;
  static const Color secondaryText = GlassTokens.secondaryText;

  static ThemeData get light => ThemeData(
        useMaterial3: true,
        brightness: Brightness.light,
        scaffoldBackgroundColor: background,
        colorScheme: const ColorScheme.light(
          primary: primary,
          onPrimary: Colors.white,
          surface: background,
          onSurface: text,
          secondary: primary,
        ),
      );

  static ThemeData get dark => ThemeData(
        useMaterial3: true,
        brightness: Brightness.dark,
        scaffoldBackgroundColor: const Color(0xFF0C0F16),
        colorScheme: const ColorScheme.dark(
          primary: primary,
          onPrimary: Colors.white,
          surface: Color(0xFF0C0F16),
          onSurface: Colors.white,
          secondary: primary,
        ),
      );
}
