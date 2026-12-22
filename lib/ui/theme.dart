import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WaslPalette {
  final String key;
  final String label;
  final Color primary;
  final Color secondary;
  final Color glow;

  const WaslPalette({
    required this.key,
    required this.label,
    required this.primary,
    required this.secondary,
    required this.glow,
  });
}

class WaslTheme {
  static const Color bgDeep = Color(0xFF060B19);
  static const Color bgElevated = Color(0xFF0C152B);
  static const Color textPrimary = Color(0xFFF1F5F9);
  static const Color textMuted = Color(0xFF94A3B8);
  static const Color success = Color(0xFF34D399);
  static const Color warning = Color(0xFFFBBF24);
  static const Color danger = Color(0xFFFB7185);

  static const Map<String, WaslPalette> palettes = {
    'cyan': WaslPalette(
      key: 'cyan',
      label: 'سيان نيون',
      primary: Color(0xFF22D3EE),
      secondary: Color(0xFF6366F1),
      glow: Color(0xFF06B6D4),
    ),
    'indigo': WaslPalette(
      key: 'indigo',
      label: 'إنديجو ملكي',
      primary: Color(0xFF818CF8),
      secondary: Color(0xFF38BDF8),
      glow: Color(0xFF6366F1),
    ),
    'gold': WaslPalette(
      key: 'gold',
      label: 'ذهبي فخم',
      primary: Color(0xFFFBBF24),
      secondary: Color(0xFFF97316),
      glow: Color(0xFFF59E0B),
    ),
    'emerald': WaslPalette(
      key: 'emerald',
      label: 'زمردي هادئ',
      primary: Color(0xFF34D399),
      secondary: Color(0xFF22D3EE),
      glow: Color(0xFF10B981),
    ),
    'crimson': WaslPalette(
      key: 'crimson',
      label: 'قرمزي جريء',
      primary: Color(0xFFFB7185),
      secondary: Color(0xFFF43F5E),
      glow: Color(0xFFE11D48),
    ),
    'violet': WaslPalette(
      key: 'violet',
      label: 'بنفسجي سحري',
      primary: Color(0xFFA78BFA),
      secondary: Color(0xFFEC4899),
      glow: Color(0xFF8B5CF6),
    ),
  };

  static WaslPalette paletteOf(String key) => palettes[key] ?? palettes['cyan']!;

  static ThemeData buildTheme(String accentKey) {
    final p = paletteOf(accentKey);
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: bgDeep,
      colorScheme: ColorScheme.dark(
        primary: p.primary,
        secondary: p.secondary,
        surface: bgElevated,
        error: danger,
      ),
      fontFamily: 'Segoe UI',
      cardColor: bgElevated,
      dividerColor: Colors.white.withOpacity(0.08),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: Colors.white.withOpacity(0.05),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.12)),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: Colors.white.withOpacity(0.10)),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: BorderSide(color: p.primary, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: const Color(0xFF111D38),
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    );
  }
}

/// خلفية أورورا متحركة ناعمة مع دعم وضع الأداء الخفيف (Lite Mode)
class InfinityAuroraBackdrop extends StatefulWidget {
  final WaslPalette palette;
  final bool liteMode;
  final Widget child;

  const InfinityAuroraBackdrop({
    super.key,
    required this.palette,
    required this.liteMode,
    required this.child,
  });

  @override
  State<InfinityAuroraBackdrop> createState() => _InfinityAuroraBackdropState();
}

class _InfinityAuroraBackdropState extends State<InfinityAuroraBackdrop>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 16),
    );
    if (!widget.liteMode) _ctrl.repeat();
  }

  @override
  void didUpdateWidget(covariant InfinityAuroraBackdrop oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.liteMode && _ctrl.isAnimating) {
      _ctrl.stop();
    } else if (!widget.liteMode && !_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        Positioned.fill(
          child: widget.liteMode
              ? DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: [
                        WaslTheme.bgDeep,
                        Color.lerp(WaslTheme.bgDeep, widget.palette.secondary, 0.08)!,
                        WaslTheme.bgDeep,
                      ],
                    ),
                  ),
                )
              : AnimatedBuilder(
                  animation: _ctrl,
                  builder: (_, __) => CustomPaint(
                    painter: _AuroraPainter(
                      progress: _ctrl.value,
                      primary: widget.palette.primary,
                      secondary: widget.palette.secondary,
                    ),
                  ),
                ),
        ),
        widget.child,
      ],
    );
  }
}

class _AuroraPainter extends CustomPainter {
  final double progress;
  final Color primary;
  final Color secondary;

  _AuroraPainter({
    required this.progress,
    required this.primary,
    required this.secondary,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = WaslTheme.bgDeep,
    );
    final angle = progress * 2 * math.pi;
    final c1 = Offset(
      size.width * (0.22 + 0.08 * math.cos(angle)),
      size.height * (0.18 + 0.07 * math.sin(angle)),
    );
    final c2 = Offset(
      size.width * (0.80 + 0.08 * math.sin(angle)),
      size.height * (0.82 + 0.07 * math.cos(angle)),
    );
    final r1 = size.shortestSide * 0.65;
    final r2 = size.shortestSide * 0.72;

    canvas.drawCircle(
      c1,
      r1,
      Paint()
        ..shader = RadialGradient(
          colors: [primary.withOpacity(0.16), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c1, radius: r1)),
    );
    canvas.drawCircle(
      c2,
      r2,
      Paint()
        ..shader = RadialGradient(
          colors: [secondary.withOpacity(0.18), Colors.transparent],
        ).createShader(Rect.fromCircle(center: c2, radius: r2)),
    );
  }

  @override
  bool shouldRepaint(covariant _AuroraPainter oldDelegate) =>
      oldDelegate.progress != progress || oldDelegate.primary != primary;
}

/// بطاقة زجاجية متكيفة مع شدة الزجاج ووضع الأداء الخفيف
class GlassCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  final String glassIntensity;
  final bool liteMode;

  const GlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.radius = 20,
    this.borderColor,
    this.glassIntensity = 'medium',
    this.liteMode = false,
  });

  @override
  Widget build(BuildContext context) {
    final blur = liteMode
        ? 0.0
        : (glassIntensity == 'high'
            ? 18.0
            : (glassIntensity == 'low' ? 6.0 : 12.0));
    final fillOpacity = liteMode
        ? 0.90
        : (glassIntensity == 'high'
            ? 0.09
            : (glassIntensity == 'low' ? 0.05 : 0.07));

    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: liteMode
            ? WaslTheme.bgElevated.withOpacity(fillOpacity)
            : Colors.white.withOpacity(fillOpacity),
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: borderColor ?? Colors.white.withOpacity(0.11),
          width: 1,
        ),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.24),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: child,
    );

    if (blur <= 0) return ClipRRect(borderRadius: BorderRadius.circular(radius), child: inner);

    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
        child: inner,
      ),
    );
  }
}

/// زر تفاعلي بأنميشن ضغط ناعم (Spring Tactile Button)
class InfinityTapButton extends StatefulWidget {
  final IconData icon;
  final String label;
  final String? subtitle;
  final Color color;
  final VoidCallback onTap;
  final bool compact;
  final bool active;

  const InfinityTapButton({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.subtitle,
    this.compact = false,
    this.active = false,
  });

  @override
  State<InfinityTapButton> createState() => _InfinityTapButtonState();
}

class _InfinityTapButtonState extends State<InfinityTapButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _pressed = true),
      onTapUp: (_) => setState(() => _pressed = false),
      onTapCancel: () => setState(() => _pressed = false),
      onTap: () {
        HapticFeedback.lightImpact();
        widget.onTap();
      },
      child: AnimatedScale(
        scale: _pressed ? 0.95 : 1.0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOutCubic,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 11 : 14,
            vertical: widget.compact ? 9 : 12,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(15),
            gradient: LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: widget.active
                  ? [widget.color.withOpacity(0.32), widget.color.withOpacity(0.14)]
                  : [widget.color.withOpacity(0.14), Colors.white.withOpacity(0.03)],
            ),
            border: Border.all(
              color: widget.active
                  ? widget.color.withOpacity(0.75)
                  : widget.color.withOpacity(0.28),
              width: widget.active ? 1.4 : 1.0,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                padding: EdgeInsets.all(widget.compact ? 6 : 8),
                decoration: BoxDecoration(
                  color: widget.color.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(widget.icon, color: widget.color, size: widget.compact ? 17 : 20),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: WaslTheme.textPrimary,
                        fontWeight: FontWeight.w600,
                        fontSize: widget.compact ? 12.5 : 13.5,
                      ),
                    ),
                    if (widget.subtitle != null)
                      Text(
                        widget.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: WaslTheme.textMuted, fontSize: 11),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// شارة الأيقونة الرسمية للبرنامج والتطبيق
class WaslAppBadge extends StatelessWidget {
  final double size;
  final Color glowColor;

  const WaslAppBadge({super.key, this.size = 42, required this.glowColor});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.28),
        boxShadow: [
          BoxShadow(
            color: glowColor.withOpacity(0.35),
            blurRadius: 14,
            spreadRadius: 1,
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.28),
        child: Image.asset(
          'assets/app_icon.png',
          fit: BoxFit.cover,
          errorBuilder: (_, __, ___) => Container(
            color: WaslTheme.bgElevated,
            child: Icon(Icons.all_inclusive_rounded, color: glowColor, size: size * 0.6),
          ),
        ),
      ),
    );
  }
}

/// عنوان قسم أنيق ومرتب
class SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  final Widget? trailing;

  const SectionHeader({
    super.key,
    required this.icon,
    required this.title,
    required this.color,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(
            color: color.withOpacity(0.16),
            borderRadius: BorderRadius.circular(10),
          ),
          child: Icon(icon, color: color, size: 18),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(
              color: WaslTheme.textPrimary,
              fontWeight: FontWeight.bold,
              fontSize: 15,
            ),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

/// عداد دائري متدرج لفحص الجهاز (Battery / RAM / Storage / Wi-Fi)
class RadialMetricGauge extends StatelessWidget {
  final String label;
  final String valueText;
  final double progress; // 0.0 .. 1.0
  final Color color;
  final IconData icon;

  const RadialMetricGauge({
    super.key,
    required this.label,
    required this.valueText,
    required this.progress,
    required this.color,
    required this.icon,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.04),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: color.withOpacity(0.24)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 72,
            height: 72,
            child: TweenAnimationBuilder<double>(
              tween: Tween(begin: 0, end: progress.clamp(0.0, 1.0)),
              duration: const Duration(milliseconds: 650),
              curve: Curves.easeOutCubic,
              builder: (_, val, __) => CustomPaint(
                painter: _GaugePainter(value: val, color: color),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(icon, color: color, size: 16),
                      const SizedBox(height: 2),
                      Text(
                        valueText,
                        style: const TextStyle(
                          color: WaslTheme.textPrimary,
                          fontWeight: FontWeight.bold,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            label,
            style: const TextStyle(color: WaslTheme.textMuted, fontSize: 12),
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double value;
  final Color color;

  _GaugePainter({required this.value, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (size.shortestSide / 2) - 5;
    final bgPaint = Paint()
      ..color = Colors.white.withOpacity(0.08)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    final fgPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bgPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * value,
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _GaugePainter oldDelegate) =>
      oldDelegate.value != value || oldDelegate.color != color;
}
