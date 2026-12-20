import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:kroma_tv/core/theme/app_theme.dart';
import 'package:kroma_tv/features/mobile/mobile_theme.dart';
import 'package:material_ui/material_ui.dart';

double _relativeLuminance(Color c) {
  double channel(double v) {
    return v <= 0.03928
        ? v / 12.92
        : math.pow((v + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(c.r) +
      0.7152 * channel(c.g) +
      0.0722 * channel(c.b);
}

double _contrastRatio(Color fg, Color bg) {
  final l1 = _relativeLuminance(fg);
  final l2 = _relativeLuminance(bg);
  final hi = math.max(l1, l2);
  final lo = math.min(l1, l2);
  return (hi + 0.05) / (lo + 0.05);
}

void main() {
  group('Design System — WCAG AA Contrast', () {
    test('AppColors inks pass WCAG AA (>= 4.5:1) on canvas and surface', () {
      for (final bg in [AppColors.canvas, AppColors.surface]) {
        expect(_contrastRatio(AppColors.ink, bg), greaterThanOrEqualTo(4.5));
        expect(
          _contrastRatio(AppColors.inkSecondary, bg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(AppColors.inkMuted, bg),
          greaterThanOrEqualTo(4.5),
        );
      }
      expect(
        _contrastRatio(AppColors.inkMuted, AppColors.surfaceElevated),
        greaterThanOrEqualTo(4.5),
      );
    });

    test('MobileColors inks pass WCAG AA (>= 4.5:1) on OLED canvas and surface',
        () {
      for (final bg in [MobileColors.canvas, MobileColors.surface]) {
        expect(_contrastRatio(MobileColors.ink, bg), greaterThanOrEqualTo(4.5));
        expect(
          _contrastRatio(MobileColors.inkSecondary, bg),
          greaterThanOrEqualTo(4.5),
        );
        expect(
          _contrastRatio(MobileColors.inkMuted, bg),
          greaterThanOrEqualTo(4.5),
        );
      }
    });
  });

  group('Design System — Reduced Motion', () {
    testWidgets('AppMotion.duration returns Duration.zero when animations disabled',
        (tester) async {
      late Duration resolvedNormal;
      late Duration resolvedReduced;

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) {
              resolvedNormal = AppMotion.duration(
                context,
                const Duration(milliseconds: 180),
              );
              return MediaQuery(
                data: MediaQuery.of(context).copyWith(disableAnimations: true),
                child: Builder(
                  builder: (reducedCtx) {
                    resolvedReduced = AppMotion.duration(
                      reducedCtx,
                      const Duration(milliseconds: 180),
                    );
                    return const SizedBox.shrink();
                  },
                ),
              );
            },
          ),
        ),
      );

      expect(resolvedNormal, const Duration(milliseconds: 180));
      expect(resolvedReduced, Duration.zero);
    });
  });
}
