import 'package:flutter/material.dart';

import '../constants/app_theme.dart';
import 'app_controls.dart';
import 'app_fields.dart';

const couldNotSave = "Couldn't save. Your changes are still here. Try again.";

/// What every add and edit form does the same way: messages under their
/// fields, going to the first mistake, saving once at a time, and keeping
/// everything typed when saving fails.
mixin SheetForm<T extends StatefulWidget> on State<T> {
  Map<String, String> errors = {};
  bool saving = false;

  /// Above the save button after a failed save.
  String? failure;

  final _keys = <String, GlobalKey>{};
  final _nodes = <String, FocusNode>{};

  /// The focus node of a text field, so a mistake in it can be gone to.
  FocusNode focusOf(String field) => _nodes.putIfAbsent(field, FocusNode.new);

  /// Marks where [field] is on the form.
  Widget at(String field, Widget child) =>
      KeyedSubtree(key: _keys.putIfAbsent(field, () => GlobalKey(debugLabel: field)), child: child);

  /// For onChanged: takes away the message of [field] only.
  void Function(Object?) changed(String field) => (_) => setState(() => errors = {...errors}..remove(field));

  /// Shows [found], in the order of the form. True when there is nothing wrong.
  bool check(Map<String, String> found) {
    setState(() {
      errors = found;
      failure = null;
    });
    if (found.isEmpty) return true;
    final first = found.keys.first;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _nodes[first]?.requestFocus();
      final target = _keys[first]?.currentContext;
      if (target != null) Scrollable.ensureVisible(target, alignment: 0.1, duration: Duration.zero);
    });
    return false;
  }

  /// Runs [write] once. True when it was saved; otherwise the form stays open
  /// with [message].
  Future<bool> store(Future<bool> Function() write, {String message = couldNotSave}) async {
    if (saving) return false;
    setState(() {
      saving = true;
      failure = null;
    });
    var ok = false;
    try {
      ok = await write();
    } catch (_) {
      ok = false;
    }
    if (mounted) {
      setState(() {
        saving = false;
        if (!ok) failure = message;
      });
    }
    return ok;
  }

  /// The save button, and under it the red one of an edit form.
  Widget footer({required VoidCallback onSave, String label = 'Save', String? deleteLabel, VoidCallback? onDelete}) => Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (failure != null) ...[FormError(failure!), const SizedBox(height: 8)],
          SaveButton(label: failure != null ? 'Try again' : label, onPressed: onSave, busy: saving),
          if (deleteLabel != null)
            TextButton(style: dangerTextButton, onPressed: saving ? null : onDelete, child: Text(deleteLabel)),
        ],
      );

  @override
  void dispose() {
    for (final n in _nodes.values) {
      n.dispose();
    }
    super.dispose();
  }
}
