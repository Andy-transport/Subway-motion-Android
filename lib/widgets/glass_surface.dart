import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:liquid_glass_fx/liquid_glass_fx.dart';

import '../theme/glass_tokens.dart';

/// One glass surface for every native shell element (2026-12-02,
/// HyperOS-style glass system). Call sites decide whether glass is
/// on via the single `_liquidGlass` switch in main.dart — this widget
/// never reads the switch itself, so there is no second, parallel
/// system: OFF renders the call site's plain style (this widget is
/// not used at all), ON renders this widget.
///
/// * [liquid] = true: wrap the child in `liquid_glass_fx`'s
///   `LiquidGlass` (FragmentShader refraction + highlight, Impeller
///   only; shader failure degrades to blur-only). Use only on small
///   surfaces (the bottom tab bar) — the shader is a per-frame GPU
///   cost. Defaults to false (plain frosted blur).
/// * [liquid] = false: ClipRRect + BackdropFilter gaussian blur +
///   translucent gradient tint + border + soft shadow.
///
/// The line map is never wrapped in this widget, and the WebView
/// itself is never blurred — only the native chrome above it.
class GlassSurface extends StatelessWidget {
  const GlassSurface({
    super.key,
    required this.child,
    this.borderRadius = GlassTokens.cardRadius,
    this.blurSigma = GlassTokens.cardBlur,
    this.opacity = GlassTokens.glassOpacity,
    this.tint = Colors.white,
    this.borderOpacity = GlassTokens.glassBorderOpacity,
    this.liquid = false,
    this.quality = LiquidGlassQuality.medium,
  });

  final Widget child;

  /// Corner radius in logical px (spec: card 22, search 18, panel 26).
  final double borderRadius;

  /// Gaussian blur sigma (spec: card 16, search 14, panel 22,
  /// bottom bar 18). Not strictly the same unit as CSS blur px —
  /// calibrate on device against the web side.
  final double blurSigma;

  /// Tint fill opacity (spec: 0.36).
  final double opacity;

  /// Tint colour (white for light surfaces, black for dark panels).
  final Color tint;

  /// Border opacity (spec: 0.48).
  final double borderOpacity;

  /// True = liquid_glass_fx refraction shader (small surfaces only).
  final bool liquid;

  /// Shader quality tier (high / medium / low). Resolved once in
  /// main.dart from the device model (Ultra -> high, else medium).
  final LiquidGlassQuality quality;

  @override
  Widget build(BuildContext context) {
    if (liquid) {
      return LiquidGlass(
        borderRadius: borderRadius,
        quality: quality,
        child: Container(
          decoration: BoxDecoration(
            color: tint.withValues(alpha: opacity),
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: Colors.white.withValues(alpha: borderOpacity),
              width: 1,
            ),
          ),
          child: child,
        ),
      );
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(borderRadius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
        child: Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                tint.withValues(alpha: opacity),
                tint.withValues(alpha: opacity * 0.7),
              ],
            ),
            borderRadius: BorderRadius.circular(borderRadius),
            border: Border.all(
              color: Colors.white.withValues(alpha: borderOpacity),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.18),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: child,
        ),
      ),
    );
  }
}
