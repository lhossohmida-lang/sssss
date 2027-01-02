import 'package:flutter/material.dart' show Icons;
import 'package:flutter/widgets.dart';

import '../theme/clay_theme.dart';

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

  /// أيقونات الشكل المعروف: المستديرة السميكة مكان الخطية.
  static final Map<IconData, IconData> _classic = {
    Icons.account_balance_wallet_outlined: Icons.account_balance_wallet_rounded,
    Icons.add_circle_outline_outlined: Icons.add_circle_outline_rounded,
    Icons.add_outlined: Icons.add_rounded,
    Icons.arrow_back_outlined: Icons.arrow_back_rounded,
    Icons.attach_file_outlined: Icons.attach_file_rounded,
    Icons.auto_awesome_outlined: Icons.auto_awesome_rounded,
    Icons.backspace_outlined: Icons.backspace_rounded,
    Icons.badge_outlined: Icons.badge_rounded,
    Icons.bar_chart_outlined: Icons.bar_chart_rounded,
    Icons.calendar_month_outlined: Icons.calendar_month_rounded,
    Icons.call_outlined: Icons.call_rounded,
    Icons.cameraswitch_outlined: Icons.cameraswitch_rounded,
    Icons.chat_bubble_outline_outlined: Icons.chat_bubble_rounded,
    Icons.chat_outlined: Icons.chat_rounded,
    Icons.check_circle_outline_outlined: Icons.check_circle_outline_rounded,
    Icons.check_outlined: Icons.check_rounded,
    Icons.checklist_outlined: Icons.checklist_rounded,
    Icons.chevron_left_outlined: Icons.chevron_left_rounded,
    Icons.chevron_right_outlined: Icons.chevron_right_rounded,
    Icons.clear_all_outlined: Icons.clear_all_rounded,
    Icons.close_outlined: Icons.close_rounded,
    Icons.cloud_done_outlined: Icons.cloud_done_rounded,
    Icons.cloud_download_outlined: Icons.cloud_download_rounded,
    Icons.cloud_sync_outlined: Icons.cloud_sync_rounded,
    Icons.cloud_upload_outlined: Icons.cloud_upload_rounded,
    Icons.computer_outlined: Icons.computer_rounded,
    Icons.construction_outlined: Icons.construction_rounded,
    Icons.copy_outlined: Icons.copy_rounded,
    Icons.crop_square_outlined: Icons.crop_square_rounded,
    Icons.delete_forever_outlined: Icons.delete_forever_rounded,
    Icons.delete_outline_outlined: Icons.delete_rounded,
    Icons.delete_sweep_outlined: Icons.delete_sweep_rounded,
    Icons.devices_other_outlined: Icons.devices_other_rounded,
    Icons.devices_outlined: Icons.devices_rounded,
    Icons.directions_bus_outlined: Icons.directions_bus_rounded,
    Icons.done_all_outlined: Icons.done_all_rounded,
    Icons.downloading_outlined: Icons.downloading_rounded,
    Icons.edit_note_outlined: Icons.edit_note_rounded,
    Icons.edit_outlined: Icons.edit_rounded,
    Icons.error_outline_outlined: Icons.error_outline_rounded,
    Icons.fact_check_outlined: Icons.fact_check_rounded,
    Icons.family_restroom_outlined: Icons.family_restroom_rounded,
    Icons.flash_off_outlined: Icons.flash_off,
    Icons.flash_on_outlined: Icons.flash_on,
    Icons.folder_open_outlined: Icons.folder_open_rounded,
    Icons.folder_outlined: Icons.folder_rounded,
    Icons.format_list_numbered_outlined: Icons.format_list_numbered_rounded,
    Icons.grade_outlined: Icons.grade_rounded,
    Icons.grid_view_outlined: Icons.grid_view_rounded,
    Icons.groups_outlined: Icons.groups_rounded,
    Icons.help_outline_outlined: Icons.help_outline_rounded,
    Icons.history_outlined: Icons.history_rounded,
    Icons.home_outlined: Icons.home_rounded,
    Icons.horizontal_rule_outlined: Icons.horizontal_rule_rounded,
    Icons.hourglass_bottom_outlined: Icons.hourglass_bottom_rounded,
    Icons.image_outlined: Icons.image_rounded,
    Icons.info_outlined: Icons.info_outline_rounded,
    Icons.install_mobile_outlined: Icons.install_mobile_rounded,
    Icons.ios_share_outlined: Icons.ios_share_rounded,
    Icons.key_outlined: Icons.key_rounded,
    Icons.keyboard_arrow_down_outlined: Icons.keyboard_arrow_down_rounded,
    Icons.lock_outlined: Icons.lock_outline_rounded,
    Icons.login_outlined: Icons.login_rounded,
    Icons.logout_outlined: Icons.logout_rounded,
    Icons.meeting_room_outlined: Icons.meeting_room_rounded,
    Icons.menu_book_outlined: Icons.menu_book_rounded,
    Icons.merge_outlined: Icons.merge_rounded,
    Icons.mic_outlined: Icons.mic,
    Icons.more_horiz_outlined: Icons.more_horiz_rounded,
    Icons.more_vert_outlined: Icons.more_vert_rounded,
    Icons.north_east_outlined: Icons.north_east,
    Icons.notifications_outlined: Icons.notifications_rounded,
    Icons.open_in_new_outlined: Icons.open_in_new_rounded,
    Icons.palette_outlined: Icons.palette_rounded,
    Icons.password_outlined: Icons.password_rounded,
    Icons.payments_outlined: Icons.payments_rounded,
    Icons.person_outline_outlined: Icons.person_rounded,
    Icons.photo_camera_outlined: Icons.photo_camera_rounded,
    Icons.picture_as_pdf_outlined: Icons.picture_as_pdf_rounded,
    Icons.print_outlined: Icons.print_rounded,
    Icons.public_outlined: Icons.public_rounded,
    Icons.qr_code_2_outlined: Icons.qr_code_2_rounded,
    Icons.qr_code_scanner_outlined: Icons.qr_code_scanner_rounded,
    Icons.query_stats_outlined: Icons.query_stats_rounded,
    Icons.radio_button_checked_outlined: Icons.radio_button_checked_rounded,
    Icons.radio_button_unchecked_outlined: Icons.radio_button_unchecked_rounded,
    Icons.receipt_long_outlined: Icons.receipt_long_rounded,
    Icons.refresh_outlined: Icons.refresh_rounded,
    Icons.remove_circle_outline_outlined: Icons.remove_circle_outline_rounded,
    Icons.remove_done_outlined: Icons.remove_done_rounded,
    Icons.remove_outlined: Icons.remove_rounded,
    Icons.restart_alt_outlined: Icons.restart_alt_rounded,
    Icons.rocket_launch_outlined: Icons.rocket_launch_rounded,
    Icons.save_outlined: Icons.save_rounded,
    Icons.schedule_outlined: Icons.schedule_rounded,
    Icons.school_outlined: Icons.school_rounded,
    Icons.science_outlined: Icons.science_rounded,
    Icons.screen_share_outlined: Icons.screen_share_rounded,
    Icons.search_outlined: Icons.search_rounded,
    Icons.send_outlined: Icons.send_rounded,
    Icons.settings_outlined: Icons.settings_rounded,
    Icons.shopping_bag_outlined: Icons.shopping_bag_rounded,
    Icons.short_text_outlined: Icons.short_text_rounded,
    Icons.smartphone_outlined: Icons.smartphone_rounded,
    Icons.sms_outlined: Icons.sms_rounded,
    Icons.south_west_outlined: Icons.south_west,
    Icons.stop_circle_outlined: Icons.stop_circle_rounded,
    Icons.support_agent_outlined: Icons.support_agent_rounded,
    Icons.swap_horiz_outlined: Icons.swap_horiz_rounded,
    Icons.sync_outlined: Icons.sync_rounded,
    Icons.system_update_outlined: Icons.system_update_rounded,
    Icons.table_chart_outlined: Icons.table_chart_rounded,
    Icons.text_fields_outlined: Icons.text_fields_rounded,
    Icons.touch_app_outlined: Icons.touch_app_rounded,
    Icons.translate_outlined: Icons.translate_rounded,
    Icons.undo_outlined: Icons.undo_rounded,
    Icons.verified_outlined: Icons.verified_rounded,
    Icons.verified_user_outlined: Icons.verified_user_rounded,
    Icons.visibility_off_outlined: Icons.visibility_off_rounded,
    Icons.visibility_outlined: Icons.visibility_rounded,
    Icons.volume_up_outlined: Icons.volume_up_rounded,
    Icons.zoom_in_outlined: Icons.zoom_in,
    Icons.zoom_out_outlined: Icons.zoom_out,
  };
}

/// أيقونة من عائلة الشكل المختار ([AppLook]). كل أيقونة في التطبيقات تُرسم بها لا بـ[Icon].
class ClayIcon extends Icon {
  const ClayIcon(
    super.icon, {
    super.size,
    super.color,
    super.semanticLabel,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final classic = context.palette.classic ? ClayIcons._classic[icon] : null;
    return classic == null
        ? super.build(context)
        : Icon(classic, size: size, color: color, semanticLabel: semanticLabel);
  }
}
