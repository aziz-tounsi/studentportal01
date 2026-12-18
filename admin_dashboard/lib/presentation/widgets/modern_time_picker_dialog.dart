import 'dart:math' as math;
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Displays a modern blurred-backdrop 24-hour clock picker matching the
/// Admin Dashboard design system (borderless rounded hour/minute pills, crisp
/// white text on `#6D4CF6` selection circles, compact afternoon ring indicator,
/// and zero center dot artifacts).
Future<TimeOfDay?> showModernTimePicker({
  required BuildContext context,
  required TimeOfDay initialTime,
  String title = 'Sélectionner une heure',
}) {
  return showGeneralDialog<TimeOfDay>(
    context: context,
    useRootNavigator: true,
    barrierDismissible: true,
    barrierLabel: title,
    barrierColor: Colors.black.withValues(alpha: 0.35),
    transitionDuration: const Duration(milliseconds: 220),
    pageBuilder: (dialogCtx, animation, secondaryAnimation) {
      return BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
        child: Center(
          child: Material(
            type: MaterialType.transparency,
            child: ModernTimePickerDialog(
              initialTime: initialTime,
              title: title,
            ),
          ),
        ),
      );
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.96, end: 1.0).animate(curved),
          child: child,
        ),
      );
    },
  );
}

class ModernTimePickerDialog extends StatefulWidget {
  final TimeOfDay initialTime;
  final String title;

  const ModernTimePickerDialog({
    super.key,
    required this.initialTime,
    this.title = 'Sélectionner une heure',
  });

  @override
  State<ModernTimePickerDialog> createState() => _ModernTimePickerDialogState();
}

enum _TimeSelectionMode { hour, minute }

class _ModernTimePickerDialogState extends State<ModernTimePickerDialog> {
  static const Color _purple = Color(0xFF6D4CF6);

  late int _hour;
  late int _minute;
  _TimeSelectionMode _mode = _TimeSelectionMode.hour;
  bool _keyboardInputMode = false;
  late TextEditingController _hourController;
  late TextEditingController _minuteController;

  @override
  void initState() {
    super.initState();
    _hour = widget.initialTime.hour;
    _minute = widget.initialTime.minute;
    _hourController = TextEditingController(text: _hour.toString().padLeft(2, '0'));
    _minuteController = TextEditingController(text: _minute.toString().padLeft(2, '0'));
  }

  @override
  void dispose() {
    _hourController.dispose();
    _minuteController.dispose();
    super.dispose();
  }

  void _syncControllers() {
    _hourController.text = _hour.toString().padLeft(2, '0');
    _minuteController.text = _minute.toString().padLeft(2, '0');
  }

  void _updateFromDialOffset(Offset localPos, Size size, {bool autoAdvance = false}) {
    final center = Offset(size.width / 2, size.height / 2);
    final delta = localPos - center;
    final distance = delta.distance;

    // Angle starting at 12 o'clock (-pi/2) going clockwise [0, 2*pi)
    double angle = math.atan2(delta.dy, delta.dx) + math.pi / 2;
    if (angle < 0) angle += 2 * math.pi;

    setState(() {
      if (_mode == _TimeSelectionMode.hour) {
        final sector = ((angle / (2 * math.pi)) * 12).round() % 12;
        // Inner ring holds afternoon hours (12..23); outer ring holds 00..11
        final isInnerRing = distance < size.width * 0.315;
        if (isInnerRing) {
          _hour = sector == 0 ? 12 : sector + 12;
        } else {
          _hour = sector;
        }
      } else {
        _minute = ((angle / (2 * math.pi)) * 60).round() % 60;
      }
      _syncControllers();
      if (autoAdvance && _mode == _TimeSelectionMode.hour) {
        _mode = _TimeSelectionMode.minute;
      }
    });
  }

  void _confirmSelection() {
    if (_keyboardInputMode) {
      final h = int.tryParse(_hourController.text.trim());
      final m = int.tryParse(_minuteController.text.trim());
      final safeHour = (h != null && h >= 0 && h <= 23) ? h : _hour;
      final safeMinute = (m != null && m >= 0 && m <= 59) ? m : _minute;
      Navigator.of(context).pop(TimeOfDay(hour: safeHour, minute: safeMinute));
      return;
    }
    Navigator.of(context).pop(TimeOfDay(hour: _hour, minute: _minute));
  }

  @override
  Widget build(BuildContext context) {
    final isWide = MediaQuery.of(context).size.width >= 560;

    return Container(
      width: isWide ? 548 : 340,
      padding: const EdgeInsets.fromLTRB(26, 22, 26, 20),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(26),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 40,
            offset: const Offset(0, 18),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            widget.title,
            style: const TextStyle(
              fontSize: 14,
              fontWeight: FontWeight.w600,
              color: Color(0xFF64748B),
            ),
          ),
          const SizedBox(height: 18),
          if (_keyboardInputMode)
            _buildKeyboardInputs()
          else
            isWide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      _buildTimeDisplayBoxes(),
                      const SizedBox(width: 28),
                      Expanded(child: Center(child: _buildClockDial())),
                    ],
                  )
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      _buildTimeDisplayBoxes(),
                      const SizedBox(height: 20),
                      _buildClockDial(),
                    ],
                  ),
          const SizedBox(height: 18),
          Row(
            children: [
              IconButton(
                tooltip: _keyboardInputMode ? 'Afficher l\'horloge' : 'Saisie manuelle',
                onPressed: () {
                  setState(() {
                    if (_keyboardInputMode) {
                      final h = int.tryParse(_hourController.text.trim());
                      final m = int.tryParse(_minuteController.text.trim());
                      if (h != null && h >= 0 && h <= 23) _hour = h;
                      if (m != null && m >= 0 && m <= 59) _minute = m;
                    } else {
                      _syncControllers();
                    }
                    _keyboardInputMode = !_keyboardInputMode;
                  });
                },
                icon: Icon(
                  _keyboardInputMode ? Icons.access_time_rounded : Icons.keyboard_outlined,
                  color: _purple,
                  size: 22,
                ),
              ),
              const Spacer(),
              TextButton(
                onPressed: () => Navigator.of(context).pop(null),
                style: TextButton.styleFrom(
                  foregroundColor: const Color(0xFF64748B),
                  padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'Annuler',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
                ),
              ),
              const SizedBox(width: 8),
              ElevatedButton(
                onPressed: _confirmSelection,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _purple,
                  foregroundColor: Colors.white,
                  elevation: 0,
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
                child: const Text(
                  'OK',
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildTimeDisplayBoxes() {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _TimeUnitBox(
          value: _hour.toString().padLeft(2, '0'),
          isSelected: _mode == _TimeSelectionMode.hour,
          accentColor: _purple,
          onTap: () => setState(() => _mode = _TimeSelectionMode.hour),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 8),
          child: Text(
            ':',
            style: TextStyle(
              fontSize: 36,
              fontWeight: FontWeight.w700,
              color: _purple,
            ),
          ),
        ),
        _TimeUnitBox(
          value: _minute.toString().padLeft(2, '0'),
          isSelected: _mode == _TimeSelectionMode.minute,
          accentColor: _purple,
          onTap: () => setState(() => _mode = _TimeSelectionMode.minute),
        ),
      ],
    );
  }

  Widget _buildKeyboardInputs() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        _buildManualBox(
          controller: _hourController,
          label: 'Heure',
          onChanged: (v) {
            final parsed = int.tryParse(v);
            if (parsed != null && parsed >= 0 && parsed <= 23) {
              _hour = parsed;
            }
          },
        ),
        const Padding(
          padding: EdgeInsets.only(left: 10, right: 10, bottom: 20),
          child: Text(
            ':',
            style: TextStyle(fontSize: 36, fontWeight: FontWeight.w700, color: _purple),
          ),
        ),
        _buildManualBox(
          controller: _minuteController,
          label: 'Minute',
          onChanged: (v) {
            final parsed = int.tryParse(v);
            if (parsed != null && parsed >= 0 && parsed <= 59) {
              _minute = parsed;
            }
          },
        ),
      ],
    );
  }

  Widget _buildManualBox({
    required TextEditingController controller,
    required String label,
    required ValueChanged<String> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 100,
          height: 76,
          decoration: BoxDecoration(
            color: _purple,
            borderRadius: BorderRadius.circular(22),
          ),
          alignment: Alignment.center,
          child: TextField(
            controller: controller,
            textAlign: TextAlign.center,
            keyboardType: TextInputType.number,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(2),
            ],
            onChanged: onChanged,
            style: const TextStyle(
              fontSize: 40,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
            cursorColor: Colors.white,
            decoration: const InputDecoration(
              border: InputBorder.none,
              contentPadding: EdgeInsets.zero,
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          label,
          style: const TextStyle(fontSize: 12, color: Color(0xFF64748B), fontWeight: FontWeight.w600),
        ),
      ],
    );
  }

  Widget _buildClockDial() {
    const dialSize = Size(256, 256);
    return SizedBox(
      width: dialSize.width,
      height: dialSize.height,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (d) => _updateFromDialOffset(d.localPosition, dialSize),
        onTapUp: (d) => _updateFromDialOffset(d.localPosition, dialSize, autoAdvance: true),
        onPanStart: (d) => _updateFromDialOffset(d.localPosition, dialSize),
        onPanUpdate: (d) => _updateFromDialOffset(d.localPosition, dialSize),
        onPanEnd: (_) {
          if (_mode == _TimeSelectionMode.hour) {
            setState(() => _mode = _TimeSelectionMode.minute);
          }
        },
        child: CustomPaint(
          size: dialSize,
          painter: _ModernClockDialPainter(
            mode: _mode,
            hour: _hour,
            minute: _minute,
            accentColor: _purple,
          ),
        ),
      ),
    );
  }
}

class _TimeUnitBox extends StatelessWidget {
  final String value;
  final bool isSelected;
  final Color accentColor;
  final VoidCallback onTap;

  const _TimeUnitBox({
    required this.value,
    required this.isSelected,
    required this.accentColor,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOutCubic,
        width: 96,
        height: 76,
        decoration: BoxDecoration(
          color: isSelected ? accentColor : const Color(0xFFF3F4F6),
          borderRadius: BorderRadius.circular(22),
        ),
        alignment: Alignment.center,
        child: Text(
          value,
          style: TextStyle(
            fontSize: 42,
            fontWeight: FontWeight.w700,
            color: isSelected ? Colors.white : const Color(0xFF1E293B),
          ),
        ),
      ),
    );
  }
}

class _ModernClockDialPainter extends CustomPainter {
  final _TimeSelectionMode mode;
  final int hour;
  final int minute;
  final Color accentColor;

  const _ModernClockDialPainter({
    required this.mode,
    required this.hour,
    required this.minute,
    required this.accentColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final faceRadius = size.width / 2;

    // Soft light surface disc
    canvas.drawCircle(
      center,
      faceRadius,
      Paint()..color = const Color(0xFFF8F7FC),
    );

    final outerRadius = faceRadius - 24;
    final innerRadius = faceRadius - 62;

    final bool isInnerAfternoon = mode == _TimeSelectionMode.hour && hour >= 12;
    final double selectedDistance = isInnerAfternoon ? innerRadius : outerRadius;
    final double selectorRadius = isInnerAfternoon ? 15.0 : 18.5;

    final double selectedAngle = mode == _TimeSelectionMode.hour
        ? (((hour % 12) / 12.0) * 2 * math.pi - math.pi / 2)
        : ((minute / 60.0) * 2 * math.pi - math.pi / 2);

    final selectedCenter = Offset(
      center.dx + selectedDistance * math.cos(selectedAngle),
      center.dy + selectedDistance * math.sin(selectedAngle),
    );

    // Subtle hand connecting center dot to selector edge
    final lineEndDistance = math.max(0.0, selectedDistance - selectorRadius);
    final lineEnd = Offset(
      center.dx + lineEndDistance * math.cos(selectedAngle),
      center.dy + lineEndDistance * math.sin(selectedAngle),
    );

    canvas.drawLine(
      center,
      lineEnd,
      Paint()
        ..color = accentColor
        ..strokeWidth = 2.0
        ..strokeCap = StrokeCap.round,
    );

    // Small center pivot dot
    canvas.drawCircle(center, 3.5, Paint()..color = accentColor);

    // Filled purple selection circle (no inner black dot!)
    canvas.drawCircle(
      selectedCenter,
      selectorRadius,
      Paint()..color = accentColor,
    );

    if (mode == _TimeSelectionMode.hour) {
      // Outer ring: 00, 1..11
      for (var i = 0; i < 12; i++) {
        final angle = (i / 12.0) * 2 * math.pi - math.pi / 2;
        final pos = Offset(
          center.dx + outerRadius * math.cos(angle),
          center.dy + outerRadius * math.sin(angle),
        );
        final label = i == 0 ? '00' : '$i';
        final isSelected = hour == i;
        _paintLabel(
          canvas,
          pos,
          label,
          color: isSelected ? Colors.white : const Color(0xFF1E293B),
          fontSize: 15,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        );
      }

      // Inner ring: 12, 13..23
      for (var i = 0; i < 12; i++) {
        final hVal = i == 0 ? 12 : i + 12;
        final angle = (i / 12.0) * 2 * math.pi - math.pi / 2;
        final pos = Offset(
          center.dx + innerRadius * math.cos(angle),
          center.dy + innerRadius * math.sin(angle),
        );
        final isSelected = hour == hVal;
        _paintLabel(
          canvas,
          pos,
          '$hVal',
          color: isSelected ? Colors.white : const Color(0xFF475569),
          fontSize: 13.5,
          fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
        );
      }
    } else {
      // Minutes: 00, 05, 10 .. 55
      for (var i = 0; i < 12; i++) {
        final minVal = i * 5;
        final angle = (minVal / 60.0) * 2 * math.pi - math.pi / 2;
        final pos = Offset(
          center.dx + outerRadius * math.cos(angle),
          center.dy + outerRadius * math.sin(angle),
        );
        final isExactMatch = minute == minVal;
        final angularDiff = _angularDistance(angle, selectedAngle);
        // Avoid colliding a nearby dark 5-min label with a non-5x selected circle
        if (!isExactMatch && angularDiff < 0.22) {
          continue;
        }
        _paintLabel(
          canvas,
          pos,
          minVal.toString().padLeft(2, '0'),
          color: isExactMatch ? Colors.white : const Color(0xFF1E293B),
          fontSize: 14.5,
          fontWeight: isExactMatch ? FontWeight.w700 : FontWeight.w500,
        );
      }

      // If selected minute is not a multiple of 5, paint exact white value inside purple circle
      if (minute % 5 != 0) {
        _paintLabel(
          canvas,
          selectedCenter,
          minute.toString().padLeft(2, '0'),
          color: Colors.white,
          fontSize: 14.5,
          fontWeight: FontWeight.w700,
        );
      }
    }
  }

  double _angularDistance(double a, double b) {
    final diff = (a - b).abs() % (2 * math.pi);
    return diff > math.pi ? 2 * math.pi - diff : diff;
  }

  void _paintLabel(
    Canvas canvas,
    Offset center,
    String text, {
    required Color color,
    required double fontSize,
    required FontWeight fontWeight,
  }) {
    final tp = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: fontWeight,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
  }

  @override
  bool shouldRepaint(covariant _ModernClockDialPainter oldDelegate) {
    return oldDelegate.mode != mode ||
        oldDelegate.hour != hour ||
        oldDelegate.minute != minute ||
        oldDelegate.accentColor != accentColor;
  }
}
