import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:google_mlkit_barcode_scanning/google_mlkit_barcode_scanning.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';

import '../lifecycle/app_lifecycle_manager.dart';
import 'link_crypto.dart';

/// Outcome of [scanPairingCode].
sealed class PairingScanResult {
  const PairingScanResult();
}

class PairingScanCancelled extends PairingScanResult {
  const PairingScanCancelled();
}

class PairingScanNoCode extends PairingScanResult {
  const PairingScanNoCode();
}

/// A pairing code from an extension that speaks an older protocol version:
/// it must be updated before pairing.
class PairingScanOutdated extends PairingScanResult {
  const PairingScanOutdated();
}

class PairingScanFound extends PairingScanResult {
  final LinkPairingCode code;
  const PairingScanFound(this.code);
}

/// Scans a pairing QR live with the Google code scanner (Play services'
/// viewfinder, decoded on the device, no camera permission). When the
/// scanner module is not on the phone yet, [onPreparing] is called while it
/// downloads. If the live scanner cannot be used (no Play services, the
/// download failed), falls back to taking a photo of the code.
Future<PairingScanResult> scanPairingCodeLive({VoidCallback? onPreparing}) async {
  try {
    if (!await LiveQrScanner.isReady()) {
      onPreparing?.call();
      if (!await LiveQrScanner.prepare()) return await scanPairingCode(camera: true);
    }
    final raw = await AppLifecycleManager.runWithPickerIgnore(LiveQrScanner.scan);
    if (raw == null) return const PairingScanCancelled();
    return _resultFor([raw]);
  } on LiveQrUnavailable {
    return await scanPairingCode(camera: true);
  }
}

/// Takes a photo ([camera]) or picks an image and reads a Vauleto pairing QR
/// from it with ML Kit (on-device). The picked image's cache copy is deleted
/// afterwards because the code contains the pairing secret.
Future<PairingScanResult> scanPairingCode({required bool camera}) async {
  final override = debugPhotoScan;
  if (override != null) return override(camera: camera);
  final XFile? file = await AppLifecycleManager.runWithPickerIgnore(
    () => ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery),
  );
  if (file == null) return const PairingScanCancelled();
  final scanner = BarcodeScanner(formats: const [BarcodeFormat.qrCode]);
  try {
    final codes = await scanner.processImage(InputImage.fromFilePath(file.path));
    return _resultFor(codes.map((c) => c.rawValue));
  } finally {
    await scanner.close();
    await _deleteIfCached(file.path);
  }
}

/// Tests: replaces the photo path of [scanPairingCode].
@visibleForTesting
Future<PairingScanResult> Function({required bool camera})? debugPhotoScan;

PairingScanResult _resultFor(Iterable<String?> raws) {
  var outdated = false;
  for (final raw in raws) {
    final parsed = LinkPairingCode.tryParse(raw);
    if (parsed != null) return PairingScanFound(parsed);
    outdated |= LinkPairingCode.isOutdated(raw);
  }
  return outdated ? const PairingScanOutdated() : const PairingScanNoCode();
}

/// The live scanner could not run; the caller falls back to a photo.
class LiveQrUnavailable implements Exception {
  const LiveQrUnavailable();
}

/// The native Google code scanner (android/.../QrScanner.kt).
abstract final class LiveQrScanner {
  @visibleForTesting
  static const channel = MethodChannel('com.h4636oh.vauleto/qr_scan');

  /// Whether the scanner module is already on the phone.
  static Future<bool> isReady() async {
    try {
      return await channel.invokeMethod<bool>('isReady') ?? false;
    } on MissingPluginException {
      throw const LiveQrUnavailable();
    } on PlatformException {
      return false;
    }
  }

  /// Downloads the scanner module; true once it is installed.
  static Future<bool> prepare() async {
    try {
      return await channel.invokeMethod<bool>('prepare') ?? false;
    } on MissingPluginException {
      throw const LiveQrUnavailable();
    } on PlatformException {
      return false;
    }
  }

  /// The scanned QR's text, or null when the user backed out.
  static Future<String?> scan() async {
    try {
      return await channel.invokeMethod<String>('scan');
    } on MissingPluginException {
      throw const LiveQrUnavailable();
    } on PlatformException {
      throw const LiveQrUnavailable();
    }
  }
}

Future<void> _deleteIfCached(String path) async {
  try {
    final tmp = (await getTemporaryDirectory()).path;
    if (path.startsWith(tmp) || path.contains('/cache/')) await File(path).delete();
  } catch (_) {}
}
