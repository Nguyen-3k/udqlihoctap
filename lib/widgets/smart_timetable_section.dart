import 'package:flutter/material.dart';

import '../models/scheduled_study_session.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../services/scheduled_session_progress_service.dart';
import '../theme/app_colors.dart';

/// Khu vực Lịch thông minh (Smart Timetable) tích hợp trong tab Lịch cá nhân (G9.0.3 & G9.0.4).
class SmartTimetableSection extends StatefulWidget {
  final List<ScheduledStudySession> scheduledSessions;
  final List<StudyTask> tasks;
  final List<Subject> subjects;
  final List<StudySession> studySessions;
  final VoidCallback onCreateSmartPlan;
  final ValueChanged<ScheduledStudySession>? onDeleteScheduledSession;
  final ValueChanged<ScheduledStudySession>? onStartStudyFromScheduled;
  final ValueChanged<ScheduledStudySession>? onMakeupScheduledSession;
  final DateTime? Function()? nowProvider;

  const SmartTimetableSection({
    super.key,
    required this.scheduledSessions,
    required this.tasks,
    required this.subjects,
    this.studySessions = const [],
    required this.onCreateSmartPlan,
    this.onDeleteScheduledSession,
    this.onStartStudyFromScheduled,
    this.onMakeupScheduledSession,
    this.nowProvider,
  });

  @override
  State<SmartTimetableSection> createState() => _SmartTimetableSectionState();
}

class _SmartTimetableSectionState extends State<SmartTimetableSection> {
  bool _expandedDetails = false;
  final ScheduledSessionProgressService _progressService =
      const ScheduledSessionProgressService();

  (String, Color) _statusBadge(ScheduledStudySessionStatus status) {
    switch (status) {
      case ScheduledStudySessionStatus.planned:
        return ('Đã lên lịch', AppColors.primary);
      case ScheduledStudySessionStatus.inProgress:
        return ('Đang học', Colors.blue);
      case ScheduledStudySessionStatus.completed:
        return ('Hoàn thành', Colors.green);
      case ScheduledStudySessionStatus.missed:
        return ('Bỏ lỡ', Colors.deepOrange);
      case ScheduledStudySessionStatus.cancelled:
        return ('Đã hủy', Colors.grey);
    }
  }

  String _formatMinutes(int minutes) {
    if (minutes < 60) return '$minutes phút';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return m == 0 ? '${h}g' : '${h}g ${m}p';
  }

  String _subjectNameFor(String subjectId) {
    for (final s in widget.subjects) {
      if (s.id == subjectId) return s.name;
    }
    return 'Môn học';
  }

  String _taskTitleFor(String? taskId) {
    if (taskId == null) return 'Buổi học tự chọn';
    for (final t in widget.tasks) {
      if (t.id == taskId) return t.title;
    }
    return 'Công việc';
  }

  @override
  Widget build(BuildContext context) {
    final activeSessions =
        widget.scheduledSessions.where((s) => s.status.isActive).toList()
          ..sort((a, b) {
            final d = a.scheduledDate.compareTo(b.scheduledDate);
            if (d != 0) return d;
            return a.startTime.compareTo(b.startTime);
          });

    final totalMinutes = activeSessions.fold<int>(
      0,
      (sum, s) => sum + s.durationMinutes,
    );

    final scheduledTaskIds = activeSessions
        .map((s) => s.taskId)
        .whereType<String>()
        .toSet();

    final unscheduledTasks = widget.tasks
        .where(
          (t) =>
              !t.isCompleted &&
              !t.hasScheduledTime &&
              !scheduledTaskIds.contains(t.id),
        )
        .toList();

    return Container(
      key: const ValueKey('smart_timetable_section'),
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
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
                  color: AppColors.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Icon(
                  Icons.auto_awesome_rounded,
                  size: 18,
                  color: AppColors.primary,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Lịch thông minh',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                        color: context.textPrimaryColor,
                      ),
                    ),
                    Text(
                      'Đề xuất phân bổ giờ học ngoại tuyến và chờ bạn xác nhận',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                key: const ValueKey('smart_timetable_expand_btn'),
                onPressed: () =>
                    setState(() => _expandedDetails = !_expandedDetails),
                icon: Icon(
                  _expandedDetails
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                ),
                tooltip: _expandedDetails ? 'Thu gọn' : 'Xem chi tiết',
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _StatPill(
                key: const ValueKey('smart_stat_sessions'),
                icon: Icons.event_available_rounded,
                label: '${activeSessions.length} buổi đã lên lịch',
              ),
              _StatPill(
                key: const ValueKey('smart_stat_minutes'),
                icon: Icons.schedule_rounded,
                label: 'Tổng ${_formatMinutes(totalMinutes)}',
              ),
              _StatPill(
                key: const ValueKey('smart_stat_unscheduled'),
                icon: Icons.pending_actions_rounded,
                label: '${unscheduledTasks.length} việc chưa xếp',
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              key: const ValueKey('smart_timetable_create_button'),
              onPressed: widget.onCreateSmartPlan,
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('Tạo kế hoạch thông minh'),
            ),
          ),
          if (_expandedDetails) ...[
            const SizedBox(height: 12),
            Divider(color: context.borderColor, height: 1),
            const SizedBox(height: 10),
            Text(
              'Buổi học dự kiến theo ngày (${activeSessions.length})',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.textPrimaryColor,
              ),
            ),
            const SizedBox(height: 6),
            if (activeSessions.isEmpty)
              Text(
                'Chưa có buổi học thông minh nào được xác nhận.',
                style: TextStyle(
                  fontSize: 12,
                  color: context.textSecondaryColor,
                ),
              )
            else
              ...activeSessions.take(8).map((s) {
                final progress = _progressService.evaluateProgress(
                  s,
                  widget.studySessions,
                  nowLocal: widget.nowProvider?.call(),
                );
                final (badgeLabel, badgeColor) = _statusBadge(
                  progress.effectiveStatus,
                );
                return Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              '${s.scheduledDate} • ${s.startTime}-${s.endTime} • ${_taskTitleFor(s.taskId)} (${_subjectNameFor(s.subjectId)})',
                              style: TextStyle(
                                fontSize: 12,
                                color: context.textPrimaryColor,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: badgeColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              badgeLabel,
                              style: TextStyle(
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                                color: badgeColor,
                              ),
                            ),
                          ),
                          if (widget.onDeleteScheduledSession != null)
                            IconButton(
                              key: ValueKey('delete_confirmed_session_${s.id}'),
                              icon: const Icon(
                                Icons.close_rounded,
                                size: 16,
                                color: Colors.red,
                              ),
                              visualDensity: VisualDensity.compact,
                              tooltip: 'Xóa buổi dự kiến',
                              onPressed: () =>
                                  widget.onDeleteScheduledSession!(s),
                            ),
                        ],
                      ),
                      const SizedBox(height: 2),
                      Wrap(
                        spacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          Text(
                            progress.missingMinutes > 0
                                ? 'Đã học: ${progress.verifiedMinutes}/${s.durationMinutes}p • Còn thiếu ${progress.missingMinutes}p'
                                : 'Đã học: ${progress.verifiedMinutes}/${s.durationMinutes}p',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                          if (widget.onStartStudyFromScheduled != null &&
                              (progress.effectiveStatus ==
                                      ScheduledStudySessionStatus.planned ||
                                  progress.effectiveStatus ==
                                      ScheduledStudySessionStatus.inProgress))
                            TextButton.icon(
                              key: ValueKey('start_scheduled_session_${s.id}'),
                              style: TextButton.styleFrom(
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: () =>
                                  widget.onStartStudyFromScheduled!(s),
                              icon: const Icon(Icons.play_arrow_rounded, size: 15),
                              label: const Text(
                                'Bắt đầu học',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                          if (widget.onMakeupScheduledSession != null &&
                              progress.needsMakeup)
                            TextButton.icon(
                              key: ValueKey('makeup_scheduled_session_${s.id}'),
                              style: TextButton.styleFrom(
                                foregroundColor: Colors.deepOrange,
                                visualDensity: VisualDensity.compact,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 8,
                                ),
                              ),
                              onPressed: () =>
                                  widget.onMakeupScheduledSession!(s),
                              icon: const Icon(Icons.replay_rounded, size: 14),
                              label: const Text(
                                'Đề xuất học bù',
                                style: TextStyle(fontSize: 11.5),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ),
                );
              }),
            const SizedBox(height: 8),
            Text(
              'Công việc chưa có lịch (${unscheduledTasks.length})',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: context.textPrimaryColor,
              ),
            ),
            const SizedBox(height: 6),
            if (unscheduledTasks.isEmpty)
              Text(
                'Tất cả công việc hiện tại đã có lịch hoặc đã hoàn thành.',
                style: TextStyle(
                  fontSize: 12,
                  color: context.textSecondaryColor,
                ),
              )
            else
              ...unscheduledTasks.take(6).map(
                (t) => Padding(
                  padding: const EdgeInsets.only(bottom: 4),
                  child: Text(
                    '• ${t.title} (${t.subject} • ${t.estimatedMinutes}p)',
                    style: TextStyle(
                      fontSize: 12,
                      color: context.textSecondaryColor,
                    ),
                  ),
                ),
              ),
          ],
        ],
      ),
    );
  }
}

class _StatPill extends StatelessWidget {
  final IconData icon;
  final String label;

  const _StatPill({super.key, required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: context.surfaceMutedColor,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: AppColors.primary),
          const SizedBox(width: 6),
          Text(
            label,
            style: TextStyle(
              fontSize: 11.5,
              fontWeight: FontWeight.w600,
              color: context.textPrimaryColor,
            ),
          ),
        ],
      ),
    );
  }
}
