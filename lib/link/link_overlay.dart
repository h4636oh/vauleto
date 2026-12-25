import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'link_server.dart';

/// App-wide Browser link UI: a "(browser) connected" snackbar with Disconnect
/// when a paired browser connects, Allow / Deny cards for browsers set to
/// "Ask before connecting", a small "Connected to (browser)" pill (tap it to
/// disconnect) and a snackbar for each value sent.
/// Install once: `MaterialApp(builder: (context, child) => LinkOverlay(child: child!))`.
/// Without it, approvals are only answered on the Browser link screen.
class LinkOverlay extends StatefulWidget {
  const LinkOverlay({super.key, required this.child, this.server});

  final Widget child;
  final LinkServer? server;

  static int _mounted = 0;

  /// Whether an overlay is in the tree (LinkScreen then skips its own cards).
  static bool get isMounted => _mounted > 0;

  @override
  State<LinkOverlay> createState() => _LinkOverlayState();
}

class _LinkOverlayState extends State<LinkOverlay> {
  StreamSubscription<LinkEvent>? _sub;
  LinkServer get _server => widget.server ?? LinkServer.instance;

  @override
  void initState() {
    super.initState();
    LinkOverlay._mounted++;
    _sub = _server.events.listen((e) {
      if (mounted) showLinkEventSnackBar(context, e, server: _server);
    });
  }

  @override
  void dispose() {
    LinkOverlay._mounted--;
    _sub?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        ValueListenableBuilder<List<LinkConnection>>(
          valueListenable: _server.connections,
          builder: (context, conns, _) {
            if (conns.isEmpty) return const SizedBox.shrink();
            return Positioned(
              left: 12,
              bottom: 12 + MediaQuery.paddingOf(context).bottom,
              child: LinkConnectedPill(connections: conns, server: _server),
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

/// Snackbar for value-sent / connected events; no-op without a Scaffold.
/// A connection gets "(browser) connected" with a one-tap Disconnect.
void showLinkEventSnackBar(BuildContext context, LinkEvent e, {LinkServer? server}) {
  final messenger = ScaffoldMessenger.maybeOf(context);
  if (messenger == null) return;
  if (e is LinkConnectedEvent) {
    final id = e.sessionId;
    final s = server ?? LinkServer.instance;
    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              const Icon(LucideIcons.monitorSmartphone, size: 18),
              const SizedBox(width: 10),
              Expanded(child: Text('${e.name} connected')),
            ],
          ),
          duration: const Duration(seconds: 6),
          action: id == null ? null : SnackBarAction(label: 'Disconnect', onPressed: () => s.disconnect(id)),
        ),
      );
    return;
  }
  final String? text = switch (e) {
    LinkValueSentEvent(:final label, :final browserName) => 'Sent $label to $browserName',
    _ => null,
  };
  if (text == null) return;
  messenger
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

/// "Connected to (browser)". Tapping it opens, in place, a Disconnect button
/// per browser (the overlay sits above the Navigator, so no sheets/dialogs).
class LinkConnectedPill extends StatefulWidget {
  const LinkConnectedPill({super.key, required this.connections, this.server});
  final List<LinkConnection> connections;
  final LinkServer? server;

  @override
  State<LinkConnectedPill> createState() => _LinkConnectedPillState();
}

class _LinkConnectedPillState extends State<LinkConnectedPill> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final conns = widget.connections;
    final names = conns.map((c) => c.name).toSet().join(', ');
    final label = theme.textTheme.labelMedium?.copyWith(color: cs.onSecondaryContainer);
    return Material(
      color: cs.secondaryContainer,
      shape: _open ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)) : const StadiumBorder(),
      elevation: 2,
      clipBehavior: Clip.antiAlias,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Semantics(
            liveRegion: true,
            button: true,
            expanded: _open,
            label: 'Connected to $names',
            hint: _open ? 'Hide' : 'Show Disconnect',
            excludeSemantics: true,
            child: InkWell(
              onTap: () => setState(() => _open = !_open),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(LucideIcons.monitorSmartphone, size: 14, color: cs.onSecondaryContainer),
                    const SizedBox(width: 6),
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 220),
                      child: Text('Connected to $names', overflow: TextOverflow.ellipsis, style: label),
                    ),
                    const SizedBox(width: 4),
                    Icon(_open ? LucideIcons.chevronDown : LucideIcons.chevronUp, size: 14, color: cs.onSecondaryContainer),
                  ],
                ),
              ),
            ),
          ),
          if (_open)
            for (final c in conns)
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 0, 4, 4),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ConstrainedBox(
                      constraints: const BoxConstraints(maxWidth: 160),
                      child: Text(c.name, overflow: TextOverflow.ellipsis, style: label),
                    ),
                    const SizedBox(width: 8),
                    TextButton.icon(
                      onPressed: () {
                        setState(() => _open = false);
                        (widget.server ?? LinkServer.instance).disconnect(c.sessionId);
                      },
                      icon: const Icon(LucideIcons.unplug, size: 16),
                      label: Text('Disconnect', semanticsLabel: 'Disconnect ${c.name}'),
                    ),
                  ],
                ),
              ),
        ],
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
