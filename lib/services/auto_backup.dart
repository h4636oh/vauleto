import 'dart:convert';
import 'dart:isolate';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../database/vault_database.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../providers/vault_provider.dart';
import '../security/crypto_service.dart';
import 'app_settings.dart';
import 'error_log.dart';

/// How often automatic backups run. Stored by [id].
enum AutoBackupFrequency {
  daily('daily', 'Daily', 1),
  weekly('weekly', 'Weekly', 7),
  monthly('monthly', 'Monthly', 30);

  const AutoBackupFrequency(this.id, this.label, this.days);

  final String id;
  final String label;

  /// Calendar days that must pass since the last automatic backup.
  final int days;

  static AutoBackupFrequency fromId(String? id) =>
      values.firstWhere((f) => f.id == id, orElse: () => AutoBackupFrequency.weekly);
}

/// The folder picked for automatic backups, through the Storage Access
/// Framework (BackupFolder.kt). Works with local storage, SD cards, USB
/// drives and cloud apps that offer folders.
class BackupFolderChannel {
  static const MethodChannel _channel = MethodChannel('com.h4636oh.vauleto/backup_folder');

  /// Opens the system folder picker. Null when cancelled.
  static Future<({String uri, String name})?> pickFolder() async {
    final res = await AppLifecycleManager.runWithPickerIgnore(
      () => _channel.invokeMapMethod<String, dynamic>('pickFolder'),
    );
    if (res == null) return null;
    return (uri: res['uri'] as String, name: (res['name'] as String?) ?? 'Folder');
  }

  /// Whether the app still holds write access and the folder is reachable.
  static Future<bool> checkAccess(String uri) async =>
      await _channel.invokeMethod<bool>('checkAccess', {'uri': uri}) ?? false;

  /// Writes [data] (a String or Uint8List) as [name], replacing a file of
  /// that name.
  static Future<void> writeFile(String uri, String name, Object data,
      {String mimeType = 'application/octet-stream'}) async {
    await _channel.invokeMethod<bool>('writeFile', {
      'uri': uri,
      'name': name,
      'data': data,
      'mimeType': mimeType,
    });
  }

  /// Names of the files directly in the folder.
  static Future<List<String>> listFiles(String uri) async =>
      (await _channel.invokeListMethod<String>('listFiles', {'uri': uri})) ?? const [];

  static Future<bool> deleteFile(String uri, String name) async =>
      await _channel.invokeMethod<bool>('deleteFile', {'uri': uri, 'name': name}) ?? false;

  /// Gives up the app's persisted access to the folder.
  static Future<void> releaseFolder(String uri) async {
    try {
      await _channel.invokeMethod<bool>('releaseFolder', {'uri': uri});
    } on PlatformException catch (_) {
    } on MissingPluginException catch (_) {}
  }
}

/// Automatic backup settings, as shown in the backup screen.
class AutoBackupConfig {
  final String? folderUri;
  final String? folderName;
  final AutoBackupFrequency frequency;
  final bool hasPassword;
  final int keep;
  final DateTime? lastAt;
  final (String, DateTime)? error;

  const AutoBackupConfig({
    required this.folderUri,
    required this.folderName,
    required this.frequency,
    required this.hasPassword,
    required this.keep,
    required this.lastAt,
    required this.error,
  });

  /// A folder and a password are both set.
  bool get enabled => folderUri != null && hasPassword;
}

enum AutoBackupStatus {
  /// Written (and old automatic backups rotated out).
  done,

  /// Not set up, not due yet, vault locked or empty, or already running.
  skipped,

  /// Tried and failed; the reason is kept for the next notice.
  failed,
}

class AutoBackupResult {
  final AutoBackupStatus status;

  /// File name written, or why it failed / was skipped.
  final String? message;

  const AutoBackupResult(this.status, [this.message]);
}

/// Writes an encrypted `.vault` archive into the chosen folder shortly after
/// unlock when the last one is older than the chosen frequency, keeping the
/// newest [AppSettings.getAutoBackupKeep] automatic files there.
///
/// Nothing can be decrypted while the vault is locked (the database key needs
/// the owner's fingerprint or PIN), so backups only run while unlocked.
class AutoBackup {
  /// Exactly the names automatic backups use; manual exports and any other
  /// file in the folder never match, so rotation never deletes them.
  static final RegExp fileNamePattern = RegExp(r'^vauleto-backup-\d{4}-\d{2}-\d{2}\.vault$');

  /// `vauleto-backup-YYYY-MM-DD.vault` for [day] (local date).
  static String fileNameFor(DateTime day) {
    String two(int v) => v.toString().padLeft(2, '0');
    return 'vauleto-backup-${day.year.toString().padLeft(4, '0')}-${two(day.month)}-${two(day.day)}.vault';
  }

  /// Due when there was no automatic backup yet, or at least
  /// [AutoBackupFrequency.days] calendar days have passed since the last one
  /// (or the clock went backwards).
  static bool isDue({required DateTime? last, required DateTime now, required AutoBackupFrequency frequency}) {
    if (last == null) return true;
    if (last.isAfter(now)) return true;
    final days = DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(last.year, last.month, last.day))
        .inDays;
    return days >= frequency.days;
  }

  /// Automatic backup files in [names] beyond the newest [keep], oldest last
  /// in the list order. Names that don't match [fileNamePattern] are never
  /// returned.
  static List<String> filesToDelete(Iterable<String> names, {required int keep}) {
    final auto = names.where(fileNamePattern.hasMatch).toSet().toList()
      ..sort((a, b) => b.compareTo(a)); // the date sorts as text: newest first
    final k = keep < 1 ? 1 : keep;
    return auto.length <= k ? const [] : auto.sublist(k);
  }

  static Future<AutoBackupConfig> loadConfig() async => AutoBackupConfig(
        folderUri: await AppSettings.getAutoBackupFolderUri(),
        folderName: await AppSettings.getAutoBackupFolderName(),
        frequency: AutoBackupFrequency.fromId(await AppSettings.getAutoBackupFrequency()),
        hasPassword: await AppSettings.getAutoBackupPasswordEncrypted() != null,
        keep: await AppSettings.getAutoBackupKeep(),
        lastAt: await AppSettings.getLastAutoBackupAt(),
        error: await AppSettings.getAutoBackupError(),
      );

  /// Stores [password] encrypted with the vault's database key (only works
  /// while unlocked).
  static Future<void> setPassword(String password) async {
    final enc = await CryptoService.encryptString(password);
    await AppSettings.setAutoBackupPasswordEncrypted(enc);
  }

  /// Uses [uri] from now on, releasing the previously chosen folder. The next
  /// unlock backs up straight away.
  static Future<void> setFolder(String uri, String name) async {
    final old = await AppSettings.getAutoBackupFolderUri();
    await AppSettings.setAutoBackupFolder(uri, name);
    if (old != null && old != uri) await BackupFolderChannel.releaseFolder(old);
    await AppSettings.setLastAutoBackupAt(null);
    await AppSettings.setAutoBackupError(null);
  }

  /// Turns automatic backups off: forgets the folder (files already written
  /// stay), the password and any error.
  static Future<void> disable() async {
    final old = await AppSettings.getAutoBackupFolderUri();
    await AppSettings.setAutoBackupFolder(null, null);
    await AppSettings.setAutoBackupPasswordEncrypted(null);
    await AppSettings.setAutoBackupError(null);
    await AppSettings.setLastAutoBackupAt(null);
    if (old != null) await BackupFolderChannel.releaseFolder(old);
  }

  /// True while a backup is being made; the backup screen listens to it.
  static final ValueNotifier<bool> running = ValueNotifier(false);

  /// Backs up if set up and due (always when [force]). Never throws; a
  /// failure is recorded (see [AppSettings.getAutoBackupError]) and the
  /// settings are kept, so the next unlock tries again.
  static Future<AutoBackupResult> runIfDue({
    required VaultNotifier notifier,
    required VaultState Function() readState,
    bool force = false,
    DateTime Function() clock = DateTime.now,
  }) async {
    if (running.value) return const AutoBackupResult(AutoBackupStatus.skipped, 'Already running');
    final config = await loadConfig();
    final uri = config.folderUri;
    if (uri == null || !config.hasPassword) {
      return const AutoBackupResult(AutoBackupStatus.skipped, 'Not set up');
    }
    if (!force && !isDue(last: config.lastAt, now: clock(), frequency: config.frequency)) {
      return const AutoBackupResult(AutoBackupStatus.skipped, 'Not due');
    }
    if (!readState().isAppUnlocked) return const AutoBackupResult(AutoBackupStatus.skipped, 'Locked');

    running.value = true;
    try {
      // The password first: it needs the database key, held only while unlocked.
      final String password;
      try {
        password = await CryptoService.decryptString((await AppSettings.getAutoBackupPasswordEncrypted())!);
      } catch (_) {
        return await _fail('The automatic backup password can no longer be read. Set it again.');
      }

      await notifier.attachmentsReady;
      final state = readState();
      if (!state.isAppUnlocked) return const AutoBackupResult(AutoBackupStatus.skipped, 'Locked');
      if (state.entries.isEmpty) {
        // Never rotate good backups out for an empty one.
        return const AutoBackupResult(AutoBackupStatus.skipped, 'No documents');
      }
      final json = <Map<String, dynamic>>[];
      for (final e in state.entries) {
        final full = e.attachmentsLoaded
            ? e
            : e.copyWith(attachments: await VaultDatabase.getAttachments(e.id));
        json.add(full.toJson());
      }
      final keepOld = state.unreadableIds.isNotEmpty;

      if (!await _safe(() => BackupFolderChannel.checkAccess(uri), false)) {
        return await _fail(
          'No access to "${config.folderName ?? 'the backup folder'}". '
          'It may have been removed, disconnected or be offline. Choose the folder again.',
        );
      }

      final archive = await _encryptOffThread(json, password);
      if (!readState().isAppUnlocked) {
        return const AutoBackupResult(AutoBackupStatus.skipped, 'Locked');
      }

      final now = clock();
      final name = fileNameFor(now);
      try {
        await BackupFolderChannel.writeFile(uri, name, archive);
      } on PlatformException catch (e) {
        return await _fail(
          e.code == 'no_permission'
              ? 'Access to "${config.folderName ?? 'the backup folder'}" was taken away. Choose the folder again.'
              : 'Could not write to "${config.folderName ?? 'the backup folder'}": ${e.message ?? e.code}',
        );
      }

      await AppSettings.setLastAutoBackupAt(now);
      await AppSettings.setLastBackupAt(now);
      await AppSettings.setAutoBackupError(null);

      // Documents that could not be read are missing from this backup:
      // keep every older one that may still contain them.
      if (!keepOld) {
        try {
          final names = await BackupFolderChannel.listFiles(uri);
          for (final old in filesToDelete(names, keep: config.keep)) {
            await _safe(() => BackupFolderChannel.deleteFile(uri, old), false);
          }
        } catch (e) {
          debugPrint('Auto backup rotation skipped: $e');
        }
      }
      return AutoBackupResult(AutoBackupStatus.done, name);
    } catch (e, s) {
      ErrorLog.record(e, s, context: 'Automatic backup');
      return await _fail('Automatic backup failed: $e');
    } finally {
      running.value = false;
    }
  }

  static Future<AutoBackupResult> _fail(String message) async {
    await AppSettings.setAutoBackupError(message);
    return AutoBackupResult(AutoBackupStatus.failed, message);
  }

  static Future<T> _safe<T>(Future<T> Function() f, T fallback) async {
    try {
      return await f();
    } catch (_) {
      return fallback;
    }
  }

  /// Argon2id is deliberately slow: derive and encrypt on a background
  /// isolate so the UI keeps running. Only the sendable inputs are captured.
  static Future<String> _encryptOffThread(List<Map<String, dynamic>> json, String password) =>
      Isolate.run(() => CryptoService.createEncryptedArchive(jsonContent: jsonEncode(json), password: password));
}
