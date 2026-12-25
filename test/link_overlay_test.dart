import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_overlay.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

class _SpyServer extends LinkServer {
  _SpyServer() : super(store: MemoryPairingStore());
  final dropped = <int>[];
  @override
  void disconnect(int sessionId) => dropped.add(sessionId);
}

void main() {
  testWidgets('automatic connection: non-blocking "connected" snackbar with one-tap Disconnect', (tester) async {
    final server = _SpyServer();
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => LinkOverlay(server: server, child: child!),
      home: const Scaffold(body: Text('home')),
    ));
    final ctx = tester.element(find.text('home'));
    showLinkEventSnackBar(ctx, const LinkConnectedEvent('Chrome on Linux', sessionId: 7, automatic: true), server: server);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('Chrome on Linux connected'), findsOneWidget);
    expect(find.textContaining('wants to connect'), findsNothing, reason: 'no prompt');
    expect(find.text('home'), findsOneWidget, reason: 'the app stays usable underneath');
    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(server.dropped, [7]);

    // The pill offers Disconnect too.
    server.connections.value = [LinkConnection(9, 'id', 'Chrome on Linux', DateTime(2026))];
    await tester.pumpAndSettle();
    await tester.tap(find.text('Connected to Chrome on Linux'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(server.dropped, [7, 9]);
  });

  testWidgets('approval card allows, remembers, and the pill shows connections', (tester) async {
    final server = LinkServer(store: MemoryPairingStore());
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => LinkOverlay(server: server, child: child!),
      home: const Scaffold(body: Text('home')),
    ));
    expect(LinkOverlay.isMounted, isTrue);
    expect(find.textContaining('wants to connect'), findsNothing);

    final req = LinkApprovalRequest('id1', 'Firefox on Linux');
    server.approvals.value = [req];
    await tester.pump();
    expect(find.text('Firefox on Linux wants to connect'), findsOneWidget);
    await tester.tap(find.text("Don't ask again until Vauleto locks"));
    await tester.pump();
    await tester.tap(find.text('Allow'));
    expect(req.isAnswered, isTrue);

    server.approvals.value = const [];
    server.connections.value = [LinkConnection(1, 'id1', 'Firefox on Linux', DateTime(2026))];
    await tester.pump();
    expect(find.text('Connected to Firefox on Linux'), findsOneWidget);
  });

  testWidgets('deny answers the request', (tester) async {
    final server = LinkServer(store: MemoryPairingStore());
    await tester.pumpWidget(MaterialApp(
      builder: (context, child) => LinkOverlay(server: server, child: child!),
      home: const Scaffold(body: SizedBox()),
    ));
    final req = LinkApprovalRequest('id2', 'Chrome on Windows');
    server.approvals.value = [req];
    await tester.pump();
    await tester.tap(find.text('Deny'));
    expect(req.isAnswered, isTrue);
  });
}
