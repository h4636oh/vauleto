import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../security/crypto_service.dart';

class BackupScreen extends ConsumerStatefulWidget {
  const BackupScreen({super.key});

  @override
  ConsumerState<BackupScreen> createState() => _BackupScreenState();
}

class _BackupScreenState extends ConsumerState<BackupScreen> {
  final TextEditingController _exportPasswordController = TextEditingController();
  final TextEditingController _importPasswordController = TextEditingController();
  final TextEditingController _importPayloadController = TextEditingController();
  String? _exportedPayload;
  bool _isProcessing = false;

  void _exportBackup() async {
    final password = _exportPasswordController.text.trim();
    if (password.length < 4) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Master password must be at least 4 characters')),
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final entries = ref.read(vaultProvider).entries;
      final jsonList = entries.map((e) => e.toJson()).toList();
      final rawJson = jsonEncode(jsonList);

      final encryptedVault = await CryptoService.createEncryptedArchive(
        jsonContent: rawJson,
        password: password,
      );

      setState(() {
        _exportedPayload = encryptedVault;
        _isProcessing = false;
      });

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Encrypted .vault archive generated!')),
        );
      }
    } catch (e) {
      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Export failed: $e')),
        );
      }
    }
  }

  void _importBackup() async {
    final password = _importPasswordController.text.trim();
    final payload = _importPayloadController.text.trim();

    if (password.isEmpty || payload.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please enter both master password and archive payload')),
      );
      return;
    }

    setState(() => _isProcessing = true);
    try {
      final decryptedJson = await CryptoService.decryptArchive(
        archiveJson: payload,
        password: password,
      );

      final List<dynamic> rawList = jsonDecode(decryptedJson);
      for (final item in rawList) {
        final entry = VaultEntry.fromJson(item as Map<String, dynamic>);
        await ref.read(vaultProvider.notifier).addEntry(entry);
      }

      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Successfully imported ${rawList.length} vault records!')),
        );
        Navigator.of(context).pop();
      }
    } catch (e) {
      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Import failed: Invalid password or corrupted .vault payload'),
            backgroundColor: Colors.redAccent,
          ),
        );
      }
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
            // Export Tab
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
                          'Generates an Argon2id + AES-256-GCM encrypted backup archive. Protect it with a strong master password.',
                          style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _exportPasswordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Backup Master Password',
                            prefixIcon: Icon(Icons.lock_outline_rounded),
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          icon: _isProcessing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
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
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Encrypted .vault Payload',
                                style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.bold),
                              ),
                              IconButton(
                                icon: const Icon(Icons.copy_rounded),
                                tooltip: 'Copy Payload',
                                onPressed: () {
                                  Clipboard.setData(ClipboardData(text: _exportedPayload!));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(content: Text('Archive payload copied to clipboard')),
                                  );
                                },
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          SelectableText(
                            _exportedPayload!,
                            maxLines: 6,
                            style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace'),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ],
            ),

            // Import Tab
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
                          'Decrypt and restore entries from an encrypted .vault archive using the master password.',
                          style: theme.textTheme.bodyMedium?.copyWith(color: colorScheme.onSurfaceVariant),
                        ),
                        const SizedBox(height: 16),
                        TextField(
                          controller: _importPasswordController,
                          obscureText: true,
                          decoration: const InputDecoration(
                            labelText: 'Backup Master Password',
                            prefixIcon: Icon(Icons.key_rounded),
                          ),
                        ),
                        const SizedBox(height: 12),
                        TextField(
                          controller: _importPayloadController,
                          maxLines: 4,
                          decoration: const InputDecoration(
                            labelText: 'Encrypted Archive Payload String',
                            hintText: 'Paste .vault JSON payload here',
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton.icon(
                          icon: _isProcessing
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                                )
                              : const Icon(Icons.file_download_rounded),
                          label: const Text('Decrypt & Import Archive'),
                          onPressed: _isProcessing ? null : _importBackup,
                        ),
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
