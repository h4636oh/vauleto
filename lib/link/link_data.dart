import '../models/vault_entry.dart';
import '../providers/vault_provider.dart';
import '../widgets/document_widgets.dart' show primaryField, tagLabel;

/// One field as listed to the browser: a [path] to ask for and a [label] to
/// show. Never carries the value.
class LinkField {
  final String path;
  final String label;
  const LinkField(this.path, this.label);
  Map<String, Object?> toJson() => {'path': path, 'label': label};
}

class LinkDoc {
  final String id;
  final String title;
  final String? person;
  final List<String> tags;
  final List<LinkField> fields;

  /// Path of the field most people copy (see [primaryField]); may be null.
  final String? primary;

  const LinkDoc({
    required this.id,
    required this.title,
    this.person,
    this.tags = const [],
    this.fields = const [],
    this.primary,
  });

  Map<String, Object?> toJson() => {
        'id': id,
        'title': title,
        if (person != null) 'person': person,
        'tags': tags,
        if (primary != null) 'primary': primary,
        'fields': [for (final f in fields) f.toJson()],
      };
}

class LinkValue {
  final String label;
  final String value;
  const LinkValue(this.label, this.value);
}

/// What the link server may read from the vault.
abstract class LinkDataSource {
  /// False once the vault locks; the server then stops.
  bool get isAvailable;
  List<LinkDoc> listDocs();
  LinkValue? value(String id, String path);
}

class _Field {
  final String path; // full searchable label, unique within a document
  final String docLabel; // label as documentFields() gives it ('' at the root)
  final String value;
  const _Field(this.path, this.docLabel, this.value);
}

List<_Field> _fieldsOf(VaultEntry e) {
  final prefix = '${e.rootKey} > ';
  return [
    for (final m in e.resolveAllSearchableFields())
      _Field(
        m['label'] ?? '',
        (m['label'] ?? '').startsWith(prefix) ? m['label']!.substring(prefix.length) : '',
        m['value'] ?? '',
      ),
  ];
}

/// Label shown in the browser: the field label, or the full path for
/// root-level values (e.g. "Wi-Fi [2]").
String _shownLabel(_Field f) => f.docLabel.isEmpty ? f.path : f.docLabel;

LinkDoc linkDocOf(VaultEntry e) {
  final fields = _fieldsOf(e);
  final p = primaryField(e);
  String? primary;
  if (p != null) {
    for (final f in fields) {
      if (f.docLabel == p.label && f.value == p.value) {
        primary = f.path;
        break;
      }
    }
  }
  return LinkDoc(
    id: e.id,
    title: e.rootKey,
    person: e.person,
    tags: [for (final t in e.tags) tagLabel(t)],
    fields: [for (final f in fields) LinkField(f.path, _shownLabel(f))],
    primary: primary,
  );
}

LinkValue? linkValueOf(VaultEntry e, String path) {
  for (final f in _fieldsOf(e)) {
    if (f.path == path) return LinkValue(_shownLabel(f), f.value);
  }
  return null;
}

/// Reads the live vault state on every request, so edits show up at once and
/// nothing is cached in the server.
class VaultLinkDataSource implements LinkDataSource {
  final VaultState Function() read;
  VaultLinkDataSource(this.read);

  @override
  bool get isAvailable => read().isAppUnlocked;

  @override
  List<LinkDoc> listDocs() {
    final s = read();
    if (!s.isAppUnlocked) return const [];
    return [for (final e in s.entries) linkDocOf(e)];
  }

  @override
  LinkValue? value(String id, String path) {
    final s = read();
    if (!s.isAppUnlocked) return null;
    for (final e in s.entries) {
      if (e.id == id) return linkValueOf(e, path);
    }
    return null;
  }
}

/// Fixed documents for tests.
class StaticLinkDataSource implements LinkDataSource {
  final List<VaultEntry> entries;
  @override
  bool isAvailable = true;
  StaticLinkDataSource(this.entries);

  @override
  List<LinkDoc> listDocs() => [for (final e in entries) linkDocOf(e)];

  @override
  LinkValue? value(String id, String path) {
    for (final e in entries) {
      if (e.id == id) return linkValueOf(e, path);
    }
    return null;
  }
}
