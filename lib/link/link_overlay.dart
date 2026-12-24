import 'dart:async';

import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import 'link_server.dart';

/// App-wide Browser link UI: Allow / Deny cards for new connections, a small
/// "Connected to (browser)" pill and a snackbar for each value sent.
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
      if (mounted) showLinkEventSnackBar(context, e);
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
              child: LinkConnectedPill(connections: conns),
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
void showLinkEventSnackBar(BuildContext context, LinkEvent e) {
  final String? text = switch (e) {
    LinkValueSentEvent(:final label, :final browserName) => 'Sent $label to $browserName',
    LinkConnectedEvent(:final name) => 'Connected to $name',
    _ => null,
  };
  if (text == null) return;
  final messenger = ScaffoldMessenger.maybeOf(context);
  messenger
    ?..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(text), duration: const Duration(seconds: 2)));
}

class LinkConnectedPill extends StatelessWidget {
  const LinkConnectedPill({super.key, required this.connections});
  final List<LinkConnection> connections;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final names = connections.map((c) => c.name).toSet().join(', ');
    return Semantics(
      liveRegion: true,
      label: 'Connected to $names',
      child: Material(
        color: cs.secondaryContainer,
        shape: const StadiumBorder(),
        elevation: 2,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(LucideIcons.monitorSmartphone, size: 14, color: cs.onSecondaryContainer),
              const SizedBox(width: 6),
              ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 220),
                child: Text(
                  'Connected to $names',
                  overflow: TextOverflow.ellipsis,
                  style: Theme.of(context).textTheme.labelMedium?.copyWith(color: cs.onSecondaryContainer),
                ),
              ),
            ],
          ),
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
                Expanded(
                  child: Text('${widget.request.name} wants to connect', style: theme.textTheme.titleMedium),
                ),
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
