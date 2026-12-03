import 'package:flutter/material.dart';

/// Crisp vector country flag graphic rendered natively on Windows, Linux, and Android
/// (avoids monochrome "FR/GB/ES" fallback letters on Windows emoji fonts).
class CountryFlag extends StatelessWidget {
  const CountryFlag({
    super.key,
    required this.code,
    this.width = 20,
    this.height = 14,
  });

  final String code;
  final double width;
  final double height;

  @override
  Widget build(BuildContext context) {
    final upper = code.trim().toUpperCase();
    if (upper == 'MULTI' || upper == 'ALL') {
      return Icon(Icons.public, size: height + 2, color: const Color(0xFF38BDF8));
    }
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(3),
        border: Border.all(color: const Color(0x55FFFFFF), width: 0.6),
      ),
      clipBehavior: Clip.antiAlias,
      child: CustomPaint(
        size: Size(width, height),
        painter: _FlagPainter(upper),
      ),
    );
  }
}

class _FlagPainter extends CustomPainter {
  _FlagPainter(this.code);

  final String code;

  void _hStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final paint = Paint()..style = PaintingStyle.fill;
    final sh = h / colors.length;
    for (var i = 0; i < colors.length; i++) {
      paint.color = colors[i];
      canvas.drawRect(
        Rect.fromLTWH(0, i * sh, w, sh + (i == colors.length - 1 ? 0.5 : 0.2)),
        paint,
      );
    }
  }

  void _vStripes(Canvas canvas, double w, double h, List<Color> colors) {
    final paint = Paint()..style = PaintingStyle.fill;
    final sw = w / colors.length;
    for (var i = 0; i < colors.length; i++) {
      paint.color = colors[i];
      canvas.drawRect(
        Rect.fromLTWH(i * sw, 0, sw + (i == colors.length - 1 ? 0.5 : 0.2), h),
        paint,
      );
    }
  }

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;
    final paint = Paint()..style = PaintingStyle.fill;

    switch (code) {
      case 'FR':
        _vStripes(canvas, w, h, const [
          Color(0xFF002395),
          Color(0xFFFFFFFF),
          Color(0xFFED2939),
        ]);

      case 'EN':
      case 'GB':
      case 'UK':
        // United Kingdom: Union Jack
        paint.color = const Color(0xFF012169);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);

        final whiteDiag = Paint()
          ..color = const Color(0xFFFFFFFF)
          ..strokeWidth = h * 0.24
          ..style = PaintingStyle.stroke;
        canvas.drawLine(Offset.zero, Offset(w, h), whiteDiag);
        canvas.drawLine(Offset(w, 0), Offset(0, h), whiteDiag);

        final redDiag = Paint()
          ..color = const Color(0xFFC8102E)
          ..strokeWidth = h * 0.11
          ..style = PaintingStyle.stroke;
        canvas.drawLine(Offset.zero, Offset(w, h), redDiag);
        canvas.drawLine(Offset(w, 0), Offset(0, h), redDiag);

        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.34, w, h * 0.32), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.39, 0, w * 0.22, h), paint);

        paint.color = const Color(0xFFC8102E);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.41, w, h * 0.18), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.43, 0, w * 0.14, h), paint);

      case 'ES':
        paint.color = const Color(0xFFAA151B);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h * 0.25), paint);
        paint.color = const Color(0xFFF1BF00);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.25, w, h * 0.5), paint);
        paint.color = const Color(0xFFAA151B);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.75, w, h * 0.25 + 0.5), paint);
        paint.color = const Color(0xFF8B1E24);
        canvas.drawRect(Rect.fromLTWH(w * 0.24, h * 0.37, w * 0.14, h * 0.26), paint);

      case 'DE':
        _hStripes(canvas, w, h, const [
          Color(0xFF000000),
          Color(0xFFDD0000),
          Color(0xFFFFCE00),
        ]);

      case 'NL':
        _hStripes(canvas, w, h, const [
          Color(0xFFAE1C28),
          Color(0xFFFFFFFF),
          Color(0xFF21468B),
        ]);

      case 'IT':
        _vStripes(canvas, w, h, const [
          Color(0xFF009246),
          Color(0xFFFFFFFF),
          Color(0xFFCE2B37),
        ]);

      case 'PT':
        paint.color = const Color(0xFF006600);
        canvas.drawRect(Rect.fromLTWH(0, 0, w * 0.4, h), paint);
        paint.color = const Color(0xFFFF0000);
        canvas.drawRect(Rect.fromLTWH(w * 0.4, 0, w * 0.6 + 0.5, h), paint);
        paint.color = const Color(0xFFFFCC00);
        canvas.drawCircle(Offset(w * 0.4, h * 0.5), h * 0.22, paint);

      case 'SE':
      case 'SV':
        // Sweden
        paint.color = const Color(0xFF006AA7);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFECC02);
        canvas.drawRect(Rect.fromLTWH(w * 0.30, 0, w * 0.14, h), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.40, w, h * 0.20), paint);

      case 'NO':
        // Norway
        paint.color = const Color(0xFFBA0C2F);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(w * 0.26, 0, w * 0.20, h), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.36, w, h * 0.28), paint);
        paint.color = const Color(0xFF00205B);
        canvas.drawRect(Rect.fromLTWH(w * 0.31, 0, w * 0.10, h), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.43, w, h * 0.14), paint);

      case 'DK':
      case 'DA':
        // Denmark
        paint.color = const Color(0xFFC60C30);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(w * 0.30, 0, w * 0.12, h), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.42, w, h * 0.16), paint);

      case 'FI':
        // Finland
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFF003580);
        canvas.drawRect(Rect.fromLTWH(w * 0.28, 0, w * 0.15, h), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.39, w, h * 0.22), paint);

      case 'PL':
        _hStripes(canvas, w, h, const [Color(0xFFFFFFFF), Color(0xFFDC143C)]);

      case 'RU':
        _hStripes(canvas, w, h, const [
          Color(0xFFFFFFFF),
          Color(0xFF0039A6),
          Color(0xFFD52B1E),
        ]);

      case 'UA':
        _hStripes(canvas, w, h, const [Color(0xFF0057B7), Color(0xFFFFD700)]);

      case 'CZ':
      case 'CS':
        _hStripes(canvas, w, h, const [Color(0xFFFFFFFF), Color(0xFFD7141A)]);
        final tri = Path()
          ..moveTo(0, 0)
          ..lineTo(w * 0.48, h * 0.5)
          ..lineTo(0, h)
          ..close();
        paint.color = const Color(0xFF11457E);
        canvas.drawPath(tri, paint);

      case 'SK':
        _hStripes(canvas, w, h, const [
          Color(0xFFFFFFFF),
          Color(0xFF0B4EA2),
          Color(0xFFEE1C25),
        ]);
        paint.color = const Color(0xFFEE1C25);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(w * 0.20, h * 0.26, w * 0.20, h * 0.48),
            const Radius.circular(2),
          ),
          paint,
        );
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(w * 0.285, h * 0.32, w * 0.03, h * 0.32), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.24, h * 0.40, w * 0.12, h * 0.05), paint);

      case 'HU':
        _hStripes(canvas, w, h, const [
          Color(0xFFCD2A3E),
          Color(0xFFFFFFFF),
          Color(0xFF436F4D),
        ]);

      case 'RO':
        _vStripes(canvas, w, h, const [
          Color(0xFF002B7F),
          Color(0xFFFCD116),
          Color(0xFFCE1126),
        ]);

      case 'TR':
        // Turkey: Red with white crescent & star
        paint.color = const Color(0xFFE30A17);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawCircle(Offset(w * 0.40, h * 0.5), h * 0.27, paint);
        paint.color = const Color(0xFFE30A17);
        canvas.drawCircle(Offset(w * 0.46, h * 0.5), h * 0.21, paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawCircle(Offset(w * 0.62, h * 0.5), h * 0.09, paint);

      case 'GR':
      case 'EL':
        // Greece: 9 blue/white stripes + blue canton with white cross
        for (var i = 0; i < 9; i++) {
          paint.color = i.isEven ? const Color(0xFF0D5EAF) : const Color(0xFFFFFFFF);
          canvas.drawRect(Rect.fromLTWH(0, i * (h / 9), w, h / 9 + 0.3), paint);
        }
        final cw = w * 0.44;
        final ch = h * (5 / 9);
        paint.color = const Color(0xFF0D5EAF);
        canvas.drawRect(Rect.fromLTWH(0, 0, cw, ch), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(cw * 0.40, 0, cw * 0.20, ch), paint);
        canvas.drawRect(Rect.fromLTWH(0, ch * 0.40, cw, ch * 0.20), paint);

      case 'BG':
        _hStripes(canvas, w, h, const [
          Color(0xFFFFFFFF),
          Color(0xFF00966E),
          Color(0xFFD62612),
        ]);

      case 'HR':
        _hStripes(canvas, w, h, const [
          Color(0xFFFF0000),
          Color(0xFFFFFFFF),
          Color(0xFF171796),
        ]);
        paint.color = const Color(0xFFFF0000);
        canvas.drawRect(Rect.fromLTWH(w * 0.40, h * 0.28, w * 0.20, h * 0.44), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(w * 0.44, h * 0.36, w * 0.06, h * 0.12), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.50, h * 0.48, w * 0.06, h * 0.12), paint);

      case 'RS':
      case 'SR':
        _hStripes(canvas, w, h, const [
          Color(0xFFC6363C),
          Color(0xFF0C4076),
          Color(0xFFFFFFFF),
        ]);
        paint.color = const Color(0xFFE4B429);
        canvas.drawRect(Rect.fromLTWH(w * 0.24, h * 0.28, w * 0.16, h * 0.44), paint);

      case 'IL':
      case 'HE':
        // Israel: white with 2 blue horizontal bands and Star of David
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFF0038B8);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.12, w, h * 0.14), paint);
        canvas.drawRect(Rect.fromLTWH(0, h * 0.74, w, h * 0.14), paint);
        final starStroke = Paint()
          ..color = const Color(0xFF0038B8)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.0;
        final cx = w / 2;
        final cy = h / 2;
        final r = h * 0.19;
        final up = Path()
          ..moveTo(cx, cy - r)
          ..lineTo(cx + r * 0.86, cy + r * 0.5)
          ..lineTo(cx - r * 0.86, cy + r * 0.5)
          ..close();
        final dn = Path()
          ..moveTo(cx, cy + r)
          ..lineTo(cx + r * 0.86, cy - r * 0.5)
          ..lineTo(cx - r * 0.86, cy - r * 0.5)
          ..close();
        canvas.drawPath(up, starStroke);
        canvas.drawPath(dn, starStroke);

      case 'SA':
      case 'AR':
        // Saudi Arabia: green with white emblem/sword lines
        paint.color = const Color(0xFF006C35);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(w * 0.20, h * 0.34, w * 0.60, h * 0.14), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.25, h * 0.60, w * 0.50, h * 0.08), paint);

      case 'CN':
      case 'ZH':
        // China: Red + yellow star canton
        paint.color = const Color(0xFFDE2910);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFFFDE00);
        canvas.drawCircle(Offset(w * 0.20, h * 0.30), h * 0.14, paint);
        canvas.drawCircle(Offset(w * 0.36, h * 0.18), h * 0.055, paint);
        canvas.drawCircle(Offset(w * 0.41, h * 0.30), h * 0.055, paint);
        canvas.drawCircle(Offset(w * 0.39, h * 0.43), h * 0.055, paint);
        canvas.drawCircle(Offset(w * 0.32, h * 0.51), h * 0.055, paint);

      case 'JA':
      case 'JP':
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFFBC002D);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.3, paint);

      case 'KR':
      case 'KO':
        // South Korea: White + red/blue Taegeuk + corner strokes
        paint.color = const Color(0xFFFFFFFF);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        final rect = Rect.fromCircle(center: Offset(w / 2, h / 2), radius: h * 0.28);
        paint.color = const Color(0xFFCD2E3A);
        canvas.drawArc(rect, 3.14159, 3.14159, true, paint);
        paint.color = const Color(0xFF0047A0);
        canvas.drawArc(rect, 0, 3.14159, true, paint);
        paint.color = const Color(0xFF000000);
        canvas.drawRect(Rect.fromLTWH(w * 0.12, h * 0.16, w * 0.14, h * 0.08), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.74, h * 0.16, w * 0.14, h * 0.08), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.12, h * 0.76, w * 0.14, h * 0.08), paint);
        canvas.drawRect(Rect.fromLTWH(w * 0.74, h * 0.76, w * 0.14, h * 0.08), paint);

      case 'IN':
      case 'HI':
        // India: Saffron / White / Green + Ashoka Chakra
        _hStripes(canvas, w, h, const [
          Color(0xFFFF9933),
          Color(0xFFFFFFFF),
          Color(0xFF138808),
        ]);
        final chakra = Paint()
          ..color = const Color(0xFF000080)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.1;
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.13, chakra);

      case 'ID':
        _hStripes(canvas, w, h, const [Color(0xFFCE1126), Color(0xFFFFFFFF)]);

      default:
        paint.color = const Color(0xFF334155);
        canvas.drawRect(Rect.fromLTWH(0, 0, w, h), paint);
        paint.color = const Color(0xFF38BDF8);
        canvas.drawCircle(Offset(w / 2, h / 2), h * 0.25, paint);
    }
  }

  @override
  bool shouldRepaint(covariant _FlagPainter oldDelegate) => oldDelegate.code != code;
}
