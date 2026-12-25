import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show PlatformException;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../database/vault_database.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/crypto_service.dart';
import '../services/app_settings.dart';
import '../services/auto_backup.dart';
import '../services/share_service.dart';
import '../widgets/app_snack.dart';
import '../widgets/loading_indicator.dart';
import '../widgets/settings_tiles.dart';
import '../services/error_log.dart';

/// "today", "yesterday", "3 days ago", "2 weeks ago", "5 months ago"...
String relativeBackupDate(DateTime at, DateTime now) {
  final days = DateTime(now.year, now.month, now.day).difference(DateTime(at.year, at.month, at.day)).inDays;
  if (days <= 0) return 'today';
  if (days == 1) return 'yesterday';
  if (days < 14) return '$days days ago';
  if (days < 60) return '${days ~/ 7} weeks ago';
  if (days < 730) return '${days ~/ 30} months ago';
  return '${days ~/ 365} years ago';
}

String _capitalised(String s) => s.isEmpty ? s : s[0].toUpperCase() + s.substring(1);

Widget _spinner(BuildContext context) => SizedBox(
  width: 18,
  height: 18,
  child: LoadingIndicator(size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
);

/// Settings › Backup and restore, laid out like Android's settings: a short
/// intro, then "Back up now" (password, create, save or share), "Automatic
/// backups" (main switch, folder, schedule, password) and "Restore".
class BackupScreen extends ConsumerStatefulWidget {
  /// Only the Restore part, opening the file picker straight away: for
  /// someone starting out on a new phone (from the first-run welcome).
  final bool restoreOnly;

  const BackupScreen({super.key, this.restoreOnly = false});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  static const int _minPasswordLength = 12;

  final TextEditingController _exportPasswordController = TextEditingController();
  final TextEditingController _importPasswordController = TextEditingController();
  String? _exportedPayload;
  String? _pickedImportPath;
  String? _pickedImportContent;
  bool _isProcessing = false;

  /// Import progress: entries written so far / total, null when not importing.
  int? _importDone;
  int? _importTotal;

  DateTime? _lastBackupAt;
  bool _lastBackupLoaded = false;

  @override
  void initState() {
    super.initState();
    _loadLastBackup();
    if (widget.restoreOnly) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // If the picker can't open, "Choose backup file" is right there.
        if (mounted) _pickImportFile().catchError((_) {});
      });
    }
  }

  Future<void> _loadLastBackup() async {
    final at = await AppSettings.getLastBackupAt();
    if (!mounted) return;
    setState(() {
      _lastBackupAt = at;
      _lastBackupLoaded = true;
    });
  }

  @override
  void dispose() {
    _exportPasswordController.dispose();
    _importPasswordController.dispose();
    super.dispose();
  }

  Future<void> _exportBackup() async {
    final password = _exportPasswordController.text;
    if (_PasswordStrength.score(password, _minPasswordLength) < 2) {
      showAppSnack(
        context,
        password.length < _minPasswordLength
            ? 'Use at least $_minPasswordLength characters'
            : 'Too easy to guess: use more different characters',
        icon: Icons.error_outline_rounded,
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      // Attachments decrypt in the background after unlock; a backup must
      // contain them, so wait (and read any still missing straight from disk).
      await ref.read(vaultProvider.notifier).attachmentsReady;
      final entries = <VaultEntry>[];
      for (final e in ref.read(vaultProvider).entries) {
        entries.add(e.attachmentsLoaded ? e : e.copyWith(attachments: await VaultDatabase.getAttachments(e.id)));
      }
      final jsonList = entries.map((e) => e.toJson()).toList();
      final rawJson = jsonEncode(jsonList);

      final encryptedVault = await CryptoService.createEncryptedArchive(jsonContent: rawJson, password: password);

      if (!mounted) return;
      setState(() {
        _exportedPayload = encryptedVault;
        _isProcessing = false;
      });

      showAppSnack(context, 'Backup ready', icon: Icons.check_circle_outline_rounded);
    } catch (e, s) {
      ErrorLog.record(e, s, context: 'Create backup');
      if (!mounted) return;
      setState(() => _isProcessing = false);
      showAppSnack(context, 'Backup failed: $e', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _shareExportedFile() async {
    final payload = _exportedPayload;
    if (payload == null) return;
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final ok = await ShareService.shareVaultFile(payload, filename: 'vauleto-backup-$stamp.vault');
    if (ok) {
      // The share sheet returned without error: the archive was written and
      // handed over. (The platform does not tell us whether the user then
      // dismissed the sheet, so this is the best "user has the file" signal.)
      final now = DateTime.now();
      await AppSettings.setLastBackupAt(now);
      if (mounted) setState(() => _lastBackupAt = now);
    } else if (mounted) {
      showAppSnack(context, 'Could not share backup file', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _pickImportFile() async {
    final result = await AppLifecycleManager.runWithPickerIgnore(() async {
      return FilePicker.platform.pickFiles(type: FileType.any, withData: true);
    });
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    String? content = file.bytes != null ? utf8.decode(file.bytes!) : null;
    if (content == null && file.path != null) {
      content = await File(file.path!).readAsString();
    }
    if (content == null || content.trim().isEmpty) {
      if (mounted) {
        showAppSnack(context, 'Could not read the selected file', icon: Icons.error_outline_rounded);
      }
      return;
    }

    setState(() {
      _pickedImportPath = file.name;
      _pickedImportContent = content!.trim();
    });
  }

  Future<void> _importBackup() async {
    final password = _importPasswordController.text;
    final payload = _pickedImportContent?.trim() ?? '';

    if (password.isEmpty || payload.isEmpty) {
      showAppSnack(context, 'Choose a backup file and enter its password');
      return;
    }

    final existingCount = ref.read(vaultProvider).entries.length;
    if (existingCount > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Restore into this vault?'),
          content: Text('Documents that are also in the backup will be replaced.'),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Restore')),
          ],
        ),
      );
      if (confirmed != true) return;
    }
    if (!mounted) return;

    setState(() {
      _isProcessing = true;
      _importDone = null;
      _importTotal = null;
    });
    final messenger = ScaffoldMessenger.of(context);
    void fail(String message) {
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _importDone = _importTotal = null;
      });
      showAppSnackOn(messenger, message, icon: Icons.error_outline_rounded);
    }

    final String decryptedJson;
    try {
      decryptedJson = await CryptoService.decryptArchive(archiveJson: payload, password: password);
    } catch (_) {
      fail('Wrong password or damaged file');
      return;
    }

    // Parse everything before writing anything: one bad item fails the import.
    final List<VaultEntry> entries;
    try {
      entries = VaultEntry.listFromBackupJson(jsonDecode(decryptedJson));
    } on FormatException catch (e) {
      fail('Restore failed, nothing was changed: ${e.message}');
      return;
    }
    if (entries.isEmpty) {
      fail('This backup contains no documents');
      return;
    }

    try {
      if (mounted) setState(() => _importTotal = entries.length);
      final result = await ref
          .read(vaultProvider.notifier)
          .importEntriesDetailed(
            entries,
            onProgress: (done, total) {
              if (mounted) {
                setState(() {
                  _importDone = done;
                  _importTotal = total;
                });
              }
            },
          );

      final parts = [
        if (result.added > 0) '${result.added} new',
        if (result.replaced > 0) '${result.replaced} replaced',
      ];
      showAppSnackOn(
        messenger,
        'Restored ${result.total} document${result.total == 1 ? '' : 's'}'
        '${parts.isEmpty ? '' : ' (${parts.join(', ')})'}',
        icon: Icons.check_circle_outline_rounded,
      );
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _importDone = _importTotal = null;
      });
      Navigator.of(context).pop();
    } catch (e, s) {
      ErrorLog.record(e, s, context: 'Restore');
      fail('Restore failed, nothing was changed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final lastAt = _lastBackupAt;

    return Scaffold(
      appBar: AppBar(title: Text(widget.restoreOnly ? 'Restore from a backup' : 'Backup and restore')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          if (widget.restoreOnly)
            const SettingsIntro(
              'Choose a Vauleto backup file from your old phone and type its password. '
              'Your documents come back as they were.',
            )
          else ...[
            const SettingsIntro('Keep a copy of your documents in an encrypted file, and bring them back from one.'),

            const SettingsSectionHeader('Back up now'),
            SettingsGroup(
              children: [
                if (_lastBackupLoaded)
                  SettingsTile(
                    icon: LucideIcons.history,
                    title: 'Last backup',
                    subtitle: lastAt == null
                        ? 'Never backed up'
                        : _capitalised(relativeBackupDate(lastAt, DateTime.now())),
                  ),
                SettingsBlock(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _exportPasswordController,
                        obscureText: true,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Backup password',
                          prefixIcon: Icon(Icons.lock_outline_rounded),
                        ),
                      ),
                      _PasswordStrength(password: _exportPasswordController.text, minLength: _minPasswordLength),
                    ],
                  ),
                ),
                SettingsBlock(
                  child: SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      icon: _isProcessing ? _spinner(context) : const Icon(LucideIcons.fileUp),
                      label: const Text('Create backup'),
                      onPressed: _isProcessing ? null : _exportBackup,
                    ),
                  ),
                ),
                if (_exportedPayload != null)
                  SettingsTile(
                    icon: LucideIcons.share2,
                    title: 'Save or share file',
                    subtitle: 'Backup ready',
                    onTap: _shareExportedFile,
                  ),
              ],
            ),
            const SettingsFooter('You need this password to restore. Vauleto cannot recover it.'),

            _AutoBackupSection(onBackedUp: _loadLastBackup),
          ],

          const SettingsSectionHeader('Restore'),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.folderOpen,
                title: 'Choose backup file',
                subtitle: _pickedImportPath?.split('/').last ?? 'A .vault file you saved before',
                enabled: !_isProcessing,
                onTap: _isProcessing ? null : _pickImportFile,
              ),
              SettingsBlock(
                child: TextField(
                  controller: _importPasswordController,
                  obscureText: true,
                  decoration: const InputDecoration(labelText: 'Backup password', prefixIcon: Icon(Icons.key_rounded)),
                ),
              ),
              SettingsBlock(
                child: SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    icon: _isProcessing ? _spinner(context) : const Icon(LucideIcons.fileDown),
                    label: const Text('Restore'),
                    onPressed: _isProcessing ? null : _importBackup,
                  ),
                ),
              ),
              if (_importTotal != null)
                SettingsBlock(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: LinearProgressIndicator(
                          value: _importDone == null ? null : _importDone! / _importTotal!,
                          minHeight: 6,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Text(
                        _importDone == null
                            ? 'Preparing ${_importTotal!} document(s)…'
                            : _importDone! < _importTotal!
                            ? 'Encrypting ${_importDone!} of ${_importTotal!}…'
                            : 'Saving ${_importTotal!} document(s)…',
                        style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          const SettingsFooter(
            'Documents that are also in the backup are replaced. If anything goes wrong, nothing is changed.',
          ),
        ],
      ),
    );
  }
}

/// A rough guide to how hard a backup password is to guess.
class _PasswordStrength extends StatelessWidget {
  final String password;
  final int minLength;

  const _PasswordStrength({required this.password, required this.minLength});

  /// 0 (empty) to 4 (strong).
  static int score(String p, int minLength) {
    if (p.isEmpty) return 0;
    if (p.length < minLength) return 1;
    final kinds = [
      RegExp(r'[a-z]'),
      RegExp(r'[A-Z]'),
      RegExp(r'[0-9]'),
      RegExp(r'[^A-Za-z0-9]'),
    ].where((r) => r.hasMatch(p)).length;
    final unique = p.split('').toSet().length;
    if (unique < 5) return 1; // "aaaaaaaaaaaa", "121212121212"
    var s = 2;
    if (kinds >= 3 || p.length >= 16) s++;
    if (kinds >= 3 && p.length >= 16 || p.length >= 24) s++;
    return s;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final s = score(password, minLength);
    if (s == 0) return const SizedBox.shrink();
    const labels = ['', 'Too weak', 'Okay', 'Good', 'Strong'];
    final colors = [cs.outline, cs.error, Colors.orange, Colors.lightGreen, Colors.green];
    final hint = password.length < minLength
        ? '${minLength - password.length} more characters needed'
        : s < 3
        ? 'Longer, or mix in capitals, numbers and symbols'
        : null;
    return Padding(
      padding: const EdgeInsets.only(top: 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: s / 4,
              minHeight: 6,
              color: colors[s],
              backgroundColor: cs.surfaceContainerHighest,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            hint == null ? labels[s] : '${labels[s]} · $hint',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(color: colors[s]),
          ),
        ],
      ),
    );
  }
}

/// The "Automatic backups" group: backups into a folder of the user's choice.
class _AutoBackupSection extends ConsumerStatefulWidget {
  /// Called after a backup made from here, so the screen's "last backup"
  /// line can refresh.
  final VoidCallback onBackedUp;

  const _AutoBackupSection({required this.onBackedUp});

  @override
  ConsumerState<_AutoBackupSection> createState() => _AutoBackupSectionState();
}

class _AutoBackupSectionState extends ConsumerState<_AutoBackupSection> {
  static const int _minPasswordLength = _BackupScreenState._minPasswordLength;

  final TextEditingController _password = TextEditingController();
  AutoBackupConfig? _config;
  bool _editingPassword = false;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _reload();
    AutoBackup.running.addListener(_onRunningChanged);
  }

  @override
  void dispose() {
    AutoBackup.running.removeListener(_onRunningChanged);
    _password.dispose();
    super.dispose();
  }

  void _onRunningChanged() {
    if (!mounted) return;
    setState(() {});
    if (!AutoBackup.running.value) {
      _reload();
      widget.onBackedUp();
    }
  }

  Future<void> _reload() async {
    final c = await AutoBackup.loadConfig();
    if (mounted) setState(() => _config = c);
  }

  void _snack(String text) => showAppSnack(context, text);

  Future<void> _chooseFolder() async {
    try {
      final picked = await BackupFolderChannel.pickFolder();
      if (picked == null) return;
      await AutoBackup.setFolder(picked.uri, picked.name);
      await _reload();
      if (mounted) _snack('Automatic backups go to “${picked.name}”');
    } catch (e) {
      if (mounted) _snack('Could not use that folder: ${e is PlatformException ? (e.message ?? e.code) : e}');
    }
  }

  Future<void> _savePassword() async {
    final pw = _password.text;
    if (_PasswordStrength.score(pw, _minPasswordLength) < 2) {
      _snack(
        pw.length < _minPasswordLength
            ? 'Use at least $_minPasswordLength characters'
            : 'Too easy to guess: use more different characters',
      );
      return;
    }
    setState(() => _busy = true);
    try {
      await AutoBackup.setPassword(pw);
      _password.clear();
      _editingPassword = false;
      await _reload();
      if (mounted) _snack('Backup password saved. You will need it to restore.');
    } catch (e) {
      if (mounted) _snack('Could not save the password: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _setFrequency(AutoBackupFrequency f) async {
    await AppSettings.setAutoBackupFrequency(f.id);
    await _reload();
  }

  Future<void> _setKeep(int n) async {
    await AppSettings.setAutoBackupKeep(n);
    await _reload();
  }

  Future<void> _backUpNow() async {
    final container = ProviderScope.containerOf(context, listen: false);
    final messenger = ScaffoldMessenger.of(context);
    final result = await AutoBackup.runIfDue(
      notifier: container.read(vaultProvider.notifier),
      readState: () => container.read(vaultProvider),
      force: true,
    );
    switch (result.status) {
      case AutoBackupStatus.done:
        showAppSnackOn(messenger, 'Saved ${result.message}', icon: Icons.check_circle_outline_rounded);
      case AutoBackupStatus.failed:
        showAppSnackOn(messenger, result.message ?? 'Automatic backup failed', icon: Icons.error_outline_rounded);
      case AutoBackupStatus.skipped:
        showAppSnackOn(messenger, 'Not backed up: ${result.message}', icon: Icons.error_outline_rounded);
    }
  }

  Future<void> _turnOff() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Turn off automatic backups?'),
        content: const Text(
          'Vauleto forgets the folder and the backup password. Backups already in the folder are kept.',
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Turn off')),
        ],
      ),
    );
    if (ok != true) return;
    await AutoBackup.disable();
    await _reload();
  }

  /// The main switch: on starts set-up by choosing a folder; off forgets
  /// the folder and password (after asking).
  Future<void> _toggle(bool on) => on ? _chooseFolder() : _turnOff();

  Future<void> _pickFrequency(AutoBackupConfig c) async {
    final f = await showSettingsChoiceSheet<AutoBackupFrequency>(
      context: context,
      title: 'How often',
      selected: c.frequency,
      choices: [for (final f in AutoBackupFrequency.values) (value: f, title: f.label, subtitle: null, icon: null)],
    );
    if (f != null) await _setFrequency(f);
  }

  Future<void> _pickKeep(AutoBackupConfig c) async {
    final n = await showSettingsChoiceSheet<int>(
      context: context,
      title: 'Keep',
      selected: c.keep,
      choices: [
        for (final n in {3, 5, 10, 20, c.keep}.toList()..sort())
          (value: n, title: 'The newest $n backups', subtitle: null, icon: null),
      ],
      footer: 'Older automatic backups in the folder are deleted.',
    );
    if (n != null) await _setKeep(n);
  }

  @override
  Widget build(BuildContext context) {
    final c = _config;
    if (c == null) return const SizedBox.shrink();
    final running = AutoBackup.running.value;
    final setUp = c.folderUri != null || c.hasPassword;
    final showPasswordField = !c.hasPassword || _editingPassword;
    final now = DateTime.now();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SettingsSectionHeader('Automatic backups'),
        SettingsMainSwitch(
          title: 'Use automatic backups',
          subtitle: c.enabled
              ? c.frequency.label
              : c.folderUri == null && c.hasPassword
              ? 'Choose a folder to start'
              : c.folderUri != null
              ? 'Set a backup password to start'
              : null,
          value: setUp,
          onChanged: running ? null : _toggle,
        ),
        if (setUp)
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.folderOpen,
                title: 'Folder',
                subtitle: c.folderName ?? 'No folder chosen',
                enabled: !running,
                onTap: running ? null : _chooseFolder,
              ),
              SettingsTile(
                icon: LucideIcons.repeat,
                title: 'How often',
                subtitle: c.frequency.label,
                onTap: () => _pickFrequency(c),
              ),
              SettingsTile(
                icon: LucideIcons.layers,
                title: 'Keep',
                subtitle: 'The newest ${c.keep} backups',
                onTap: () => _pickKeep(c),
              ),
              if (showPasswordField) ...[
                SettingsBlock(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TextField(
                        controller: _password,
                        obscureText: true,
                        onChanged: (_) => setState(() {}),
                        decoration: const InputDecoration(
                          labelText: 'Backup password',
                          prefixIcon: Icon(Icons.lock_outline_rounded),
                        ),
                      ),
                      _PasswordStrength(password: _password.text, minLength: _minPasswordLength),
                    ],
                  ),
                ),
                SettingsBlock(
                  child: Row(
                    children: [
                      if (c.hasPassword) ...[
                        OutlinedButton(
                          onPressed: () => setState(() {
                            _editingPassword = false;
                            _password.clear();
                          }),
                          child: const Text('Cancel'),
                        ),
                        const SizedBox(width: 8),
                      ],
                      Expanded(
                        child: FilledButton.tonal(
                          onPressed: _busy ? null : _savePassword,
                          child: const Text('Save password'),
                        ),
                      ),
                    ],
                  ),
                ),
              ] else
                SettingsTile(
                  icon: Icons.lock_outline_rounded,
                  title: 'Backup password',
                  subtitle: 'Set · Tap to change',
                  onTap: () => setState(() => _editingPassword = true),
                ),
              SettingsTile(
                icon: LucideIcons.history,
                title: 'Last automatic backup',
                subtitle: c.lastAt == null ? 'None yet' : _capitalised(relativeBackupDate(c.lastAt!, now)),
              ),
              if (c.error != null)
                SettingsTile(
                  icon: LucideIcons.triangleAlert,
                  title: 'Last try failed',
                  subtitle: '${c.error!.$1} (${relativeBackupDate(c.error!.$2, now)})',
                  destructive: true,
                ),
              SettingsTile(
                icon: LucideIcons.fileUp,
                title: 'Back up now',
                subtitle: c.enabled ? 'Save a backup to the folder' : 'Choose a folder and a password first',
                enabled: c.enabled && !running,
                onTap: c.enabled && !running ? _backUpNow : null,
                trailing: running ? _spinner(context) : null,
              ),
            ],
          ),
        SettingsFooter(
          setUp
              ? 'You need the backup password to restore. Turning this off keeps backups already in the folder.'
              : 'Save an encrypted backup to a folder on a schedule, for example a folder that syncs to the cloud.',
        ),
      ],
    );
  }
}
