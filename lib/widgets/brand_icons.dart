import 'package:flutter/material.dart';

class GithubIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const GithubIcon({super.key, this.size = 20, this.color});

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Theme.of(context).colorScheme.primary;
    return CustomPaint(
      size: Size(size, size),
      painter: _GithubIconPainter(iconColor),
    );
  }
}

class _GithubIconPainter extends CustomPainter {
  final Color color;
  _GithubIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path();
    final w = size.width;
    final h = size.height;

    path.moveTo(w * 0.5, 0);
    path.cubicTo(w * 0.224, 0, 0, h * 0.224, 0, h * 0.5);
    path.cubicTo(0, h * 0.721, w * 0.179, h * 0.901, w * 0.424, h * 0.982);
    path.cubicTo(w * 0.449, h * 0.987, w * 0.458, h * 0.971, w * 0.458, h * 0.958);
    path.cubicTo(w * 0.458, h * 0.938, w * 0.457, h * 0.885, w * 0.457, h * 0.816);
    path.cubicTo(w * 0.318, h * 0.846, w * 0.289, h * 0.749, w * 0.289, h * 0.749);
    path.cubicTo(w * 0.266, h * 0.691, w * 0.233, h * 0.676, w * 0.233, h * 0.676);
    path.cubicTo(w * 0.188, h * 0.645, w * 0.236, h * 0.646, w * 0.236, h * 0.646);
    path.cubicTo(w * 0.286, h * 0.649, w * 0.312, h * 0.698, w * 0.312, h * 0.698);
    path.cubicTo(w * 0.356, h * 0.774, w * 0.428, h * 0.752, w * 0.457, h * 0.739);
    path.cubicTo(w * 0.461, h * 0.707, w * 0.474, h * 0.685, w * 0.488, h * 0.673);
    path.cubicTo(w * 0.377, h * 0.66, w * 0.26, h * 0.617, w * 0.26, h * 0.425);
    path.cubicTo(w * 0.26, h * 0.37, w * 0.28, h * 0.325, w * 0.312, h * 0.29);
    path.cubicTo(w * 0.307, h * 0.277, w * 0.29, h * 0.226, w * 0.317, h * 0.157);
    path.cubicTo(w * 0.317, h * 0.157, w * 0.359, h * 0.144, w * 0.455, h * 0.209);
    path.cubicTo(w * 0.495, h * 0.198, w * 0.538, h * 0.192, w * 0.581, h * 0.192);
    path.cubicTo(w * 0.624, h * 0.192, w * 0.667, h * 0.198, w * 0.707, h * 0.209);
    path.cubicTo(w * 0.803, h * 0.144, w * 0.845, h * 0.157, w * 0.845, h * 0.157);
    path.cubicTo(w * 0.872, h * 0.226, w * 0.855, h * 0.277, w * 0.85, h * 0.29);
    path.cubicTo(w * 0.883, h * 0.325, w * 0.902, h * 0.37, w * 0.902, h * 0.425);
    path.cubicTo(w * 0.902, h * 0.618, w * 0.785, h * 0.66, w * 0.674, h * 0.672);
    path.cubicTo(w * 0.692, h * 0.687, w * 0.708, h * 0.717, w * 0.708, h * 0.763);
    path.cubicTo(w * 0.708, h * 0.829, w * 0.707, h * 0.882, w * 0.707, h * 0.898);
    path.cubicTo(w * 0.707, h * 0.912, w * 0.716, h * 0.928, w * 0.742, h * 0.923);
    path.cubicTo(w * 0.987, h * 0.841, w * 1.166, h * 0.662, w * 1.166, h * 0.441);
    path.cubicTo(w * 1.002, h * 0.197, w * 0.776, 0, w * 0.5, 0);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class InstagramIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const InstagramIcon({super.key, this.size = 20, this.color});

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Theme.of(context).colorScheme.primary;
    return CustomPaint(
      size: Size(size, size),
      painter: _InstagramIconPainter(iconColor),
    );
  }
}

class _InstagramIconPainter extends CustomPainter {
  final Color color;
  _InstagramIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = size.width * 0.1
      ..strokeCap = StrokeCap.round;

    final w = size.width;
    final h = size.height;

    final outerRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(w * 0.1, h * 0.1, w * 0.8, h * 0.8),
      Radius.circular(w * 0.25),
    );
    canvas.drawRRect(outerRRect, paint);

    canvas.drawCircle(Offset(w * 0.5, h * 0.5), w * 0.22, paint);

    final dotPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(w * 0.7, h * 0.3), w * 0.06, dotPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
