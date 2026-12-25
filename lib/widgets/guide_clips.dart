import 'dart:math' as math;
import 'dart:ui' show lerpDouble;

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'guide_art.dart';
import 'guide_mocks.dart' show MockIconTile;
import 'joined_cards.dart'
    show joinedBigRadius, joinedGap, joinedSmallRadius, joinedRadius;
import 'vauleto_app_icon.dart';

/// The guide's looping clips: each one acts out a single gesture on a
/// simplified Vauleto, in 3–4.5 s, and ends on its result (which is the
/// still frame shown when animations are off). All are drawn on a
/// [GuideStage] of 300 × 220 logical pixels.

// ─── Shared pieces ───────────────────────────────────────────────────────

class _Doc {
  final String title;
  final String sub;
  final IconData icon;

  const _Doc(this.title, this.sub, this.icon);
}

const _passport = _Doc('Passport', 'X1234567', LucideIcons.bookUser);
const _bank = _Doc('Bank card', '•••• 4821', LucideIcons.creditCard);
const _licence = _Doc('Driving licence', 'DL 0420 1187', LucideIcons.idCard);
const _health = _Doc('Health card', 'HC 778 210', LucideIcons.heartPulse);

Color _tint(ColorScheme cs, int i) =>
    [cs.primary, cs.tertiary, cs.secondary, cs.error][i % 4];

/// A list of documents as the home screen shows them: joined cards, 2 px
/// apart, big outer corners and small inner ones. [vis] folds items away
/// (1 shown, 0 gone) and the neighbours ease into their new corners. The
/// card at [swipe] is pushed sideways by [dx], showing [start] actions
/// (dx > 0) or [end] actions (dx < 0); it rounds off as it comes free and
/// tugs its neighbours a little, like the app's magnetic swipe.
class _MiniList extends StatelessWidget {
  final List<_Doc> docs;
  final List<double>? vis;
  final int? swipe;
  final double dx;
  final List<Widget> start;
  final List<Widget> end;
  final double width;
  final double itemHeight;

  const _MiniList({
    required this.docs,
    this.vis,
    this.swipe,
    this.dx = 0,
    this.start = const [],
    this.end = const [],
    this.width = 250,
    this.itemHeight = 40,
  });

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final v = vis ?? List.filled(docs.length, 1.0);
    final free = (dx.abs() / 36).clamp(0.0, 1.0);
    final children = <Widget>[];
    for (var i = 0; i < docs.length; i++) {
      if (v[i] <= 0.001) continue;
      var above = 0.0, below = 0.0;
      for (var j = 0; j < i; j++) {
        above = math.max(above, v[j]);
      }
      for (var j = i + 1; j < docs.length; j++) {
        below = math.max(below, v[j]);
      }
      var top = lerpDouble(joinedBigRadius, joinedSmallRadius, above)!;
      var bottom = lerpDouble(joinedBigRadius, joinedSmallRadius, below)!;
      var shift = 0.0;
      if (swipe != null) {
        if (i == swipe) {
          top = lerpDouble(top, joinedBigRadius, free)!;
          bottom = lerpDouble(bottom, joinedBigRadius, free)!;
          shift = dx;
        } else if (i == swipe! - 1) {
          bottom = lerpDouble(bottom, joinedBigRadius, free)!;
          shift = dx * 0.12 * (1 - free);
        } else if (i == swipe! + 1) {
          top = lerpDouble(top, joinedBigRadius, free)!;
          shift = dx * 0.12 * (1 - free);
        }
      }
      Widget card = Transform.translate(
        offset: Offset(shift, 0),
        child: _MiniCard(
          doc: docs[i],
          tint: _tint(cs, i),
          width: width,
          height: itemHeight,
          radius: BorderRadius.vertical(
            top: Radius.circular(top),
            bottom: Radius.circular(bottom),
          ),
        ),
      );
      if (i == swipe) {
        card = SizedBox(
          width: width,
          height: itemHeight,
          child: Stack(
            children: [
              Positioned.fill(
                child: Row(
                  mainAxisAlignment: dx >= 0
                      ? MainAxisAlignment.start
                      : MainAxisAlignment.end,
                  children: dx >= 0 ? start : end,
                ),
              ),
              card,
            ],
          ),
        );
      }
      children.add(
        ClipRect(
          child: Align(
            alignment: Alignment.topCenter,
            heightFactor: v[i],
            child: Opacity(
              opacity: v[i],
              child: Padding(
                padding: const EdgeInsets.only(bottom: joinedGap),
                child: card,
              ),
            ),
          ),
        ),
      );
    }
    return SizedBox(
      width: width,
      child: Column(mainAxisSize: MainAxisSize.min, children: children),
    );
  }
}

class _MiniCard extends StatelessWidget {
  final _Doc doc;
  final Color tint;
  final double width;
  final double height;
  final BorderRadius radius;

  const _MiniCard({
    required this.doc,
    required this.tint,
    required this.width,
    required this.height,
    required this.radius,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final compact = height < 38;
    return Container(
      width: width,
      height: height,
      padding: const EdgeInsets.symmetric(horizontal: 8),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHigh,
        borderRadius: radius,
      ),
      child: Row(
        children: [
          MockIconTile(doc.icon, color: tint, size: compact ? 22 : 28),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  doc.title,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    height: 1.15,
                  ),
                ),
                if (!compact)
                  Text(
                    doc.sub,
                    maxLines: 1,
                    softWrap: false,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                      height: 1.15,
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A button behind a swiped card, as on the home screen.
class _Action extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool danger;
  final bool pressed;

  const _Action(
    this.icon,
    this.label, {
    this.danger = false,
    this.pressed = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final bg = pressed
        ? (danger ? cs.error : cs.primary)
        : (danger
              ? Color.alphaBlend(
                  cs.error.withValues(alpha: 0.16),
                  cs.surfaceContainerHigh,
                )
              : cs.surfaceContainerHighest);
    final fg = pressed
        ? (danger ? cs.onError : cs.onPrimary)
        : (danger ? cs.error : cs.onSurface);
    return Container(
      width: 50,
      margin: const EdgeInsets.symmetric(horizontal: 2),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(joinedBigRadius),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 15, color: fg),
          Text(
            label,
            maxLines: 1,
            style: theme.textTheme.labelSmall?.copyWith(
              color: fg,
              fontSize: 10,
              height: 1.2,
            ),
          ),
        ],
      ),
    );
  }
}

/// A field card: label over value, with the copy icon at the end.
class _FieldCard extends StatelessWidget {
  final String label;
  final String value;
  final BorderRadius radius;
  final bool copied;
  final double width;
  final bool done;

  const _FieldCard({
    required this.label,
    required this.value,
    required this.radius,
    this.copied = false,
    this.width = 240,
    this.done = false,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final fg = copied ? cs.onPrimaryContainer : cs.onSurface;
    return Container(
      width: width,
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: copied ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: radius,
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  softWrap: false,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: copied ? cs.onPrimaryContainer : cs.onSurfaceVariant,
                    height: 1.15,
                  ),
                ),
                Text(
                  value,
                  maxLines: 1,
                  softWrap: false,
                  overflow: TextOverflow.clip,
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w700,
                    color: fg,
                    height: 1.2,
                  ),
                ),
              ],
            ),
          ),
          if (done)
            Icon(Icons.check_circle_rounded, size: 16, color: cs.primary)
          else
            Icon(
              copied ? Icons.check_rounded : Icons.copy_rounded,
              size: 15,
              color: copied ? fg : cs.onSurfaceVariant,
            ),
        ],
      ),
    );
  }
}

/// The first [p] (0–1) of [s], for text being typed.
String _typed(String s, double p) =>
    s.substring(0, (s.length * p).round().clamp(0, s.length));

/// A finger placed by its centre on the stage.
Widget _finger(Offset at, {double press = 0, double opacity = 1}) => Positioned(
  left: at.dx - 22,
  top: at.dy - 22,
  child: GuideFinger(press: press, opacity: opacity),
);

Offset _lerpPath(List<(double, Offset)> keys, double t) {
  // keys: (time, point), sorted by time; eased between neighbours.
  if (t <= keys.first.$1) return keys.first.$2;
  for (var i = 1; i < keys.length; i++) {
    if (t <= keys[i].$1) {
      final a = keys[i - 1], b = keys[i];
      final p = Curves.easeInOutCubic.transform((t - a.$1) / (b.$1 - a.$1));
      return Offset.lerp(a.$2, b.$2, p)!;
    }
  }
  return keys.last.$2;
}

/// A picture of an ID card: photo, lines of text and the code strip.
class _IdCard extends StatelessWidget {
  final double width;
  final double height;
  final String? number;

  const _IdCard({this.width = 104, this.height = 66, this.number});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final ink = cs.onTertiaryContainer.withValues(alpha: 0.45);
    final u = width / 104;
    return Container(
      width: width,
      height: height,
      padding: EdgeInsets.all(7 * u),
      decoration: BoxDecoration(
        color: cs.tertiaryContainer,
        borderRadius: BorderRadius.circular(8 * u),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 24 * u,
                  height: 30 * u,
                  decoration: BoxDecoration(
                    color: cs.onTertiaryContainer.withValues(alpha: 0.25),
                    borderRadius: BorderRadius.circular(4 * u),
                  ),
                  child: Icon(
                    Icons.person_rounded,
                    size: 20 * u,
                    color: cs.onTertiaryContainer.withValues(alpha: 0.6),
                  ),
                ),
                SizedBox(width: 7 * u),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      GuideLine(46 * u, height: 5 * u, color: ink),
                      SizedBox(height: 4 * u),
                      GuideLine(34 * u, height: 5 * u, color: ink),
                      SizedBox(height: 4 * u),
                      if (number != null)
                        Text(
                          number!,
                          maxLines: 1,
                          softWrap: false,
                          style: TextStyle(
                            fontSize: 9 * u,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.5,
                            color: cs.onTertiaryContainer,
                          ),
                        )
                      else
                        GuideLine(40 * u, height: 5 * u, color: ink),
                    ],
                  ),
                ),
              ],
            ),
          ),
          GuideLine(width - 14 * u, height: 3 * u, color: ink),
          SizedBox(height: 3 * u),
          GuideLine(width - 24 * u, height: 3 * u, color: ink),
        ],
      ),
    );
  }
}

/// Four corner brackets, like a camera frame.
class _Brackets extends CustomPainter {
  final Color color;

  _Brackets(this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = color
      ..strokeWidth = 3
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    const l = 16.0;
    final w = size.width, h = size.height;
    canvas.drawPath(
      Path()
        ..moveTo(0, l)
        ..lineTo(0, 0)
        ..lineTo(l, 0)
        ..moveTo(w - l, 0)
        ..lineTo(w, 0)
        ..lineTo(w, l)
        ..moveTo(w, h - l)
        ..lineTo(w, h)
        ..lineTo(w - l, h)
        ..moveTo(l, h)
        ..lineTo(0, h)
        ..lineTo(0, h - l),
      p,
    );
  }

  @override
  bool shouldRepaint(_Brackets old) => old.color != color;
}

/// A backup file with a padlock that stamps on as [lock] goes 0 → 1.
class _BackupFile extends StatelessWidget {
  final double lock;

  const _BackupFile({required this.lock});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return SizedBox(
      width: 96,
      height: 104,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.topCenter,
        children: [
          Container(
            width: 62,
            height: 76,
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
            decoration: BoxDecoration(
              color: cs.primaryContainer,
              borderRadius: const BorderRadius.only(
                topLeft: Radius.circular(8),
                topRight: Radius.circular(20),
                bottomLeft: Radius.circular(8),
                bottomRight: Radius.circular(8),
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.10),
                  blurRadius: 10,
                  offset: const Offset(0, 4),
                ),
              ],
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final w in [36.0, 28.0, 40.0, 22.0]) ...[
                  GuideLine(
                    w,
                    height: 4,
                    color: cs.onPrimaryContainer.withValues(alpha: 0.35),
                  ),
                  const SizedBox(height: 6),
                ],
              ],
            ),
          ),
          Positioned(
            top: 84,
            child: Text(
              'vauleto.vlt',
              maxLines: 1,
              softWrap: false,
              style: theme.textTheme.labelSmall?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          ),
          Positioned(
            right: 8,
            top: 44,
            child: Transform.scale(
              scale: Curves.easeOutBack.transform(lock.clamp(0.0, 1.0)),
              child: Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: cs.primary,
                  shape: BoxShape.circle,
                  border: Border.all(color: cs.surface, width: 3),
                ),
                child: Icon(
                  LucideIcons.lockKeyhole,
                  size: 16,
                  color: cs.onPrimary,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// A round badge with an icon and a caption under it.
Widget _badge(
  BuildContext context,
  IconData icon,
  String caption,
  Color bg,
  Color fg,
  double p,
) {
  final theme = Theme.of(context);
  return Opacity(
    opacity: p.clamp(0.0, 1.0),
    child: Transform.translate(
      offset: Offset(0, 8 * (1 - p)),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 44,
            height: 44,
            decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
            child: Icon(icon, size: 22, color: fg),
          ),
          const SizedBox(height: 4),
          Text(
            caption,
            maxLines: 1,
            softWrap: false,
            style: theme.textTheme.labelSmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    ),
  );
}

// ─── The clips ───────────────────────────────────────────────────────────

/// Welcome: documents settle into a phone, a padlock closes on it, and
/// "no cloud" and "fingerprint" badges appear beside it.
class GuideWelcomeClip extends StatelessWidget {
  const GuideWelcomeClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3600),
        builder: (context, t) {
          final docs = [_passport, _licence, _bank];
          final vis = [
            for (var i = 0; i < 3; i++)
              guideSeg(t, 0.06 + i * 0.1, 0.24 + i * 0.1, Curves.easeOutCubic),
          ];
          final lock = guideSeg(t, 0.46, 0.6, Curves.linear);
          return Stack(
            children: [
              Positioned(
                left: 72,
                top: 7,
                child: GuidePhone(
                  width: 156,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(6, 18, 6, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.only(left: 4, bottom: 6),
                          child: Row(
                            children: [
                              const VauletoAppIcon(size: 16),
                              const SizedBox(width: 4),
                              Flexible(
                                child: Text(
                                  'Vauleto',
                                  maxLines: 1,
                                  softWrap: false,
                                  overflow: TextOverflow.ellipsis,
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                        _MiniList(docs: docs, vis: vis, width: 134),
                      ],
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 196,
                top: 150,
                child: Transform.scale(
                  scale: Curves.easeOutBack.transform(lock),
                  child: Container(
                    width: 52,
                    height: 52,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: cs.surfaceContainerLow,
                        width: 4,
                      ),
                    ),
                    child: Icon(
                      lock < 0.6
                          ? LucideIcons.lockKeyholeOpen
                          : LucideIcons.lockKeyhole,
                      size: 22,
                      color: cs.onPrimary,
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 10,
                top: 60,
                child: _badge(
                  context,
                  LucideIcons.cloudOff,
                  'No cloud',
                  cs.secondaryContainer,
                  cs.onSecondaryContainer,
                  guideSeg(t, 0.62, 0.74),
                ),
              ),
              Positioned(
                left: 240,
                top: 40,
                child: _badge(
                  context,
                  Icons.fingerprint_rounded,
                  'Only you',
                  cs.tertiaryContainer,
                  cs.onTertiaryContainer,
                  guideSeg(t, 0.7, 0.82),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Auto: a card is scanned, then its fields fill in one by one.
class GuideScanClip extends StatelessWidget {
  const GuideScanClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const fields = [
      ('Name', 'Jane Doe'),
      ('Passport number', 'X1234567'),
      ('Expires', '03 / 2031'),
    ];
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 4000),
        builder: (context, t) {
          final sweep = guideSeg(t, 0.06, 0.34, Curves.easeInOut);
          final read = guideSeg(t, 0.34, 0.4);
          final form = guideSeg(t, 0.36, 0.44, Curves.easeOutCubic);
          return Stack(
            children: [
              // The viewfinder with the card in it.
              Positioned(
                left: 8,
                top: 32,
                child: Container(
                  width: 132,
                  height: 156,
                  decoration: BoxDecoration(
                    color: const Color(0xFF1E1E1E),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      const _IdCard(),
                      CustomPaint(
                        size: const Size(116, 80),
                        painter: _Brackets(
                          Color.lerp(Colors.white, cs.primary, read)!,
                        ),
                      ),
                      if (sweep > 0 && sweep < 1)
                        Positioned(
                          top: 38 + 80 * sweep,
                          child: Container(
                            width: 112,
                            height: 2,
                            decoration: BoxDecoration(
                              color: cs.primary,
                              boxShadow: [
                                BoxShadow(
                                  color: cs.primary.withValues(alpha: 0.6),
                                  blurRadius: 8,
                                ),
                              ],
                            ),
                          ),
                        ),
                      Positioned(
                        bottom: 10,
                        child: Opacity(
                          opacity: read,
                          child: const GuideChip(
                            LucideIcons.scanText,
                            'Read',
                            strong: false,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: 142,
                top: 98,
                child: Opacity(
                  opacity: form,
                  child: Icon(
                    Icons.arrow_forward_rounded,
                    size: 20,
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              // The form filling in.
              Positioned(
                left: 166,
                top: 24,
                child: Opacity(
                  opacity: form,
                  child: Transform.translate(
                    offset: Offset(12 * (1 - form), 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            MockIconTile(
                              LucideIcons.bookUser,
                              color: cs.primary,
                              size: 24,
                            ),
                            const SizedBox(width: 6),
                            Text(
                              'Passport',
                              style: theme.textTheme.titleSmall?.copyWith(
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (var i = 0; i < fields.length; i++) ...[
                          _FieldCard(
                            label: fields[i].$1,
                            value: _typed(
                              fields[i].$2,
                              guideSeg(
                                t,
                                0.44 + i * 0.12,
                                0.54 + i * 0.12,
                                Curves.linear,
                              ),
                            ),
                            radius: joinedRadius(i, fields.length),
                            width: 126,
                            done: t >= 0.54 + i * 0.12,
                          ),
                          const SizedBox(height: joinedGap),
                        ],
                        const SizedBox(height: 8),
                        Opacity(
                          opacity: guideSeg(t, 0.82, 0.9),
                          child: Container(
                            width: 126,
                            height: 30,
                            alignment: Alignment.center,
                            decoration: ShapeDecoration(
                              color: cs.primary,
                              shape: const StadiumBorder(),
                            ),
                            child: Text(
                              'Save',
                              style: theme.textTheme.labelLarge?.copyWith(
                                color: cs.onPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// First run's "find and copy": type in search, the list narrows to one
/// card, swipe it right and tap Copy.
class GuideFindCopyClip extends StatelessWidget {
  const GuideFindCopyClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const listLeft = 25.0, listTop = 58.0;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 4600),
        builder: (context, t) {
          final query = _typed('pass', guideSeg(t, 0.06, 0.24, Curves.linear));
          final narrow = 1 - guideSeg(t, 0.24, 0.38);
          final dx = 110 * guideSeg(t, 0.46, 0.6, Curves.easeOutCubic);
          final press = guideSeg(t, 0.7, 0.8, Curves.linear);
          final finger = _lerpPath([
            (0.40, const Offset(listLeft + 60, listTop + 20)),
            (0.46, const Offset(listLeft + 60, listTop + 20)),
            (0.60, const Offset(listLeft + 170, listTop + 20)),
            (0.62, const Offset(listLeft + 170, listTop + 20)),
            (0.70, const Offset(listLeft + 27, listTop + 20)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: listLeft,
                top: 8,
                child: Container(
                  width: 250,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  decoration: ShapeDecoration(
                    color: cs.surfaceContainerHigh,
                    shape: const StadiumBorder(),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        LucideIcons.search,
                        size: 16,
                        color: cs.onSurfaceVariant,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        query.isEmpty ? 'Search' : query,
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: query.isEmpty
                              ? cs.onSurfaceVariant
                              : cs.onSurface,
                        ),
                      ),
                      if (t > 0.04 && t < 0.4)
                        Container(width: 1.5, height: 16, color: cs.primary),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: listLeft,
                top: listTop,
                child: _MiniList(
                  docs: const [_passport, _bank, _licence, _health],
                  vis: [1, narrow, narrow, narrow],
                  swipe: 0,
                  dx: dx,
                  start: [
                    _Action(Icons.copy_rounded, 'Copy', pressed: press > 0.3),
                    const _Action(Icons.share_rounded, 'Share'),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: listTop + 54,
                child: Center(
                  child: Opacity(
                    opacity: guideSeg(t, 0.78, 0.86),
                    child: const GuideChip(
                      Icons.check_rounded,
                      'Copied X1234567',
                    ),
                  ),
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity: guideSeg(t, 0.38, 0.44) * (1 - guideSeg(t, 0.84, 0.9)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Swipe a home card. Right: Copy and Share, tap Copy, "Copied".
/// Left: Edit and Delete, tap Delete, the card folds away, "Undo".
class GuideSwipeClip extends StatelessWidget {
  final bool toRight;

  const GuideSwipeClip({super.key, this.toRight = true});

  @override
  Widget build(BuildContext context) {
    const listLeft = 25.0, listTop = 36.0, rowY = listTop + 42 + 20;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3800),
        builder: (context, t) {
          final open = guideSeg(t, 0.12, 0.38, Curves.easeOutCubic);
          final press = guideSeg(t, 0.52, 0.62, Curves.linear);
          final close = guideSeg(t, 0.66, 0.8);
          final dir = toRight ? 1.0 : -1.0;
          final dx = dir * 110 * open * (toRight ? 1 - close : 1);
          final gone = toRight ? 1.0 : 1 - close;
          final startX = toRight ? listLeft + 60 : listLeft + 190;
          final target = toRight ? listLeft + 27 : listLeft + 250 - 27;
          final finger = _lerpPath([
            (0.10, Offset(startX, rowY)),
            (0.38, Offset(startX + dir * 110, rowY)),
            (0.42, Offset(startX + dir * 110, rowY)),
            (0.52, Offset(target, rowY)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: listLeft,
                top: listTop,
                child: _MiniList(
                  docs: const [_bank, _passport, _licence],
                  vis: [1, gone, 1],
                  swipe: 1,
                  dx: dx,
                  start: [
                    _Action(Icons.copy_rounded, 'Copy', pressed: press > 0.3),
                    const _Action(Icons.share_rounded, 'Share'),
                  ],
                  end: [
                    const _Action(Icons.edit_outlined, 'Edit'),
                    _Action(
                      Icons.delete_outline_rounded,
                      'Delete',
                      danger: true,
                      pressed: press > 0.3,
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 176,
                child: Center(
                  child: Opacity(
                    opacity: guideSeg(t, 0.7, 0.8),
                    child: toRight
                        ? const GuideChip(
                            Icons.check_rounded,
                            'Copied X1234567',
                          )
                        : const GuideChip(Icons.undo_rounded, 'Deleted · Undo'),
                  ),
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity: guideSeg(t, 0.04, 0.1) * (1 - guideSeg(t, 0.64, 0.7)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// In a document: tap a field, it turns to a tick and is copied.
class GuideCopyFieldClip extends StatelessWidget {
  const GuideCopyFieldClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    const left = 30.0, top = 52.0;
    const fields = [
      ('Name', 'Jane Doe'),
      ('Passport number', 'X1234567'),
      ('Expires', '03 / 2031'),
    ];
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3200),
        builder: (context, t) {
          final press = guideSeg(t, 0.36, 0.48, Curves.linear);
          final copied = t >= 0.44;
          final finger = _lerpPath([
            (0.08, const Offset(250, 200)),
            (0.34, const Offset(left + 150, top + 62)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: left,
                top: 14,
                child: Row(
                  children: [
                    MockIconTile(
                      LucideIcons.bookUser,
                      color: cs.primary,
                      size: 28,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'Passport',
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: left,
                top: top,
                child: Column(
                  children: [
                    for (var i = 0; i < fields.length; i++) ...[
                      _FieldCard(
                        label: fields[i].$1,
                        value: fields[i].$2,
                        radius: joinedRadius(i, fields.length),
                        copied: i == 1 && copied,
                      ),
                      const SizedBox(height: joinedGap),
                    ],
                  ],
                ),
              ),
              Positioned(
                left: 0,
                right: 0,
                top: 186,
                child: Center(
                  child: Opacity(
                    opacity: guideSeg(t, 0.5, 0.6),
                    child: const GuideChip(
                      LucideIcons.timer,
                      'Copied · clears in 30 s',
                    ),
                  ),
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity:
                    guideSeg(t, 0.04, 0.12) * (1 - guideSeg(t, 0.56, 0.64)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// The funnel: tap it, pick "Expiring", and the list narrows.
class GuideFilterClip extends StatelessWidget {
  const GuideFilterClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3800),
        builder: (context, t) {
          final press = guideSeg(t, 0.24, 0.34, Curves.linear);
          final on = t >= 0.3;
          final chip = guideSeg(t, 0.34, 0.44, Curves.easeOutCubic);
          final narrow = 1 - guideSeg(t, 0.5, 0.72);
          final finger = _lerpPath([
            (0.06, const Offset(150, 150)),
            (0.24, const Offset(256, 22)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: 25,
                top: 4,
                child: Row(
                  children: [
                    Container(
                      width: 206,
                      height: 36,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      decoration: ShapeDecoration(
                        color: cs.surfaceContainerHigh,
                        shape: const StadiumBorder(),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            LucideIcons.search,
                            size: 16,
                            color: cs.onSurfaceVariant,
                          ),
                          const SizedBox(width: 8),
                          Text(
                            'Search',
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    Container(
                      width: 36,
                      height: 36,
                      decoration: BoxDecoration(
                        color: on ? cs.primary : cs.surfaceContainerHigh,
                        shape: BoxShape.circle,
                      ),
                      child: Icon(
                        LucideIcons.funnel,
                        size: 16,
                        color: on ? cs.onPrimary : cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 25,
                top: 46,
                child: Opacity(
                  opacity: chip,
                  child: Transform.translate(
                    offset: Offset(0, -6 * (1 - chip)),
                    child: Container(
                      height: 26,
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      decoration: ShapeDecoration(
                        color: cs.secondaryContainer,
                        shape: const StadiumBorder(),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.check_rounded,
                            size: 14,
                            color: cs.onSecondaryContainer,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Expiring · 2',
                            style: theme.textTheme.labelMedium?.copyWith(
                              color: cs.onSecondaryContainer,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Positioned(
                left: 25,
                top: 80,
                child: _MiniList(
                  docs: const [_passport, _bank, _licence, _health],
                  vis: [1, narrow, 1, narrow],
                  itemHeight: 32,
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity:
                    guideSeg(t, 0.02, 0.08) * (1 - guideSeg(t, 0.36, 0.42)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Present: ⋮ → Present, and the card fills a black screen.
class GuidePresentClip extends StatelessWidget {
  const GuidePresentClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // The phone's screen starts at (89, 12) on the stage and is 122 × 196.
    const sx = 89.0, sy = 12.0, sw = 122.0, sh = 196.0;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3800),
        builder: (context, t) {
          final menu = guideSeg(t, 0.2, 0.28) * (1 - guideSeg(t, 0.46, 0.5));
          final present = guideSeg(t, 0.5, 0.7, Curves.easeInOutCubic);
          final finger = _lerpPath([
            (0.04, const Offset(250, 180)),
            (0.12, const Offset(sx + sw - 12, sy + 22)),
            (0.30, const Offset(sx + sw - 12, sy + 22)),
            (0.38, const Offset(sx + 80, sy + 82)),
          ], t);
          final tap1 = guideSeg(t, 0.12, 0.2, Curves.linear);
          final tap2 = guideSeg(t, 0.38, 0.46, Curves.linear);
          // The card: from its place on the page to the middle of the screen.
          final cardW = lerpDouble(104, 118, present)!;
          final cardH = cardW * 66 / 104;
          final cardTop = lerpDouble(36, (sh - cardH) / 2, present)!;
          return Stack(
            children: [
              Positioned(
                left: 84,
                top: 7,
                child: GuidePhone(
                  child: Stack(
                    children: [
                      // The document page.
                      Positioned(
                        left: 8,
                        right: 6,
                        top: 14,
                        child: Row(
                          children: [
                            Icon(
                              Icons.arrow_back_rounded,
                              size: 14,
                              color: cs.onSurface,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'Passport',
                                style: theme.textTheme.labelMedium?.copyWith(
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Icon(
                              LucideIcons.ellipsisVertical,
                              size: 14,
                              color: cs.onSurface,
                            ),
                          ],
                        ),
                      ),
                      Positioned(
                        left: 9,
                        top: 112,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            for (var i = 0; i < 3; i++) ...[
                              Container(
                                width: 104,
                                height: 22,
                                decoration: BoxDecoration(
                                  color: cs.surfaceContainerHigh,
                                  borderRadius: BorderRadius.vertical(
                                    top: Radius.circular(i == 0 ? 12 : 3),
                                    bottom: Radius.circular(i == 2 ? 12 : 3),
                                  ),
                                ),
                                padding: const EdgeInsets.only(left: 8),
                                alignment: Alignment.centerLeft,
                                child: GuideLine(40.0 + 14 * (i % 2)),
                              ),
                              const SizedBox(height: joinedGap),
                            ],
                          ],
                        ),
                      ),
                      // Present mode on top.
                      Positioned.fill(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: present),
                        ),
                      ),
                      Positioned(
                        left: (sw - cardW) / 2,
                        top: cardTop,
                        child: _IdCard(width: cardW, height: cardH),
                      ),
                      Positioned(
                        left: 0,
                        right: 0,
                        bottom: 14,
                        child: Center(
                          child: Opacity(
                            opacity: guideSeg(t, 0.72, 0.82),
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 5,
                              ),
                              decoration: ShapeDecoration(
                                color: Colors.white.withValues(alpha: 0.16),
                                shape: const StadiumBorder(),
                              ),
                              child: Text(
                                'Hold to exit',
                                style: theme.textTheme.labelSmall?.copyWith(
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      // The ⋮ menu.
                      Positioned(
                        right: 6,
                        top: 30,
                        child: Opacity(
                          opacity: menu,
                          child: Transform.scale(
                            alignment: Alignment.topRight,
                            scale: 0.9 + 0.1 * menu,
                            child: Container(
                              width: 88,
                              padding: const EdgeInsets.symmetric(vertical: 4),
                              decoration: BoxDecoration(
                                color: cs.surfaceContainer,
                                borderRadius: BorderRadius.circular(12),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.18),
                                    blurRadius: 10,
                                  ),
                                ],
                              ),
                              child: Column(
                                children: [
                                  for (final (label, hot) in [
                                    ('Share', false),
                                    ('Export', false),
                                    ('Present', true),
                                  ])
                                    Container(
                                      height: 22,
                                      margin: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                      ),
                                      padding: const EdgeInsets.only(left: 8),
                                      alignment: Alignment.centerLeft,
                                      decoration: BoxDecoration(
                                        color: hot && tap2 > 0
                                            ? cs.primaryContainer
                                            : null,
                                        borderRadius: BorderRadius.circular(8),
                                      ),
                                      child: Text(
                                        label,
                                        style: theme.textTheme.labelSmall
                                            ?.copyWith(
                                              fontWeight: hot
                                                  ? FontWeight.w700
                                                  : null,
                                            ),
                                      ),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              _finger(
                finger,
                press: t < 0.3 ? tap1 : tap2,
                opacity: guideSeg(t, 0.0, 0.06) * (1 - guideSeg(t, 0.46, 0.52)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Share safely: drag a black box over the number, then tick only the
/// parts to send.
class GuideMaskShareClip extends StatelessWidget {
  const GuideMaskShareClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    // The card's number sits at (73, 78)–(149, 92) on the stage.
    const cardLeft = 10.0, cardTop = 46.0;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 4200),
        builder: (context, t) {
          final mask = guideSeg(t, 0.14, 0.4, Curves.easeInOut);
          final sheet = guideSeg(t, 0.46, 0.56, Curves.easeOutCubic);
          final finger = _lerpPath([
            (0.04, const Offset(110, 190)),
            (0.14, const Offset(cardLeft + 57, cardTop + 46)),
            (0.40, const Offset(cardLeft + 143, cardTop + 46)),
          ], t);
          final items = [
            ('Details', 0.58),
            ('Front photo', 0.66),
            ('Back photo', 2.0),
          ];
          return Stack(
            children: [
              Positioned(
                left: cardLeft,
                top: cardTop - 30,
                child: GuideChip(
                  mask < 1 ? LucideIcons.squareDashed : Icons.check_rounded,
                  mask < 1 ? 'Mask' : 'Masked',
                  strong: false,
                ),
              ),
              Positioned(
                left: cardLeft,
                top: cardTop,
                child: Stack(
                  children: [
                    const _IdCard(
                      width: 156,
                      height: 99,
                      number: 'X 1234 5678',
                    ),
                    Positioned(
                      left: 55,
                      top: 37,
                      child: Container(
                        width: 88 * mask,
                        height: 18,
                        color: Colors.black,
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: cardLeft,
                top: cardTop + 108,
                child: Opacity(
                  opacity: guideSeg(t, 0.4, 0.5),
                  child: Text(
                    'Your original stays as it is',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              // The share sheet.
              Positioned(
                left: 178 + 20 * (1 - sheet),
                top: 20,
                child: Opacity(
                  opacity: sheet,
                  child: Container(
                    width: 114,
                    padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainer,
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(
                        color: cs.outlineVariant.withValues(alpha: 0.6),
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Share',
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                        const SizedBox(height: 6),
                        for (final (label, at) in items)
                          Padding(
                            padding: const EdgeInsets.symmetric(vertical: 3),
                            child: Row(
                              children: [
                                Icon(
                                  t >= at
                                      ? Icons.check_box_rounded
                                      : Icons.check_box_outline_blank_rounded,
                                  size: 16,
                                  color: t >= at
                                      ? cs.primary
                                      : cs.onSurfaceVariant,
                                ),
                                const SizedBox(width: 5),
                                Expanded(
                                  child: Text(
                                    label,
                                    maxLines: 1,
                                    softWrap: false,
                                    overflow: TextOverflow.ellipsis,
                                    style: theme.textTheme.labelSmall,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        const SizedBox(height: 8),
                        Transform.scale(
                          scale:
                              1 +
                              0.06 *
                                  math.sin(
                                    math.pi *
                                        guideSeg(t, 0.76, 0.88, Curves.linear),
                                  ),
                          child: Container(
                            height: 28,
                            alignment: Alignment.center,
                            decoration: ShapeDecoration(
                              color: cs.primary,
                              shape: const StadiumBorder(),
                            ),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.center,
                              children: [
                                Icon(
                                  Icons.share_rounded,
                                  size: 13,
                                  color: cs.onPrimary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  'Share',
                                  style: theme.textTheme.labelMedium?.copyWith(
                                    color: cs.onPrimary,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
              _finger(
                finger,
                opacity: guideSeg(t, 0.0, 0.08) * (1 - guideSeg(t, 0.4, 0.46)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A small phone whose screen locks: list, then padlock and fingerprint.
class _LockingPhone extends StatelessWidget {
  final double lock;
  final double width;
  final double height;
  final double touch;

  const _LockingPhone({
    required this.lock,
    this.width = 104,
    this.height = 160,
    this.touch = 0,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuidePhone(
      width: width,
      height: height,
      child: Stack(
        children: [
          Positioned(
            left: 5,
            top: 18,
            child: _MiniList(
              docs: const [_passport, _bank, _licence],
              width: width - 20,
              itemHeight: 28,
            ),
          ),
          Positioned.fill(
            child: Opacity(
              opacity: lock,
              child: ColoredBox(
                color: cs.surface,
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Transform.scale(
                      scale: 0.8 + 0.2 * lock,
                      child: Icon(
                        lock < 1
                            ? LucideIcons.lockKeyholeOpen
                            : LucideIcons.lockKeyhole,
                        size: 28,
                        color: cs.primary,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Locked',
                      style: theme.textTheme.labelSmall?.copyWith(
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Color.lerp(
                          cs.surfaceContainerHigh,
                          cs.primaryContainer,
                          touch,
                        ),
                        border: Border.all(
                          color: cs.primary.withValues(
                            alpha: 0.3 + 0.7 * touch,
                          ),
                          width: 1.5,
                        ),
                      ),
                      child: Icon(
                        Icons.fingerprint_rounded,
                        size: 22,
                        color: cs.primary,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Keep it safe: the app locks when you leave it, and a backup file comes
/// out of the phone with a padlock on it.
class GuideKeepSafeClip extends StatelessWidget {
  const GuideKeepSafeClip({super.key});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 4200),
        builder: (context, t) {
          final lock = guideSeg(t, 0.12, 0.32);
          final out = guideSeg(t, 0.46, 0.66, Curves.easeOutCubic);
          final stamp = guideSeg(t, 0.68, 0.8, Curves.linear);
          return Stack(
            children: [
              Positioned(left: 34, top: 30, child: _LockingPhone(lock: lock)),
              // A dashed trail from phone to file.
              Positioned(
                left: 146,
                top: 104,
                child: Opacity(
                  opacity: out,
                  child: Row(
                    children: [
                      for (var i = 0; i < 4; i++)
                        Container(
                          width: 6,
                          height: 3,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: cs.outlineVariant,
                            borderRadius: BorderRadius.circular(2),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              Positioned(
                left: lerpDouble(100, 186, out),
                top: 58,
                child: Opacity(
                  opacity: out,
                  child: Transform.scale(
                    scale: 0.6 + 0.4 * out,
                    child: _BackupFile(lock: stamp),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Lock: leave the app, come back, and it asks for your fingerprint.
class GuideUnlockClip extends StatelessWidget {
  const GuideUnlockClip({super.key});

  @override
  Widget build(BuildContext context) {
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3800),
        builder: (context, t) {
          final leave = guideSeg(t, 0.18, 0.32);
          final back = guideSeg(t, 0.4, 0.54, Curves.easeOutCubic);
          final away = leave * (1 - back);
          final press = guideSeg(t, 0.66, 0.78, Curves.linear);
          // The phone is 132 × 206 at (84, 7); the fingerprint is at its
          // centre, 41 px below the middle.
          final finger = _lerpPath([
            (0.54, const Offset(250, 200)),
            (0.66, const Offset(150, 151)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: 84,
                top: 7,
                child: Opacity(
                  opacity: 1 - 0.8 * away,
                  child: Transform.scale(
                    scale: 1 - 0.25 * away,
                    child: _LockingPhone(
                      lock: back,
                      width: 132,
                      height: 206,
                      touch: guideSeg(t, 0.72, 0.84),
                    ),
                  ),
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity: guideSeg(t, 0.54, 0.6) * (1 - guideSeg(t, 0.84, 0.9)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// Backup: type a password, tap Create backup, a locked file appears.
class GuideBackupClip extends StatelessWidget {
  const GuideBackupClip({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideStage(
      child: GuideClip(
        duration: const Duration(milliseconds: 3800),
        builder: (context, t) {
          final dots = (8 * guideSeg(t, 0.06, 0.3, Curves.linear)).round();
          final press = guideSeg(t, 0.36, 0.46, Curves.linear);
          final file = guideSeg(t, 0.48, 0.6, Curves.easeOutBack);
          final stamp = guideSeg(t, 0.62, 0.74, Curves.linear);
          final finger = _lerpPath([
            (0.26, const Offset(120, 200)),
            (0.36, const Offset(86, 136)),
          ], t);
          return Stack(
            children: [
              Positioned(
                left: 14,
                top: 52,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Backup password',
                      style: theme.textTheme.labelSmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Container(
                      width: 148,
                      height: 38,
                      padding: const EdgeInsets.symmetric(horizontal: 12),
                      alignment: Alignment.centerLeft,
                      decoration: BoxDecoration(
                        border: Border.all(
                          color: dots > 0 && dots < 8 ? cs.primary : cs.outline,
                        ),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: Row(
                        children: [
                          for (var i = 0; i < dots; i++)
                            Container(
                              width: 7,
                              height: 7,
                              margin: const EdgeInsets.only(right: 5),
                              decoration: BoxDecoration(
                                color: cs.onSurface,
                                shape: BoxShape.circle,
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    Container(
                      width: 148,
                      height: 34,
                      alignment: Alignment.center,
                      decoration: ShapeDecoration(
                        color: press > 0 && press < 1
                            ? Color.lerp(cs.primary, cs.onPrimary, 0.15)
                            : cs.primary,
                        shape: const StadiumBorder(),
                      ),
                      child: Text(
                        'Create backup',
                        style: theme.textTheme.labelLarge?.copyWith(
                          color: cs.onPrimary,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Positioned(
                left: 186,
                top: 50,
                child: Opacity(
                  opacity: file.clamp(0.0, 1.0),
                  child: Transform.scale(
                    scale: 0.7 + 0.3 * file,
                    child: _BackupFile(lock: stamp),
                  ),
                ),
              ),
              Positioned(
                left: 150,
                right: 0,
                top: 172,
                child: Center(
                  child: Opacity(
                    opacity: guideSeg(t, 0.78, 0.88),
                    child: const GuideChip(Icons.check_rounded, 'Encrypted'),
                  ),
                ),
              ),
              _finger(
                finger,
                press: press,
                opacity: guideSeg(t, 0.26, 0.3) * (1 - guideSeg(t, 0.46, 0.52)),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// A small QR code, drawn from a fixed pattern.
class _Qr extends CustomPainter {
  final Color color;

  _Qr(this.color);

  static const _bits = [
    0x0F5, 0x0A3, 0x15C, 0x0E9, 0x136, 0x0CB, 0x174, 0x09D, 0x1A6, //
  ];

  @override
  void paint(Canvas canvas, Size size) {
    const n = 11;
    final c = size.width / n;
    final p = Paint()..color = color;
    void finder(int x, int y) {
      canvas.drawRect(Rect.fromLTWH(x * c, y * c, 3 * c, 3 * c), p);
    }

    finder(0, 0);
    finder(n - 3, 0);
    finder(0, n - 3);
    for (var y = 0; y < n; y++) {
      for (var x = 0; x < n; x++) {
        final inFinder =
            (x < 4 && y < 4) || (x >= n - 4 && y < 4) || (x < 4 && y >= n - 4);
        if (inFinder) continue;
        if ((_bits[(x + y) % _bits.length] >> ((x * 3 + y) % 9)) & 1 == 1) {
          canvas.drawRect(Rect.fromLTWH(x * c, y * c, c, c), p);
        }
      }
    }
  }

  @override
  bool shouldRepaint(_Qr old) => old.color != color;
}

/// Browser link. [pairing]: the phone scans the code in the browser and
/// both say connected. Otherwise: a field travels from the phone over
/// Wi-Fi and lands in a website's form.
class GuideLinkClip extends StatelessWidget {
  final bool pairing;

  const GuideLinkClip({super.key, this.pairing = false});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return GuideStage(
      child: GuideClip(
        duration: Duration(milliseconds: pairing ? 3800 : 4000),
        builder: (context, t) {
          final linked = pairing ? guideSeg(t, 0.5, 0.6) : 1.0;
          final flow = pairing
              ? guideSeg(t, 0.6, 0.7)
              : guideSeg(t, 0.18, 0.26) * (1 - guideSeg(t, 0.74, 0.82));
          final typed = pairing
              ? ''
              : _typed('X1234567', guideSeg(t, 0.4, 0.62, Curves.linear));
          final sendPress = guideSeg(t, 0.08, 0.18, Curves.linear);
          final scan = guideSeg(t, 0.08, 0.42, Curves.easeInOut);
          return Stack(
            children: [
              // Laptop.
              Positioned(
                left: 142,
                top: 44,
                child: Column(
                  children: [
                    Container(
                      width: 146,
                      height: 100,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: cs.surfaceContainerHighest,
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: cs.outlineVariant),
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(6),
                        child: ColoredBox(
                          color: cs.surface,
                          child: Column(
                            children: [
                              Container(
                                height: 12,
                                color: cs.surfaceContainerHigh,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 4,
                                ),
                                child: Row(
                                  children: [
                                    for (var i = 0; i < 3; i++)
                                      Container(
                                        width: 4,
                                        height: 4,
                                        margin: const EdgeInsets.only(right: 3),
                                        decoration: BoxDecoration(
                                          color: cs.outline,
                                          shape: BoxShape.circle,
                                        ),
                                      ),
                                    const Spacer(),
                                    VauletoAppIcon(size: 9, color: cs.primary),
                                  ],
                                ),
                              ),
                              Expanded(
                                child: Padding(
                                  padding: const EdgeInsets.all(8),
                                  // Scaled down rather than cut off if a
                                  // font runs wide.
                                  child: FittedBox(
                                    fit: BoxFit.scaleDown,
                                    alignment: Alignment.topLeft,
                                    child: SizedBox(
                                      width: 122,
                                      child: pairing
                                          ? _pairScreen(theme, linked)
                                          : _formScreen(theme, typed),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      width: 166,
                      height: 7,
                      decoration: BoxDecoration(
                        color: cs.outlineVariant,
                        borderRadius: const BorderRadius.vertical(
                          bottom: Radius.circular(6),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              // Phone.
              Positioned(
                left: 14,
                top: 38,
                child: GuidePhone(
                  width: 96,
                  height: 150,
                  screen: pairing && linked < 1
                      ? const Color(0xFF1E1E1E)
                      : null,
                  child: pairing
                      ? _phoneScan(cs, scan, linked)
                      : _phoneField(theme, sendPress),
                ),
              ),
              // Wi-Fi and the data flowing across.
              Positioned(
                left: 113,
                top: 70,
                child: Opacity(
                  opacity: math.max(flow, 0.0),
                  child: Icon(LucideIcons.wifi, size: 16, color: cs.primary),
                ),
              ),
              for (var i = 0; i < 3; i++)
                Builder(
                  builder: (context) {
                    final p = (t * 3 + i / 3) % 1;
                    return Positioned(
                      left: 112 + 30 * p - 3,
                      top: 106 - 8 * math.sin(math.pi * p) - 3,
                      child: Opacity(
                        opacity: flow * math.sin(math.pi * p),
                        child: Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            color: cs.primary,
                            shape: BoxShape.circle,
                          ),
                        ),
                      ),
                    );
                  },
                ),
              if (!pairing)
                _finger(
                  const Offset(14 + 5 + 72, 38 + 5 + 58),
                  press: sendPress,
                  opacity:
                      guideSeg(t, 0.0, 0.06) * (1 - guideSeg(t, 0.2, 0.26)),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _phoneField(ThemeData theme, double press) {
    final cs = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(5, 20, 5, 0),
      child: Column(
        children: [
          _FieldCard(
            label: 'Name',
            value: 'Jane',
            radius: joinedRadius(0, 2),
            width: 76,
          ),
          const SizedBox(height: joinedGap),
          Container(
            width: 76,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 6),
            decoration: BoxDecoration(
              color: press > 0.3
                  ? cs.primaryContainer
                  : cs.surfaceContainerHigh,
              borderRadius: joinedRadius(1, 2),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Number',
                        style: theme.textTheme.labelSmall?.copyWith(
                          fontSize: 9,
                          height: 1.1,
                        ),
                      ),
                      Text(
                        'X123…',
                        maxLines: 1,
                        style: theme.textTheme.labelMedium?.copyWith(
                          fontWeight: FontWeight.w700,
                          height: 1.2,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(LucideIcons.send, size: 12, color: cs.primary),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _phoneScan(ColorScheme cs, double scan, double linked) {
    // The screen is 86 × 140; the frame is 64 × 64 in its middle.
    return Stack(
      alignment: Alignment.center,
      children: [
        Positioned.fill(
          child: Opacity(
            opacity: 1 - linked,
            child: Stack(
              children: [
                Center(
                  child: CustomPaint(
                    size: const Size(64, 64),
                    painter: _Brackets(Colors.white),
                  ),
                ),
                Positioned(
                  left: 15,
                  top: 40 + 58 * scan,
                  child: Container(
                    width: 56,
                    height: 2,
                    decoration: BoxDecoration(
                      color: cs.primary,
                      boxShadow: [
                        BoxShadow(
                          color: cs.primary.withValues(alpha: 0.6),
                          blurRadius: 6,
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Opacity(
          opacity: linked,
          child: Icon(Icons.check_circle_rounded, size: 34, color: cs.primary),
        ),
      ],
    );
  }

  Widget _pairScreen(ThemeData theme, double linked) {
    final cs = theme.colorScheme;
    return Stack(
      alignment: Alignment.center,
      children: [
        Opacity(
          opacity: 1 - linked,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              CustomPaint(size: const Size(46, 46), painter: _Qr(cs.onSurface)),
              const SizedBox(height: 4),
              Text(
                'Pair with phone',
                style: theme.textTheme.labelSmall?.copyWith(fontSize: 9),
              ),
            ],
          ),
        ),
        Opacity(
          opacity: linked,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.check_circle_rounded, size: 28, color: cs.primary),
              const SizedBox(height: 4),
              Text(
                'Connected',
                style: theme.textTheme.labelSmall?.copyWith(
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _formScreen(ThemeData theme, String typed) {
    final cs = theme.colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        GuideLine(60, height: 5),
        const SizedBox(height: 8),
        Text(
          'Passport number',
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9,
            color: cs.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        Container(
          height: 22,
          padding: const EdgeInsets.symmetric(horizontal: 6),
          decoration: BoxDecoration(
            border: Border.all(
              color: typed.isNotEmpty ? cs.primary : cs.outline,
            ),
            borderRadius: BorderRadius.circular(5),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  typed,
                  maxLines: 1,
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              if (typed.length == 8)
                Icon(Icons.check_rounded, size: 12, color: cs.primary),
            ],
          ),
        ),
        const SizedBox(height: 6),
        GuideLine(44, height: 5),
      ],
    );
  }
}
