import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'design.dart';

/// Original architectural vignette for the account chooser.
class ReadingRoom extends StatelessWidget {
  const ReadingRoom({super.key});
  @override
  Widget build(BuildContext context) => RepaintBoundary(
    child: AspectRatio(
      aspectRatio: 400 / 238,
      child: TweenAnimationBuilder<double>(
        tween: Tween(
          begin: MediaQuery.disableAnimationsOf(context) ? 1 : 0,
          end: 1,
        ),
        duration: const Duration(milliseconds: 900),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => CustomPaint(painter: _Room(v)),
      ),
    ),
  );
}

class _Room extends CustomPainter {
  _Room(this.progress);
  final double progress;
  @override
  bool shouldRepaint(_Room old) => old.progress != progress;
  @override
  void paint(Canvas c, Size size) {
    c.scale(size.width / 400, size.height / 238);
    const dark = Color(0xff082124),
        wall = Color(0xff194448),
        sea = Color(0xff347875),
        jade = Color(0xff68b4a4),
        paper = Color(0xfffff2cc),
        gold = Color(0xffecaf53),
        wood = Color(0xff995136);
    final p = Paint();
    void box(
      double x,
      double y,
      double w,
      double h,
      Color color, [
      double r = 0,
    ]) => c.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(x, y, w, h), Radius.circular(r)),
      p..color = color,
    );
    void circle(double x, double y, double r, Color color) =>
        c.drawCircle(Offset(x, y), r, p..color = color);
    void fill(Path path, Color color) => c.drawPath(path, p..color = color);
    void stroke(
      double x,
      double y,
      double a,
      double b,
      double w,
      Color color,
    ) => c.drawLine(
      Offset(x, y),
      Offset(a, b),
      Paint()
        ..color = color
        ..strokeWidth = w,
    );
    for (final x in [52.0, 155.0, 258.0]) {
      final win = RRect.fromRectAndCorners(
        Rect.fromLTWH(x, 17, 90, 157),
        topLeft: const Radius.circular(45),
        topRight: const Radius.circular(45),
      );
      c.save();
      c.clipRRect(win);
      box(x, 17, 90, 157, const Color(0xffc8ebe1));
      circle(209, 68 + 30 * (1 - progress), 25, gold);
      fill(
        Path()
          ..moveTo(36, 149)
          ..quadraticBezierTo(113, 57, 201, 119)
          ..quadraticBezierTo(281, 47, 373, 94)
          ..lineTo(373, 180)
          ..lineTo(36, 180)
          ..close(),
        jade,
      );
      fill(
        Path()
          ..moveTo(20, 91)
          ..quadraticBezierTo(163, 169, 264, 119)
          ..lineTo(375, 76)
          ..lineTo(375, 180)
          ..lineTo(20, 180)
          ..close(),
        sea,
      );
      for (int i = 0; i < 17; i++) {
        final a = 46.0 + i * 20;
        final h = 17.0 + (i * 29 % 37);
        box(a, 174 - h, 16, h, wall);
        for (int j = 0; j < 3; j++) {
          box(a + 3, 179 - h + j * 7, 4, 3, sea);
        }
      }
      box(x + 44, 15, 2, 165, ink);
      box(x, 101, 90, 2, ink);
      c.restore();
      c.drawRRect(
        win,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = wall,
      );
    }
    for (final x in [0.0, 336.0]) {
      box(x, 66, 64, 139, dark);
      for (int j = 0; j < 4; j++) {
        final y = 98.0 + j * 30;
        for (int i = 0; i < 8; i++) {
          final h = 12.0 + (i * 11 + j * 5) % 14;
          box(
            x + i * 7 + 4,
            y - h,
            6,
            h,
            [sea, wall, jade, wood, honey, wall][(i + j * 3) % 6],
          );
          box(x + i * 7 + 5, y - 6, 4, 1, ink);
        }
        box(x, y, 64, 4, wall);
      }
    }
    for (final x in [98.0, 301.0]) {
      box(x - 1, 0, 2, 46, sea);
      fill(
        Path()
          ..moveTo(x - 24, 52)
          ..lineTo(x - 9, 36)
          ..lineTo(x + 9, 36)
          ..lineTo(x + 24, 52)
          ..close(),
        dark,
      );
      box(x - 23, 52, 46, 3, gold, 2);
      fill(
        Path()
          ..moveTo(x - 20, 55)
          ..lineTo(x + 20, 55)
          ..lineTo(x + 65, 176)
          ..lineTo(x - 65, 176)
          ..close(),
        honey.withValues(alpha: .18 * progress),
      );
    }
    box(0, 181, 400, 57, dark);
    for (final x in [70.0, 262.0]) {
      box(x, 172, 69, 60, ink, 16);
      box(x + 5, 176, 59, 58, wall, 13);
    }
    box(22, 193, 356, 7, wood, 2);
    box(22, 189, 356, 5, honey, 2);
    for (final x in [42.0, 351.0]) {
      box(x, 200, 6, 38, wall);
    }
    for (int i = 0; i < 3; i++) {
      final y = 182.0 - i * 7;
      box(73 + i * 3, y, 51, 7, [sea, gold, wood][i], 2);
      box(78 + i * 3, y + 1, 45, 4, paper);
    }
    stroke(279, 185, 292, 149, 4, dark);
    stroke(292, 150, 260, 128, 4, dark);
    circle(292, 150, 4, honey);
    box(266, 185, 26, 4, dark, 2);
    c.save();
    c.translate(258, 134);
    c.rotate(.46);
    circle(0, 4, 6, paper);
    fill(
      Path()
        ..moveTo(-18, 4)
        ..quadraticBezierTo(0, -27, 18, 4)
        ..close(),
      brand,
    );
    box(-18, 3, 36, 3, honey, 1);
    c.restore();
    fill(
      Path()
        ..moveTo(160, 181)
        ..quadraticBezierTo(180, 175, 200, 185)
        ..quadraticBezierTo(220, 175, 240, 181)
        ..lineTo(244, 189)
        ..lineTo(156, 189)
        ..close(),
      paper,
    );
    box(199, 185, 2, 4, gold);
    for (final x in [6.0, 394.0]) {
      c.save();
      c.translate(x, 239);
      if (x > 200) {
        c.scale(-1, 1);
      }
      for (int i = 0; i < 7; i++) {
        c.save();
        c.rotate(.08 + i * .25);
        final len = 64.0 + 22 * math.sin(i * 4);
        fill(
          Path()
            ..moveTo(0, 0)
            ..quadraticBezierTo(-20, -len * .58, 0, -len)
            ..quadraticBezierTo(18, -len * .6, 0, 0),
          [sea, brand, wall, jade][i % 4],
        );
        c.restore();
      }
      c.restore();
    }
  }
}
