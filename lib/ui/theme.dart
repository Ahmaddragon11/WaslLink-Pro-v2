import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

class WaslPalette {
  final String key;
  final String label;
  final Color primary;
  final Color secondary;

  const WaslPalette({
    required this.key,
    required this.label,
    required this.primary,
    required this.secondary,
  });
}

class WaslTheme {
  static const Color bg = Color(0xFF090D16);
  static const Color card = Color(0xFF111827);
  static const Color cardSoft = Color(0xFF162033);
  static const Color border = Color(0xFF233046);
  static const Color text = Color(0xFFF1F5F9);
  static const Color muted = Color(0xFF94A3B8);
  static const Color ok = Color(0xFF22C55E);
  static const Color warn = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);

  static const Map<String, WaslPalette> palettes = {
    'cyan': WaslPalette(key: 'cyan', label: 'أزرق سماوي', primary: Color(0xFF0EA5E9), secondary: Color(0xFF6366F1)),
    'emerald': WaslPalette(key: 'emerald', label: 'أخضر هادئ', primary: Color(0xFF10B981), secondary: Color(0xFF06B6D4)),
    'indigo': WaslPalette(key: 'indigo', label: 'بنفسجي ليلي', primary: Color(0xFF818CF8), secondary: Color(0xFF38BDF8)),
    'gold': WaslPalette(key: 'gold', label: 'ذهبي دافئ', primary: Color(0xFFF59E0B), secondary: Color(0xFFF97316)),
  };

  static WaslPalette paletteOf(String key) => palettes[key] ?? palettes['cyan']!;

  static ThemeData buildTheme(String accentKey) {
    final p = paletteOf(accentKey);
    return ThemeData(
      brightness: Brightness.dark,
      useMaterial3: true,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.dark(
        primary: p.primary,
        secondary: p.secondary,
        surface: card,
        error: danger,
      ),
      fontFamily: 'Segoe UI',
      dividerColor: border,
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: cardSoft,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: p.primary, width: 1.4),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: cardSoft,
        contentTextStyle: const TextStyle(color: text, fontSize: 13),
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: const BorderSide(color: border),
        ),
      ),
    );
  }
}

/// بطاقة نظيفة وموفرة للموارد (زجاج اختياري فقط عند التفعيل من الإعدادات)
class CleanCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final Color? borderColor;
  final bool glass;

  const CleanCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.radius = 16,
    this.borderColor,
    this.glass = false,
  });

  @override
  Widget build(BuildContext context) {
    final box = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: glass ? WaslTheme.card.withOpacity(0.72) : WaslTheme.card,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(color: borderColor ?? WaslTheme.border, width: 1),
      ),
      child: child,
    );
    if (!glass) return box;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      child: BackdropFilter(filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10), child: box),
    );
  }
}

class CleanSectionTitle extends StatelessWidget {
  final IconData icon;
  final String title;
  final Color color;
  final Widget? trailing;

  const CleanSectionTitle({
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
        Icon(icon, color: color, size: 19),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            title,
            style: const TextStyle(color: WaslTheme.text, fontWeight: FontWeight.w700, fontSize: 14.5),
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class ActionTileBtn extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback onTap;
  final bool active;

  const ActionTileBtn({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.active = false,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: active ? color.withOpacity(0.22) : WaslTheme.cardSoft,
      borderRadius: BorderRadius.circular(12),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: active ? color.withOpacity(0.7) : WaslTheme.border,
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(icon, color: active ? color : color.withOpacity(0.9), size: 18),
              const SizedBox(width: 7),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(color: WaslTheme.text, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class StatusDot extends StatelessWidget {
  final bool active;
  final String label;

  const StatusDot({super.key, required this.active, required this.label});

  @override
  Widget build(BuildContext context) {
    final c = active ? WaslTheme.ok : WaslTheme.muted;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
      decoration: BoxDecoration(
        color: c.withOpacity(0.14),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: c.withOpacity(0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(width: 7, height: 7, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
          const SizedBox(width: 6),
          Text(label, style: TextStyle(color: c, fontSize: 11.5, fontWeight: FontWeight.w600)),
        ],
      ),
    );
  }
}

class AppLogoBadge extends StatelessWidget {
  final double size;
  const AppLogoBadge({super.key, this.size = 38});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.26),
      child: Image.asset(
        'assets/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Container(
          width: size,
          height: size,
          color: WaslTheme.cardSoft,
          child: const Icon(Icons.devices_rounded, color: Color(0xFF0EA5E9)),
        ),
      ),
    );
  }
}

/// جهاز تحكم حقيقي أنيق للتلفاز (D-Pad دائري + صوت/قنوات + وسائط + تطبيقات)
class TvRemotePad extends StatelessWidget {
  final Color accent;
  final ValueChanged<String> onKey;

  const TvRemotePad({super.key, required this.accent, required this.onKey});

  Widget _roundBtn(IconData icon, String key, {double size = 48, Color? bg, Color? fg}) {
    return Material(
      color: bg ?? WaslTheme.cardSoft,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: () {
          HapticFeedback.lightImpact();
          onKey(key);
        },
        child: Container(
          width: size,
          height: size,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: WaslTheme.border),
          ),
          child: Icon(icon, color: fg ?? WaslTheme.text, size: size * 0.48),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // صف الطاقة والقائمة والإيقاظ
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _roundBtn(Icons.power_settings_new_rounded, 'power_sleep', bg: WaslTheme.danger.withOpacity(0.18), fg: WaslTheme.danger),
            _roundBtn(Icons.wb_sunny_rounded, 'wake', bg: WaslTheme.warn.withOpacity(0.18), fg: WaslTheme.warn),
            _roundBtn(Icons.volume_off_rounded, 'vol_mute'),
            _roundBtn(Icons.settings_rounded, 'menu'),
          ],
        ),
        const SizedBox(height: 18),
        // عجلة D-Pad الدائرية (متكيفة مع جميع مقاسات الشاشات بدون overflow)
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
            // رافعة الصوت
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: BoxDecoration(
                color: WaslTheme.cardSoft,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: WaslTheme.border),
              ),
              child: Column(
                children: [
                  IconButton(icon: const Icon(Icons.add_rounded), onPressed: () => onKey('vol_up')),
                  const Text('صوت', style: TextStyle(fontSize: 10.5, color: WaslTheme.muted)),
                  IconButton(icon: const Icon(Icons.remove_rounded), onPressed: () => onKey('vol_down')),
                ],
              ),
            ),
            const SizedBox(width: 18),
            // الدائرة الرئيسية
            Container(
              width: 192,
              height: 192,
              decoration: BoxDecoration(
                color: WaslTheme.cardSoft,
                shape: BoxShape.circle,
                border: Border.all(color: accent.withOpacity(0.38), width: 1.5),
              ),
              child: Stack(
                alignment: Alignment.center,
                children: [
                  Positioned(top: 6, child: IconButton(icon: const Icon(Icons.keyboard_arrow_up_rounded, size: 32), onPressed: () => onKey('up'))),
                  Positioned(bottom: 6, child: IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded, size: 32), onPressed: () => onKey('down'))),
                  Positioned(right: 6, child: IconButton(icon: const Icon(Icons.keyboard_arrow_right_rounded, size: 32), onPressed: () => onKey('right'))),
                  Positioned(left: 6, child: IconButton(icon: const Icon(Icons.keyboard_arrow_left_rounded, size: 32), onPressed: () => onKey('left'))),
                  Material(
                    color: accent,
                    shape: const CircleBorder(),
                    child: InkWell(
                      customBorder: const CircleBorder(),
                      onTap: () {
                        HapticFeedback.mediumImpact();
                        onKey('ok');
                      },
                      child: const SizedBox(
                        width: 72,
                        height: 72,
                        child: Center(
                          child: Text('OK', style: TextStyle(color: Colors.white, fontWeight: FontWeight.bold, fontSize: 16)),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 18),
            // رافعة القنوات / التالي والسابق
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8, horizontal: 6),
              decoration: BoxDecoration(
                color: WaslTheme.cardSoft,
                borderRadius: BorderRadius.circular(28),
                border: Border.all(color: WaslTheme.border),
              ),
              child: Column(
                children: [
                  IconButton(icon: const Icon(Icons.keyboard_arrow_up_rounded), onPressed: () => onKey('ch_up')),
                  const Text('قناة', style: TextStyle(fontSize: 10.5, color: WaslTheme.muted)),
                  IconButton(icon: const Icon(Icons.keyboard_arrow_down_rounded), onPressed: () => onKey('ch_down')),
                ],
              ),
            ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        // صف الرجوع والرئيسية والتطبيقات
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceEvenly,
          children: [
            _roundBtn(Icons.arrow_back_rounded, 'back'),
            _roundBtn(Icons.home_rounded, 'home', bg: accent.withOpacity(0.18), fg: accent),
            _roundBtn(Icons.apps_rounded, 'recents'),
          ],
        ),
        const SizedBox(height: 12),
        // صف الوسائط
        Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            IconButton.filledTonal(icon: const Icon(Icons.skip_previous_rounded), onPressed: () => onKey('prev')),
            const SizedBox(width: 12),
            IconButton.filled(icon: const Icon(Icons.play_arrow_rounded), onPressed: () => onKey('play_pause')),
            const SizedBox(width: 12),
            IconButton.filledTonal(icon: const Icon(Icons.skip_next_rounded), onPressed: () => onKey('next')),
          ],
        ),
        const SizedBox(height: 14),
        // تطبيقات التلفاز السريعة (متكيفة مع الشاشات الصغيرة والكبيرة)
        Wrap(
          alignment: WrapAlignment.center,
          spacing: 8,
          runSpacing: 8,
          children: [
            ActionTileBtn(icon: Icons.smart_display_rounded, label: 'يوتيوب', color: const Color(0xFFEF4444), onTap: () => onKey('youtube')),
            ActionTileBtn(icon: Icons.movie_rounded, label: 'نتفلكس', color: const Color(0xFFE11D48), onTap: () => onKey('netflix')),
            ActionTileBtn(icon: Icons.public_rounded, label: 'متصفح', color: const Color(0xFF38BDF8), onTap: () => onKey('browser')),
          ],
        ),
      ],
    );
  }
}
