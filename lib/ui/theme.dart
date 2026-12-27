import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../core/file_transfer_manager.dart';
import 'qr_widget.dart';

class WaslPalette {
  final String key;
  final String label;
  final Color accent;
  final Color accentSoft;

  const WaslPalette({
    required this.key,
    required this.label,
    required this.accent,
    required this.accentSoft,
  });
}

class WaslTheme {
  static const Color bg = Color(0xFF0A0F18);
  static const Color surface = Color(0xFF111827);
  static const Color surfaceAlt = Color(0xFF1A2334);
  static const Color border = Color(0xFF263248);
  static const Color textPrimary = Color(0xFFF3F6FC);
  static const Color textSecondary = Color(0xFF94A3B8);

  static const Color success = Color(0xFF22C55E);
  static const Color warning = Color(0xFFF59E0B);
  static const Color danger = Color(0xFFEF4444);

  static const List<WaslPalette> palettes = [
    WaslPalette(key: 'cyan', label: 'أزرق سماوي', accent: Color(0xFF38BDF8), accentSoft: Color(0xFF0EA5E9)),
    WaslPalette(key: 'emerald', label: 'زمردي', accent: Color(0xFF34D399), accentSoft: Color(0xFF10B981)),
    WaslPalette(key: 'indigo', label: 'نيلي', accent: Color(0xFF818CF8), accentSoft: Color(0xFF6366F1)),
    WaslPalette(key: 'gold', label: 'ذهبي', accent: Color(0xFFFBBF24), accentSoft: Color(0xFFD97706)),
    WaslPalette(key: 'crimson', label: 'قرمزي', accent: Color(0xFFFB7185), accentSoft: Color(0xFFE11D48)),
    WaslPalette(key: 'violet', label: 'بنفسجي', accent: Color(0xFFA78BFA), accentSoft: Color(0xFF7C3AED)),
  ];

  static WaslPalette paletteOf(String key) {
    for (final p in palettes) {
      if (p.key == key) return p;
    }
    return palettes.first;
  }

  static ThemeData buildTheme(String accentKey) {
    final pal = paletteOf(accentKey);
    return ThemeData(
      useMaterial3: true,
      brightness: Brightness.dark,
      scaffoldBackgroundColor: bg,
      colorScheme: ColorScheme.dark(
        primary: pal.accent,
        secondary: pal.accentSoft,
        surface: surface,
        error: danger,
      ),
      cardTheme: CardThemeData(
        color: surface,
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: border, width: 1),
        ),
      ),
      inputDecorationTheme: InputDecorationTheme(
        filled: true,
        fillColor: surfaceAlt,
        isDense: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: border),
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: const BorderSide(color: border),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: pal.accent, width: 1.4),
        ),
      ),
      filledButtonTheme: FilledButtonThemeData(
        style: FilledButton.styleFrom(
          backgroundColor: pal.accent,
          foregroundColor: const Color(0xFF071019),
          textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 13),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
        ),
      ),
      outlinedButtonTheme: OutlinedButtonThemeData(
        style: OutlinedButton.styleFrom(
          foregroundColor: textPrimary,
          side: const BorderSide(color: border),
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        ),
      ),
      snackBarTheme: SnackBarThemeData(
        backgroundColor: surfaceAlt,
        contentTextStyle: const TextStyle(color: textPrimary, fontSize: 13),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        behavior: SnackBarBehavior.floating,
      ),
    );
  }
}

class WaslCard extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool glass;
  final Color? borderColor;

  const WaslCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(14),
    this.glass = false,
    this.borderColor,
  });

  @override
  Widget build(BuildContext context) {
    final deco = BoxDecoration(
      color: glass ? WaslTheme.surface.withValues(alpha: 0.78) : WaslTheme.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: borderColor ?? WaslTheme.border, width: 1),
    );
    if (!glass) {
      return Container(padding: padding, decoration: deco, child: child);
    }
    return ClipRRect(
      borderRadius: BorderRadius.circular(14),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: Container(padding: padding, decoration: deco, child: child),
      ),
    );
  }
}

class SectionHeader extends StatelessWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final Widget? trailing;

  const SectionHeader({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Container(
          width: 32,
          height: 32,
          decoration: BoxDecoration(
            color: accent.withValues(alpha: 0.14),
            borderRadius: BorderRadius.circular(9),
          ),
          child: Icon(icon, size: 18, color: accent),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WaslTheme.textPrimary)),
              if (subtitle != null)
                Text(subtitle!, style: const TextStyle(fontSize: 11, color: WaslTheme.textSecondary)),
            ],
          ),
        ),
        if (trailing != null) trailing!,
      ],
    );
  }
}

class StatusDotPill extends StatelessWidget {
  final String label;
  final bool active;
  final Color? activeColor;
  final IconData? icon;

  const StatusDotPill({
    super.key,
    required this.label,
    required this.active,
    this.activeColor,
    this.icon,
  });

  @override
  Widget build(BuildContext context) {
    final c = active ? (activeColor ?? WaslTheme.success) : WaslTheme.textSecondary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: c.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(99),
        border: Border.all(color: c.withValues(alpha: 0.35)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 13, color: c),
            const SizedBox(width: 5),
          ] else ...[
            Container(width: 7, height: 7, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Text(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: c)),
        ],
      ),
    );
  }
}

/// مؤشر دائري للفحص الشامل (البطارية، الرام، التخزين، الحرارة)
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
    final clamped = progress.clamp(0.0, 1.0);
    return Container(
      width: 112,
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 8),
      decoration: BoxDecoration(
        color: WaslTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: WaslTheme.border),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          SizedBox(
            width: 58,
            height: 58,
            child: CustomPaint(
              painter: _GaugePainter(progress: clamped, color: color),
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(icon, size: 14, color: color),
                    const SizedBox(height: 1),
                    Text(
                      valueText,
                      style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: WaslTheme.textPrimary),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            label,
            style: const TextStyle(fontSize: 11, color: WaslTheme.textSecondary, fontWeight: FontWeight.w600),
            textAlign: TextAlign.center,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
      ),
    );
  }
}

class _GaugePainter extends CustomPainter {
  final double progress;
  final Color color;

  _GaugePainter({required this.progress, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = (math.min(size.width, size.height) / 2) - 4;
    final bgPaint = Paint()
      ..color = WaslTheme.border
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    final fgPaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5
      ..strokeCap = StrokeCap.round;
    canvas.drawCircle(center, radius, bgPaint);
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: radius),
      -math.pi / 2,
      2 * math.pi * progress,
      false,
      fgPaint,
    );
  }

  @override
  bool shouldRepaint(covariant _GaugePainter old) => old.progress != progress || old.color != color;
}

/// ريموت تلفاز أندرويد متكامل ومتجاوب (D-Pad حقيقي + وسائط + نظام)
class TvRemotePad extends StatelessWidget {
  final void Function(String key) onKey;
  final bool enabled;

  const TvRemotePad({super.key, required this.onKey, this.enabled = true});

  Widget _roundBtn(BuildContext ctx, IconData icon, String key, {String? tooltip, Color? color, double size = 46}) {
    final accent = color ?? Theme.of(ctx).colorScheme.primary;
    return Tooltip(
      message: tooltip ?? key,
      child: Material(
        color: WaslTheme.surfaceAlt,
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
              border: Border.all(color: enabled ? accent.withValues(alpha: 0.45) : WaslTheme.border),
            ),
            child: Icon(icon, size: size * 0.45, color: enabled ? accent : WaslTheme.textSecondary),
          ),
        ),
      ),
    );
  }

  Widget _pillBtn(BuildContext ctx, IconData icon, String label, String key) {
    return OutlinedButton.icon(
      onPressed: () {
        HapticFeedback.lightImpact();
        onKey(key);
      },
      icon: Icon(icon, size: 15),
      label: Text(label, style: const TextStyle(fontSize: 11.5)),
      style: OutlinedButton.styleFrom(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        visualDensity: VisualDensity.compact,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // صف النظام العلوي
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            _pillBtn(context, Icons.power_settings_new_rounded, 'إيقاظ/قفل', 'power'),
            _pillBtn(context, Icons.notifications_rounded, 'الإشعارات', 'notifications'),
            _pillBtn(context, Icons.tune_rounded, 'إعدادات سريعة', 'quick_settings'),
          ],
        ),
        const SizedBox(height: 14),
        // دائرة التنقل D-Pad
        FittedBox(
          fit: BoxFit.scaleDown,
          child: Container(
            width: 210,
            height: 210,
            decoration: BoxDecoration(
              color: WaslTheme.bg,
              shape: BoxShape.circle,
              border: Border.all(color: accent.withValues(alpha: 0.35), width: 1.5),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Positioned(top: 10, child: _roundBtn(context, Icons.keyboard_arrow_up_rounded, 'up', tooltip: 'أعلى', size: 50)),
                Positioned(bottom: 10, child: _roundBtn(context, Icons.keyboard_arrow_down_rounded, 'down', tooltip: 'أسفل', size: 50)),
                Positioned(left: 10, child: _roundBtn(context, Icons.keyboard_arrow_left_rounded, 'left', tooltip: 'يسار', size: 50)),
                Positioned(right: 10, child: _roundBtn(context, Icons.keyboard_arrow_right_rounded, 'right', tooltip: 'يمين', size: 50)),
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
                      width: 66,
                      height: 66,
                      child: Center(
                        child: Text('OK', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF071019))),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 14),
        // أزرار التنقل الأساسية
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            _pillBtn(context, Icons.arrow_back_rounded, 'رجوع', 'back'),
            _pillBtn(context, Icons.home_rounded, 'الرئيسية', 'home'),
            _pillBtn(context, Icons.apps_rounded, 'التطبيقات الأخيرة', 'recents'),
          ],
        ),
        const SizedBox(height: 10),
        // أزرار الصوت والوسائط
        Wrap(
          spacing: 8,
          runSpacing: 8,
          alignment: WrapAlignment.center,
          children: [
            _roundBtn(context, Icons.volume_down_rounded, 'vol_down', tooltip: 'خفض الصوت', size: 42),
            _roundBtn(context, Icons.volume_off_rounded, 'mute', tooltip: 'كتم', size: 42),
            _roundBtn(context, Icons.volume_up_rounded, 'vol_up', tooltip: 'رفع الصوت', size: 42),
            _roundBtn(context, Icons.fast_rewind_rounded, 'rewind', tooltip: 'ترجيع', size: 42),
            _roundBtn(context, Icons.play_arrow_rounded, 'play_pause', tooltip: 'تشغيل/إيقاف', size: 44),
            _roundBtn(context, Icons.stop_rounded, 'stop', tooltip: 'إيقاف كامل', size: 42),
            _roundBtn(context, Icons.fast_forward_rounded, 'fast_forward', tooltip: 'تقديم', size: 42),
            _roundBtn(context, Icons.skip_previous_rounded, 'prev', tooltip: 'السابق', size: 42),
            _roundBtn(context, Icons.skip_next_rounded, 'next', tooltip: 'التالي', size: 42),
          ],
        ),
      ],
    );
  }
}

/// نافذة عرض ولصق رمز QR للاتصال الفوري من أي جهاز
Future<void> showQrPairingDialog({
  required BuildContext context,
  required String title,
  required String qrUri,
  required String ip,
  required String pin,
  required Future<void> Function(String rawUri) onConnectUri,
}) async {
  final pasteCtrl = TextEditingController();
  await showDialog(
    context: context,
    builder: (ctx) => Directionality(
      textDirection: TextDirection.rtl,
      child: AlertDialog(
        backgroundColor: WaslTheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: const BorderSide(color: WaslTheme.border),
        ),
        title: Row(
          children: [
            const Icon(Icons.qr_code_2_rounded),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700))),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              WaslQrBox(data: qrUri, size: 176),
              const SizedBox(height: 10),
              Text('IP: $ip  |  PIN: $pin', style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
              const SizedBox(height: 4),
              const Text(
                'امسح الرمز بكاميرا الهاتف أو انسخ الرابط للاتصال من أي جهاز آخر',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11.5, color: WaslTheme.textSecondary),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () {
                  Clipboard.setData(ClipboardData(text: qrUri));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('تم نسخ رابط QR للاتصال السريع')),
                  );
                },
                icon: const Icon(Icons.copy_rounded, size: 16),
                label: const Text('نسخ رابط الاتصال QR'),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: pasteCtrl,
                decoration: const InputDecoration(
                  labelText: 'أو الصق رابط wasllink:// من جهاز آخر',
                  hintText: 'wasllink://connect?ip=192.168...',
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('إغلاق')),
          FilledButton.icon(
            onPressed: () async {
              final raw = pasteCtrl.text.trim();
              if (raw.isEmpty) return;
              Navigator.pop(ctx);
              await onConnectUri(raw);
            },
            icon: const Icon(Icons.link_rounded, size: 16),
            label: const Text('اتصال بالرابط'),
          ),
        ],
      ),
    ),
  );
  pasteCtrl.dispose();
}


/// حاوية أنيقة قابلة للفتح والإغلاق (Collapsible Section) لترتيب الصفحات الطويلة بسلاسة
class WaslExpandableCard extends StatefulWidget {
  final IconData icon;
  final String title;
  final String? subtitle;
  final String? badge;
  final bool initiallyExpanded;
  final bool glass;
  final Color? borderColor;
  final Widget? trailing;
  final Widget child;

  const WaslExpandableCard({
    super.key,
    required this.icon,
    required this.title,
    this.subtitle,
    this.badge,
    this.initiallyExpanded = true,
    this.glass = false,
    this.borderColor,
    this.trailing,
    required this.child,
  });

  @override
  State<WaslExpandableCard> createState() => _WaslExpandableCardState();
}

class _WaslExpandableCardState extends State<WaslExpandableCard> {
  late bool _expanded;

  @override
  void initState() {
    super.initState();
    _expanded = widget.initiallyExpanded;
  }

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return WaslCard(
      glass: widget.glass,
      borderColor: widget.borderColor,
      padding: EdgeInsets.zero,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(14),
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 32,
                    height: 32,
                    decoration: BoxDecoration(
                      color: accent.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(9),
                    ),
                    child: Icon(widget.icon, size: 18, color: accent),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.title,
                                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: WaslTheme.textPrimary),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (widget.badge != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                                decoration: BoxDecoration(
                                  color: accent.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(99),
                                ),
                                child: Text(widget.badge!, style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w700, color: accent)),
                              ),
                            ],
                          ],
                        ),
                        if (widget.subtitle != null)
                          Text(widget.subtitle!, style: const TextStyle(fontSize: 11, color: WaslTheme.textSecondary)),
                      ],
                    ),
                  ),
                  if (widget.trailing != null) ...[
                    widget.trailing!,
                    const SizedBox(width: 6),
                  ],
                  Icon(
                    _expanded ? Icons.keyboard_arrow_up_rounded : Icons.keyboard_arrow_down_rounded,
                    color: WaslTheme.textSecondary,
                  ),
                ],
              ),
            ),
          ),
          if (_expanded) ...[
            const Divider(height: 1, color: WaslTheme.border),
            Padding(
              padding: const EdgeInsets.all(14),
              child: widget.child,
            ),
          ],
        ],
      ),
    );
  }
}

/// بطاقة مهمة رفع أو تنزيل ملف مع شريط التقدم المباشر والسرعة وإمكانية الإلغاء أو الفتح
class TransferTaskTile extends StatelessWidget {
  final TransferTask task;
  final VoidCallback? onCancel;
  final VoidCallback? onOpen;

  const TransferTaskTile({
    super.key,
    required this.task,
    this.onCancel,
    this.onOpen,
  });

  @override
  Widget build(BuildContext context) {
    final isUpload = task.direction == 'upload';
    final isDone = task.status == 'completed';
    final isActive = task.status == 'active';
    final isFail = task.status == 'failed' || task.status == 'cancelled';
    final statusColor = isDone
        ? WaslTheme.success
        : (isFail ? WaslTheme.danger : Theme.of(context).colorScheme.primary);

    final pct = (task.progress * 100).round();
    final speed = isActive ? WaslFileTransferManager.formatSpeed(task.speedBps) : '';
    final statusLabel = isDone
        ? (isUpload ? 'اكتمل الرفع ✓' : 'اكتمل التنزيل ✓')
        : task.status == 'cancelled'
            ? 'ملغي'
            : task.status == 'failed'
                ? 'فشل النقل'
                : '$pct% ${speed.isNotEmpty ? "• $speed" : ""}';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: WaslTheme.surfaceAlt,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: statusColor.withValues(alpha: 0.35)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isUpload ? Icons.upload_rounded : Icons.download_rounded,
                size: 18,
                color: statusColor,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(task.fileName, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700)),
                    Text(
                      '${isUpload ? "إلى" : "من"} ${task.peerName} • ${WaslFileTransferManager.formatSize(task.transferredBytes)} / ${WaslFileTransferManager.formatSize(task.totalBytes)} • $statusLabel',
                      style: TextStyle(fontSize: 11, color: isDone ? WaslTheme.success : WaslTheme.textSecondary),
                    ),
                  ],
                ),
              ),
              if (isActive && onCancel != null)
                IconButton(
                  tooltip: 'إلغاء النقل',
                  icon: const Icon(Icons.close_rounded, size: 18, color: WaslTheme.danger),
                  onPressed: onCancel,
                ),
              if (isDone && !isUpload && task.savedPath != null && onOpen != null)
                OutlinedButton(
                  onPressed: onOpen,
                  style: OutlinedButton.styleFrom(visualDensity: VisualDensity.compact, padding: const EdgeInsets.symmetric(horizontal: 10)),
                  child: const Text('فتح', style: TextStyle(fontSize: 11.5)),
                ),
            ],
          ),
          if (isActive) ...[
            const SizedBox(height: 6),
            ClipRRect(
              borderRadius: BorderRadius.circular(99),
              child: LinearProgressIndicator(
                value: task.progress,
                minHeight: 5,
                backgroundColor: WaslTheme.bg,
                color: statusColor,
              ),
            ),
          ],
        ],
      ),
    );
  }
}


/// شعار التطبيق الجديد المولّد بالذكاء الاصطناعي بحجم خفيف وأنيق
class WaslBrandIcon extends StatelessWidget {
  final double size;
  const WaslBrandIcon({super.key, this.size = 30});

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(size * 0.24),
      child: Image.asset(
        'assets/app_icon.png',
        width: size,
        height: size,
        fit: BoxFit.cover,
        errorBuilder: (_, __, ___) => Icon(Icons.hub_rounded, size: size, color: Theme.of(context).colorScheme.primary),
      ),
    );
  }
}

/// حاوية تقليب صفحات ثلاثية الأبعاد (مثل صفحات الكتاب) — تدعم السحب باليد أو الضغط على زر واحد
class BookFlipPager extends StatelessWidget {
  final PageController controller;
  final List<Widget> pages;
  final ValueChanged<int>? onPageChanged;

  const BookFlipPager({
    super.key,
    required this.controller,
    required this.pages,
    this.onPageChanged,
  });

  @override
  Widget build(BuildContext context) {
    return PageView.builder(
      controller: controller,
      physics: const BouncingScrollPhysics(),
      itemCount: pages.length,
      onPageChanged: onPageChanged,
      itemBuilder: (context, index) {
        return AnimatedBuilder(
          animation: controller,
          builder: (context, child) {
            double page = index.toDouble();
            if (controller.position.haveDimensions && controller.page != null) {
              page = controller.page!;
            }
            final delta = (index - page).clamp(-1.0, 1.0);
            final absDelta = delta.abs();
            // دوران ثلاثي الأبعاد كصفحة كتاب مع تلاشي ناعم وتقليص طفيف في العمق
            final matrix = Matrix4.identity()
              ..setEntry(3, 2, 0.0014)
              ..rotateY(delta * 0.62)
              ..scale(1.0 - (absDelta * 0.06), 1.0 - (absDelta * 0.04));

            return Opacity(
              opacity: (1.0 - (absDelta * 0.45)).clamp(0.35, 1.0),
              child: Transform(
                alignment: delta >= 0 ? Alignment.centerLeft : Alignment.centerRight,
                transform: matrix,
                child: child,
              ),
            );
          },
          child: pages[index],
        );
      },
    );
  }
}

/// بطاقة مسرح الجهاز المرئية (تُبرز الجهاز المستهدف ونظام تشغيله وحالته بتصميم رحب)
class DeviceStageCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String osLabel;
  final String status;
  final bool connected;
  final bool selected;
  final VoidCallback onTap;

  const DeviceStageCard({
    super.key,
    required this.icon,
    required this.title,
    required this.osLabel,
    required this.status,
    required this.connected,
    required this.selected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    final stateColor = connected ? WaslTheme.success : WaslTheme.textSecondary;
    return Material(
      color: selected ? accent.withValues(alpha: 0.14) : WaslTheme.surface,
      borderRadius: BorderRadius.circular(18),
      child: InkWell(
        borderRadius: BorderRadius.circular(18),
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 220),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: selected ? accent : WaslTheme.border,
              width: selected ? 1.8 : 1,
            ),
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: (connected ? WaslTheme.success : accent).withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(13),
                ),
                child: Icon(icon, size: 24, color: connected ? WaslTheme.success : accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800), maxLines: 1, overflow: TextOverflow.ellipsis),
                    const SizedBox(height: 2),
                    Row(
                      children: [
                        Container(width: 7, height: 7, decoration: BoxDecoration(color: stateColor, shape: BoxShape.circle)),
                        const SizedBox(width: 5),
                        Flexible(
                          child: Text(
                            '$osLabel • $status',
                            style: TextStyle(fontSize: 11.5, color: stateColor, fontWeight: FontWeight.w600),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (selected) Icon(Icons.auto_stories_rounded, size: 18, color: accent),
            ],
          ),
        ),
      ),
    );
  }
}

/// شريط مؤشر صفحات الكتاب مع زر تقليب بضغطة واحدة
class BookFlipBar extends StatelessWidget {
  final int currentPage;
  final List<String> labels;
  final VoidCallback onFlipNext;
  final ValueChanged<int> onJumpTo;

  const BookFlipBar({
    super.key,
    required this.currentPage,
    required this.labels,
    required this.onFlipNext,
    required this.onJumpTo,
  });

  @override
  Widget build(BuildContext context) {
    final accent = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: WaslTheme.surface,
        border: Border(top: BorderSide(color: WaslTheme.border)),
      ),
      child: Row(
        children: [
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: List.generate(labels.length, (i) {
                  final active = i == currentPage;
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: ChoiceChip(
                      label: Text(labels[i], style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                      selected: active,
                      onSelected: (_) => onJumpTo(i),
                    ),
                  );
                }),
              ),
            ),
          ),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: onFlipNext,
            style: FilledButton.styleFrom(
              backgroundColor: accent,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
            ),
            icon: const Icon(Icons.menu_book_rounded, size: 16),
            label: const Text('اقلب', style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }
}
