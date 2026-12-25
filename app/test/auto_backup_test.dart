import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vauleto/services/app_settings.dart';
import 'package:vauleto/services/auto_backup.dart';

void main() {
  group('isDue', () {
    final now = DateTime(2026, 12, 24, 9);

    test('never backed up is due', () {
      expect(AutoBackup.isDue(last: null, now: now, frequency: AutoBackupFrequency.weekly), isTrue);
    });

    test('daily counts calendar days, not 24 hours', () {
      expect(AutoBackup.isDue(last: DateTime(2026, 12, 23, 22), now: now, frequency: AutoBackupFrequency.daily),
          isTrue);
      expect(AutoBackup.isDue(last: DateTime(2026, 12, 24, 1), now: now, frequency: AutoBackupFrequency.daily),
          isFalse);
    });

    test('weekly and monthly', () {
      expect(AutoBackup.isDue(last: DateTime(2026, 12, 18), now: now, frequency: AutoBackupFrequency.weekly),
          isFalse);
      expect(AutoBackup.isDue(last: DateTime(2026, 12, 17), now: now, frequency: AutoBackupFrequency.weekly),
          isTrue);
      expect(AutoBackup.isDue(last: DateTime(2026, 11, 30), now: now, frequency: AutoBackupFrequency.monthly),
          isFalse);
      expect(AutoBackup.isDue(last: DateTime(2026, 11, 24), now: now, frequency: AutoBackupFrequency.monthly),
          isTrue);
    });

    test('a last backup in the future (clock changed) is due', () {
      expect(AutoBackup.isDue(last: DateTime(2027, 1, 5), now: now, frequency: AutoBackupFrequency.monthly),
          isTrue);
    });
  });

  test('file name', () {
    expect(AutoBackup.fileNameFor(DateTime(2026, 3, 7, 23, 59)), 'vauleto-backup-2026-03-07.vault');
    expect(AutoBackup.fileNamePattern.hasMatch('vauleto-backup-2026-03-07.vault'), isTrue);
  });

  group('rotation', () {
    test('keeps the newest N automatic files and never touches others', () {
      final names = [
        'vauleto-backup-2026-01-01.vault',
        'vauleto-backup-2026-03-01.vault',
        'vauleto-backup-2026-02-01.vault',
        'vauleto-backup-2025-12-01.vault',
        // Not automatic backups: manual export, copies, other files.
        'vauleto-backup-2020-01-01T10-00-00.000.vault',
        'vauleto-backup-2020-01-01 (1).vault',
        'vauleto-backup-2020-01-01.vault.bak',
        'notes.txt',
      ];
      expect(AutoBackup.filesToDelete(names, keep: 2), [
        'vauleto-backup-2026-01-01.vault',
        'vauleto-backup-2025-12-01.vault',
      ]);
    });

    test('nothing to delete when at or under the limit', () {
      expect(AutoBackup.filesToDelete(['vauleto-backup-2026-01-01.vault'], keep: 5), isEmpty);
      expect(AutoBackup.filesToDelete(const [], keep: 5), isEmpty);
    });

    test('keep below 1 still keeps the newest', () {
      expect(
        AutoBackup.filesToDelete(['vauleto-backup-2026-01-01.vault', 'vauleto-backup-2026-01-02.vault'], keep: 0),
        ['vauleto-backup-2026-01-01.vault'],
      );
    });
  });

  test('settings round-trip and defaults', () async {
    SharedPreferences.setMockInitialValues({});
    var c = await AutoBackup.loadConfig();
    expect(c.enabled, isFalse);
    expect(c.frequency, AutoBackupFrequency.weekly);
    expect(c.keep, 5);

    await AppSettings.setAutoBackupFolder('content://tree/x', 'Backups');
    await AppSettings.setAutoBackupPasswordEncrypted('{"ciphertext":"..."}');
    await AppSettings.setAutoBackupFrequency('monthly');
    await AppSettings.setAutoBackupError('offline', at: DateTime(2026, 1, 2));
    c = await AutoBackup.loadConfig();
    expect(c.enabled, isTrue);
    expect(c.folderName, 'Backups');
    expect(c.frequency, AutoBackupFrequency.monthly);
    expect(c.error?.$1, 'offline');

    await AppSettings.setAutoBackupError(null);
    expect((await AutoBackup.loadConfig()).error, isNull);
  });
}
