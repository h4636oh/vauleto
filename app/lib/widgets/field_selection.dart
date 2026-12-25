import 'package:flutter/widgets.dart';

/// One selectable row of the detail screen: a field of the document or a
/// line of its Info card. [label] is what copied/shared text calls it.
@immutable
class FieldLeaf {
  final String id;
  final String label;
  final String value;

  const FieldLeaf({required this.id, required this.label, required this.value});

  /// "Label: value", or just the value when it has no label.
  String get line => label.isEmpty ? value : '$label: $value';
}

/// "Label: value" lines of [leaves], one per line, in the order given.
String fieldLines(Iterable<FieldLeaf> leaves) =>
    leaves.map((l) => l.line).join('\n');

/// Which rows of the detail screen are selected. Selection mode is on while
/// anything is selected; clearing the last row ends it.
class FieldSelection extends ChangeNotifier {
  final Set<String> _ids = {};

  bool get active => _ids.isNotEmpty;
  int get count => _ids.length;
  Set<String> get ids => Set.unmodifiable(_ids);
  bool isSelected(String id) => _ids.contains(id);

  void toggle(String id) {
    if (!_ids.remove(id)) _ids.add(id);
    notifyListeners();
  }

  void select(String id) {
    if (_ids.add(id)) notifyListeners();
  }

  void selectAll(Iterable<String> ids) {
    final before = _ids.length;
    _ids.addAll(ids);
    if (_ids.length != before) notifyListeners();
  }

  /// Drops ids no longer on screen (e.g. after an edit).
  void retain(Set<String> ids) {
    final before = _ids.length;
    _ids.retainAll(ids);
    if (_ids.length != before) notifyListeners();
  }

  void clear() {
    if (_ids.isEmpty) return;
    _ids.clear();
    notifyListeners();
  }
}

/// Makes a [FieldSelection] available to the rows below it; rows rebuild
/// when it changes.
class FieldSelectionScope extends InheritedNotifier<FieldSelection> {
  const FieldSelectionScope({
    super.key,
    required FieldSelection selection,
    required super.child,
  }) : super(notifier: selection);

  static FieldSelection? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<FieldSelectionScope>()
      ?.notifier;
}
