import 'package:flutter/material.dart';

class GithubIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const GithubIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size(size, size),
        painter: _GithubIconPainter(iconColor),
      ),
    );
  }
}

class _GithubIconPainter extends CustomPainter {
  final Color color;
  _GithubIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final paint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    final path = Path();
    path.moveTo(12 * s, 2 * s);
    path.cubicTo(6.477 * s, 2 * s, 2 * s, 6.484 * s, 2 * s, 12.017 * s);
    path.cubicTo(2 * s, 16.442 * s, 4.865 * s, 20.197 * s, 8.839 * s, 21.521 * s);
    path.cubicTo(9.339 * s, 21.613 * s, 9.521 * s, 21.304 * s, 9.521 * s, 21.038 * s);
    path.cubicTo(9.521 * s, 20.801 * s, 9.513 * s, 20.17 * s, 9.508 * s, 19.335 * s);
    path.cubicTo(6.726 * s, 19.94 * s, 6.139 * s, 17.992 * s, 6.139 * s, 17.992 * s);
    path.cubicTo(5.685 * s, 16.834 * s, 5.029 * s, 16.526 * s, 5.029 * s, 16.526 * s);
    path.cubicTo(4.121 * s, 15.906 * s, 5.098 * s, 15.918 * s, 5.098 * s, 15.918 * s);
    path.cubicTo(6.101 * s, 15.988 * s, 6.628 * s, 16.95 * s, 6.628 * s, 16.95 * s);
    path.cubicTo(7.52 * s, 18.48 * s, 8.969 * s, 18.038 * s, 9.538 * s, 17.782 * s);
    path.cubicTo(9.63 * s, 17.135 * s, 9.888 * s, 16.694 * s, 10.174 * s, 16.444 * s);
    path.cubicTo(7.954 * s, 16.191 * s, 5.619 * s, 15.331 * s, 5.619 * s, 11.493 * s);
    path.cubicTo(5.619 * s, 10.4 * s, 6.009 * s, 9.505 * s, 6.648 * s, 8.805 * s);
    path.cubicTo(6.545 * s, 8.552 * s, 6.202 * s, 7.533 * s, 6.746 * s, 6.155 * s);
    path.cubicTo(6.746 * s, 6.155 * s, 7.586 * s, 5.885 * s, 9.496 * s, 7.181 * s);
    path.cubicTo(10.294 * s, 6.959 * s, 11.149 * s, 6.848 * s, 12 * s, 6.844 * s);
    path.cubicTo(12.85 * s, 6.848 * s, 13.705 * s, 6.959 * s, 14.504 * s, 7.181 * s);
    path.cubicTo(16.413 * s, 5.885 * s, 17.252 * s, 6.155 * s, 17.252 * s, 6.155 * s);
    path.cubicTo(17.798 * s, 7.533 * s, 17.455 * s, 8.552 * s, 17.352 * s, 8.805 * s);
    path.cubicTo(17.993 * s, 9.505 * s, 18.38 * s, 10.4 * s, 18.38 * s, 11.493 * s);
    path.cubicTo(18.38 * s, 15.341 * s, 16.041 * s, 16.188 * s, 13.815 * s, 16.436 * s);
    path.cubicTo(14.174 * s, 16.745 * s, 14.493 * s, 17.356 * s, 14.493 * s, 18.291 * s);
    path.cubicTo(14.493 * s, 19.629 * s, 14.481 * s, 20.71 * s, 14.481 * s, 21.038 * s);
    path.cubicTo(14.481 * s, 21.306 * s, 14.661 * s, 21.618 * s, 15.169 * s, 21.52 * s);
    path.cubicTo(19.141 * s, 20.193 * s, 22 * s, 16.442 * s, 22 * s, 12.017 * s);
    path.cubicTo(22 * s, 6.484 * s, 17.522 * s, 2 * s, 12 * s, 2 * s);
    path.close();

    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

class InstagramIcon extends StatelessWidget {
  final double size;
  final Color? color;
  const InstagramIcon({super.key, this.size = 24, this.color});

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        size: Size(size, size),
        painter: _InstagramIconPainter(iconColor),
      ),
    );
  }
}

class _InstagramIconPainter extends CustomPainter {
  final Color color;
  _InstagramIconPainter(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width / 24.0;
    final strokePaint = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.0 * s
      ..strokeCap = StrokeCap.round;

    final outerRRect = RRect.fromRectAndRadius(
      Rect.fromLTWH(3 * s, 3 * s, 18 * s, 18 * s),
      Radius.circular(5.5 * s),
    );
    canvas.drawRRect(outerRRect, strokePaint);

    canvas.drawCircle(Offset(12 * s, 12 * s), 4.8 * s, strokePaint);

    final fillPaint = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(17.2 * s, 6.8 * s), 1.2 * s, fillPaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
