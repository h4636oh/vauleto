import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Decrypted copies (PDFs opened in another app, shared files, scanner
/// pages) are written to the app's cache folder. This removes them.
class TempFiles {
  /// The only cache subfolder the app's FileProvider serves
  /// (android/app/src/main/res/xml/file_paths.xml).
  static const shareFolder = 'share';

  /// Where decrypted files handed to other apps are written: `cache/share/`.
  /// Created if missing.
  static Future<Directory> shareDirectory() async {
    final dir = Directory('${(await getTemporaryDirectory()).path}/$shareFolder');
    if (!await dir.exists()) await dir.create(recursive: true);
    return dir;
  }

  /// Deletes cached files older than [olderThan] (everything by default).
  /// Locking passes a few seconds so an app that is just opening a PDF we
  /// handed it can still read it (once opened it keeps reading); the lock
  /// then clears the rest shortly after, and app start clears everything.
  static Future<void> wipe({Duration olderThan = Duration.zero}) async {
    try {
      final dir = await getTemporaryDirectory();
      if (!await dir.exists()) return;
      final cutoff = DateTime.now().subtract(olderThan);
      await for (final e in dir.list(recursive: true, followLinks: false)) {
        if (e is! File) continue;
        try {
          if (olderThan == Duration.zero || (await e.lastModified()).isBefore(cutoff)) {
            await e.delete();
          }
        } catch (_) {
          // In use or already gone: try again next time.
        }
      }
    } catch (_) {
      // No cache folder (tests): nothing to clear.
    }
  }
}
