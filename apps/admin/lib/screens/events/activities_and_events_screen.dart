import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';

import '../activities_screen.dart';
import 'events_tab.dart';

/// «النشاطات والفعاليات»: تبويب «النشاطات المدرسية» (ما كان «النشاطات») وتبويب «الفعاليات»
/// (رحلات وحفلات بحقوق ومشاركين ومصاريف). من لا يملك عرض الفعاليات يرى النشاطات وحدها.
class ActivitiesAndEventsScreen extends ConsumerWidget {
  const ActivitiesAndEventsScreen({this.initialTab = 0, super.key});

  /// 0 للنشاطات و1 للفعاليات (`?tab=events`).
  final int initialTab;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final canEvents = ref.can(PermissionModule.events, PermissionAction.view);
    final appBar = ClayAppBar(title: tr('النشاطات والفعاليات'), showBack: true);
    if (!canEvents) {
      return Scaffold(appBar: appBar, body: const ActivitiesTab());
    }
    return DefaultTabController(
      length: 2,
      initialIndex: initialTab.clamp(0, 1),
      child: Scaffold(
        appBar: appBar,
        body: Column(
          children: [
            TabBar(
              tabs: [
                Tab(text: tr('النشاطات المدرسية')),
                Tab(text: tr('الفعاليات')),
              ],
            ),
            const Expanded(
              child: TabBarView(children: [ActivitiesTab(), EventsTab()]),
            ),
          ],
        ),
      ),
    );
  }
}
