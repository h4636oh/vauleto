import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'entry_icon.dart';
import '../theme/expressive_shapes.dart';
import 'motion.dart';

/// Bottom sheet to choose a document's icon and colour. Changes apply live
/// through [onChanged]; a null colour means "theme default".
class IconColourPicker extends StatefulWidget {
  final String? iconName;
  final String? accentHex;
  final void Function(String? iconName, String? accentHex) onChanged;

  const IconColourPicker({
    super.key,
    required this.iconName,
    required this.accentHex,
    required this.onChanged,
  });

  static Future<void> show(
    BuildContext context, {
    required String? iconName,
    required String? accentHex,
    required void Function(String? iconName, String? accentHex) onChanged,
  }) {
    return showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.72,
        minChildSize: 0.4,
        maxChildSize: 0.95,
        builder: (ctx, controller) => IconColourPicker(
          iconName: iconName,
          accentHex: accentHex,
          onChanged: onChanged,
        )._withController(controller),
      ),
    );
  }

  Widget _withController(ScrollController c) => _ScrollScope(controller: c, child: this);

  @override
  State<IconColourPicker> createState() => _IconColourPickerState();
}

class _ScrollScope extends InheritedWidget {
  final ScrollController controller;
  const _ScrollScope({required this.controller, required super.child});
  @override
  bool updateShouldNotify(_ScrollScope old) => old.controller != controller;
}

class _IconColourPickerState extends State<IconColourPicker> {
  late String? _icon = widget.iconName;
  late String? _hex = widget.accentHex;
  bool _customOpen = false;
  late HSVColor _hsv;
  final _hexController = TextEditingController();

  @override
  void initState() {
    super.initState();
    final start = parseAccentColor(_hex) ?? const Color(0xFFFA6E5A);
    _hsv = HSVColor.fromColor(start);
    _hexController.text = colorToHex(start).substring(1);
    _customOpen = _hex != null && !kEntryAccentPresets.contains(_hex!.toUpperCase());
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _emit() => widget.onChanged(_icon, _hex);

  void _setIcon(String name) {
    VauletoMotion.selectionHaptic();
    setState(() => _icon = name);
    _emit();
  }

  void _setHex(String? hex, {bool syncHsv = true}) {
    setState(() {
      _hex = hex;
      if (hex != null && syncHsv) {
        final c = parseAccentColor(hex)!;
        _hsv = HSVColor.fromColor(c);
        _hexController.text = hex.substring(1);
      }
    });
    _emit();
  }

  void _setHsv(HSVColor hsv) {
    final hex = colorToHex(hsv.toColor());
    setState(() {
      _hsv = hsv;
      _hex = hex;
      _hexController.text = hex.substring(1);
    });
    _emit();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final accent = parseAccentColor(_hex) ?? cs.primary;
    final controller = context.dependOnInheritedWidgetOfExactType<_ScrollScope>()?.controller;
    final isCustom = _hex != null && !kEntryAccentPresets.contains(_hex!.toUpperCase());

    return ListView(
      controller: controller,
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 32),
      children: [
        Center(
          child: AnimatedContainer(
            duration: VauletoMotion.normal,
            curve: Curves.easeOutCubic,
            width: 72,
            height: 72,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.16),
              borderRadius: BorderRadius.circular(22),
            ),
            child: AnimatedSwitcher(
              duration: VauletoMotion.normal,
              switchInCurve: Curves.easeOutBack,
              transitionBuilder: (c, a) => ScaleTransition(scale: a, child: c),
              child: Icon(entryIconData(_icon), key: ValueKey(_icon), color: accent, size: 34),
            ),
          ),
        ),
        const SizedBox(height: 20),
        _title(context, 'Colour'),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            _Dot(
              color: cs.primary,
              selected: _hex == null,
              tooltip: 'Theme colour',
              onTap: () => _setHex(null),
              child: Icon(Icons.auto_awesome_rounded, size: 14, color: cs.onPrimary),
            ),
            for (final hex in kEntryAccentPresets)
              _Dot(
                color: parseAccentColor(hex)!,
                selected: _hex?.toUpperCase() == hex,
                onTap: () {
                  VauletoMotion.selectionHaptic();
                  _setHex(hex);
                },
              ),
            _Dot(
              gradient: const SweepGradient(colors: [
                Colors.red,
                Colors.yellow,
                Colors.green,
                Colors.cyan,
                Colors.blue,
                Colors.purple,
                Colors.red,
              ]),
              selected: isCustom || _customOpen,
              tooltip: 'Custom colour',
              onTap: () {
                VauletoMotion.selectionHaptic();
                setState(() => _customOpen = !_customOpen);
              },
              child: const Icon(Icons.tune_rounded, size: 14, color: Colors.white),
            ),
          ],
        ),
        AnimatedSize(
          duration: VauletoMotion.normal,
          curve: Curves.easeOutCubic,
          alignment: Alignment.topCenter,
          child: !_customOpen
              ? const SizedBox(width: double.infinity)
              : Padding(
                  padding: const EdgeInsets.only(top: 16),
                  child: Column(
                    children: [
                      _GradientSlider(
                        label: 'Hue',
                        value: _hsv.hue / 360,
                        colors: [
                          for (var h = 0; h <= 360; h += 60) HSVColor.fromAHSV(1, h.toDouble(), 1, 1).toColor(),
                        ],
                        onChanged: (v) => _setHsv(_hsv.withHue(v * 360)),
                      ),
                      _GradientSlider(
                        label: 'Saturation',
                        value: _hsv.saturation,
                        colors: [_hsv.withSaturation(0).toColor(), _hsv.withSaturation(1).toColor()],
                        onChanged: (v) => _setHsv(_hsv.withSaturation(v)),
                      ),
                      _GradientSlider(
                        label: 'Brightness',
                        value: _hsv.value,
                        colors: [Colors.black, _hsv.withValue(1).toColor()],
                        onChanged: (v) => _setHsv(_hsv.withValue(v)),
                      ),
                      const SizedBox(height: 8),
                      TextField(
                        controller: _hexController,
                        maxLength: 6,
                        textCapitalization: TextCapitalization.characters,
                        inputFormatters: [FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]'))],
                        decoration: InputDecoration(
                          prefixText: '#',
                          counterText: '',
                          labelText: 'Hex',
                          prefixIcon: Padding(
                            padding: const EdgeInsets.all(12),
                            child: CircleAvatar(radius: 10, backgroundColor: accent),
                          ),
                        ),
                        onChanged: (v) {
                          if (v.length == 6) _setHex('#${v.toUpperCase()}', syncHsv: true);
                        },
                      ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 24),
        for (final entry in kEntryIconGroups.entries) ...[
          _title(context, entry.key),
          GridView.count(
            crossAxisCount: 6,
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            mainAxisSpacing: 8,
            crossAxisSpacing: 8,
            children: [
              for (final (name, icon) in entry.value)
                _IconCell(
                  icon: icon,
                  selected: (_icon ?? 'wallet') == name,
                  color: accent,
                  onTap: () => _setIcon(name),
                ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ],
    );
  }

  Widget _title(BuildContext context, String text) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Text(
        text,
        style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700),
      ),
    );
  }
}

class _IconCell extends StatelessWidget {
  final IconData icon;
  final bool selected;
  final Color color;
  final VoidCallback onTap;
  const _IconCell({required this.icon, required this.selected, required this.color, required this.onTap});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: VauletoMotion.fast,
      curve: Curves.easeOutCubic,
      decoration: BoxDecoration(
        color: selected ? color.withValues(alpha: 0.18) : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(selected ? 14 : 24),
        border: Border.all(color: selected ? color : Colors.transparent, width: 1.5),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Icon(icon, size: 22, color: selected ? color : cs.onSurfaceVariant),
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  final Color? color;
  final Gradient? gradient;
  final bool selected;
  final VoidCallback onTap;
  final String? tooltip;
  final Widget? child;
  const _Dot({
    this.color,
    this.gradient,
    required this.selected,
    required this.onTap,
    this.tooltip,
    this.child,
  });

  @override
  Widget build(BuildContext context) {
    final ring = color ?? Theme.of(context).colorScheme.outline;
    final dot = GestureDetector(
      onTap: onTap,
      child: AnimatedContainer(
        duration: VauletoMotion.fast,
        curve: Curves.easeOutCubic,
        width: 38,
        height: 38,
        padding: EdgeInsets.all(selected ? 4 : 0),
        // Selected, the swatch morphs into a cookie inside a ring: the
        // choice shows by shape, not only by the tick.
        decoration: ShapeDecoration(
          shape: CircleBorder(side: BorderSide(color: selected ? ring : Colors.transparent, width: 2)),
        ),
        child: AnimatedContainer(
          duration: VauletoMotion.fast,
          curve: Curves.easeOutCubic,
          decoration: ShapeDecoration(
            color: gradient == null ? color : null,
            gradient: gradient,
            shape: selected ? PolarBorder.cookie9 : PolarBorder.circle,
          ),
          child: selected && child == null
              ? const Icon(Icons.check_rounded, size: 16, color: Colors.white)
              : (child == null ? null : Center(child: child)),
        ),
      ),
    );
    return tooltip == null ? dot : Tooltip(message: tooltip!, child: dot);
  }
}

/// A slider whose track is a colour gradient.
class _GradientSlider extends StatelessWidget {
  final String label;
  final double value;
  final List<Color> colors;
  final ValueChanged<double> onChanged;
  const _GradientSlider({
    required this.label,
    required this.value,
    required this.colors,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: theme.textTheme.labelMedium),
          const SizedBox(height: 6),
          LayoutBuilder(
            builder: (context, box) {
              const thumb = 26.0;
              final w = box.maxWidth;
              void update(double dx) => onChanged(((dx - thumb / 2) / (w - thumb)).clamp(0.0, 1.0));
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => update(d.localPosition.dx),
                onHorizontalDragUpdate: (d) => update(d.localPosition.dx),
                child: SizedBox(
                  height: thumb,
                  child: Stack(
                    alignment: Alignment.centerLeft,
                    children: [
                      Container(
                        height: 14,
                        margin: const EdgeInsets.symmetric(horizontal: thumb / 2 - 4),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(colors: colors),
                          borderRadius: BorderRadius.circular(7),
                        ),
                      ),
                      Positioned(
                        left: value.clamp(0.0, 1.0) * (w - thumb),
                        child: Container(
                          width: thumb,
                          height: thumb,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 4)],
                            border: Border.all(color: Colors.black12),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ],
      ),
    );
  }
}
