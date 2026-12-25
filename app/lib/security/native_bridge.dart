import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import '../models/vault_entry.dart';

class NativeBridge {
  static const MethodChannel _channel = MethodChannel('com.h4636oh.vauleto/native');

  /// Copies text to Android clipboard with EXTRA_IS_SENSITIVE flag and 30-second auto-clear timer.
  static Future<void> copySensitiveText({
    required String label,
    required String text,
    int timeoutSeconds = 30,
  }) async {
    try {
      await _channel.invokeMethod('copySensitiveText', {
        'label': label,
        'text': text,
        'timeoutSeconds': timeoutSeconds,
      });
    } on PlatformException catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
    } on MissingPluginException catch (_) {
      await Clipboard.setData(ClipboardData(text: text));
    }
  }

  static int? _sdkInt;

  /// Android's API level (Build.VERSION.SDK_INT), asked once and cached; 0
  /// off Android or when the platform side doesn't answer.
  static Future<int> sdkInt() async {
    final cached = debugSdkIntOverride ?? _sdkInt;
    if (cached != null) return cached;
    var v = 0;
    if (!kIsWeb && Platform.isAndroid) {
      try {
        v = await _channel.invokeMethod<int>('sdkInt') ?? 0;
      } on PlatformException catch (_) {
      } on MissingPluginException catch (_) {}
    }
    return _sdkInt = v;
  }

  /// Tests: pretend to run on this API level (null: ask the platform).
  @visibleForTesting
  static int? debugSdkIntOverride;

  /// Android 13+ (API 33) shows its own "Copied" confirmation for every
  /// clipboard write, so the app doesn't add a toast of its own there.
  static Future<bool> systemConfirmsCopy() async => await sdkInt() >= 33;

  /// Names and dates of documents with an expiry or reminder, for the
  /// daily notification check.
  static Future<void> syncReminders(List<VaultEntry> entries) async {
    try {
      final items = [
        for (final e in entries)
          if (e.expiresAt != null || e.remindAt != null)
            {'id': e.id, 'title': e.rootKey, 'expiresAt': e.expiresAt, 'remindAt': e.remindAt},
      ];
      await _channel.invokeMethod('syncReminders', {'json': jsonEncode(items)});
    } on PlatformException catch (_) {}
  }

  /// Asks for notification permission (Android 13+). Returns whether granted
  /// at the time of the call.
  static Future<bool> requestNotificationPermission() async {
    try {
      return await _channel.invokeMethod<bool>('requestNotificationPermission') ?? false;
    } on PlatformException catch (_) {
      return false;
    } on MissingPluginException catch (_) {
      return false;
    }
  }

  /// Fetches incoming shared media (photo/PDF) from native Android Send Intent if launched via Share menu.
  static Future<Map<String, dynamic>?> getInitialSharedMedia() async {
    try {
      final res = await _channel.invokeMethod('getInitialSharedMedia');
      if (res != null && res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } on PlatformException catch (_) {}
    return null;
  }

  /// One-shot launcher shortcut / reminder-notification action (`new` | `scan` | `search` | `open`).
  static Future<Map<String, dynamic>?> getLaunchAction() async {
    try {
      final res = await _channel.invokeMethod('getLaunchAction');
      if (res != null && res is Map) {
        return Map<String, dynamic>.from(res);
      }
    } on PlatformException catch (_) {}
    return null;
  }

  /// Opens an external URL or email link via native Android Intent.
  static Future<void> launchUrl(String url) async {
    try {
      await _channel.invokeMethod('launchUrl', {'url': url});
    } on PlatformException catch (_) {}
  }

  /// Opens a local file with an external app (PDF viewer, gallery, etc.).
  static Future<bool> openExternalFile({
    required String path,
    required String mimeType,
  }) async {
    try {
      final ok = await _channel.invokeMethod<bool>('openExternalFile', {
        'path': path,
        'mimeType': mimeType,
      });
      return ok == true;
    } on PlatformException catch (_) {
      return false;
    }
  }

  /// Number of pages in a PDF; 0 if it can't be read.
  static Future<int> pdfPageCount(Uint8List pdf) async {
    try {
      return await _channel.invokeMethod<int>('pdfPageCount', {'bytes': pdf}) ?? 0;
    } on PlatformException catch (_) {
      return 0;
    }
  }

  /// Draws pages [from] until [from] + [count] of a PDF as JPEG images,
  /// [width] pixels wide (fewer at the end of the document). Also reports
  /// the document's page count; an unreadable PDF gives 0 pages.
  static Future<PdfRender> renderPdfPages(
    Uint8List pdf, {
    int from = 0,
    int count = 6,
    int width = 1080,
  }) async {
    try {
      final res = await _channel.invokeMapMethod<String, Object?>('renderPdfPages', {
        'bytes': pdf,
        'width': width,
        'from': from,
        'count': count,
      });
      if (res == null) return PdfRender.empty;
      final pages = [for (final p in (res['pages'] as List? ?? const [])) p as Uint8List];
      final aspects = [for (final a in (res['aspects'] as List? ?? const [])) (a as num).toDouble()];
      return PdfRender(
        pageCount: (res['pageCount'] as num?)?.toInt() ?? 0,
        pages: pages,
        aspects: aspects.length == pages.length ? aspects : null,
      );
    } on PlatformException catch (_) {
      return PdfRender.empty;
    }
  }
}

/// Result of [NativeBridge.renderPdfPages].
class PdfRender {
  /// Pages in the whole document.
  final int pageCount;

  /// The requested pages, as JPEG bytes.
  final List<Uint8List> pages;

  /// Width / height of each page in [pages], when known.
  final List<double>? aspects;

  const PdfRender({required this.pageCount, required this.pages, this.aspects});

  static const empty = PdfRender(pageCount: 0, pages: []);
}
