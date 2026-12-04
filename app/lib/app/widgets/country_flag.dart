import 'dart:math' as math;

import 'package:flutter/material.dart';

/// Removes raw regional-indicator flag runes from a node name on desktop OSes
/// (such as Windows) where flag emojis render as plain 2-letter codes alongside
/// the vector [CountryFlagIcon]. Falls back to [name] if nothing else remains.
String formatServerDisplayName(String name) {
  final runes = name.runes.where((r) => r < 0x1F1E6 || r > 0x1F1FF).toList();
  final cleaned = String.fromCharCodes(runes).replaceAll(RegExp(r'\s{2,}'), ' ').trim();
  return cleaned.isEmpty ? name : cleaned;
}

/// Renders a crisp rounded rectangular country flag using Canvas so flags
/// display properly on desktop platforms (like Windows) where regional
/// indicator emojis fall back to plain 2-letter codes.
class CountryFlagIcon extends StatelessWidget {
  final String? countryCode;
  final double width;
  final double height;
  final double borderRadius;

  const CountryFlagIcon({
    super.key,
    required this.countryCode,
    this.width = 24,
    this.height = 17,
    this.borderRadius = 4,
  });

  @override
  Widget build(BuildContext context) {
    final code = countryCode?.trim().toUpperCase() ?? '';
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final borderColor =
        isDark ? Colors.white.withValues(alpha: 0.18) : Colors.black.withValues(alpha: 0.14);

    if (code.length != 2) {
      return SizedBox(
        width: width,
        height: height,
        child: Center(
          child: Icon(
            Icons.public_rounded,
            size: height,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.55),
          ),
        ),
      );
    }

    if (!_FlagPainter.isSupported(code)) {
      return Container(
        width: width,
        height: height,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: Theme.of(context).colorScheme.surfaceContainerHighest,
          borderRadius: BorderRadius.circular(borderRadius),
          border: Border.all(color: borderColor, width: 0.7),
        ),
        child: Text(
          code,
          style: TextStyle(
            fontSize: 9,
            fontWeight: FontWeight.w700,
            height: 1,
            color: Theme.of(context).colorScheme.onSurface.withValues(alpha: 0.8),
          ),
        ),
      );
    }

    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(borderRadius),
        border: Border.all(color: borderColor, width: 0.7),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(math.max(0, borderRadius - 0.5)),
        child: CustomPaint(
          size: Size(width, height),
          painter: _FlagPainter(code),
        ),
      ),
    );
  }
}

class _NordicSpec {
  final Color bg;
  final Color outerCross;
  final Color? innerCross;
  const _NordicSpec(this.bg, this.outerCross, [this.innerCross]);
}

class _FlagPainter extends CustomPainter {
  final String code;
  const _FlagPainter(this.code);

  static const Color _red = Color(0xFFD92D20);
  static const Color _crimson = Color(0xFFC8102E);
  static const Color _blue = Color(0xFF1D4ED8);
  static const Color _navy = Color(0xFF0A2E6E);
  static const Color _sky = Color(0xFF1DA1F2);
  static const Color _green = Color(0xFF008751);
  static const Color _darkGreen = Color(0xFF006B3F);
  static const Color _gold = Color(0xFFFFCD00);
  static const Color _orange = Color(0xFFFF7A00);
  static const Color _white = Color(0xFFFFFFFF);
  static const Color _black = Color(0xFF111318);

  static const Map<String, List<Color>> _horizontalBands = {
    'AT': [_red, _white, _red],
    'BG': [_white, _darkGreen, _red],
    'DE': [_black, _red, _gold],
    'EE': [_blue, _black, _white],
    'ES': [_red, _gold, _gold, _red],
    'HU': [_red, _white, _darkGreen],
    'ID': [_red, _white],
    'LT': [_gold, _darkGreen, _red],
    'LU': [_red, _white, _sky],
    'LV': [_crimson, _crimson, _white, _crimson, _crimson],
    'MC': [_crimson, _white],
    'NL': [Color(0xFFAE1C28), _white, Color(0xFF21468B)],
    'PL': [_white, _crimson],
    'RS': [_crimson, _blue, _white],
    'RU': [_white, _blue, _red],
    'SI': [_white, _blue, _red],
    'SK': [_white, _blue, _red],
    'TH': [_crimson, _white, _navy, _navy, _white, _crimson],
    'UA': [Color(0xFF0057B7), Color(0xFFFFD700)],
    'AM': [_red, _blue, _orange],
  };

  static const Map<String, List<Color>> _verticalBands = {
    'BE': [_black, _gold, _red],
    'FR': [_navy, _white, _red],
    'IE': [_green, _white, _orange],
    'IT': [_green, _white, _crimson],
    'MD': [_blue, _gold, _crimson],
    'RO': [_navy, _gold, _crimson],
  };

  static const Map<String, _NordicSpec> _nordics = {
    'DK': _NordicSpec(_crimson, _white),
    'FI': _NordicSpec(_white, Color(0xFF003580)),
    'IS': _NordicSpec(Color(0xFF02529C), _white, _crimson),
    'NO': _NordicSpec(_crimson, _white, _navy),
    'SE': _NordicSpec(Color(0xFF006AA7), Color(0xFFFECC02)),
  };

  static const Set<String> _customCodes = {
    'AE', 'AL', 'AU', 'BR', 'BY', 'CA', 'CH', 'CN', 'CZ', 'GB', 'GE', 'GR',
    'HK', 'IL', 'IN', 'JP', 'KR', 'KZ', 'NZ', 'PT', 'SG', 'TR', 'TW', 'UK',
    'US', 'VN',
  };

  static bool isSupported(String code) =>
      _horizontalBands.containsKey(code) ||
      _verticalBands.containsKey(code) ||
      _nordics.containsKey(code) ||
      _customCodes.contains(code);

  @override
  void paint(Canvas canvas, Size size) {
    final h = _horizontalBands[code];
    if (h != null) {
      _paintBands(canvas, size, h, horizontal: true);
      return;
    }

    final v = _verticalBands[code];
    if (v != null) {
      _paintBands(canvas, size, v, horizontal: false);
      return;
    }

    final nordic = _nordics[code];
    if (nordic != null) {
      _paintNordic(canvas, size, nordic);
      return;
    }

    switch (code) {
      case 'US':
        _paintUS(canvas, size);
      case 'GB':
      case 'UK':
        _paintGB(canvas, size);
      case 'CH':
        _paintCH(canvas, size);
      case 'JP':
        _paintDiscFlag(canvas, size, _white, _crimson, 0.30);
      case 'TR':
        _paintTR(canvas, size);
      case 'CA':
        _paintCA(canvas, size);
      case 'CZ':
        _paintCZ(canvas, size);
      case 'GR':
        _paintGR(canvas, size);
      case 'IL':
        _paintIL(canvas, size);
      case 'AE':
        _paintAE(canvas, size);
      case 'PT':
        _paintPT(canvas, size);
      case 'BR':
        _paintBR(canvas, size);
      case 'KR':
        _paintKR(canvas, size);
      case 'SG':
        _paintSG(canvas, size);
      case 'CN':
        _paintCN(canvas, size);
      case 'VN':
        _paintVN(canvas, size);
      case 'HK':
        _paintHK(canvas, size);
      case 'TW':
        _paintTW(canvas, size);
      case 'KZ':
        _paintDiscFlag(canvas, size, Color(0xFF00AFCA), _gold, 0.24);
      case 'IN':
        _paintIN(canvas, size);
      case 'GE':
        _paintGE(canvas, size);
      case 'AU':
      case 'NZ':
        _paintCommonwealth(canvas, size);
      case 'BY':
        _paintBands(canvas, size, [_red, _red, _darkGreen], horizontal: true);
      case 'AL':
        _paintDiscFlag(canvas, size, _red, _black, 0.24);
    }
  }

  void _paintBands(Canvas canvas, Size size, List<Color> colors,
      {required bool horizontal}) {
    final p = Paint();
    final n = colors.length;
    for (int i = 0; i < n; i++) {
      p.color = colors[i];
      final rect = horizontal
          ? Rect.fromLTWH(0, size.height * i / n, size.width, size.height / n + 0.5)
          : Rect.fromLTWH(size.width * i / n, 0, size.width / n + 0.5, size.height);
      canvas.drawRect(rect, p);
    }
  }

  void _paintNordic(Canvas canvas, Size size, _NordicSpec spec) {
    final p = Paint()..color = spec.bg;
    canvas.drawRect(Offset.zero & size, p);

    final crossX = size.width * 0.34;
    final outerW = size.height * 0.24;
    p.color = spec.outerCross;
    canvas.drawRect(Rect.fromLTWH(0, (size.height - outerW) / 2, size.width, outerW), p);
    canvas.drawRect(Rect.fromLTWH(crossX - outerW / 2, 0, outerW, size.height), p);

    if (spec.innerCross != null) {
      final innerW = size.height * 0.13;
      p.color = spec.innerCross!;
      canvas.drawRect(Rect.fromLTWH(0, (size.height - innerW) / 2, size.width, innerW), p);
      canvas.drawRect(Rect.fromLTWH(crossX - innerW / 2, 0, innerW, size.height), p);
    }
  }

  void _paintUS(Canvas canvas, Size size) {
    final p = Paint();
    const stripes = 7;
    for (int i = 0; i < stripes; i++) {
      p.color = i.isEven ? _crimson : _white;
      canvas.drawRect(
        Rect.fromLTWH(0, size.height * i / stripes, size.width, size.height / stripes + 0.5),
        p,
      );
    }
    final cantonW = size.width * 0.44;
    final cantonH = size.height * (4 / 7);
    p.color = _navy;
    canvas.drawRect(Rect.fromLTWH(0, 0, cantonW, cantonH), p);
    p.color = _white;
    for (int r = 0; r < 3; r++) {
      for (int c = 0; c < 4; c++) {
        final cx = cantonW * (0.16 + c * 0.22);
        final cy = cantonH * (0.22 + r * 0.28);
        canvas.drawCircle(Offset(cx, cy), 0.75, p);
      }
    }
  }

  void _paintGB(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xFF012169);
    canvas.drawRect(Offset.zero & size, p);

    final diagWhite = Paint()
      ..color = _white
      ..strokeWidth = size.height * 0.18;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), diagWhite);
    canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), diagWhite);

    final diagRed = Paint()
      ..color = _crimson
      ..strokeWidth = size.height * 0.08;
    canvas.drawLine(Offset.zero, Offset(size.width, size.height), diagRed);
    canvas.drawLine(Offset(size.width, 0), Offset(0, size.height), diagRed);

    p.color = _white;
    final wCross = size.height * 0.30;
    canvas.drawRect(Rect.fromLTWH(0, (size.height - wCross) / 2, size.width, wCross), p);
    canvas.drawRect(Rect.fromLTWH((size.width - wCross) / 2, 0, wCross, size.height), p);

    p.color = _crimson;
    final rCross = size.height * 0.17;
    canvas.drawRect(Rect.fromLTWH(0, (size.height - rCross) / 2, size.width, rCross), p);
    canvas.drawRect(Rect.fromLTWH((size.width - rCross) / 2, 0, rCross, size.height), p);
  }

  void _paintCH(Canvas canvas, Size size) {
    final p = Paint()..color = _red;
    canvas.drawRect(Offset.zero & size, p);
    p.color = _white;
    final arm = size.height * 0.56;
    final thick = size.height * 0.19;
    canvas.drawRect(
      Rect.fromCenter(center: size.center(Offset.zero), width: arm, height: thick),
      p,
    );
    canvas.drawRect(
      Rect.fromCenter(center: size.center(Offset.zero), width: thick, height: arm),
      p,
    );
  }

  void _paintDiscFlag(
      Canvas canvas, Size size, Color bg, Color disc, double radiusRatio) {
    final p = Paint()..color = bg;
    canvas.drawRect(Offset.zero & size, p);
    p.color = disc;
    canvas.drawCircle(size.center(Offset.zero), size.height * radiusRatio, p);
  }

  void _paintTR(Canvas canvas, Size size) {
    final p = Paint()..color = _crimson;
    canvas.drawRect(Offset.zero & size, p);
    p.color = _white;
    final c = Offset(size.width * 0.42, size.height * 0.5);
    canvas.drawCircle(c, size.height * 0.25, p);
    p.color = _crimson;
    canvas.drawCircle(Offset(c.dx + size.height * 0.07, c.dy), size.height * 0.20, p);
    p.color = _white;
    canvas.drawCircle(Offset(size.width * 0.62, size.height * 0.5), size.height * 0.08, p);
  }

  void _paintCA(Canvas canvas, Size size) {
    final p = Paint()..color = _crimson;
    canvas.drawRect(Offset.zero & size, p);
    p.color = _white;
    canvas.drawRect(
      Rect.fromLTWH(size.width * 0.25, 0, size.width * 0.50, size.height),
      p,
    );
    p.color = _crimson;
    final cx = size.width * 0.5;
    final cy = size.height * 0.5;
    final r = size.height * 0.24;
    final leaf = Path()
      ..moveTo(cx, cy - r)
      ..lineTo(cx + r * 0.35, cy - r * 0.2)
      ..lineTo(cx + r * 0.9, cy - r * 0.1)
      ..lineTo(cx + r * 0.45, cy + r * 0.35)
      ..lineTo(cx + r * 0.12, cy + r * 0.35)
      ..lineTo(cx + r * 0.12, cy + r * 0.85)
      ..lineTo(cx - r * 0.12, cy + r * 0.85)
      ..lineTo(cx - r * 0.12, cy + r * 0.35)
      ..lineTo(cx - r * 0.45, cy + r * 0.35)
      ..lineTo(cx - r * 0.9, cy - r * 0.1)
      ..lineTo(cx - r * 0.35, cy - r * 0.2)
      ..close();
    canvas.drawPath(leaf, p);
  }

  void _paintCZ(Canvas canvas, Size size) {
    _paintBands(canvas, size, [_white, _red], horizontal: true);
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width * 0.48, size.height * 0.5)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = const Color(0xFF11457E));
  }

  void _paintGR(Canvas canvas, Size size) {
    final p = Paint();
    const stripes = 7;
    for (int i = 0; i < stripes; i++) {
      p.color = i.isEven ? const Color(0xFF0D5EAF) : _white;
      canvas.drawRect(
        Rect.fromLTWH(0, size.height * i / stripes, size.width, size.height / stripes + 0.5),
        p,
      );
    }
    final cw = size.width * 0.40;
    final ch = size.height * (4 / 7);
    p.color = const Color(0xFF0D5EAF);
    canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), p);
    p.color = _white;
    canvas.drawRect(Rect.fromLTWH(0, ch * 0.40, cw, ch * 0.20), p);
    canvas.drawRect(Rect.fromLTWH(cw * 0.40, 0, cw * 0.20, ch), p);
  }

  void _paintIL(Canvas canvas, Size size) {
    final p = Paint()..color = _white;
    canvas.drawRect(Offset.zero & size, p);
    p.color = const Color(0xFF0038B8);
    canvas.drawRect(Rect.fromLTWH(0, size.height * 0.14, size.width, size.height * 0.15), p);
    canvas.drawRect(Rect.fromLTWH(0, size.height * 0.71, size.width, size.height * 0.15), p);
    canvas.drawCircle(size.center(Offset.zero), size.height * 0.15, p..style = PaintingStyle.stroke..strokeWidth = 1.1);
  }

  void _paintAE(Canvas canvas, Size size) {
    _paintBands(canvas, size, [_darkGreen, _white, _black], horizontal: true);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width * 0.28, size.height), Paint()..color = _red);
  }

  void _paintPT(Canvas canvas, Size size) {
    final p = Paint()..color = _darkGreen;
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width * 0.40, size.height), p);
    p.color = _crimson;
    canvas.drawRect(Rect.fromLTWH(size.width * 0.40, 0, size.width * 0.60, size.height), p);
    p.color = _gold;
    canvas.drawCircle(Offset(size.width * 0.40, size.height * 0.5), size.height * 0.18, p);
  }

  void _paintBR(Canvas canvas, Size size) {
    final p = Paint()..color = const Color(0xFF009B3A);
    canvas.drawRect(Offset.zero & size, p);
    final diamond = Path()
      ..moveTo(size.width * 0.5, size.height * 0.14)
      ..lineTo(size.width * 0.86, size.height * 0.5)
      ..lineTo(size.width * 0.5, size.height * 0.86)
      ..lineTo(size.width * 0.14, size.height * 0.5)
      ..close();
    canvas.drawPath(diamond, Paint()..color = _gold);
    canvas.drawCircle(size.center(Offset.zero), size.height * 0.19, Paint()..color = _navy);
  }

  void _paintKR(Canvas canvas, Size size) {
    final p = Paint()..color = _white;
    canvas.drawRect(Offset.zero & size, p);
    final c = size.center(Offset.zero);
    final r = size.height * 0.25;
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), math.pi, math.pi, true, Paint()..color = _crimson);
    canvas.drawArc(Rect.fromCircle(center: c, radius: r), 0, math.pi, true, Paint()..color = _navy);
  }

  void _paintSG(Canvas canvas, Size size) {
    _paintBands(canvas, size, [_red, _white], horizontal: true);
    canvas.drawCircle(Offset(size.width * 0.25, size.height * 0.25), size.height * 0.15, Paint()..color = _white);
    canvas.drawCircle(Offset(size.width * 0.29, size.height * 0.25), size.height * 0.13, Paint()..color = _red);
  }

  void _paintCN(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _red);
    canvas.drawCircle(Offset(size.width * 0.24, size.height * 0.32), size.height * 0.14, Paint()..color = _gold);
  }

  void _paintVN(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _crimson);
    canvas.drawCircle(size.center(Offset.zero), size.height * 0.20, Paint()..color = _gold);
  }

  void _paintHK(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _crimson);
    canvas.drawCircle(size.center(Offset.zero), size.height * 0.18, Paint()..color = _white);
  }

  void _paintTW(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = _crimson);
    canvas.drawRect(Rect.fromLTWH(0, 0, size.width * 0.5, size.height * 0.5), Paint()..color = _navy);
    canvas.drawCircle(Offset(size.width * 0.25, size.height * 0.25), size.height * 0.12, Paint()..color = _white);
  }

  void _paintIN(Canvas canvas, Size size) {
    _paintBands(canvas, size, [_orange, _white, _green], horizontal: true);
    canvas.drawCircle(size.center(Offset.zero), size.height * 0.13, Paint()..color = _navy);
  }

  void _paintGE(Canvas canvas, Size size) {
    final p = Paint()..color = _white;
    canvas.drawRect(Offset.zero & size, p);
    p.color = _red;
    final crossW = size.height * 0.20;
    canvas.drawRect(Rect.fromLTWH(0, (size.height - crossW) / 2, size.width, crossW), p);
    canvas.drawRect(Rect.fromLTWH((size.width - crossW) / 2, 0, crossW, size.height), p);
    for (final pt in [
      Offset(size.width * 0.22, size.height * 0.22),
      Offset(size.width * 0.78, size.height * 0.22),
      Offset(size.width * 0.22, size.height * 0.78),
      Offset(size.width * 0.78, size.height * 0.78),
    ]) {
      canvas.drawCircle(pt, 1.3, p);
    }
  }

  void _paintCommonwealth(Canvas canvas, Size size) {
    canvas.drawRect(Offset.zero & size, Paint()..color = const Color(0xFF012169));
    canvas.save();
    canvas.scale(0.48, 0.50);
    _paintGB(canvas, size);
    canvas.restore();
    final p = Paint()..color = _white;
    canvas.drawCircle(Offset(size.width * 0.74, size.height * 0.30), 1.2, p);
    canvas.drawCircle(Offset(size.width * 0.84, size.height * 0.50), 1.1, p);
    canvas.drawCircle(Offset(size.width * 0.70, size.height * 0.72), 1.3, p);
  }

  @override
  bool shouldRepaint(_FlagPainter oldDelegate) => oldDelegate.code != code;
}
