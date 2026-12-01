import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:school_core/school_core.dart';
import 'package:school_ui/school_ui.dart';
import 'package:school_ui/testing.dart';

void main() {
  appTest('يعرض آخر فعل ويطلب تأكيداً قبل التراجع عنه', (tester) async {
    final db = AppDatabase(NativeDatabase.memory());
    var ids = 0;
    final writer = SyncWriter(
      db,
      actor: () => const Actor(userId: 'owner', userName: 'المدير'),
      idGenerator: () => 'undo-${++ids}',
    );
    final undo = UndoService(db, writer);
    addTearDown(db.close);

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          undoServiceProvider.overrideWithValue(undo),
          latestUndoOperationProvider.overrideWith((ref) => undo.watchLatest()),
        ],
        child: UndoActionScope(
          writer: writer,
          enabled: true,
          child: ClayApp(
            app: AppIdentity.admin,
            home: Scaffold(
              appBar: const ClayAppBar(title: 'اختبار'),
              body: Center(
                child: ClayButton(
                  label: 'إضافة قاعة',
                  onPressed: () => writer.save(
                    db.rooms,
                    RoomsCompanion.insert(
                      id: 'r1',
                      createdAt: 0,
                      updatedAt: 0,
                      name: 'قاعة الاختبار',
                    ),
                    key: const {'id': 'r1'},
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('لا توجد عملية للتراجع'), findsOneWidget);

    await tester.tap(find.widgetWithText(ClayButton, 'إضافة قاعة'));
    await tester.pumpAndSettle();
    expect(
      find.byTooltip('رجوع إلى الإعداد السابق: إضافة قاعة'),
      findsOneWidget,
    );

    await tester.tap(find.byTooltip('رجوع إلى الإعداد السابق: إضافة قاعة'));
    await tester.pumpAndSettle();
    expect(find.text('تراجع عن العملية الأخيرة؟'), findsOneWidget);
    await tester.tap(find.widgetWithText(ClayButton, 'تراجع'));
    await tester.pumpAndSettle();

    expect((await db.select(db.rooms).getSingle()).deletedAt, isNotNull);
    expect(find.byTooltip('لا توجد عملية للتراجع'), findsOneWidget);
  });
}
