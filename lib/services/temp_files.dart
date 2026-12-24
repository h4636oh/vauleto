import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Decrypted copies (PDFs opened in another app, shared files, scanner
/// pages) are written to the app's cache folder. This removes them.
class TempFiles {
  /// Deletes cached files older than [olderThan]. Files written moments ago
  /// may still be open in another app (a PDF viewer), so locking passes a
  /// grace period; app start clears everything.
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
