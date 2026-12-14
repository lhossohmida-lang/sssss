import '../../domain/enums.dart';

/// كيف يُزامَن جدول محلي.
class SyncTable {
  const SyncTable(
    this.local, {
    String? remote,
    this.push = true,
    this.repullOnChange = false,
  }) : remote = remote ?? local;

  /// اسم الجدول المحلي.
  final String local;

  /// اسم الجدول أو العرض على الخادم الذي يُسحب منه.
  final String remote;

  /// هل يدفع هذا الدور تغييراته على هذا الجدول؟
  final bool push;

  /// تغيّرٌ في هذا الجدول يغيّر ما يراه الحساب من بقية الجداول (ابن رُبط بوليّه وبياناته أقدم من آخر
  /// سحب): يُعاد سحب الكل من أوله.
  final bool repullOnChange;
}

/// ترتيب الجداول في السحب (الآباء قبل الأبناء) وما يخص كل دور.
abstract final class SyncProfile {
  static const List<String> _order = [
    'settings',
    'levels',
    'subjects',
    'rooms',
    'transport_lines',
    'user_accounts',
    'parents',
    'teachers',
    'workers',
    'students',
    'teacher_subjects',
    'groups',
    'group_slots',
    'group_students',
    'waiting_lists',
    'waiting_entries',
    'sessions',
    'attendance',
    'teacher_attendance',
    'worker_attendance',
    'session_requests',
    'payments',
    'student_credits',
    'registration_fees',
    'teacher_payouts',
    'teacher_payments',
    'expense_categories',
    'expenses',
    'sms_templates',
    'sms_queue',
    'chat_rooms',
    'chat_members',
    'chat_messages',
    'grades',
    'group_files',
    'notifications',
    'audit_log',
    // آخراً: خادم لم يُطبَّق عليه الترحيل 0008 أو 0011 بعد يفشل سحب هذه الجداول وحدها فلا يوقف سحب ما
    // قبلها.
    'staff_debts',
    'session_guests',
    'contacts',
    // بعد جداولها: يُحذف به ما حُذف نهائياً (الترحيل 0016).
    'deleted_records',
    // الترحيل 0018.
    'guardian_students',
    'activities',
    'join_requests',
    // الترحيل 0021: أقسام المدرسة الخاصة. آخراً: خادم لم يُطبَّق عليه بعد يفشل سحبها وحدها.
    'school_classes',
    'class_periods',
    'class_students',
    'class_sessions',
    'class_attendance',
    'class_fee_periods',
    'class_fee_payments',
    'teacher_pay_rules',
    'class_teacher_payments',
    'student_notes',
    // الترحيل 0022: الفعاليات. آخراً للسبب نفسه.
    'school_events',
    'event_participants',
    'event_payments',
    'event_expenses',
  ];

  /// جداول الفعاليات: الأستاذ والوليّ يسحبانها ولا يدفعان شيئاً منها (الوليّ يسجّل مؤقتاً بدالة الخادم).
  static const Set<String> _eventTables = {
    'school_events',
    'event_participants',
    'event_payments',
    'event_expenses',
  };

  /// جداول الأقسام التي يسحبها الأستاذ والوليّ ولا يدفعان تغييراتها (القراءة وحدها تحكمها قواعد الخادم).
  /// الأستاذ يدفع حضور حصص أقسامه وملاحظاته، والوليّ يدفع تعليم الملاحظة مقروءة.
  static const Set<String> _classTables = {
    'school_classes',
    'class_periods',
    'class_students',
    'class_sessions',
    'class_attendance',
    'class_fee_periods',
    'class_fee_payments',
    'teacher_pay_rules',
    'class_teacher_payments',
    'student_notes',
  };

  static const Map<UserRole, Set<String>> _classPush = {
    UserRole.teacher: {'class_sessions', 'class_attendance', 'student_notes'},
    UserRole.parent: {'student_notes'},
  };

  /// الجداول التي يُضاف إليها فقط ولا تُعدَّل على الخادم.
  static const Set<String> insertOnly = {'audit_log'};

  /// أسماء كل الجداول المزامَنة بترتيب السحب.
  static List<String> get tableNames => List.unmodifiable(_order);

  /// جداول المزامنة لدور المستخدم.
  ///
  /// الأستاذ والوليّ يسحبان حسابات المراسلة من العرض المحدود
  /// `chat_user_accounts`. الوليّ أيضاً يسحب الأستاذ والمجموعة من بطاقتين
  /// تحجبان البيانات المالية والتعريفية الحساسة.
  static List<SyncTable> forRole(UserRole role) {
    if (role != UserRole.parent && role != UserRole.teacher) {
      return [for (final name in _order) SyncTable(name)];
    }
    return [
      for (final name in _order)
        switch (name) {
          'user_accounts'
              when role == UserRole.teacher || role == UserRole.parent =>
            const SyncTable('user_accounts', remote: 'chat_user_accounts'),
          'teachers' when role == UserRole.parent => const SyncTable(
            'teachers',
            remote: 'teacher_cards',
            push: false,
          ),
          'groups' when role == UserRole.parent => const SyncTable(
            'groups',
            remote: 'group_cards',
            push: false,
          ),
          'guardian_students' when role == UserRole.parent => const SyncTable(
            'guardian_students',
            push: false,
            repullOnChange: true,
          ),
          _ when _eventTables.contains(name) => SyncTable(name, push: false),
          _ when _classTables.contains(name) => SyncTable(
            name,
            push: _classPush[role]!.contains(name),
          ),
          _ => SyncTable(name),
        },
    ];
  }
}
