import 'package:shared_preferences/shared_preferences.dart';

/// Remembers the home screen's person filter between launches. Separate
/// from AppSettings on purpose: only the people feature uses it.
///
/// null means everyone; '' means documents not assigned to anyone (see
/// `VaultState.unassignedPerson`); anything else is a person's name.
class PersonPrefs {
  static const _keySelectedPerson = 'filter_selected_person';

  static Future<String?> getSelectedPerson() async =>
      (await SharedPreferences.getInstance()).getString(_keySelectedPerson);

  static Future<void> setSelectedPerson(String? person) async {
    final prefs = await SharedPreferences.getInstance();
    if (person == null) {
      await prefs.remove(_keySelectedPerson);
    } else {
      await prefs.setString(_keySelectedPerson, person);
    }
  }
}
