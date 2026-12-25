import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/vault_entry.dart';
import '../widgets/app_snack.dart';
import 'link_data.dart';
import 'link_server.dart';

/// "Send to computer": pushes [value] to every connected browser, which
/// copies it, and tells the user what happened. Returns whether it was sent.
Future<bool> sendToComputer(BuildContext context, {required String label, required String value}) async {
  final server = LinkServer.instance;
  final names = server.connections.value.map((c) => c.name).toSet().join(', ');
  final sent = await server.pushValue(label, value);
  if (!context.mounted) return sent;
  showAppSnack(
    context,
    sent ? 'Sent $label to $names' : 'No browser connected. Open the Vauleto extension in your browser and connect first.',
    icon: sent ? LucideIcons.monitorUp : LucideIcons.monitorOff,
    duration: const Duration(seconds: 3),
  );
  return sent;
}

/// Whether a "Send to computer" action is worth showing right now.
bool get canSendToComputer => LinkServer.instance.isConnected;

/// "Send to computer" for a scan: pushes [attachment] of [entry] to every
/// connected browser, which offers Copy image / Download. Shows a snackbar;
/// returns whether it was sent.
Future<bool> sendFileToComputer(BuildContext context, VaultEntry entry, VaultAttachment attachment) async {
  final server = LinkServer.instance;
  final messenger = ScaffoldMessenger.of(context);
  void say(String text, [IconData? icon]) =>
      showAppSnackOn(messenger, text, icon: icon, duration: const Duration(seconds: 3));

  if (!server.isConnected) {
    say('No browser connected. Open the Vauleto extension in your browser and connect first.', LucideIcons.monitorOff);
    return false;
  }
  if (attachmentSize(attachment) > server.maxFileBytes) {
    say('Too large to send (limit ${server.maxFileBytes ~/ (1024 * 1024)} MB).');
    return false;
  }
  final list = entry.resolvedAttachments;
  final index = list.indexWhere((a) => a.id == attachment.id);
  final file = linkFileOf(entry, attachment, index < 0 ? 0 : index, list.isEmpty ? 1 : list.length);
  final names = server.connections.value.map((c) => c.name).toSet().join(', ');
  say('Sending ${file.name}…');
  final sent = await server.pushFile(name: file.name, mime: file.mime, bytes: file.bytes);
  say(
    sent ? 'Sent ${file.name} to $names' : 'Could not send ${file.name}. Is the browser still connected?',
    sent ? LucideIcons.monitorUp : LucideIcons.monitorOff,
  );
  return sent;
}
