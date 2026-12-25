import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';

/// أيقونات النظام: عائلة واحدة، الخطية (`_outlined`) من Material، بأسماء تدل على معناها في المدرسة. الممتلئة
/// للوجهة المفتوحة في التنقل وحدها ([filled])، فيُعرف المكان من شكل أيقونته لا من لونها فقط.
/// `icon_family_test.dart` يرفض غيرها في التطبيقات.
abstract final class ClayIcons {
  // التنقل
  static const IconData home = Icons.home_outlined;
  static const IconData more = Icons.grid_view_outlined;
  static const IconData back = Icons.arrow_back_outlined;
  static const IconData notifications = Icons.notifications_outlined;
  static const IconData settings = Icons.settings_outlined;
  static const IconData help = Icons.help_outline_outlined;

  // الأشخاص
  static const IconData students = Icons.school_outlined;
  static const IconData teachers = Icons.person_outline_outlined;
  static const IconData parents = Icons.family_restroom_outlined;
  static const IconData workers = Icons.badge_outlined;

  // الدراسة
  static const IconData groups = Icons.groups_outlined;
  static const IconData subjects = Icons.menu_book_outlined;
  static const IconData rooms = Icons.meeting_room_outlined;
  static const IconData schedule = Icons.calendar_month_outlined;
  static const IconData attendance = Icons.fact_check_outlined;
  static const IconData waiting = Icons.hourglass_bottom_outlined;
  static const IconData grades = Icons.grade_outlined;
  static const IconData files = Icons.folder_outlined;

  // المال
  static const IconData payments = Icons.payments_outlined;
  static const IconData receipt = Icons.receipt_long_outlined;
  static const IconData expenses = Icons.shopping_bag_outlined;
  static const IconData dues = Icons.account_balance_wallet_outlined;
  static const IconData transport = Icons.directions_bus_outlined;

  // التواصل
  static const IconData chat = Icons.chat_bubble_outline_outlined;
  static const IconData sms = Icons.sms_outlined;
  static const IconData assistant = Icons.auto_awesome_outlined;

  // الإجراءات
  static const IconData add = Icons.add_outlined;
  static const IconData edit = Icons.edit_outlined;
  static const IconData delete = Icons.delete_outline_outlined;
  static const IconData search = Icons.search_outlined;
  static const IconData scan = Icons.qr_code_scanner_outlined;
  static const IconData qr = Icons.qr_code_2_outlined;
  static const IconData camera = Icons.photo_camera_outlined;
  static const IconData print = Icons.print_outlined;
  static const IconData share = Icons.ios_share_outlined;
  static const IconData logout = Icons.logout_outlined;
  static const IconData check = Icons.check_outlined;
  static const IconData close = Icons.close_outlined;
  static const IconData stats = Icons.bar_chart_outlined;
  static const IconData backup = Icons.cloud_upload_outlined;
  static const IconData audit = Icons.history_outlined;

  static const IconData classes = Icons.class_outlined;

  static final Map<IconData, IconData> _filled = {
    home: Icons.home,
    students: Icons.school,
    groups: Icons.groups,
    classes: Icons.class_,
    payments: Icons.payments,
    scan: Icons.qr_code_scanner,
    more: Icons.grid_view_sharp,
    schedule: Icons.calendar_month,
    attendance: Icons.fact_check,
    teachers: Icons.person,
    parents: Icons.family_restroom,
  };

  /// الصورة الممتلئة لأيقونة وجهة، أو [icon] نفسها إن لم تكن وجهة.
  static IconData filled(IconData icon) => _filled[icon] ?? icon;
}
