import 'package:flutter/services.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth/error_codes.dart' as auth_error;
import '../lifecycle/app_lifecycle_manager.dart';

class BiometricService {
  static final LocalAuthentication _auth = LocalAuthentication();

  /// Prompts for strong biometric authentication (Class 3 BIOMETRIC_STRONG) with PIN fallback.
  static Future<bool> authenticate({required String reason}) async {
    return await AppLifecycleManager.runWithPickerIgnore(() async {
      try {
        final bool authenticated = await _auth.authenticate(
          localizedReason: reason,
          options: const AuthenticationOptions(
            stickyAuth: true,
            biometricOnly: false,
            useErrorDialogs: true,
          ),
        );
        return authenticated;
      } on PlatformException catch (e) {
        if (e.code == auth_error.notAvailable || e.code == auth_error.notEnrolled) {
          // Fall back gracefully if not enrolled or available
          return false;
        }
        return false;
      } catch (e) {
        return false;
      }
    });
  }
}
