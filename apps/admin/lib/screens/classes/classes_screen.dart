import 'package:flutter/material.dart';
import 'package:school_ui/school_ui.dart';

/// أقسام المدرسة الخاصة: السنوات الدراسية ثم الأقسام (تُستكمل شاشاتها في المراحل التالية).
class ClassesScreen extends StatelessWidget {
  const ClassesScreen({super.key});

  @override
  Widget build(BuildContext context) => const ClayEmptyView(
    title: 'الأقسام',
    message: 'لا أقسام بعد.',
    icon: Icons.class_outlined,
  );
}
