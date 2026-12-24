import 'package:flutter/material.dart';

import 'link_server.dart';

/// "Send to computer": pushes [value] to every connected browser, which
/// copies it, and tells the user what happened. Returns whether it was sent.
Future<bool> sendToComputer(BuildContext context, {required String label, required String value}) async {
  final server = LinkServer.instance;
  final names = server.connections.value.map((c) => c.name).toSet().join(', ');
  final sent = await server.pushValue(label, value);
  if (!context.mounted) return sent;
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(
      content: Text(sent
          ? 'Sent $label to $names'
          : 'No browser connected. Open the Vauleto extension in your browser and connect first.'),
      duration: const Duration(seconds: 3),
    ));
  return sent;
}

/// Whether a "Send to computer" action is worth showing right now.
bool get canSendToComputer => LinkServer.instance.isConnected;
