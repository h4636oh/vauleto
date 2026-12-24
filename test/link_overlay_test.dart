import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:vauleto/link/link_overlay.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

void main() {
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
