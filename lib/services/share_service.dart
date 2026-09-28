import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/vault_entry.dart';

class ShareService {
  /// Shares formatted credential text details via native share sheet.
  static Future<void> shareCredentialText(VaultEntry entry) async {
    try {
      final buffer = StringBuffer();
      buffer.writeln('🔒 Vaulet Vault Record');
      buffer.writeln('--------------------');
      buffer.writeln('Label: ${entry.rootKey}');
      buffer.writeln();
      buffer.writeln(entry.payload.toYamlString());

      await Share.share(
        buffer.toString(),
        subject: 'Vaulet Record: ${entry.rootKey}',
      );
    } catch (e) {
      debugPrint('Error sharing credential text: $e');
    }
  }

  /// Shares a single field value via native share sheet.
  static Future<void> shareFieldText(String label, String value) async {
    try {
      final text = label.isNotEmpty ? '$label: $value' : value;
      await Share.share(
        text,
        subject: label.isNotEmpty ? label : 'Vaulet Credential',
      );
    } catch (e) {
      debugPrint('Error sharing field text: $e');
    }
  }

  /// Shares the attached photo image or PDF document via native file share sheet.
  static Future<void> shareAttachedMedia(VaultEntry entry) async {
    if (entry.attachedImageBase64 == null) return;

    try {
      final rawBase64 = entry.attachedImageBase64!;
      final isPdf = rawBase64.startsWith('data:application/pdf');
      final pureBase64 = rawBase64.contains(',') ? rawBase64.split(',').last : rawBase64;
      final bytes = base64Decode(pureBase64);

      final tempDir = await getTemporaryDirectory();
      final sanitizedTitle = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
      final filename = sanitizedTitle.isEmpty ? 'vaulet_attachment' : sanitizedTitle;
      final ext = isPdf ? 'pdf' : 'jpg';
      final file = File('${tempDir.path}/${filename}_attachment.$ext');

      await file.writeAsBytes(bytes);

      final mimeType = isPdf ? 'application/pdf' : 'image/jpeg';
      final xFile = XFile(file.path, mimeType: mimeType, name: '${filename}_attachment.$ext');

      await Share.shareXFiles(
        [xFile],
        text: 'Attached Document for "${entry.rootKey}" (Vaulet Encrypted Vault)',
        subject: 'Attachment: ${entry.rootKey}',
      );
    } catch (e) {
      debugPrint('Error sharing attached media: $e');
    }
  }
}
