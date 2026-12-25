import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import 'document_widgets.dart';
import 'motion.dart';
import 'person_picker.dart';

/// Label shown for each [VaultSortMode].
String sortModeLabel(VaultSortMode mode) => switch (mode) {
  VaultSortMode.recent => 'Recently updated',
  VaultSortMode.alphabetical => 'Name A–Z',
  VaultSortMode.favoritesFirst => 'Favorites first',
  VaultSortMode.expiringSoon => 'Expiring soon',
};

IconData _sortIcon(VaultSortMode mode) => switch (mode) {
  VaultSortMode.recent => LucideIcons.clock,
  VaultSortMode.alphabetical => LucideIcons.aLargeSmall,
  VaultSortMode.favoritesFirst => LucideIcons.star,
  VaultSortMode.expiringSoon => LucideIcons.calendarClock,
};

/// Home list filters. "Expiring" lives outside the provider (it is not
/// persisted), so the screen owns it and shares it through [expiringOnly].
class HomeFilters {
  HomeFilters._();

  /// Documents with an expiry coming up, within the current person filter.
  static int expiringCount(VaultState state) => state.entries
      .where((e) => needsAttention(e) && state.matchesPerson(e))
      .length;

  /// Whether "Expiring" is selected and still has something to show.
  static bool expiringActive(VaultState state, bool expiringOnly) =>
      expiringOnly && expiringCount(state) > 0;

  /// Any filter (not the sort order) narrowing the list.
  static bool isActive(VaultState state, bool expiringOnly) =>
      state.favoritesOnly ||
      (state.selectedTag?.trim().isNotEmpty ?? false) ||
      state.effectivePerson != null ||
      expiringActive(state, expiringOnly);

  /// Clears every filter; keeps the sort order.
  static Future<void> reset(
    VaultNotifier notifier,
    ValueNotifier<bool> expiringOnly,
  ) async {
    expiringOnly.value = false;
    await notifier.setFavoritesOnly(false);
    await notifier.setSelectedTag(null);
    await notifier.setSelectedPerson(null);
  }
}

/// "Filter & sort" sheet for the home list. Every tap applies at once.
class FilterSheet extends ConsumerWidget {
  final ValueNotifier<bool> expiringOnly;

  /// Long-press on a person: rename or remove them.
  final ValueChanged<String> onManagePerson;

  const FilterSheet({
    super.key,
    required this.expiringOnly,
    required this.onManagePerson,
  });

  static Future<void> show(
    BuildContext context, {
    required ValueNotifier<bool> expiringOnly,
    required ValueChanged<String> onManagePerson,
  }) {
    VauletoMotion.selectionHaptic();
    return showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (_) => FilterSheet(
        expiringOnly: expiringOnly,
        onManagePerson: onManagePerson,
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(vaultProvider);
    final notifier = ref.read(vaultProvider.notifier);
    return ValueListenableBuilder<bool>(
      valueListenable: expiringOnly,
      builder: (context, expiring, _) =>
          _build(context, state, notifier, expiring),
    );
  }

  Widget _build(
    BuildContext context,
    VaultState state,
    VaultNotifier notifier,
    bool expiringRaw,
  ) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final expiringCount = HomeFilters.expiringCount(state);
    final expiring = HomeFilters.expiringActive(state, expiringRaw);
    final tags = state.allTags.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final selectedTag = state.selectedTag?.trim().toLowerCase();
    final people = state.knownPeople;
    final person = state.effectivePerson;
    final hasUnassigned = state.entries.any((e) => e.person == null);
    final iconColor = cs.onSurfaceVariant;

    Future<void> tap(Future<void> Function() apply) async {
      VauletoMotion.selectionHaptic();
      await apply();
    }

    Future<void> setShow({bool fav = false, bool exp = false}) => tap(() async {
      expiringOnly.value = exp;
      await notifier.setFavoritesOnly(fav);
    });

    Widget section(String title, List<Widget> chips) => Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            title,
            style: theme.textTheme.labelLarge?.copyWith(
              color: cs.primary,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: chips),
        ],
      ),
    );

    Widget chip({
      required String label,
      required bool selected,
      required VoidCallback onTap,
      Widget? avatar,
      VoidCallback? onLongPress,
    }) {
      final c = FilterChip(
        avatar: avatar,
        label: Text(label),
        selected: selected,
        showCheckmark: false,
        onSelected: (_) => onTap(),
      );
      return onLongPress == null
          ? c
          : GestureDetector(onLongPress: onLongPress, child: c);
    }

    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.only(bottom: 12),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 12, 4),
              child: SizedBox(
                height: 40,
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        'Filter & sort',
                        style: theme.textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (HomeFilters.isActive(state, expiringRaw))
                      TextButton.icon(
                        icon: const Icon(LucideIcons.rotateCcw, size: 18),
                        label: const Text('Reset'),
                        onPressed: () => tap(
                          () => HomeFilters.reset(notifier, expiringOnly),
                        ),
                      ),
                  ],
                ),
              ),
            ),
            section('Sort', [
              for (final mode in VaultSortMode.values)
                chip(
                  avatar: Icon(_sortIcon(mode), size: 16, color: iconColor),
                  label: sortModeLabel(mode),
                  selected: state.sortMode == mode,
                  onTap: () => tap(() => notifier.setSortMode(mode)),
                ),
            ]),
            section('Show', [
              chip(
                label: 'All',
                selected: !state.favoritesOnly && !expiring,
                onTap: () => setShow(),
              ),
              chip(
                avatar: Icon(Icons.star_rounded, size: 16, color: iconColor),
                label: 'Favorites',
                selected: state.favoritesOnly && !expiring,
                onTap: () => setShow(fav: true),
              ),
              if (expiringCount > 0)
                chip(
                  avatar: Icon(
                    Icons.event_busy_rounded,
                    size: 16,
                    color: cs.error,
                  ),
                  label: 'Expiring · $expiringCount',
                  selected: expiring,
                  onTap: () => setShow(exp: true),
                ),
            ]),
            if (tags.isNotEmpty)
              section('Tags', [
                for (final t in tags)
                  chip(
                    label: tagLabel(t),
                    selected: selectedTag == t.toLowerCase(),
                    onTap: () => tap(
                      () => notifier.setSelectedTag(
                        selectedTag == t.toLowerCase() ? null : t,
                      ),
                    ),
                  ),
              ]),
            if (state.hasPeople)
              section('People', [
                chip(
                  avatar: Icon(LucideIcons.users, size: 16, color: iconColor),
                  label: 'Everyone',
                  selected: person == null,
                  onTap: () => tap(() => notifier.setSelectedPerson(null)),
                ),
                for (final p in people)
                  chip(
                    avatar: PersonAvatar(name: p, size: 20),
                    label: p,
                    selected: person == p,
                    onTap: () => tap(() => notifier.setSelectedPerson(p)),
                    onLongPress: () => onManagePerson(p),
                  ),
                if (hasUnassigned)
                  chip(
                    avatar: Icon(LucideIcons.user, size: 16, color: iconColor),
                    label: 'Me',
                    selected: person == VaultState.unassignedPerson,
                    onTap: () => tap(
                      () => notifier.setSelectedPerson(
                        VaultState.unassignedPerson,
                      ),
                    ),
                  ),
              ]),
          ],
        ),
      ),
    );
  }
}
