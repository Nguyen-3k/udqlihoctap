import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import '../models/personal_time_block.dart';
import '../models/study_activity.dart';
import '../models/study_availability_config.dart';
import '../models/user_profile.dart';
import '../services/audio_playback_gateway.dart';
import '../services/notification_permission_service.dart';
import '../services/pin_security_service.dart';
import '../theme/app_colors.dart';
import '../widgets/goals_edit_dialog.dart';
import '../widgets/info_card.dart';
import '../widgets/notification_settings_section.dart';
import '../widgets/pin_dialogs.dart';
import '../widgets/profile_edit_dialog.dart';
import '../widgets/study_availability_section.dart';

/// Màn hình Hồ sơ cá nhân, Mục tiêu học tập và Cài đặt (Giai đoạn 5).
/// Hoạt động hoàn toàn cục bộ, không có backend, không đăng nhập.
class ProfileScreen extends StatefulWidget {
  final UserProfile profile;
  final List<StudyActivity> activities;
  final ValueChanged<UserProfile> onUpdateProfile;
  final void Function(double hours, int tasks) onUpdateGoals;
  final ValueChanged<String> onUpdateThemeMode;
  final ValueChanged<bool> onUpdateReminderEnabled;
  final ValueChanged<bool>? onUpdateDailyMotivation;
  final UpdateNotificationPrefsCallback? onUpdateNotificationPrefs;
  final NotificationPermissionStatus permissionStatus;
  final Future<void> Function()? onRequestNotificationPermission;
  final Future<void> Function()? onRequestExactAlarmPermission;
  final Future<void> Function()? onOpenSystemSettings;
  final AudioPlaybackGateway? audioGateway;
  final bool hasValidScheduleSource;
  final Future<void> Function() onResetStudyData;
  final Future<void> Function() onResetProfile;
  final Future<void> Function()? onResetSampleData;
  final Future<void> Function() onResetAllData;
  final Future<void> Function({
    bool resetSubjects,
    bool resetTasks,
    bool resetSchedules,
    bool resetSessions,
    bool resetActivities,
  })?
  onResetSelectedData;
  final bool showDebugOptions;
  final DateTime? lastBackupTime;
  final Future<void> Function()? onBackupData;
  final Future<void> Function()? onRestoreData;
  final Future<bool> Function()? onScheduleTestAlarm;
  final PinSecurityService? pinSecurityService;
  final StudyAvailabilityConfig? studyAvailabilityConfig;
  final List<PersonalTimeBlock> personalTimeBlocks;
  final ValueChanged<StudyAvailabilityConfig>? onUpdateStudyAvailability;
  final ValueChanged<PersonalTimeBlock>? onAddPersonalTimeBlock;
  final ValueChanged<PersonalTimeBlock>? onDeletePersonalTimeBlock;

  const ProfileScreen({
    super.key,
    required this.profile,
    required this.activities,
    required this.onUpdateProfile,
    required this.onUpdateGoals,
    required this.onUpdateThemeMode,
    required this.onUpdateReminderEnabled,
    this.onUpdateDailyMotivation,
    this.onUpdateNotificationPrefs,
    this.permissionStatus = const NotificationPermissionStatus.unknown(),
    this.onRequestNotificationPermission,
    this.onRequestExactAlarmPermission,
    this.onOpenSystemSettings,
    this.audioGateway,
    this.hasValidScheduleSource = false,
    this.onScheduleTestAlarm,
    required this.onResetStudyData,
    required this.onResetProfile,
    this.onResetSampleData,
    required this.onResetAllData,
    this.onResetSelectedData,
    this.showDebugOptions = kDebugMode,
    this.lastBackupTime,
    this.onBackupData,
    this.onRestoreData,
    this.pinSecurityService,
    this.studyAvailabilityConfig,
    this.personalTimeBlocks = const [],
    this.onUpdateStudyAvailability,
    this.onAddPersonalTimeBlock,
    this.onDeletePersonalTimeBlock,
  });

  /// Tính toán tiến độ thực tế đạt mục tiêu trong tuần hiện tại (Thứ Hai -> Chủ Nhật)
  /// Dựa hoàn toàn trên các bản ghi trong `study_activities`.
  static WeeklyGoalProgress calculateWeeklyGoalProgress({
    required UserProfile profile,
    required List<StudyActivity> activities,
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final localNow = current.toLocal();
    final mondayOffset = localNow.weekday - DateTime.monday;
    final startOfWeek = DateTime(
      localNow.year,
      localNow.month,
      localNow.day,
      0,
      0,
      0,
    ).subtract(Duration(days: mondayOffset));
    final endOfWeek = startOfWeek.add(const Duration(days: 7));

    final weekActivities = activities.where((act) {
      final actDate = act.completedAt.toLocal();
      return !actDate.isBefore(startOfWeek) && actDate.isBefore(endOfWeek);
    }).toList();

    int totalMinutes = 0;
    final completedTaskIds = <String>{};
    for (final act in weekActivities) {
      totalMinutes += act.actualMinutes;
      if (act.taskId.isNotEmpty) {
        completedTaskIds.add(act.taskId);
      }
    }

    return WeeklyGoalProgress(
      targetHours: profile.weeklyTargetHours,
      targetTasks: profile.weeklyTargetTasks,
      actualHours: totalMinutes / 60.0,
      actualTasks: completedTaskIds.length,
    );
  }

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  late final PinSecurityService _pinService;
  bool _isPinSet = false;

  UserProfile get profile => widget.profile;
  List<StudyActivity> get activities => widget.activities;
  ValueChanged<UserProfile> get onUpdateProfile => widget.onUpdateProfile;
  void Function(double hours, int tasks) get onUpdateGoals =>
      widget.onUpdateGoals;
  ValueChanged<String> get onUpdateThemeMode => widget.onUpdateThemeMode;
  ValueChanged<bool> get onUpdateReminderEnabled =>
      widget.onUpdateReminderEnabled;
  UpdateNotificationPrefsCallback? get onUpdateNotificationPrefs =>
      widget.onUpdateNotificationPrefs;
  NotificationPermissionStatus get permissionStatus => widget.permissionStatus;
  Future<void> Function()? get onRequestNotificationPermission =>
      widget.onRequestNotificationPermission;
  Future<void> Function()? get onRequestExactAlarmPermission =>
      widget.onRequestExactAlarmPermission;
  Future<void> Function()? get onOpenSystemSettings =>
      widget.onOpenSystemSettings;
  AudioPlaybackGateway? get audioGateway => widget.audioGateway;
  bool get hasValidScheduleSource => widget.hasValidScheduleSource;
  Future<void> Function() get onResetStudyData => widget.onResetStudyData;
  Future<void> Function() get onResetProfile => widget.onResetProfile;
  Future<void> Function()? get onResetSampleData => widget.onResetSampleData;
  Future<void> Function() get onResetAllData => widget.onResetAllData;
  Future<void> Function({
    bool resetSubjects,
    bool resetTasks,
    bool resetSchedules,
    bool resetSessions,
    bool resetActivities,
  })?
  get onResetSelectedData => widget.onResetSelectedData;
  bool get showDebugOptions => widget.showDebugOptions;
  DateTime? get lastBackupTime => widget.lastBackupTime;
  Future<void> Function()? get onBackupData => widget.onBackupData;
  Future<void> Function()? get onRestoreData => widget.onRestoreData;
  Future<bool> Function()? get onScheduleTestAlarm =>
      widget.onScheduleTestAlarm;

  @override
  void initState() {
    super.initState();
    _pinService = widget.pinSecurityService ?? PinSecurityService();
    _loadPinStatus();
  }

  Future<void> _loadPinStatus() async {
    final isSet = await _pinService.isPinSet();
    if (mounted) {
      setState(() {
        _isPinSet = isSet;
      });
    }
  }

  Future<bool> _ensurePinVerified(BuildContext context) async {
    if (!_isPinSet) return true;
    if (!context.mounted) return false;
    final verified = await showDialog<dynamic>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PinVerifyDialog(
        pinService: _pinService,
        title: 'Xác nhận mã PIN',
        subtitle: 'Vui lòng nhập mã PIN bảo mật để xác nhận thao tác này.',
      ),
    );
    if (verified == null || verified == false) return false;
    if (verified is String) return verified.isNotEmpty;
    return true;
  }

  Future<void> _openPinSetupDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PinSetupDialog(pinService: _pinService),
    );
    if (result == true) {
      await _loadPinStatus();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã thiết lập mã PIN bảo mật thành công!'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openPinChangeDialog(BuildContext context) async {
    final result = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PinChangeDialog(pinService: _pinService),
    );
    if (result == true) {
      await _loadPinStatus();
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Đã đổi mã PIN bảo mật thành công!'),
          backgroundColor: AppColors.success,
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openPinDisableDialog(BuildContext context) async {
    final pin = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => PinVerifyDialog(
        pinService: _pinService,
        title: 'Tắt bảo vệ bằng mã PIN',
        subtitle: 'Vui lòng nhập mã PIN hiện tại để tắt tính năng bảo vệ.',
      ),
    );
    if (pin != null) {
      final success = await _pinService.disablePin(currentPin: pin);
      if (success) {
        await _loadPinStatus();
        if (!context.mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Đã tắt bảo vệ bằng mã PIN.'),
            backgroundColor: AppColors.textSecondary,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    }
  }

  void _openEditProfileDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) =>
          ProfileEditDialog(initialProfile: profile, onSave: onUpdateProfile),
    );
  }

  void _openEditGoalsDialog(BuildContext context) {
    showDialog(
      context: context,
      builder: (context) =>
          GoalsEditDialog(profile: profile, onSave: onUpdateGoals),
    );
  }

  Future<void> _showConfirmationDialog(
    BuildContext context, {
    required String title,
    required String message,
    required String confirmLabel,
    required VoidCallback onConfirm,
  }) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Row(
          children: [
            const Icon(
              Icons.warning_amber_rounded,
              color: AppColors.error,
              size: 26,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                title,
                style: TextStyle(
                  fontSize: 17,
                  fontWeight: FontWeight.bold,
                  color: ctx.textPrimaryColor,
                ),
              ),
            ),
          ],
        ),
        content: Text(
          message,
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: ctx.textSecondaryColor,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      onConfirm();
    }
  }

  @override
  Widget build(BuildContext context) {
    final goalProgress = ProfileScreen.calculateWeeklyGoalProgress(
      profile: profile,
      activities: activities,
    );

    return ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      children: [
        // 1. Khối Hồ sơ cá nhân
        _buildProfileHeader(context),
        const SizedBox(height: 16),

        // 2. Khối Mục tiêu học tập tuần này
        _buildWeeklyGoalsCard(context, goalProgress),
        const SizedBox(height: 16),

        // 2b. Khối Thời gian học linh hoạt & Khoảng bận cá nhân
        if (widget.onUpdateStudyAvailability != null) ...[
          StudyAvailabilitySection(
            config:
                widget.studyAvailabilityConfig ??
                const StudyAvailabilityConfig(),
            timeBlocks: widget.personalTimeBlocks,
            onUpdateConfig: widget.onUpdateStudyAvailability!,
            onAddTimeBlock: widget.onAddPersonalTimeBlock,
            onDeleteTimeBlock: widget.onDeletePersonalTimeBlock,
          ),
          const SizedBox(height: 16),
        ],

        // 3. Khối Cài đặt ứng dụng
        _buildSettingsSection(context),
        const SizedBox(height: 16),

        // 4. Khối Bảo mật và mã PIN (Phase 7A.3)
        _buildPinSecuritySection(context),
        const SizedBox(height: 16),

        // 5. Khối Sao lưu & Khôi phục dữ liệu
        _buildBackupRestoreSection(context),
        const SizedBox(height: 16),

        // 5. Khối Quản lý dữ liệu & Đặt lại
        _buildDataManagementSection(context),
        const SizedBox(height: 16),

        // 6. Khối Thông tin phiên bản & Ứng dụng
        _buildAboutSection(context),
        const SizedBox(height: 24),
      ],
    );
  }

  // --- WIDGET XÂY DỰNG HỒ SƠ CÁ NHÂN ---

  Widget _buildProfileHeader(BuildContext context) {
    final isSet = profile.isConfigured;
    final avatar = profile.avatar;

    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        children: [
          // Avatar tròn
          Container(
            width: 84,
            height: 84,
            decoration: BoxDecoration(
              color: isSet
                  ? avatar.backgroundColor
                  : context.primaryContainerColor,
              shape: BoxShape.circle,
              border: Border.all(
                color: isSet
                    ? avatar.foregroundColor.withValues(alpha: 0.3)
                    : AppColors.primary.withValues(alpha: 0.2),
                width: 2,
              ),
            ),
            child: Center(
              child: Icon(
                isSet ? avatar.icon : Icons.person_outline_rounded,
                size: 44,
                color: isSet ? avatar.foregroundColor : AppColors.primary,
              ),
            ),
          ),
          const SizedBox(height: 14),

          // Tên hiển thị hoặc trạng thái chưa thiết lập
          Text(
            isSet ? profile.name : 'Chưa thiết lập hồ sơ cá nhân',
            style: TextStyle(
              fontSize: 20,
              fontWeight: FontWeight.bold,
              color: context.textPrimaryColor,
            ),
            textAlign: TextAlign.center,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
          ),
          const SizedBox(height: 6),

          // Trường đại học & ngành học
          if (isSet) ...[
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.account_balance_outlined,
                  size: 16,
                  color: context.textSecondaryColor,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    profile.university,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.textSecondaryColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(
                  Icons.auto_stories_outlined,
                  size: 16,
                  color: context.textSecondaryColor,
                ),
                const SizedBox(width: 6),
                Flexible(
                  child: Text(
                    profile.major,
                    style: TextStyle(
                      fontSize: 13,
                      color: context.textSecondaryColor,
                    ),
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (profile.academicYear.isNotEmpty) ...[
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: context.surfaceMutedColor,
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(color: context.borderColor),
                    ),
                    child: Text(
                      profile.academicYear,
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: context.textPrimaryColor,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ] else ...[
            Text(
              'Cập nhật tên, trường đại học và ngành học để đồng bộ tiến trình học tập của bạn.',
              style: TextStyle(
                color: context.textSecondaryColor,
                fontSize: 13,
                height: 1.4,
              ),
              textAlign: TextAlign.center,
            ),
          ],
          const SizedBox(height: 16),

          // Nút thiết lập / chỉnh sửa
          SizedBox(
            width: double.infinity,
            child: isSet
                ? OutlinedButton.icon(
                    key: const ValueKey('profile_edit_open_button'),
                    onPressed: () => _openEditProfileDialog(context),
                    icon: const Icon(Icons.edit_outlined, size: 18),
                    label: const Text('Chỉnh sửa hồ sơ'),
                  )
                : FilledButton.icon(
                    key: const ValueKey('profile_setup_open_button'),
                    onPressed: () => _openEditProfileDialog(context),
                    icon: const Icon(Icons.badge_rounded, size: 18),
                    label: const Text('Thiết lập hồ sơ ngay'),
                  ),
          ),
        ],
      ),
    );
  }

  // --- WIDGET MỤC TIÊU HỌC TẬP TUẦN NÀY ---

  Widget _buildWeeklyGoalsCard(
    BuildContext context,
    WeeklyGoalProgress progress,
  ) {
    final hoursFormatted = progress.actualHours.toStringAsFixed(
      progress.actualHours.truncateToDouble() == progress.actualHours ? 0 : 1,
    );
    final targetHoursFormatted = progress.targetHours.toStringAsFixed(
      progress.targetHours.truncateToDouble() == progress.targetHours ? 0 : 1,
    );

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Tiêu đề + Nút chỉnh sửa mục tiêu
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Row(
                  children: [
                    const Icon(
                      Icons.track_changes_rounded,
                      color: AppColors.primary,
                      size: 22,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        'Mục tiêu học tập tuần này',
                        style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: context.textPrimaryColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('goals_edit_open_button'),
                icon: const Icon(Icons.edit_outlined, size: 20),
                tooltip: 'Chỉnh sửa mục tiêu tuần',
                color: AppColors.primary,
                onPressed: () => _openEditGoalsDialog(context),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // Mục tiêu 1: Thời lượng học (giờ)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Thời lượng học tập',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimaryColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '$hoursFormatted / $targetHoursFormatted giờ',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.hoursRate,
              minHeight: 10,
              backgroundColor: context.surfaceMutedColor,
              valueColor: AlwaysStoppedAnimation<Color>(
                progress.isHoursAchieved
                    ? AppColors.success
                    : AppColors.primary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  progress.isHoursAchieved
                      ? '🎉 Đã đạt mục tiêu thời lượng!'
                      : 'Còn thiếu ${progress.remainingHours.toStringAsFixed(1)} giờ',
                  style: TextStyle(
                    fontSize: 12,
                    color: progress.isHoursAchieved
                        ? AppColors.success
                        : context.textSecondaryColor,
                    fontWeight: progress.isHoursAchieved
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${(progress.hoursRate * 100).toInt()}%',
                style: TextStyle(
                  fontSize: 12,
                  color: context.textSecondaryColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),

          // Mục tiêu 2: Số công việc hoàn thành
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  'Số công việc hoàn thành',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimaryColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${progress.actualTasks} / ${progress.targetTasks} việc',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: AppColors.primary,
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: LinearProgressIndicator(
              value: progress.tasksRate,
              minHeight: 10,
              backgroundColor: context.surfaceMutedColor,
              valueColor: AlwaysStoppedAnimation<Color>(
                progress.isTasksAchieved
                    ? AppColors.success
                    : AppColors.primary,
              ),
            ),
          ),
          const SizedBox(height: 4),
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Flexible(
                child: Text(
                  progress.isTasksAchieved
                      ? '🎉 Đã đạt mục tiêu công việc!'
                      : 'Còn thiếu ${progress.remainingTasks} công việc',
                  style: TextStyle(
                    fontSize: 12,
                    color: progress.isTasksAchieved
                        ? AppColors.success
                        : context.textSecondaryColor,
                    fontWeight: progress.isTasksAchieved
                        ? FontWeight.bold
                        : FontWeight.normal,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: 8),
              Text(
                '${(progress.tasksRate * 100).toInt()}%',
                style: TextStyle(
                  fontSize: 12,
                  color: context.textSecondaryColor,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Thông điệp tạo động lực
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: progress.isAllAchieved
                  ? (context.isDark
                        ? const Color(0xFF064E3B)
                        : AppColors.statusCompletedBg)
                  : context.primaryContainerColor,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(
              children: [
                Icon(
                  progress.isAllAchieved
                      ? Icons.emoji_events_rounded
                      : Icons.auto_awesome_rounded,
                  size: 18,
                  color: progress.isAllAchieved
                      ? AppColors.success
                      : AppColors.primary,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    progress.isAllAchieved
                        ? 'Xuất sắc! Bạn đã vượt qua toàn bộ mục tiêu tuần này! 🏆'
                        : 'Tiến độ được tính từ các hoạt động học tập thực tế trong tuần.',
                    style: TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: progress.isAllAchieved
                          ? (context.isDark
                                ? const Color(0xFF6EE7B7)
                                : AppColors.success)
                          : (context.isDark
                                ? AppColors.primaryLight
                                : AppColors.primary),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  // --- WIDGET CÀI ĐẶT ỨNG DỤNG ---

  Widget _buildSettingsSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Cài đặt ứng dụng',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: context.textPrimaryColor,
          ),
        ),
        const SizedBox(height: 10),

        // Cài đặt 1: Chế độ giao diện (Sáng / Tối / Hệ thống)
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Icon(
                    Icons.palette_outlined,
                    color: AppColors.primary,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Text(
                    'Chế độ giao diện',
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w600,
                      color: context.textPrimaryColor,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              SizedBox(
                width: double.infinity,
                child: SegmentedButton<String>(
                  segments: const [
                    ButtonSegment(
                      value: 'system',
                      label: Text('Hệ thống'),
                      icon: Icon(Icons.settings_brightness_rounded, size: 16),
                    ),
                    ButtonSegment(
                      value: 'light',
                      label: Text('Sáng'),
                      icon: Icon(Icons.light_mode_outlined, size: 16),
                    ),
                    ButtonSegment(
                      value: 'dark',
                      label: Text('Tối'),
                      icon: Icon(Icons.dark_mode_outlined, size: 16),
                    ),
                  ],
                  selected: {profile.themeMode},
                  onSelectionChanged: (newSelection) {
                    onUpdateThemeMode(newSelection.first);
                  },
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),

        // Cài đặt 2: Thông báo, Báo thức & Âm thanh (Phase 4 & Phase 7A.3)
        NotificationSettingsSection(
          profile: profile,
          showMasterSwitch: false,
          showPermissionCard: false,
          onUpdateReminderEnabled: onUpdateReminderEnabled,
          onUpdateDailyMotivation: widget.onUpdateDailyMotivation,
          onUpdateNotificationPrefs: onUpdateNotificationPrefs,
          permissionStatus: permissionStatus,
          onRequestNotificationPermission: onRequestNotificationPermission,
          onRequestExactAlarmPermission: onRequestExactAlarmPermission,
          onOpenSystemSettings: onOpenSystemSettings,
          audioGateway: audioGateway,
          hasValidScheduleSource: hasValidScheduleSource,
          onScheduleTestAlarm: onScheduleTestAlarm,
        ),
        const SizedBox(height: 10),

        // Trạng thái lưu trữ bảo mật & ngoại tuyến
        InfoCard(
          icon: kIsWeb ? Icons.cloud_done_outlined : Icons.shield_outlined,
          iconColor: AppColors.primary,
          title: kIsWeb ? 'Bản xem trước Web' : 'Lưu trữ ngoại tuyến an toàn',
          subtitle: kIsWeb
              ? 'Dữ liệu hồ sơ và cài đặt được lưu trên trình duyệt của bạn phục vụ xem trước giao diện.'
              : 'Dữ liệu hồ sơ, mục tiêu và kế hoạch học tập được lưu trữ an toàn ngay trên thiết bị của bạn, bảo đảm quyền riêng tư và hoạt động mượt mà không cần mạng internet.',
        ),
      ],
    );
  }

  // --- WIDGET BẢO MẬT VÀ MÃ PIN (PHASE 7A.3) ---

  Widget _buildPinSecuritySection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Bảo mật và mã PIN',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: context.textPrimaryColor,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: _isPinSet
                          ? AppColors.success.withValues(alpha: 0.12)
                          : AppColors.primaryContainer,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Icon(
                      _isPinSet
                          ? Icons.lock_rounded
                          : Icons.lock_outline_rounded,
                      color: _isPinSet ? AppColors.success : AppColors.primary,
                      size: 22,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              'Mã PIN bảo vệ',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: context.textPrimaryColor,
                              ),
                            ),
                            const SizedBox(width: 8),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 8,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: _isPinSet
                                    ? AppColors.success.withValues(alpha: 0.15)
                                    : context.surfaceMutedColor,
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Text(
                                _isPinSet ? 'Đang bảo vệ' : 'Chưa bật',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w600,
                                  color: _isPinSet
                                      ? AppColors.success
                                      : context.textSecondaryColor,
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _isPinSet
                              ? 'Yêu cầu mã PIN trước khi khôi phục hoặc đặt lại dữ liệu.'
                              : 'Thiết lập mã PIN để bảo vệ các thao tác đặt lại và khôi phục.',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondaryColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              if (!_isPinSet)
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    key: const ValueKey('setup_pin_button'),
                    onPressed: () => _openPinSetupDialog(context),
                    icon: const Icon(Icons.pin_rounded, size: 18),
                    label: const Text('Thiết lập mã PIN'),
                  ),
                )
              else
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('change_pin_button'),
                        onPressed: () => _openPinChangeDialog(context),
                        icon: const Icon(Icons.password_rounded, size: 16),
                        label: const Text('Đổi mã PIN'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        key: const ValueKey('disable_pin_button'),
                        onPressed: () => _openPinDisableDialog(context),
                        style: OutlinedButton.styleFrom(
                          foregroundColor: AppColors.error,
                          side: const BorderSide(color: AppColors.error),
                        ),
                        icon: const Icon(Icons.lock_open_rounded, size: 16),
                        label: const Text('Tắt bảo vệ'),
                      ),
                    ),
                  ],
                ),
            ],
          ),
        ),
      ],
    );
  }

  // --- WIDGET SAO LƯU & KHÔI PHỤC DỮ LIỆU ---

  Widget _buildBackupRestoreSection(BuildContext context) {
    String? formattedLastBackup;
    if (lastBackupTime != null) {
      final local = lastBackupTime!.toLocal();
      final d = local.day.toString().padLeft(2, '0');
      final m = local.month.toString().padLeft(2, '0');
      final y = local.year;
      final hr = local.hour.toString().padLeft(2, '0');
      final min = local.minute.toString().padLeft(2, '0');
      formattedLastBackup = '$hr:$min, $d/$m/$y';
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Text(
                'Sao lưu & Khôi phục',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: context.textPrimaryColor,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
            if (formattedLastBackup != null)
              Text(
                'Gần nhất: $formattedLastBackup',
                style: TextStyle(
                  fontSize: 11,
                  color: context.textSecondaryColor,
                ),
              ),
          ],
        ),
        const SizedBox(height: 10),

        // 1. Nút sao lưu dữ liệu
        InfoCard(
          key: const ValueKey('backup_data_button'),
          icon: Icons.cloud_upload_outlined,
          iconColor: AppColors.primary,
          title: 'Sao lưu dữ liệu',
          subtitle:
              'Xuất toàn bộ môn học, công việc, lịch sử hoạt động và hồ sơ cá nhân thành tệp JSON an toàn.',
          onTap: onBackupData != null ? () => onBackupData!() : null,
        ),
        const SizedBox(height: 8),

        // 2. Nút khôi phục dữ liệu
        InfoCard(
          key: const ValueKey('restore_data_button'),
          icon: Icons.settings_backup_restore_rounded,
          iconColor: AppColors.priorityMedium,
          title: 'Khôi phục dữ liệu',
          subtitle:
              'Nhập tệp sao lưu hoặc mã JSON đã lưu để phục hồi toàn bộ dữ liệu và tiến trình học tập.',
          onTap: onRestoreData != null
              ? () async {
                  final pinVerified = await _ensurePinVerified(context);
                  if (!pinVerified) return;
                  await onRestoreData!();
                }
              : null,
        ),
      ],
    );
  }

  // --- WIDGET QUẢN LÝ DỮ LIỆU & ĐẶT LẠI ---

  void _openSelectiveResetDialog(BuildContext context) {
    bool resetSubjects = false;
    bool resetTasks = false;
    bool resetSchedules = false;
    bool resetSessions = false;
    bool resetActivities = false;

    showDialog<void>(
      context: context,
      builder: (dialogCtx) {
        return StatefulBuilder(
          builder: (ctx, setDialogState) {
            final hasSelection =
                resetSubjects ||
                resetTasks ||
                resetSchedules ||
                resetSessions ||
                resetActivities;

            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Row(
                children: [
                  Container(
                    padding: const EdgeInsets.all(8),
                    decoration: BoxDecoration(
                      color: ctx.primaryContainerColor,
                      shape: BoxShape.circle,
                    ),
                    child: const Icon(
                      Icons.checklist_rounded,
                      color: AppColors.primary,
                      size: 20,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      'Đặt lại theo nhóm dữ liệu',
                      style: TextStyle(
                        fontSize: 17,
                        fontWeight: FontWeight.bold,
                        color: ctx.textPrimaryColor,
                      ),
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Chọn các nhóm dữ liệu bạn muốn xóa sạch:',
                      style: TextStyle(
                        fontSize: 13,
                        color: ctx.textSecondaryColor,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              resetSubjects = true;
                              resetTasks = true;
                              resetSchedules = true;
                              resetSessions = true;
                              resetActivities = true;
                            });
                          },
                          child: const Text('Chọn tất cả'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () {
                            setDialogState(() {
                              resetSubjects = false;
                              resetTasks = false;
                              resetSchedules = false;
                              resetSessions = false;
                              resetActivities = false;
                            });
                          },
                          child: const Text('Bỏ chọn tất cả'),
                        ),
                      ],
                    ),
                    const Divider(height: 1),
                    CheckboxListTile(
                      value: resetSubjects,
                      onChanged: (val) =>
                          setDialogState(() => resetSubjects = val ?? false),
                      title: const Text(
                        'Danh mục môn học',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Xóa tất cả các môn học đã thêm vào ứng dụng',
                        style: TextStyle(fontSize: 12),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                    CheckboxListTile(
                      value: resetTasks,
                      onChanged: (val) =>
                          setDialogState(() => resetTasks = val ?? false),
                      title: const Text(
                        'Công việc học tập & hạn chót',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Xóa tất cả các nhiệm vụ bài tập và hạn hoàn thành',
                        style: TextStyle(fontSize: 12),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                    CheckboxListTile(
                      value: resetSchedules,
                      onChanged: (val) =>
                          setDialogState(() => resetSchedules = val ?? false),
                      title: const Text(
                        'Thời khóa biểu & Lịch học theo ngày',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Xóa toàn bộ lịch học cố định theo tuần và lịch theo ngày',
                        style: TextStyle(fontSize: 12),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                    CheckboxListTile(
                      value: resetSessions,
                      onChanged: (val) =>
                          setDialogState(() => resetSessions = val ?? false),
                      title: const Text(
                        'Lịch sử phiên học (Study Timer)',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Xóa nhật ký bấm giờ học và các phiên học đã hoàn thành',
                        style: TextStyle(fontSize: 12),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                    CheckboxListTile(
                      value: resetActivities,
                      onChanged: (val) =>
                          setDialogState(() => resetActivities = val ?? false),
                      title: const Text(
                        'Nhật ký hoạt động & Chuỗi Streak',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      subtitle: const Text(
                        'Xóa chuỗi ngày học liên tục và điểm hoạt động',
                        style: TextStyle(fontSize: 12),
                      ),
                      contentPadding: EdgeInsets.zero,
                    ),
                  ],
                ),
              ),
              actions: [
                OutlinedButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: hasSelection
                      ? () async {
                          Navigator.of(dialogCtx).pop();
                          final selectedNames = <String>[];
                          if (resetSubjects) {
                            selectedNames.add('Danh mục môn học');
                          }
                          if (resetTasks) {
                            selectedNames.add('Công việc học tập & hạn chót');
                          }
                          if (resetSchedules) {
                            selectedNames.add(
                              'Thời khóa biểu & Lịch học theo ngày',
                            );
                          }
                          if (resetSessions) {
                            selectedNames.add(
                              'Lịch sử phiên học (Study Timer)',
                            );
                          }
                          if (resetActivities) {
                            selectedNames.add(
                              'Nhật ký hoạt động & Chuỗi ngày học (Streak)',
                            );
                          }

                          final pinVerified = await _ensurePinVerified(context);
                          if (!pinVerified) return;
                          if (!context.mounted) return;

                          _showConfirmationDialog(
                            context,
                            title: 'Xác nhận xóa dữ liệu đã chọn?',
                            message:
                                'Các nhóm dữ liệu sau sẽ bị xóa vĩnh viễn:\n\n${selectedNames.map((n) => '• $n').join('\n')}\n\nHành động này không thể hoàn tác!',
                            confirmLabel: 'Xác nhận xóa',
                            onConfirm: () async {
                              if (onResetSelectedData != null) {
                                await onResetSelectedData!(
                                  resetSubjects: resetSubjects,
                                  resetTasks: resetTasks,
                                  resetSchedules: resetSchedules,
                                  resetSessions: resetSessions,
                                  resetActivities: resetActivities,
                                );
                              }
                            },
                          );
                        }
                      : null,
                  child: const Text('Tiếp tục'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  Widget _buildDataManagementSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Quản lý dữ liệu & Đặt lại',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: context.textPrimaryColor,
          ),
        ),
        const SizedBox(height: 10),

        // 1. Đặt lại theo từng nhóm dữ liệu có chọn lọc
        InfoCard(
          icon: Icons.checklist_rounded,
          iconColor: AppColors.primary,
          title: 'Đặt lại theo nhóm dữ liệu',
          subtitle:
              'Lựa chọn từng nhóm dữ liệu (môn học, công việc, thời khóa biểu, phiên học, streak) để xóa theo nhu cầu.',
          onTap: () => _openSelectiveResetDialog(context),
        ),
        const SizedBox(height: 8),

        // 2. Đặt lại dữ liệu học tập (giữ nguyên hồ sơ và môn học)
        InfoCard(
          icon: Icons.cleaning_services_outlined,
          iconColor: AppColors.priorityMedium,
          title: 'Đặt lại dữ liệu học tập',
          subtitle:
              'Xóa toàn bộ nhiệm vụ, lịch sử hoạt động và chuỗi học tập (Streak). Thông tin hồ sơ cá nhân và môn học được giữ nguyên.',
          onTap: () async {
            final pinVerified = await _ensurePinVerified(context);
            if (!pinVerified) return;
            if (!context.mounted) return;
            _showConfirmationDialog(
              context,
              title: 'Đặt lại toàn bộ dữ liệu học tập?',
              message:
                  'Hành động này sẽ xóa sạch tất cả công việc, lịch sử làm bài và chuỗi học tập (Streak) đã tích lũy.\n\n• Dữ liệu bị xóa: Tất cả công việc, nhật ký học tập, chuỗi ngày học.\n• Dữ liệu giữ lại: Thông tin hồ sơ cá nhân và danh mục môn học của bạn.',
              confirmLabel: 'Xác nhận xóa',
              onConfirm: onResetStudyData,
            );
          },
        ),
        const SizedBox(height: 8),

        // 3. Đặt lại thông tin cá nhân (giữ nguyên dữ liệu học tập và môn học)
        InfoCard(
          icon: Icons.person_remove_outlined,
          iconColor: AppColors.priorityMedium,
          title: 'Đặt lại hồ sơ cá nhân',
          subtitle:
              'Xóa tên, trường đại học, ngành học và đưa mục tiêu học tập về mặc định. Dữ liệu công việc và môn học được giữ nguyên.',
          onTap: () async {
            final pinVerified = await _ensurePinVerified(context);
            if (!pinVerified) return;
            if (!context.mounted) return;
            _showConfirmationDialog(
              context,
              title: 'Đặt lại hồ sơ cá nhân?',
              message:
                  'Hành động này sẽ xóa tên hiển thị, trường học, ngành học và đưa các mục tiêu học tập tuần về giá trị mặc định ban đầu.\n\n• Dữ liệu bị xóa: Thông tin cá nhân, avatar tùy chọn và mục tiêu học tập tuần.\n• Dữ liệu giữ lại: Toàn bộ danh mục môn học, công việc và lịch sử điểm số của bạn.',
              confirmLabel: 'Đặt lại hồ sơ',
              onConfirm: onResetProfile,
            );
          },
        ),
        const SizedBox(height: 8),

        // 3. Khôi phục toàn bộ (Xóa trắng toàn bộ ứng dụng về xuất xưởng)
        InfoCard(
          icon: Icons.delete_forever_outlined,
          iconColor: AppColors.error,
          title: 'Khôi phục toàn bộ ứng dụng',
          subtitle:
              'Xóa hoàn toàn mọi dữ liệu người dùng tạo (hồ sơ, môn học, công việc, hoạt động) và đưa về trạng thái xuất xưởng ban đầu.',
          onTap: () async {
            final pinVerified = await _ensurePinVerified(context);
            if (!pinVerified) return;
            if (!context.mounted) return;
            _showConfirmationDialog(
              context,
              title: 'Xác nhận khôi phục toàn bộ?',
              message:
                  'CẢNH BÁO: Toàn bộ dữ liệu của bạn bao gồm hồ sơ cá nhân, danh mục môn học, công việc và lịch sử hoạt động sẽ bị xóa sạch hoàn toàn. Ứng dụng sẽ trở về trạng thái xuất xưởng ban đầu.\n\nHành động này không thể hoàn tác!',
              confirmLabel: 'Xóa tất cả',
              onConfirm: onResetAllData,
            );
          },
        ),
      ],
    );
  }

  // --- WIDGET VỀ ỨNG DỤNG ---

  Widget _buildAboutSection(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Thông tin ứng dụng',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.bold,
            color: context.textPrimaryColor,
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      color: context.primaryContainerColor,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Center(
                      child: Icon(
                        Icons.school_rounded,
                        color: AppColors.primary,
                        size: 26,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'ExamPilot',
                          style: TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                            color: context.textPrimaryColor,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          'Phiên bản 1.0.0',
                          style: TextStyle(
                            fontSize: 13,
                            color: context.textSecondaryColor,
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Text(
                'Ứng dụng lập kế hoạch và đồng hành tự học dành cho sinh viên.',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.45,
                  color: context.textSecondaryColor,
                ),
              ),
              const SizedBox(height: 12),
              Divider(color: context.borderColor, height: 1),
              const SizedBox(height: 10),
              Row(
                children: [
                  const Icon(
                    Icons.offline_bolt_outlined,
                    size: 16,
                    color: AppColors.primary,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      'Hoạt động hoàn toàn ngoại tuyến và bảo mật dữ liệu',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
