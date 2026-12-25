import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:share_plus/share_plus.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../models/vault_entry.dart';
import 'temp_files.dart';

class ShareService {
  /// The document as plain text: its name, then its fields.
  static String entryText(VaultEntry entry) {
    final buffer = StringBuffer()..writeln(entry.rootKey);
    final body = entry.payload.toYamlString().trim();
    if (body.isNotEmpty) {
      buffer
        ..writeln()
        ..writeln(body);
    }
    return buffer.toString().trim();
  }

  /// Shares the chosen parts of a document in one go: its text, when
  /// [includeText], and the attachments whose ids are in [attachmentIds].
  static Future<bool> shareEntry(
    VaultEntry entry, {
    required bool includeText,
    required Set<String> attachmentIds,
  }) async {
    final chosen = entry.resolvedAttachments.where((a) => attachmentIds.contains(a.id)).toList();
    final text = includeText ? entryText(entry) : null;
    if (chosen.isEmpty && text == null) return false;

    return AppLifecycleManager.runWithShareSheet(() async {
      final created = <File>[];
      try {
        if (chosen.isEmpty) {
          await Share.share(text!, subject: entry.rootKey);
          return true;
        }
        final tempDir = await TempFiles.shareDirectory();
        final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
        final base = safe.isEmpty ? 'document' : safe;
        final files = <XFile>[];
        for (var i = 0; i < chosen.length; i++) {
          final att = chosen[i];
          final raw = att.dataBase64;
          final bytes = base64Decode(raw.contains(',') ? raw.split(',').last : raw);
          final ext = att.isPdf ? 'pdf' : 'jpg';
          final name = chosen.length == 1 ? '$base.$ext' : '$base ${i + 1}.$ext';
          final file = File('${tempDir.path}/$name');
          await file.writeAsBytes(bytes);
          created.add(file);
          files.add(XFile(file.path, mimeType: att.isPdf ? 'application/pdf' : 'image/jpeg', name: name));
        }
        await Share.shareXFiles(files, text: text, subject: entry.rootKey);
        return true;
      } catch (e) {
        debugPrint('Error sharing document: $e');
        return false;
      } finally {
        for (final file in created) {
          try {
            if (await file.exists()) await file.delete();
          } catch (_) {}
        }
      }
    });
  }

  /// Shares several documents in one share sheet: every attached file of
  /// each (named after its document), with all their text as the message.
  /// Files are deleted once the share sheet returns.
  static Future<bool> shareEntries(List<VaultEntry> entries) async {
    if (entries.isEmpty) return false;
    if (entries.length == 1) {
      final only = entries.single;
      return shareEntry(
        only,
        includeText: true,
        attachmentIds: {for (final a in only.resolvedAttachments) a.id},
      );
    }
    final text = entries.map(entryText).join('\n\n———\n\n');
    final subject = '${entries.length} documents';

    return AppLifecycleManager.runWithShareSheet(() async {
      Directory? dir;
      try {
        final files = <XFile>[];
        final used = <String>{};
        for (final entry in entries) {
          final attachments = entry.resolvedAttachments;
          if (attachments.isEmpty) continue;
          if (dir == null) {
            final tempDir = await TempFiles.shareDirectory();
            dir = await Directory('${tempDir.path}/share-${DateTime.now().microsecondsSinceEpoch}').create();
          }
          final safe = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
          final base = safe.isEmpty ? 'document' : safe;
          for (var i = 0; i < attachments.length; i++) {
            final att = attachments[i];
            final raw = att.dataBase64;
            final bytes = base64Decode(raw.contains(',') ? raw.split(',').last : raw);
            final ext = att.isPdf ? 'pdf' : 'jpg';
            var name = attachments.length == 1 ? '$base.$ext' : '$base ${i + 1}.$ext';
            for (var n = 2; !used.add(name); n++) {
              name = '$base ($n)${attachments.length == 1 ? '' : ' ${i + 1}'}.$ext';
            }
            final file = File('${dir.path}/$name');
            await file.writeAsBytes(bytes);
            files.add(XFile(file.path, mimeType: att.isPdf ? 'application/pdf' : 'image/jpeg', name: name));
          }
        }
        if (files.isEmpty) {
          await Share.share(text, subject: subject);
        } else {
          await Share.shareXFiles(files, text: text, subject: subject);
        }
        return true;
      } catch (e) {
        debugPrint('Error sharing documents: $e');
        return false;
      } finally {
        try {
          if (dir != null && await dir.exists()) await dir.delete(recursive: true);
        } catch (_) {}
      }
    });
  }

  /// Shares a single field value via native share sheet.
  static Future<bool> shareFieldText(String label, String value) async {
    return AppLifecycleManager.runWithShareSheet(() async {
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

    return AppLifecycleManager.runWithShareSheet(() async {
      try {
        final tempDir = await TempFiles.shareDirectory();
        final sanitizedTitle = entry.rootKey.replaceAll(RegExp(r'[^\w\s-]'), '').trim();
        final filename = sanitizedTitle.isEmpty ? 'vauleto_attachment' : sanitizedTitle;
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
  static Future<bool> shareVaultFile(String archiveJson, {String filename = 'vauleto-backup.vault'}) async {
    return AppLifecycleManager.runWithShareSheet(() async {
      try {
        final tempDir = await TempFiles.shareDirectory();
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
