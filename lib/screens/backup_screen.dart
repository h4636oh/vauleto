import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../database/vault_database.dart';
import '../lifecycle/app_lifecycle_manager.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/crypto_service.dart';
import '../services/app_settings.dart';
import '../services/share_service.dart';
import '../widgets/loading_indicator.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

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
  }

  Future<void> _loadLastBackup() async {
    final at = await AppSettings.getLastBackupAt();
    if (!mounted) return;
    setState(() {
      _lastBackupAt = at;
      _lastBackupLoaded = true;
    });
  }

  /// "today", "yesterday", "3 days ago", "2 weeks ago", "5 months ago"...
  static String _relativeDate(DateTime at, DateTime now) {
    final days = DateTime(now.year, now.month, now.day)
        .difference(DateTime(at.year, at.month, at.day))
        .inDays;
    if (days <= 0) return 'today';
    if (days == 1) return 'yesterday';
    if (days < 14) return '$days days ago';
    if (days < 60) return '${days ~/ 7} weeks ago';
    if (days < 730) return '${days ~/ 30} months ago';
    return '${days ~/ 365} years ago';
  }

  String get _lastBackupText {
    final at = _lastBackupAt;
    if (at == null) return 'Never backed up';
    return 'Last backup: ${_relativeDate(at, DateTime.now())}';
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
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            password.length < _minPasswordLength
                ? 'Use at least $_minPasswordLength characters'
                : 'Too easy to guess: use more different characters',
          ),
        ),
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
        entries.add(
          e.attachmentsLoaded
              ? e
              : e.copyWith(attachments: await VaultDatabase.getAttachments(e.id)),
        );
      }
      final jsonList = entries.map((e) => e.toJson()).toList();
      final rawJson = jsonEncode(jsonList);

      final encryptedVault = await CryptoService.createEncryptedArchive(
        jsonContent: rawJson,
        password: password,
      );

      if (!mounted) return;
      setState(() {
        _exportedPayload = encryptedVault;
        _isProcessing = false;
      });

      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Encrypted .vault archive ready — share or copy it')),
      );
    } catch (e) {
      if (!mounted) return;
      setState(() => _isProcessing = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Export failed: $e')),
      );
    }
  }

  Future<void> _shareExportedFile() async {
    final payload = _exportedPayload;
    if (payload == null) return;
    final stamp = DateTime.now().toIso8601String().replaceAll(':', '-');
    final ok = await ShareService.shareVaultFile(
      payload,
      filename: 'vauleto-backup-$stamp.vault',
    );
    if (ok) {
      // The share sheet returned without error: the archive was written and
      // handed over. (The platform does not tell us whether the user then
      // dismissed the sheet, so this is the best "user has the file" signal.)
      final now = DateTime.now();
      await AppSettings.setLastBackupAt(now);
      if (mounted) setState(() => _lastBackupAt = now);
    } else if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Could not share backup file')),
      );
    }
  }

  Future<void> _pickImportFile() async {
    final result = await AppLifecycleManager.runWithPickerIgnore(() async {
      return FilePicker.platform.pickFiles(
        type: FileType.any,
        withData: true,
      );
    });
    if (result == null || result.files.isEmpty) return;

    final file = result.files.first;
    String? content = file.bytes != null ? utf8.decode(file.bytes!) : null;
    if (content == null && file.path != null) {
      content = await File(file.path!).readAsString();
    }
    if (content == null || content.trim().isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not read the selected file')),
        );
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
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Choose a .vault file and enter its master password')),
      );
      return;
    }

    final existingCount = ref.read(vaultProvider).entries.length;
    if (existingCount > 0) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Import into existing vault?'),
          content: Text(
            'You already have $existingCount record(s). Import will add or replace entries that share the same ID. Continue?',
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
            FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Import')),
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
      messenger.showSnackBar(
        SnackBar(content: Text(message), backgroundColor: Colors.redAccent),
      );
    }

    final String decryptedJson;
    try {
      decryptedJson = await CryptoService.decryptArchive(
        archiveJson: payload,
        password: password,
      );
    } catch (_) {
      fail('Import failed: invalid password or corrupted .vault file');
      return;
    }

    // Parse everything before writing anything: one bad item fails the import.
    final List<VaultEntry> entries;
    try {
      entries = VaultEntry.listFromBackupJson(jsonDecode(decryptedJson));
    } on FormatException catch (e) {
      fail('Import failed, nothing was changed: ${e.message}');
      return;
    }
    if (entries.isEmpty) {
      fail('This backup contains no documents');
      return;
    }

    try {
      if (mounted) setState(() => _importTotal = entries.length);
      final result = await ref.read(vaultProvider.notifier).importEntriesDetailed(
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
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            'Imported ${result.total} document${result.total == 1 ? '' : 's'}'
            '${parts.isEmpty ? '' : ' (${parts.join(', ')})'}',
          ),
        ),
      );
      if (!mounted) return;
      setState(() {
        _isProcessing = false;
        _importDone = _importTotal = null;
      });
      Navigator.of(context).pop();
    } catch (e) {
      fail('Import failed, nothing was changed: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Row(
            children: [
              Icon(Icons.import_export_rounded),
              SizedBox(width: 8),
              Text('Offline Archive Backup'),
            ],
          ),
          bottom: const TabBar(
            tabs: [
              Tab(icon: Icon(Icons.upload_file_rounded), text: 'Export (.vault)'),
              Tab(icon: Icon(Icons.file_download_rounded), text: 'Import (.vault)'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  color: colorScheme.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Export Vault Archive',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Creates an Argon2id + AES-256-GCM encrypted .vault file. Use a strong password (min $_minPasswordLength characters).',
                          style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _exportPasswordController,
                          obscureText: true,
                          onChanged: (_) => setState(() {}),
                          decoration: const InputDecoration(
                            labelText: 'Backup Master Password',
                            prefixIcon: Icon(Icons.lock_outline_rounded),
                          ),
                        ),
                        if (_lastBackupLoaded) ...[
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Icon(
                                _lastBackupAt == null
                                    ? Icons.history_toggle_off_rounded
                                    : Icons.history_rounded,
                                size: 16,
                                color: colorScheme.onSurfaceVariant,
                              ),
                              const SizedBox(width: 6),
                              Text(
                                _lastBackupText,
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: colorScheme.onSurfaceVariant),
                              ),
                            ],
                          ),
                        ],
                        _PasswordStrength(password: _exportPasswordController.text, minLength: _minPasswordLength),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          icon: _isProcessing
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: LoadingIndicator(size: 18, color: colorScheme.onSurfaceVariant),
                                )
                              : const Icon(Icons.shield_outlined),
                          label: const Text('Generate Encrypted Archive'),
                          onPressed: _isProcessing ? null : _exportBackup,
                        ),
                      ],
                    ),
                  ),
                ),
                if (_exportedPayload != null) ...[
                  const SizedBox(height: 16),
                  Card(
                    color: colorScheme.surfaceContainerHighest,
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Archive ready',
                            style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: FilledButton.tonalIcon(
                                  onPressed: _shareExportedFile,
                                  icon: const Icon(Icons.share_rounded),
                                  label: const Text('Share .vault file'),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),
            ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Card(
                  color: colorScheme.surfaceContainerHigh,
                  child: Padding(
                    padding: const EdgeInsets.all(16),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Restore Vault Archive',
                          style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.bold),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Pick an encrypted .vault file and decrypt it with the backup password. Matching IDs replace existing entries.',
                          style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        OutlinedButton.icon(
                          icon: const Icon(Icons.folder_open_rounded),
                          label: Text(_pickedImportPath ?? 'Choose .vault file'),
                          onPressed: _isProcessing ? null : _pickImportFile,
                        ),
                        if (_pickedImportPath != null) ...[
                          const SizedBox(height: 8),
                          Text(
                            'Selected: $_pickedImportPath',
                            style: theme.textTheme.bodySmall?.copyWith(color: colorScheme.primary),
                          ),
                        ],
                        const SizedBox(height: 16),
                        TextField(
                          controller: _importPasswordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Backup Master Password',
                            prefixIcon: Icon(Icons.key_rounded),
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          icon: _isProcessing
                              ? SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: LoadingIndicator(size: 18, color: colorScheme.onSurfaceVariant),
                                )
                              : const Icon(Icons.file_download_rounded),
                          label: const Text('Decrypt & Import Archive'),
                          onPressed: _isProcessing ? null : _importBackup,
                        ),
                        if (_importTotal != null) ...[
                          const SizedBox(height: 16),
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
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: colorScheme.onSurfaceVariant),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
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
