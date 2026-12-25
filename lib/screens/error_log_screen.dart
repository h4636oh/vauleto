import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../services/error_log.dart';
import '../widgets/app_snack.dart';
import '../widgets/motion.dart';
import '../widgets/settings_tiles.dart';

/// Settings › Error log: errors and crashes recorded on this phone, to share
/// with the developer if the user wants to. Nothing is sent otherwise.
class ErrorLogScreen extends StatefulWidget {
  const ErrorLogScreen({super.key});

  @override
  State<ErrorLogScreen> createState() => _ErrorLogScreenState();
}

class _ErrorLogScreenState extends State<ErrorLogScreen> {
  List<ErrorLogEntry>? _entries;
  final Set<int> _expanded = {};
  bool _sharing = false;

  @override
  void initState() {
    super.initState();
    ErrorLog.revision.addListener(_load);
    _load();
  }

  @override
  void dispose() {
    ErrorLog.revision.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final list = await ErrorLog.entries();
    if (mounted) setState(() => _entries = list);
  }

  Future<void> _share() async {
    setState(() => _sharing = true);
    final messenger = ScaffoldMessenger.of(context);
    final ok = await ErrorLog.share();
    if (!mounted) return;
    setState(() => _sharing = false);
    if (!ok) showAppSnackOn(messenger, 'Could not share the log', icon: Icons.error_outline_rounded);
  }

  Future<void> _clear() async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Clear error log?'),
        content: const Text('Every recorded error is deleted from this phone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          TextButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Clear')),
        ],
      ),
    );
    if (yes != true || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await ErrorLog.clear();
    _expanded.clear();
    await _load();
    showAppSnackOn(messenger, 'Error log cleared', icon: Icons.check_circle_outline_rounded);
  }

  @override
  Widget build(BuildContext context) {
    final entries = _entries;
    final empty = entries != null && entries.isEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('Error log')),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          const SettingsIntro(
            'Errors and crashes Vauleto ran into on this phone. If something went wrong, '
            'you can send this log to the developer. Nothing leaves the phone unless you share it.',
          ),
          SettingsGroup(
            children: [
              SettingsTile(
                icon: LucideIcons.share2,
                title: 'Share log',
                subtitle: 'As a text file, through any app you choose',
                enabled: !empty && entries != null && !_sharing,
                onTap: empty || entries == null || _sharing ? null : _share,
              ),
              SettingsTile(
                icon: LucideIcons.trash2,
                title: 'Clear log',
                destructive: !empty && entries != null,
                enabled: !empty && entries != null,
                onTap: empty || entries == null ? null : _clear,
              ),
            ],
          ),
          SettingsSectionHeader(
            entries == null || empty ? 'Errors' : 'Errors (${entries.length})',
          ),
          if (entries == null)
            const SizedBox(height: 64)
          else if (empty)
            const SettingsGroup(
              children: [
                SettingsBlock(
                  top: 16,
                  bottom: 16,
                  child: Text('No errors recorded.'),
                ),
              ],
            )
          else
            SettingsGroup(
              children: [
                for (var i = 0; i < entries.length; i++)
                  _EntryTile(
                    entry: entries[i],
                    expanded: _expanded.contains(i),
                    onTap: () => setState(() => _expanded.contains(i) ? _expanded.remove(i) : _expanded.add(i)),
                  ),
              ],
            ),
          const SettingsSectionHeader("What's in the log"),
          for (final rule in ErrorLog.privacyRules) _Bullet(rule),
        ],
      ),
    );
  }
}

class _EntryTile extends StatelessWidget {
  const _EntryTile({required this.entry, required this.expanded, required this.onTap});
  final ErrorLogEntry entry;
  final bool expanded;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final muted = cs.onSurfaceVariant;
    final when = DateFormat('d MMM y, HH:mm').format(entry.time);
    final first = entry.firstLine;
    return InkWell(
      onTap: () {
        VauletoMotion.selectionHaptic();
        onTap();
      },
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    '$when · ${entry.source.label}${entry.count > 1 ? ' · ×${entry.count}' : ''}',
                    style: theme.textTheme.bodySmall?.copyWith(color: muted),
                  ),
                ),
                Icon(expanded ? LucideIcons.chevronUp : LucideIcons.chevronDown, size: 18, color: muted),
              ],
            ),
            const SizedBox(height: 4),
            Text(entry.type, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w600)),
            if (first.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  expanded ? entry.message : first,
                  maxLines: expanded ? null : 2,
                  overflow: expanded ? null : TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
              ),
            if (expanded) ...[
              if (entry.context != null)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text('Context: ${entry.context}', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                ),
              if (entry.version.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text('Version ${entry.version}', style: theme.textTheme.bodySmall?.copyWith(color: muted)),
                ),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerLowest,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: SelectableText(
                    entry.stack.isEmpty ? '(no stack trace)' : entry.stack,
                    style: theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace', fontSize: 11, height: 1.35),
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _Bullet extends StatelessWidget {
  const _Bullet(this.text);
  final String text;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 0, 24, 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('•  ', style: style),
          Expanded(child: Text(text, style: style)),
        ],
      ),
    );
  }
}
