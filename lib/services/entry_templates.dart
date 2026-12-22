import '../models/vault_node.dart';

class EntryTemplate {
  final String id;
  final String label;
  final String description;
  final String suggestedTitle;
  final VaultNode payload;
  final List<String> tags;
  final String? iconName;
  final bool isMarkdown;

  const EntryTemplate({
    required this.id,
    required this.label,
    required this.description,
    required this.suggestedTitle,
    required this.payload,
    this.tags = const [],
    this.iconName,
    this.isMarkdown = false,
  });
}

class EntryTemplates {
  static const List<EntryTemplate> all = [
    EntryTemplate(
      id: 'note',
      label: 'Simple note',
      description: 'Free-form text',
      suggestedTitle: 'Note',
      payload: ScalarNode(''),
      iconName: 'note',
      tags: ['notes'],
    ),
    EntryTemplate(
      id: 'markdown',
      label: 'Markdown note',
      description: 'Formatted text with headings and lists',
      suggestedTitle: 'Markdown note',
      payload: ScalarNode('# Title\n\nWrite here…'),
      iconName: 'note',
      isMarkdown: true,
      tags: ['notes'],
    ),
    EntryTemplate(
      id: 'wifi',
      label: 'Wi‑Fi',
      description: 'Network name and password',
      suggestedTitle: 'Wi‑Fi',
      payload: MapNode({
        'SSID': ChildScalarNode(''),
        'Password': ChildScalarNode(''),
      }),
      iconName: 'wifi',
      tags: ['network'],
    ),
    EntryTemplate(
      id: 'id',
      label: 'ID document',
      description: 'Number, expiry, and notes',
      suggestedTitle: 'ID',
      payload: MapNode({
        'Number': ChildScalarNode(''),
        'Issued': ChildScalarNode(''),
        'Expires': ChildScalarNode(''),
        'Notes': ChildScalarNode(''),
      }),
      iconName: 'id',
      tags: ['ids'],
    ),
    EntryTemplate(
      id: 'bank',
      label: 'Bank / card',
      description: 'Account details',
      suggestedTitle: 'Bank',
      payload: MapNode({
        'Bank': ChildScalarNode(''),
        'Account': ChildScalarNode(''),
        'IFSC / Routing': ChildScalarNode(''),
        'Notes': ChildScalarNode(''),
      }),
      iconName: 'card',
      tags: ['finance'],
    ),
    EntryTemplate(
      id: 'login',
      label: 'Login',
      description: 'Username and password',
      suggestedTitle: 'Login',
      payload: MapNode({
        'Username': ChildScalarNode(''),
        'Password': ChildScalarNode(''),
        'URL': ChildScalarNode(''),
      }),
      iconName: 'key',
      tags: ['logins'],
    ),
    EntryTemplate(
      id: 'receipt',
      label: 'Receipt',
      description: 'Store / amount / date — attach photo',
      suggestedTitle: 'Receipt',
      payload: MapNode({
        'Store': ChildScalarNode(''),
        'Amount': ChildScalarNode(''),
        'Date': ChildScalarNode(''),
        'Notes': ChildScalarNode(''),
      }),
      iconName: 'file',
      tags: ['receipts'],
    ),
  ];
}
