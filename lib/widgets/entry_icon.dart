import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

IconData entryIconData(String? name) {
  switch (name) {
    case 'key':
      return LucideIcons.keyRound;
    case 'wifi':
      return LucideIcons.wifi;
    case 'card':
      return LucideIcons.creditCard;
    case 'id':
      return LucideIcons.idCard;
    case 'file':
      return LucideIcons.fileText;
    case 'note':
      return LucideIcons.notebookPen;
    case 'shield':
      return LucideIcons.shield;
    case 'home':
      return LucideIcons.house;
    case 'passport':
      return LucideIcons.bookUser;
    case 'car':
      return LucideIcons.car;
    case 'bank':
      return LucideIcons.landmark;
    case 'insurance':
      return LucideIcons.umbrella;
    case 'health':
      return LucideIcons.heartPulse;
    case 'education':
      return LucideIcons.graduationCap;
    case 'receipt':
      return LucideIcons.receipt;
    case 'wallet':
    default:
      return LucideIcons.wallet;
  }
}

const List<String> kEntryIconNames = [
  'wallet',
  'key',
  'wifi',
  'card',
  'id',
  'file',
  'note',
  'shield',
  'home',
  'passport',
  'car',
  'bank',
  'insurance',
  'health',
  'education',
  'receipt',
];

const List<String> kEntryAccentPresets = [
  '#EF4444',
  '#F97316',
  '#EAB308',
  '#22C55E',
  '#06B6D4',
  '#3B82F6',
  '#8B5CF6',
  '#EC4899',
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
