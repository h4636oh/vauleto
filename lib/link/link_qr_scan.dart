import 'dart:io';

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
  /// Text of a QR code that is not a Vauleto pairing code, if one was found.
  final String? otherText;
  const PairingScanNoCode([this.otherText]);
}

class PairingScanFound extends PairingScanResult {
  final LinkPairingCode code;
  const PairingScanFound(this.code);
}

/// Takes a photo ([camera]) or picks an image and reads a Vauleto pairing QR
/// from it with ML Kit (on-device). The picked image's cache copy is deleted
/// afterwards because the code contains the pairing secret.
Future<PairingScanResult> scanPairingCode({required bool camera}) async {
  final XFile? file = await AppLifecycleManager.runWithPickerIgnore(
    () => ImagePicker().pickImage(source: camera ? ImageSource.camera : ImageSource.gallery),
  );
  if (file == null) return const PairingScanCancelled();
  final scanner = BarcodeScanner(formats: const [BarcodeFormat.qrCode]);
  try {
    final codes = await scanner.processImage(InputImage.fromFilePath(file.path));
    String? other;
    for (final c in codes) {
      final parsed = LinkPairingCode.tryParse(c.rawValue);
      if (parsed != null) return PairingScanFound(parsed);
      other ??= c.rawValue;
    }
    return PairingScanNoCode(other);
  } finally {
    await scanner.close();
    await _deleteIfCached(file.path);
  }
}

Future<void> _deleteIfCached(String path) async {
  try {
    final tmp = (await getTemporaryDirectory()).path;
    if (path.startsWith(tmp) || path.contains('/cache/')) await File(path).delete();
  } catch (_) {}
}
