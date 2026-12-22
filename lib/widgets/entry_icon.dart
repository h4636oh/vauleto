import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

/// Icon choices for documents, grouped for the picker. Names are stored on
/// entries, so never rename an existing key.
const Map<String, List<(String, IconData)>> kEntryIconGroups = {
  'Documents': [
    ('id', LucideIcons.idCard),
    ('passport', LucideIcons.bookUser),
    ('file', LucideIcons.fileText),
    ('receipt', LucideIcons.receipt),
    ('receiptText', LucideIcons.receiptText),
    ('note', LucideIcons.notebookPen),
    ('education', LucideIcons.graduationCap),
    ('award', LucideIcons.award),
    ('scale', LucideIcons.scale),
    ('gavel', LucideIcons.gavel),
    ('book', LucideIcons.book),
    ('ticket', LucideIcons.ticket),
  ],
  'Money': [
    ('wallet', LucideIcons.wallet),
    ('card', LucideIcons.creditCard),
    ('bank', LucideIcons.landmark),
    ('piggyBank', LucideIcons.piggyBank),
    ('coins', LucideIcons.coins),
    ('banknote', LucideIcons.banknote),
    ('insurance', LucideIcons.umbrella),
    ('shoppingBag', LucideIcons.shoppingBag),
    ('shoppingCart', LucideIcons.shoppingCart),
    ('gift', LucideIcons.gift),
    ('tag', LucideIcons.tag),
    ('briefcase', LucideIcons.briefcase),
  ],
  'Health & family': [
    ('health', LucideIcons.heartPulse),
    ('stethoscope', LucideIcons.stethoscope),
    ('pill', LucideIcons.pill),
    ('syringe', LucideIcons.syringe),
    ('hospital', LucideIcons.hospital),
    ('baby', LucideIcons.baby),
    ('user', LucideIcons.user),
    ('users', LucideIcons.users),
    ('pawPrint', LucideIcons.pawPrint),
    ('heart', LucideIcons.heart),
    ('dumbbell', LucideIcons.dumbbell),
    ('cake', LucideIcons.cake),
  ],
  'Home & travel': [
    ('home', LucideIcons.house),
    ('building', LucideIcons.building2),
    ('wifi', LucideIcons.wifi),
    ('zap', LucideIcons.zap),
    ('flame', LucideIcons.flame),
    ('droplet', LucideIcons.droplet),
    ('car', LucideIcons.car),
    ('bike', LucideIcons.bike),
    ('bus', LucideIcons.bus),
    ('train', LucideIcons.trainFront),
    ('plane', LucideIcons.plane),
    ('mapPin', LucideIcons.mapPin),
  ],
  'Other': [
    ('key', LucideIcons.keyRound),
    ('shield', LucideIcons.shield),
    ('lock', LucideIcons.lock),
    ('fingerprint', LucideIcons.fingerprint),
    ('phone', LucideIcons.smartphone),
    ('laptop', LucideIcons.laptop),
    ('tv', LucideIcons.tv),
    ('mail', LucideIcons.mail),
    ('globe', LucideIcons.globe),
    ('calendar', LucideIcons.calendar),
    ('star', LucideIcons.star),
    ('camera', LucideIcons.camera),
    ('music', LucideIcons.music),
    ('film', LucideIcons.film),
    ('gamepad', LucideIcons.gamepad2),
    ('shirt', LucideIcons.shirt),
    ('wrench', LucideIcons.wrench),
    ('school', LucideIcons.school),
  ],
};

final Map<String, IconData> _byName = {
  for (final group in kEntryIconGroups.values)
    for (final (name, icon) in group) name: icon,
};

IconData entryIconData(String? name) => _byName[name] ?? LucideIcons.wallet;

List<String> get kEntryIconNames => _byName.keys.toList();

const List<String> kEntryAccentPresets = [
  '#FA6E5A',
  '#EF4444',
  '#F97316',
  '#F59E0B',
  '#EAB308',
  '#84CC16',
  '#22C55E',
  '#14B8A6',
  '#06B6D4',
  '#3B82F6',
  '#6366F1',
  '#8B5CF6',
  '#D946EF',
  '#EC4899',
  '#78716C',
  '#475569',
];

Color? parseAccentColor(String? hex) {
  if (hex == null || hex.isEmpty) return null;
  var cleaned = hex.replaceFirst('#', '');
  if (cleaned.length == 6) cleaned = 'FF$cleaned';
  if (cleaned.length != 8) return null;
  final value = int.tryParse(cleaned, radix: 16);
  if (value == null) return null;
  return Color(value);
}

String colorToHex(Color c) {
  final v = c.toARGB32() & 0xFFFFFF;
  return '#${v.toRadixString(16).padLeft(6, '0').toUpperCase()}';
}
