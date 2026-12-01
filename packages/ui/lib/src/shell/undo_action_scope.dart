import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:school_core/school_core.dart';

/// يربط أزرار الواجهة بمجموعة التراجع التي يحفظها SyncWriter.
class UndoActionScope extends InheritedWidget {
  const UndoActionScope({
    required this.writer,
    required this.enabled,
    required super.child,
    super.key,
  });

  final SyncWriter writer;
  final bool enabled;

  Future<void> run(String label, FutureOr<void> Function() action) =>
      writer.runUndoGroup(label, action);

  static UndoActionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<UndoActionScope>();

  @override
  bool updateShouldNotify(UndoActionScope oldWidget) =>
      writer != oldWidget.writer || enabled != oldWidget.enabled;
}
