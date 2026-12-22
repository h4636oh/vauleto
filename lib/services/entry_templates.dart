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

MapNode _fields(List<String> names) =>
    MapNode({for (final n in names) n: const ChildScalarNode('')});

/// Document types offered when adding something new. Field names double as
/// autofill hints, so keep them close to how forms label them.
class EntryTemplates {
  static final List<EntryTemplate> all = [
    EntryTemplate(
      id: 'id',
      label: 'ID card',
      description: 'Aadhaar, national ID, voter ID',
      suggestedTitle: 'ID card',
      payload: _fields(['Name', 'ID number', 'Date of birth', 'Address']),
      iconName: 'id',
      tags: const ['ids'],
    ),
    EntryTemplate(
      id: 'tax',
      label: 'Tax ID',
      description: 'PAN, SSN, TIN, GSTIN',
      suggestedTitle: 'PAN card',
      payload: _fields(['Name', 'Tax ID number', 'Date of birth']),
      iconName: 'id',
      tags: const ['ids'],
    ),
    EntryTemplate(
      id: 'passport',
      label: 'Passport',
      description: 'Number, issue and expiry',
      suggestedTitle: 'Passport',
      payload: _fields([
        'Name',
        'Passport number',
        'Nationality',
        'Date of birth',
        'Place of issue',
        'Issued',
        'Expires',
      ]),
      iconName: 'passport',
      tags: const ['ids', 'travel'],
    ),
    EntryTemplate(
      id: 'licence',
      label: 'Driving licence',
      description: 'Licence number and validity',
      suggestedTitle: 'Driving licence',
      payload: _fields(['Name', 'Licence number', 'Valid till', 'Vehicle classes']),
      iconName: 'id',
      tags: const ['ids', 'vehicle'],
    ),
    EntryTemplate(
      id: 'vehicle',
      label: 'Vehicle',
      description: 'Registration, chassis, insurance',
      suggestedTitle: 'Car',
      payload: _fields([
        'Registration number',
        'Owner',
        'Model',
        'Chassis number',
        'Engine number',
        'Insurance valid till',
      ]),
      iconName: 'car',
      tags: const ['vehicle'],
    ),
    EntryTemplate(
      id: 'bank',
      label: 'Bank account',
      description: 'Account number, IFSC / routing',
      suggestedTitle: 'Bank account',
      payload: _fields(['Bank', 'Account holder', 'Account number', 'IFSC / Routing', 'Branch']),
      iconName: 'bank',
      tags: const ['finance'],
    ),
    EntryTemplate(
      id: 'card',
      label: 'Card',
      description: 'Debit, credit, membership',
      suggestedTitle: 'Card',
      payload: _fields(['Card holder', 'Card number', 'Expiry', 'Issuer']),
      iconName: 'card',
      tags: const ['finance'],
    ),
    EntryTemplate(
      id: 'insurance',
      label: 'Insurance',
      description: 'Health, life, vehicle policy',
      suggestedTitle: 'Insurance policy',
      payload: _fields(['Provider', 'Policy number', 'Insured', 'Valid till', 'Helpline']),
      iconName: 'insurance',
      tags: const ['insurance'],
    ),
    EntryTemplate(
      id: 'health',
      label: 'Medical',
      description: 'Prescriptions, reports, blood group',
      suggestedTitle: 'Medical record',
      payload: _fields(['Patient', 'Blood group', 'Doctor', 'Hospital', 'Notes']),
      iconName: 'health',
      tags: const ['health'],
    ),
    EntryTemplate(
      id: 'education',
      label: 'Certificate',
      description: 'Marksheets, degrees, awards',
      suggestedTitle: 'Certificate',
      payload: _fields(['Title', 'Issued by', 'Certificate number', 'Date']),
      iconName: 'education',
      tags: const ['education'],
    ),
    EntryTemplate(
      id: 'receipt',
      label: 'Bill / warranty',
      description: 'Store, amount, warranty date',
      suggestedTitle: 'Receipt',
      payload: _fields(['Store', 'Item', 'Amount', 'Date', 'Warranty till']),
      iconName: 'receipt',
      tags: const ['receipts'],
    ),
    EntryTemplate(
      id: 'wifi',
      label: 'Wi‑Fi',
      description: 'Network name and password',
      suggestedTitle: 'Wi‑Fi',
      payload: _fields(['SSID', 'Password']),
      iconName: 'wifi',
      tags: const ['home'],
    ),
    const EntryTemplate(
      id: 'note',
      label: 'Note',
      description: 'Free-form text',
      suggestedTitle: 'Note',
      payload: ScalarNode(''),
      iconName: 'note',
      tags: ['notes'],
    ),
  ];
}
