import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/link/link_overlay.dart';
import 'package:vauleto/link/link_pairing.dart';
import 'package:vauleto/link/link_server.dart';

class _SpyServer extends LinkServer {
  _SpyServer({this.open = true}) : super(store: MemoryPairingStore());
  final bool open;
  final dropped = <int>[];
  final _testEvents = StreamController<LinkEvent>.broadcast();
  void emitForTest(LinkEvent e) => _testEvents.add(e);
  @override
  Stream<LinkEvent> get events => _testEvents.stream;
  @override
  bool get vaultOpen => open;
  @override
  void disconnect(int sessionId) {
    dropped.add(sessionId);
    connections.value = [
      for (final c in connections.value)
        if (c.sessionId != sessionId) c,
    ];
  }
}

/// "Use while locked" on for the browsers in [ids].
class _Access implements LinkLockedAccess {
  _Access(this.ids);
  final Set<String> ids;
  @override
  bool allows(String browserId) => ids.contains(browserId);
  @override
  bool get any => ids.isNotEmpty;
  @override
  int attemptsLeft(String browserId) => 5;
  @override
  Future<LinkUnlockResult> unlock(
    String browserId,
    String browserName, {
    String? pin,
    Uint8List? ticket,
    int remember = 0,
  }) => throw UnimplementedError();
  @override
  void accessed(String browserId, String browserName, String what) {}
}

Widget _app(
  LinkServer server, {
  GlobalKey<NavigatorState>? key,
  void Function(NavigatorState)? openSettings,
  Widget? home,
}) {
  final nav = key ?? GlobalKey<NavigatorState>();
  return MaterialApp(
    navigatorKey: nav,
    builder: (context, child) =>
        LinkOverlay(navigatorKey: nav, server: server, openSettings: openSettings, child: child!),
    home: home ?? const Scaffold(body: Text('home')),
  );
}

final _badge = find.byKey(const ValueKey('link-connections-badge'));

void main() {
  testWidgets('automatic connection: non-blocking "connected" snackbar with one-tap Disconnect', (tester) async {
    final server = _SpyServer();
    await tester.pumpWidget(_app(server));
    final ctx = tester.element(find.text('home'));
    showLinkEventSnackBar(
      ctx,
      const LinkConnectedEvent('Chrome on Linux', sessionId: 7, automatic: true),
      server: server,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('Chrome on Linux connected'), findsOneWidget);
    expect(find.textContaining('wants to connect'), findsNothing, reason: 'no prompt');
    expect(find.text('home'), findsOneWidget, reason: 'the app stays usable underneath');
    await tester.tap(find.text('Disconnect'));
    await tester.pump();
    expect(server.dropped, [7]);
  });

  testWidgets('the icon steps aside while the link\'s snackbar is shown', (tester) async {
    final server = _SpyServer();
    await tester.pumpWidget(_app(server));
    server.connections.value = [LinkConnection(5, 'id', 'Chrome on Linux', DateTime.now())];
    await tester.pumpAndSettle();
    double opacity() =>
        tester.widget<AnimatedOpacity>(find.ancestor(of: _badge, matching: find.byType(AnimatedOpacity))).opacity;
    expect(opacity(), 1);
    server.emitForTest(const LinkConnectedEvent('Chrome on Linux', sessionId: 5, automatic: true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 750));
    expect(find.text('Chrome on Linux connected'), findsOneWidget);
    expect(opacity(), 0, reason: 'not on top of the snackbar');
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 7));
    await tester.pumpAndSettle();
    expect(find.text('Chrome on Linux connected'), findsNothing);
    expect(opacity(), 1);
  });

  testWidgets('one small icon instead of a pill; tap shows the browser with Disconnect', (tester) async {
    final server = _SpyServer()..lockedAccess = _Access({'id'});
    await tester.pumpWidget(_app(server));
    expect(_badge, findsNothing, reason: 'nothing while no browser is connected');

    server.connections.value = [
      LinkConnection(9, 'id', 'Chrome on Linux', DateTime.now().subtract(const Duration(minutes: 3))),
    ];
    await tester.pumpAndSettle();
    expect(_badge, findsOneWidget);
    expect(find.textContaining('Connected to'), findsNothing, reason: 'no always-visible text');
    expect(tester.getSize(_badge), const Size(40, 40));
    // Bottom left, clear of the top bar's actions.
    final at = tester.getTopLeft(_badge);
    expect(at.dx, lessThan(20));
    expect(at.dy, greaterThan(tester.view.physicalSize.height / tester.view.devicePixelRatio / 2));
    expect(find.text('1'), findsNothing, reason: 'no count for a single browser');
    expect(find.bySemanticsLabel('Browser link: connected to Chrome on Linux'), findsOneWidget);

    await tester.tap(_badge);
    await tester.pumpAndSettle();
    expect(find.text('Connected browser'), findsOneWidget);
    expect(find.text('Chrome on Linux'), findsOneWidget);
    expect(find.text('Connected 3 min ago'), findsOneWidget);
    expect(find.text('Use while locked: on'), findsOneWidget);
    expect(find.text('Disconnect all'), findsNothing, reason: 'one browser: its own Disconnect is enough');
    expect(find.text('Browser link settings'), findsOneWidget);

    await tester.tap(find.text('Disconnect'));
    await tester.pumpAndSettle();
    expect(server.dropped, [9]);
    expect(find.text('Connected browser'), findsNothing, reason: 'the popup closes with the last browser');
    expect(_badge, findsNothing);
  });

  testWidgets('the icon can be dragged; it snaps to the nearer side and is remembered', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final server = _SpyServer()..lockedAccess = _Access({});
    await tester.pumpWidget(_app(server));
    server.connections.value = [LinkConnection(9, 'id', 'Chrome on Linux', DateTime.now())];
    await tester.pumpAndSettle();
    final width = tester.view.physicalSize.width / tester.view.devicePixelRatio;
    final start = tester.getTopLeft(_badge);

    // Drag up and most of the way right: lands on the right edge, higher.
    await tester.drag(_badge, Offset(width * 0.6, -200));
    await tester.pumpAndSettle();
    final end = tester.getTopLeft(_badge);
    expect(end.dx, greaterThan(width - 60));
    expect(end.dy, lessThan(start.dy - 150));
    final saved = (await SharedPreferences.getInstance()).getString('link_badge_position_v1');
    expect(saved, startsWith('r,'));

    // The popup opens beside it (on the right).
    await tester.tap(_badge);
    await tester.pumpAndSettle();
    expect(tester.getTopRight(find.text('Connected browser')).dx, greaterThan(width / 2));
  });

  testWidgets('several browsers: count on the icon, Disconnect all, PIN state', (tester) async {
    final server = _SpyServer()..lockedAccess = _Access({});
    await tester.pumpWidget(_app(server));
    server.connections.value = [
      LinkConnection(1, 'a', 'Chrome on Linux', DateTime.now()),
      LinkConnection(2, 'b', 'Firefox on Windows', DateTime.now(), locked: true),
    ];
    await tester.pumpAndSettle();
    expect(find.text('2'), findsOneWidget);
    expect(find.bySemanticsLabel('Browser link: 2 browsers connected'), findsOneWidget);

    await tester.tap(_badge);
    await tester.pumpAndSettle();
    expect(find.text('2 connected browsers'), findsOneWidget);
    expect(find.text('Connected just now'), findsNWidgets(2));
    expect(find.text('Use while locked: off'), findsOneWidget);
    expect(find.text('Using your PIN while Vauleto is locked'), findsOneWidget);
    expect(find.bySemanticsLabel('Disconnect Firefox on Windows'), findsOneWidget);

    await tester.tap(find.text('Disconnect all'));
    await tester.pumpAndSettle();
    expect(server.dropped, [1, 2]);
    expect(find.text('2 connected browsers'), findsNothing);
  });

  testWidgets('"Browser link settings" opens the settings on the root navigator', (tester) async {
    final server = _SpyServer();
    NavigatorState? opened;
    await tester.pumpWidget(
      _app(
        server,
        openSettings: (nav) {
          opened = nav;
          nav.push(MaterialPageRoute<void>(builder: (_) => const Scaffold(body: Text('link settings'))));
        },
      ),
    );
    server.connections.value = [LinkConnection(3, 'id', 'Chrome on Linux', DateTime.now())];
    await tester.pumpAndSettle();
    await tester.tap(_badge);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Browser link settings'));
    await tester.pumpAndSettle();
    expect(opened, isNotNull);
    expect(find.text('link settings'), findsOneWidget);
    expect(find.text('Connected browser'), findsNothing, reason: 'the popup closed first');
  });

  testWidgets('while Vauleto is locked the popup offers no settings', (tester) async {
    final server = _SpyServer(open: false);
    await tester.pumpWidget(_app(server));
    server.connections.value = [LinkConnection(4, 'id', 'Chrome on Linux', DateTime.now(), locked: true)];
    await tester.pumpAndSettle();
    await tester.tap(_badge);
    await tester.pumpAndSettle();
    expect(find.text('Disconnect'), findsOneWidget);
    expect(find.text('Browser link settings'), findsNothing);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Connected browser'), findsNothing);
    expect(server.dropped, isEmpty);
  });

  testWidgets('approval card allows and remembers', (tester) async {
    final server = LinkServer(store: MemoryPairingStore());
    await tester.pumpWidget(_app(server));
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
    expect(_badge, findsOneWidget);
  });

  testWidgets('deny answers the request', (tester) async {
    final server = LinkServer(store: MemoryPairingStore());
    await tester.pumpWidget(_app(server, home: const Scaffold(body: SizedBox())));
    final req = LinkApprovalRequest('id2', 'Chrome on Windows');
    server.approvals.value = [req];
    await tester.pump();
    await tester.tap(find.text('Deny'));
    expect(req.isAnswered, isTrue);
  });

  test('device names sent to the browser are cleaned', () {
    expect(cleanDeviceName('  Pixel\n 8 '), 'Pixel 8');
    expect(cleanDeviceName('   '), isNull);
    expect(cleanDeviceName(null), isNull);
    final long = cleanDeviceName('x' * 60)!;
    expect(long.runes.length, 40);
    expect(long.endsWith('…'), isTrue);
  });
}
