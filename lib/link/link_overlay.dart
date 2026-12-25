import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../screens/link_screen.dart';
import 'link_server.dart';

/// App-wide Browser link UI: a "(browser) connected" snackbar with Disconnect
/// when a paired browser connects, Allow / Deny cards for browsers set to
/// "Ask before connecting", a small round link icon while browsers are
/// connected (tap it for the connected browsers, Disconnect and the Browser
/// link settings) and a snackbar for each value sent.
/// Install once:
/// `MaterialApp(navigatorKey: key, builder: (context, child) => LinkOverlay(navigatorKey: key, child: child!))`.
/// The overlay sits above the Navigator, so its popup is shown through
/// [navigatorKey]. Without an overlay, approvals are only answered on the
/// Browser link screen.
class LinkOverlay extends StatefulWidget {
  const LinkOverlay({super.key, required this.child, required this.navigatorKey, this.server, this.openSettings});

  final Widget child;

  /// The app's root navigator: the connected-browsers popup is a dialog on it.
  final GlobalKey<NavigatorState> navigatorKey;
  final LinkServer? server;

  /// Opens the Browser link settings (default: pushes [LinkScreen]).
  final void Function(NavigatorState navigator)? openSettings;

  static int _mounted = 0;

  /// Whether an overlay is in the tree (LinkScreen then skips its own cards).
  static bool get isMounted => _mounted > 0;

  @override
  State<LinkOverlay> createState() => _LinkOverlayState();
}

class _LinkOverlayState extends State<LinkOverlay> {
  StreamSubscription<LinkEvent>? _sub;
  LinkServer get _server => widget.server ?? LinkServer.instance;
  bool _popupOpen = false;
  int _snackBars = 0;

  /// Where the icon rests: which side, and how far up (0 = lowest spot,
  /// 1 = highest). Dragged by the user, snapped to a side, remembered.
  bool _right = false;
  double _up = 0;

  /// While dragging: the icon's top-left in overlay coordinates.
  Offset? _drag;

  static const _prefsKey = 'link_badge_position_v1';

  @override
  void initState() {
    super.initState();
    LinkOverlay._mounted++;
    _loadPosition();
    _sub = _server.events.listen((e) {
      if (!mounted) return;
      final shown = showLinkEventSnackBar(context, e, server: _server);
      if (shown == null) return;
      // The icon would sit on the snackbar's start: step aside meanwhile.
      setState(() => _snackBars++);
      shown.closed.whenComplete(() {
        if (mounted) setState(() => _snackBars--);
      });
    });
  }

  @override
  void dispose() {
    LinkOverlay._mounted--;
    _sub?.cancel();
    super.dispose();
  }

  Future<void> _loadPosition() async {
    try {
      final v = (await SharedPreferences.getInstance()).getString(_prefsKey);
      final parts = v?.split(',');
      if (parts == null || parts.length != 2 || !mounted) return;
      setState(() {
        _right = parts[0] == 'r';
        _up = (double.tryParse(parts[1]) ?? 0).clamp(0.0, 1.0);
      });
    } catch (_) {}
  }

  Future<void> _savePosition() async {
    try {
      await (await SharedPreferences.getInstance()).setString(_prefsKey, '${_right ? 'r' : 'l'},$_up');
    } catch (_) {}
  }

  /// The area the icon may rest in: inside the system bars, inset a little.
  Rect _area(Size size, EdgeInsets pad) => Rect.fromLTRB(
    _badgeInset + pad.left,
    _badgeInset + pad.top + 48, // stay below the app bar's title row
    size.width - _badgeInset - pad.right - LinkConnectionsBadge.size,
    size.height - _badgeInset - pad.bottom - LinkConnectionsBadge.size,
  );

  Offset _restingAt(Rect area) =>
      Offset(_right ? area.right : area.left, area.bottom - _up * (area.bottom - area.top));

  void _endDrag(Rect area) {
    final at = _drag;
    if (at == null) return;
    setState(() {
      _right = at.dx + LinkConnectionsBadge.size / 2 > (area.left + area.right + LinkConnectionsBadge.size) / 2;
      _up = area.height <= 0 ? 0 : ((area.bottom - at.dy) / area.height).clamp(0.0, 1.0);
      _drag = null;
    });
    unawaited(_savePosition());
  }

  Future<void> _showConnections() async {
    final navContext = widget.navigatorKey.currentContext;
    if (navContext == null || _popupOpen) return;
    _popupOpen = true;
    try {
      await showDialog<void>(
        context: navContext,
        useRootNavigator: true,
        builder: (_) => LinkConnectionsDialog(
          server: _server,
          // Placed next to the icon, wherever it was moved to.
          anchor: _anchor,
          onOpenSettings: () {
            final nav = widget.navigatorKey.currentState;
            if (nav == null) return;
            nav.pop();
            final open =
                widget.openSettings ?? (n) => n.push(MaterialPageRoute<void>(builder: (_) => const LinkScreen()));
            open(nav);
          },
        ),
      );
    } finally {
      _popupOpen = false;
    }
  }

  static const double _badgeInset = 12;

  /// The icon's current rectangle, for placing the popup beside it.
  Rect? _anchor;

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        ValueListenableBuilder<List<LinkConnection>>(
          valueListenable: _server.connections,
          builder: (context, conns, _) {
            if (conns.isEmpty) return const SizedBox.shrink();
            // Starts bottom left, above the navigation bar; drag it anywhere
            // and it snaps to the nearer side and stays there.
            return Positioned.fill(
              child: LayoutBuilder(
                builder: (context, box) {
                  final area = _area(box.biggest, MediaQuery.paddingOf(context));
                  final at = _drag ?? _restingAt(area);
                  _anchor = at & const Size.square(LinkConnectionsBadge.size);
                  final dragging = _drag != null;
                  return Stack(
                    children: [
                      AnimatedPositioned(
                        duration: dragging ? Duration.zero : const Duration(milliseconds: 220),
                        curve: Curves.easeOutCubic,
                        left: at.dx,
                        top: at.dy,
                        child: GestureDetector(
                          onPanStart: (_) => setState(() => _drag = at),
                          onPanUpdate: (d) => setState(() {
                            final p = (_drag ?? at) + d.delta;
                            _drag = Offset(p.dx.clamp(area.left, area.right), p.dy.clamp(area.top, area.bottom));
                          }),
                          onPanEnd: (_) => _endDrag(area),
                          onPanCancel: () => _endDrag(area),
                          child: IgnorePointer(
                            ignoring: _snackBars > 0,
                            child: AnimatedOpacity(
                              opacity: _snackBars > 0 ? 0 : 1,
                              duration: const Duration(milliseconds: 200),
                              child: AnimatedScale(
                                scale: dragging ? 1.12 : 1,
                                duration: const Duration(milliseconds: 150),
                                child: LinkConnectionsBadge(connections: conns, onTap: _showConnections),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  );
                },
              ),
            );
          },
        ),
        ValueListenableBuilder<List<LinkApprovalRequest>>(
          valueListenable: _server.approvals,
          builder: (context, reqs, _) {
            if (reqs.isEmpty) return const SizedBox.shrink();
            return Positioned(
              left: 12,
              right: 12,
              bottom: 12 + MediaQuery.paddingOf(context).bottom,
              child: SafeArea(
                top: false,
                child: Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 480),
                    child: LinkApprovalCard(key: ObjectKey(reqs.first), request: reqs.first),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// Snackbar for value-sent / connected events; no-op (null) without a
/// Scaffold. A connection gets "(browser) connected" with a one-tap Disconnect.
ScaffoldFeatureController<SnackBar, SnackBarClosedReason>? showLinkEventSnackBar(
  BuildContext context,
  LinkEvent e, {
  LinkServer? server,
}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return null;
  if (e is LinkConnectedEvent) {
    final id = e.sessionId;
    final s = server ?? LinkServer.instance;
    messenger.hideCurrentSnackBar();
    return messenger.showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const Icon(LucideIcons.monitorSmartphone, size: 18),
            const SizedBox(width: 10),
            Expanded(child: Text('${e.name} connected')),
          ],
        ),
        duration: const Duration(seconds: 6),
        // Transient even with its action (snackbars with one persist by
        // default); the link icon offers Disconnect afterwards.
        persist: false,
        action: id == null ? null : SnackBarAction(label: 'Disconnect', onPressed: () => s.disconnect(id)),
      ),
    );
  }
  final String? text = switch (e) {
    LinkValueSentEvent(:final label, :final browserName) => 'Sent $label to $browserName',
    _ => null,
  };
  if (text == null) return null;
  messenger.hideCurrentSnackBar();
  return messenger.showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

/// "Connected to (browser)" / "2 browsers connected", for screen readers.
String linkConnectionsLabel(List<LinkConnection> conns) {
  if (conns.length == 1) return 'Browser link: connected to ${conns.first.name}';
  return 'Browser link: ${conns.length} browsers connected';
}

/// The small round icon shown while browsers are connected; a count when
/// more than one is. Tap (or long-press) opens the connected browsers.
class LinkConnectionsBadge extends StatelessWidget {
  const LinkConnectionsBadge({super.key, required this.connections, required this.onTap});
  final List<LinkConnection> connections;
  final VoidCallback onTap;

  static const double size = 40;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final n = connections.length;
    // No Tooltip: the overlay sits above the Navigator and its Overlay.
    // The label and hint below are what screen readers announce.
    return Semantics(
      container: true,
      liveRegion: true,
      button: true,
      label: linkConnectionsLabel(connections),
      hint: 'Show connected browsers',
      tooltip: 'Browser link',
      excludeSemantics: true,
      child: Badge(
        isLabelVisible: n > 1,
        label: Text('$n'),
        offset: const Offset(2, -2),
        child: Material(
          color: cs.primaryContainer,
          shape: const CircleBorder(),
          elevation: 3,
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            key: const ValueKey('link-connections-badge'),
            onTap: onTap,
            onLongPress: onTap,
            child: SizedBox.square(
              dimension: size,
              child: Icon(LucideIcons.monitorSmartphone, size: 20, color: cs.onPrimaryContainer),
            ),
          ),
        ),
      ),
    );
  }
}

/// The connected browsers: name, since when and "Use while locked" for each,
/// with Disconnect (each / all) and a way to the Browser link settings.
/// Closes by itself when the last browser goes.
class LinkConnectionsDialog extends StatefulWidget {
  const LinkConnectionsDialog({super.key, required this.server, required this.onOpenSettings, this.anchor});
  final LinkServer server;
  final VoidCallback onOpenSettings;

  /// The icon it belongs to; the popup opens beside it. Null: bottom left.
  final Rect? anchor;

  @override
  State<LinkConnectionsDialog> createState() => _LinkConnectionsDialogState();
}

class _LinkConnectionsDialogState extends State<LinkConnectionsDialog> {
  Timer? _tick;
  bool _closing = false;

  @override
  void initState() {
    super.initState();
    // "Connected 3 min ago" stays current while the popup is open.
    _tick = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _tick?.cancel();
    super.dispose();
  }

  String _since(BuildContext context, DateTime since) {
    final d = DateTime.now().difference(since);
    if (d.inMinutes < 1) return 'Connected just now';
    if (d.inMinutes < 60) return 'Connected ${d.inMinutes} min ago';
    final time = MaterialLocalizations.of(context).formatTimeOfDay(
      TimeOfDay.fromDateTime(since),
      alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
    );
    final sameDay =
        since.year == DateTime.now().year && since.month == DateTime.now().month && since.day == DateTime.now().day;
    return sameDay
        ? 'Connected since $time'
        : 'Connected since ${MaterialLocalizations.of(context).formatShortMonthDay(since)}, $time';
  }

  String _lockedState(LinkConnection c) {
    if (c.locked) return 'Using your PIN while Vauleto is locked';
    final on = widget.server.lockedAccess?.allows(c.browserId) ?? false;
    return on ? 'Use while locked: on' : 'Use while locked: off';
  }

  void _closeSoon() {
    if (_closing) return;
    _closing = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) Navigator.of(context).maybePop();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final server = widget.server;
    // Beside the icon: above it when the icon is in the lower half of the
    // screen, below it otherwise; on the icon's side.
    final screen = MediaQuery.sizeOf(context);
    final a = widget.anchor ?? Rect.fromLTWH(12, screen.height - 52 - MediaQuery.paddingOf(context).bottom, 40, 40);
    final low = a.center.dy > screen.height / 2;
    final right = a.center.dx > screen.width / 2;
    return Dialog(
      alignment: low
          ? (right ? Alignment.bottomRight : Alignment.bottomLeft)
          : (right ? Alignment.topRight : Alignment.topLeft),
      insetPadding: EdgeInsets.fromLTRB(
        12,
        low ? 24 : a.bottom + 8,
        12,
        low ? screen.height - a.top + 8 : 24,
      ),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 400),
        child: ValueListenableBuilder<List<LinkConnection>>(
          valueListenable: server.connections,
          builder: (context, conns, _) {
            if (conns.isEmpty) _closeSoon();
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 20, 20, 4),
                  child: Row(
                    children: [
                      Icon(LucideIcons.monitorSmartphone, color: cs.primary),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Semantics(
                          header: true,
                          child: Text(
                            conns.length == 1 ? 'Connected browser' : '${conns.length} connected browsers',
                            style: theme.textTheme.titleMedium,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    children: [
                      for (final c in conns)
                        ListTile(
                          key: ValueKey('link-conn-${c.sessionId}'),
                          contentPadding: const EdgeInsets.only(left: 20, right: 8),
                          title: Text(c.name, maxLines: 1, overflow: TextOverflow.ellipsis),
                          subtitle: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(_since(context, c.since)),
                              Row(
                                children: [
                                  Icon(
                                    c.locked || (server.lockedAccess?.allows(c.browserId) ?? false)
                                        ? LucideIcons.lockKeyhole
                                        : LucideIcons.lockKeyholeOpen,
                                    size: 14,
                                    color: cs.onSurfaceVariant,
                                  ),
                                  const SizedBox(width: 4),
                                  Flexible(child: Text(_lockedState(c))),
                                ],
                              ),
                            ],
                          ),
                          trailing: TextButton(
                            onPressed: () => server.disconnect(c.sessionId),
                            child: Text('Disconnect', semanticsLabel: 'Disconnect ${c.name}'),
                          ),
                        ),
                    ],
                  ),
                ),
                const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.fromLTRB(8, 8, 8, 8),
                  child: Wrap(
                    alignment: WrapAlignment.spaceBetween,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    spacing: 8,
                    children: [
                      if (server.vaultOpen)
                        TextButton.icon(
                          onPressed: widget.onOpenSettings,
                          icon: const Icon(LucideIcons.settings2, size: 18),
                          label: const Text('Browser link settings'),
                        ),
                      if (conns.length > 1)
                        TextButton.icon(
                          onPressed: () {
                            for (final c in conns) {
                              server.disconnect(c.sessionId);
                            }
                          },
                          icon: const Icon(LucideIcons.unplug, size: 18),
                          label: const Text('Disconnect all'),
                        ),
                      TextButton(onPressed: () => Navigator.of(context).maybePop(), child: const Text('Close')),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ),
    );
  }
}

/// "(browser) wants to connect" with Deny / Allow.
class LinkApprovalCard extends StatefulWidget {
  const LinkApprovalCard({super.key, required this.request});
  final LinkApprovalRequest request;

  @override
  State<LinkApprovalCard> createState() => _LinkApprovalCardState();
}

class _LinkApprovalCardState extends State<LinkApprovalCard> {
  bool _remember = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Material(
      color: cs.surfaceContainerHigh,
      elevation: 6,
      borderRadius: BorderRadius.circular(20),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(LucideIcons.monitorSmartphone, color: cs.primary),
                const SizedBox(width: 12),
                Expanded(child: Text('${widget.request.name} wants to connect', style: theme.textTheme.titleMedium)),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'It will see document names, field labels and scan names, and can copy values and scans you pick in the browser.',
              style: theme.textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              dense: true,
              controlAffinity: ListTileControlAffinity.leading,
              value: _remember,
              onChanged: (v) => setState(() => _remember = v ?? false),
              title: const Text("Don't ask again until Vauleto locks"),
            ),
            Row(
              mainAxisAlignment: MainAxisAlignment.end,
              children: [
                TextButton(onPressed: widget.request.deny, child: const Text('Deny')),
                const SizedBox(width: 8),
                FilledButton(
                  onPressed: () => widget.request.allow(rememberUntilLock: _remember),
                  child: const Text('Allow'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
