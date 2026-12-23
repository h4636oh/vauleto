import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../models/vault_entry.dart';

class ShareService {
  /// Shares formatted credential text details via native share sheet.
  static Future<bool> shareCredentialText(VaultEntry entry) async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final buffer = StringBuffer();
        buffer.writeln('Vauleto Vault Record');
        buffer.writeln('--------------------');
        buffer.writeln('Label: ${entry.rootKey}');
        if (entry.tags.isNotEmpty) {
          buffer.writeln('Tags: ${entry.tags.join(', ')}');
        }
        buffer.writeln();
        buffer.writeln(entry.payload.toYamlString());

        await Share.share(
          buffer.toString(),
          subject: 'Vauleto Record: ${entry.rootKey}',
        );
        return true;
      } catch (e) {
        debugPrint('Error sharing credential text: $e');
        return false;
      }
    });
  }

  /// Shares a single field value via native share sheet.
  static Future<bool> shareFieldText(String label, String value) async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final text = label.isNotEmpty ? '$label: $value' : value;
        await Share.share(
          text,
          subject: label.isNotEmpty ? label : 'Vauleto Credential',
        );
        return true;
      } catch (e) {
        debugPrint('Error sharing field text: $e');
        return false;
      }
    });
  }

  /// Shares attached photo/PDF files via native file share sheet.
  static Future<bool> shareAttachedMedia(VaultEntry entry) async {
    final attachments = entry.resolvedAttachments;
    if (attachments.isEmpty) return false;

    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final tempDir = await getTemporaryDirectory();
        final sanitizedTitle = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
        final filename = sanitizedTitle.isEmpty ? 'vaulet_attachment' : sanitizedTitle;
        final files = <XFile>[];
        final created = <File>[];

        for (var i = 0; i < attachments.length; i++) {
          final att = attachments[i];
          final rawBase64 = att.dataBase64;
          final isPdf = att.isPdf;
          final pureBase64 = rawBase64.contains(',') ? rawBase64.split(',').last : rawBase64;
          final bytes = base64Decode(pureBase64);
          final ext = isPdf ? 'pdf' : 'jpg';
          final file = File('${tempDir.path}/${filename}_attachment_$i.$ext');
          await file.writeAsBytes(bytes);
          created.add(file);
          final mimeType = isPdf ? 'application/pdf' : 'image/jpeg';
          files.add(XFile(file.path, mimeType: mimeType, name: '${filename}_attachment_$i.$ext'));
        }

        await Share.shareXFiles(
          files,
          text: 'Attached Document for "${entry.rootKey}" (Vauleto Encrypted Vault)',
          subject: 'Attachment: ${entry.rootKey}',
        );
        for (final file in created) {
          try {
            if (await file.exists()) await file.delete();
          } catch (_) {}
        }
        return true;
      } catch (e) {
        debugPrint('Error sharing attached media: $e');
        return false;
      }
    });
  }

  /// Shares a .vault archive file via the system share sheet.
  static Future<bool> shareVaultFile(String archiveJson, {String filename = 'vaulet-backup.vault'}) async {
    return AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final tempDir = await getTemporaryDirectory();
        final file = File('${tempDir.path}/$filename');
        await file.writeAsString(archiveJson, flush: true);
        await Share.shareXFiles(
          [XFile(file.path, mimeType: 'application/octet-stream', name: filename)],
          subject: 'Vauleto encrypted backup',
          text: 'Encrypted Vauleto .vault archive',
        );
        try {
          if (await file.exists()) await file.delete();
        } catch (_) {}
        return true;
      } catch (e) {
        debugPrint('Error sharing vault file: $e');
        return false;
      }
    });
  }
}
