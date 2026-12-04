import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import '../../core/glass.dart';

/// 内建应用：计算器（纯前端，无状态持久化）。
Future<void> showCalculator(BuildContext context) {
  return showGlassDialog<void>(
    context: context,
    maxWidth: 360,
    builder: (BuildContext context) => const CalculatorApp(),
  );
}

class CalculatorApp extends StatefulWidget {
  const CalculatorApp({super.key});

  @override
  State<CalculatorApp> createState() => _CalculatorAppState();
}

class _CalculatorAppState extends State<CalculatorApp> {
  String _display = '0';
  double? _acc;
  String? _op;
  bool _fresh = true;

  String get _pretty {
    if (_display.contains('.') && !_display.endsWith('.')) {
      return _display
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
    }
    return _display;
  }

  void _digit(String d) {
    setState(() {
      if (_fresh) {
        _display = d == '.' ? '0.' : d;
        _fresh = false;
      } else {
        if (d == '.' && _display.contains('.')) return;
        if (_display == '0' && d != '.') {
          _display = d;
        } else {
          if (_display.replaceAll(RegExp(r'[^0-9]'), '').length >= 12) return;
          _display += d;
        }
      }
    });
  }

  double _apply(double a, double b, String op) {
    switch (op) {
      case '+':
        return a + b;
      case '−':
        return a - b;
      case '×':
        return a * b;
      case '÷':
        return b == 0 ? double.nan : a / b;
    }
    return b;
  }

  String _fmt(double v) {
    if (v.isNaN || v.isInfinite) return '错误';
    if (v == v.roundToDouble() && v.abs() < 1e15) {
      return v.toInt().toString();
    }
    return v
        .toStringAsFixed(8)
        .replaceFirst(RegExp(r'0+$'), '')
        .replaceFirst(RegExp(r'\.$'), '');
  }

  void _operator(String op) {
    setState(() {
      final double v = double.tryParse(_display) ?? 0;
      if (_op != null && !_fresh) {
        _acc = _apply(_acc ?? 0, v, _op!);
        _display = _fmt(_acc!);
      } else {
        _acc = v;
      }
      _op = op;
      _fresh = true;
    });
  }

  void _equals() {
    setState(() {
      if (_op == null) return;
      final double v = double.tryParse(_display) ?? 0;
      _acc = _apply(_acc ?? 0, v, _op!);
      _display = _fmt(_acc!);
      _op = null;
      _fresh = true;
    });
  }

  void _clear() {
    setState(() {
      _display = '0';
      _acc = null;
      _op = null;
      _fresh = true;
    });
  }

  void _backspace() {
    setState(() {
      if (_fresh) {
        _display = '0';
        return;
      }
      _display = _display.length <= 1
          ? '0'
          : _display.substring(0, _display.length - 1);
      if (_display == '-' || _display.isEmpty) _display = '0';
    });
  }

  void _negate() {
    setState(() {
      if (_display == '0') return;
      _display = _display.startsWith('-')
          ? _display.substring(1)
          : '-$_display';
    });
  }

  void _percent() {
    setState(() {
      final double v = (double.tryParse(_display) ?? 0) / 100;
      _display = _fmt(v);
      _fresh = true;
    });
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final String? ch = event.character;
    if (ch != null) {
      if ('0123456789'.contains(ch)) {
        _digit(ch);
        return KeyEventResult.handled;
      }
      if (ch == '.' || ch == ',') {
        _digit('.');
        return KeyEventResult.handled;
      }
      if (ch == '+') {
        _operator('+');
        return KeyEventResult.handled;
      }
      if (ch == '-') {
        _operator('−');
        return KeyEventResult.handled;
      }
      if (ch == '*') {
        _operator('×');
        return KeyEventResult.handled;
      }
      if (ch == '/') {
        _operator('÷');
        return KeyEventResult.handled;
      }
      if (ch == '=') {
        _equals();
        return KeyEventResult.handled;
      }
      if (ch == '%') {
        _percent();
        return KeyEventResult.handled;
      }
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      _equals();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.escape) {
      _clear();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: _onKey,
      child: GlassPanel(
        radius: 34,
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Row(
              children: <Widget>[
                Icon(
                  Icons.calculate_rounded,
                  size: 15,
                  color: AppColors.inkFaint,
                ),
                const SizedBox(width: 6),
                Text(
                  '计算器',
                  style: TextStyle(
                    color: AppColors.inkFaint,
                    fontSize: 12,
                    letterSpacing: 0.4,
                  ),
                ),
                const Spacer(),
                GlassIconButton(
                  icon: Icons.close_rounded,
                  size: 28,
                  iconSize: 14,
                  onTap: () => Navigator.of(context).pop(),
                ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              width: double.infinity,
              height: 92,
              alignment: Alignment.bottomRight,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                alignment: Alignment.centerRight,
                child: Text(
                  _pretty,
                  maxLines: 1,
                  style: TextStyle(
                    color: AppColors.ink,
                    fontSize: 54,
                    fontWeight: FontWeight.w300,
                    letterSpacing: -1.5,
                  ),
                ),
              ),
            ),
            const SizedBox(height: 10),
            _Row(
              children: <Widget>[
                _Btn(label: 'AC', tone: _Tone.function, onTap: _clear),
                _Btn(label: '±', tone: _Tone.function, onTap: _negate),
                _Btn(label: '%', tone: _Tone.function, onTap: _percent),
                _Btn(label: '÷', tone: _Tone.op, onTap: () => _operator('÷')),
              ],
            ),
            _Row(
              children: <Widget>[
                _Btn(label: '7', onTap: () => _digit('7')),
                _Btn(label: '8', onTap: () => _digit('8')),
                _Btn(label: '9', onTap: () => _digit('9')),
                _Btn(label: '×', tone: _Tone.op, onTap: () => _operator('×')),
              ],
            ),
            _Row(
              children: <Widget>[
                _Btn(label: '4', onTap: () => _digit('4')),
                _Btn(label: '5', onTap: () => _digit('5')),
                _Btn(label: '6', onTap: () => _digit('6')),
                _Btn(label: '−', tone: _Tone.op, onTap: () => _operator('−')),
              ],
            ),
            _Row(
              children: <Widget>[
                _Btn(label: '1', onTap: () => _digit('1')),
                _Btn(label: '2', onTap: () => _digit('2')),
                _Btn(label: '3', onTap: () => _digit('3')),
                _Btn(label: '+', tone: _Tone.op, onTap: () => _operator('+')),
              ],
            ),
            _Row(
              children: <Widget>[
                _Btn(
                  label: '0',
                  flex: 2,
                  alignLeft: true,
                  onTap: () => _digit('0'),
                ),
                _Btn(label: '.', onTap: () => _digit('.')),
                _Btn(label: '=', tone: _Tone.op, onTap: _equals),
              ],
            ),
            const SizedBox(height: 6),
            Align(
              alignment: Alignment.centerRight,
              child: Pressable(
                onTap: _backspace,
                child: Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  child: Text(
                    '退格',
                    style: TextStyle(color: AppColors.inkFaint, fontSize: 11),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _Tone { number, op, function }

class _Row extends StatelessWidget {
  const _Row({required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(children: children),
    );
  }
}

class _Btn extends StatelessWidget {
  const _Btn({
    required this.label,
    required this.onTap,
    this.tone = _Tone.number,
    this.flex = 1,
    this.alignLeft = false,
  });

  final String label;
  final VoidCallback onTap;
  final _Tone tone;
  final int flex;
  final bool alignLeft;

  @override
  Widget build(BuildContext context) {
    final Color bg = switch (tone) {
      _Tone.number => Colors.white.withValues(alpha: 0.10),
      _Tone.op => const Color(0xFFFF9F0A).withValues(alpha: 0.85),
      _Tone.function => Colors.white.withValues(alpha: 0.18),
    };
    final Color fg = switch (tone) {
      _Tone.number => AppColors.ink,
      _Tone.op => Colors.white,
      _Tone.function => AppColors.ink,
    };

    return Expanded(
      flex: flex,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4),
        child: AspectRatio(
          aspectRatio: flex == 2 ? 2.16 : 1.06,
          child: Pressable(
            onTap: onTap,
            scale: 0.9,
            child: Container(
              alignment: alignLeft ? Alignment.centerLeft : Alignment.center,
              padding: alignLeft ? const EdgeInsets.only(left: 20) : null,
              decoration: BoxDecoration(
                color: bg,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: AppColors.stroke),
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 22,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
