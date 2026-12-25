import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/vault_entry.dart';
import 'motion.dart';

/// Up to two initials of [name] ("Anna Maria Lee" -> "AL", "bob" -> "B").
String personInitials(String name) {
  final parts = name.trim().split(RegExp(r'\s+')).where((p) => p.isNotEmpty).toList();
  if (parts.isEmpty) return '?';
  String first(String s) => String.fromCharCode(s.runes.first).toUpperCase();
  return parts.length == 1 ? first(parts.first) : first(parts.first) + first(parts.last);
}

/// Small round avatar with a person's initials, tinted by a colour that
/// stays the same for the same name (case-insensitive).
class PersonAvatar extends StatelessWidget {
  final String name;
  final double size;
  const PersonAvatar({super.key, required this.name, this.size = 24});

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final hash = name.toLowerCase().codeUnits.fold<int>(0, (h, c) => (h * 31 + c) & 0x7fffffff);
    final (bg, fg) = switch (hash % 3) {
      0 => (cs.primaryContainer, cs.onPrimaryContainer),
      1 => (cs.secondaryContainer, cs.onSecondaryContainer),
      _ => (cs.tertiaryContainer, cs.onTertiaryContainer),
    };
    return Container(
      width: size,
      height: size,
      alignment: Alignment.center,
      decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
      child: Text(
        personInitials(name),
        maxLines: 1,
        style: TextStyle(
          color: fg,
          fontSize: size * 0.42,
          fontWeight: FontWeight.w700,
          height: 1,
        ),
      ),
    );
  }
}

/// Chooses who a document belongs to: "Me" (null), one of [known] people,
/// or a new name via "Add person…", which opens a field that autocompletes
/// over [known]. A typed name that matches a known one apart from case or
/// spacing snaps to the known spelling. Sized to sit in the editor's
/// Organize area like the Tags card.
class PersonPicker extends StatefulWidget {
  /// Current person; null means unassigned ("Me").
  final String? value;

  /// People already used in the vault (e.g. `VaultState.knownPeople`).
  final List<String> known;

  /// Called with the chosen name (normalized), or null for "Me".
  final ValueChanged<String?> onChanged;

  const PersonPicker({
    super.key,
    required this.value,
    required this.known,
    required this.onChanged,
  });

  @override
  State<PersonPicker> createState() => _PersonPickerState();
}

class _PersonPickerState extends State<PersonPicker> {
  final _input = TextEditingController();
  final _focus = FocusNode();
  bool _adding = false;

  @override
  void dispose() {
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Known people plus the current value if it is new, deduped ignoring case.
  List<String> get _people {
    final out = <String>[...widget.known];
    final v = widget.value;
    if (v != null && !out.any((p) => p.toLowerCase() == v.toLowerCase())) {
      out.add(v);
    }
    return out;
  }

  bool _isSelected(String? p) {
    final v = widget.value;
    if (p == null || v == null) return p == v;
    return p.toLowerCase() == v.toLowerCase();
  }

  void _select(String? p) {
    VauletoMotion.selectionHaptic();
    widget.onChanged(p);
  }

  void _commit([String? text]) {
    final name = VaultEntry.normalizePerson(text ?? _input.text);
    if (name == null) return;
    final match = _people.where((p) => p.toLowerCase() == name.toLowerCase()).firstOrNull;
    _select(match ?? name);
    _input.clear();
    setState(() => _adding = false);
  }

  Iterable<String> _options(TextEditingValue value) {
    final q = value.text.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final starts = <String>[], contains = <String>[];
    for (final p in widget.known) {
      final l = p.toLowerCase();
      if (l == q) continue;
      if (l.startsWith(q)) {
        starts.add(p);
      } else if (l.contains(q)) {
        contains.add(p);
      }
    }
    return [...starts, ...contains].take(6);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final border = OutlineInputBorder(
      borderRadius: BorderRadius.circular(16),
      borderSide: BorderSide.none,
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            ChoiceChip(
              avatar: Icon(LucideIcons.user, size: 16, color: cs.onSurfaceVariant),
              label: const Text('Me'),
              tooltip: 'Not assigned to anyone else',
              selected: widget.value == null,
              showCheckmark: false,
              onSelected: (_) => _select(null),
            ),
            for (final p in _people)
              ChoiceChip(
                avatar: PersonAvatar(name: p, size: 20),
                label: Text(p),
                selected: _isSelected(p),
                showCheckmark: false,
                onSelected: (_) => _select(p),
              ),
            if (!_adding)
              ActionChip(
                avatar: Icon(Icons.person_add_alt_rounded, size: 16, color: cs.primary),
                label: const Text('Add person…'),
                onPressed: () {
                  setState(() => _adding = true);
                  _focus.requestFocus();
                },
              ),
          ],
        ),
        if (_adding) ...[
          const SizedBox(height: 10),
          RawAutocomplete<String>(
            textEditingController: _input,
            focusNode: _focus,
            optionsViewOpenDirection: OptionsViewOpenDirection.mostSpace,
            optionsBuilder: _options,
            onSelected: _commit,
            fieldViewBuilder: (context, controller, node, _) => TextField(
              controller: controller,
              focusNode: node,
              textInputAction: TextInputAction.done,
              textCapitalization: TextCapitalization.words,
              onSubmitted: (_) => _commit(),
              onTapOutside: (_) {
                if (controller.text.trim().isEmpty) setState(() => _adding = false);
              },
              decoration: InputDecoration(
                hintText: 'Name, e.g. Mom or Aarav',
                filled: true,
                fillColor: cs.surfaceContainerHigh,
                prefixIcon: Icon(LucideIcons.userPlus, size: 18, color: cs.onSurfaceVariant),
                suffixIcon: ListenableBuilder(
                  listenable: controller,
                  builder: (context, _) => controller.text.trim().isEmpty
                      ? IconButton(
                          tooltip: 'Cancel',
                          icon: Icon(Icons.close_rounded, color: cs.onSurfaceVariant),
                          onPressed: () => setState(() => _adding = false),
                        )
                      : IconButton(
                          tooltip: 'Add person',
                          icon: Icon(Icons.check_rounded, color: cs.primary),
                          onPressed: _commit,
                        ),
                ),
                contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                border: border,
                enabledBorder: border,
                focusedBorder: border,
              ),
            ),
            optionsViewBuilder: (context, onSelected, options) => Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Material(
                elevation: 3,
                color: cs.surfaceContainer,
                borderRadius: BorderRadius.circular(16),
                clipBehavior: Clip.antiAlias,
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: ListView(
                    padding: const EdgeInsets.symmetric(vertical: 6),
                    shrinkWrap: true,
                    children: [
                      for (final o in options)
                        ListTile(
                          dense: true,
                          leading: PersonAvatar(name: o, size: 24),
                          title: Text(o),
                          onTap: () => onSelected(o),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}
