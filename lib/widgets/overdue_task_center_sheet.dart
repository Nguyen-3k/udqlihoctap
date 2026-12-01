import 'package:flutter/material.dart';

import '../models/study_session.dart';
import '../models/study_task.dart';
import '../services/overdue_task_service.dart';
import '../theme/app_colors.dart';

/// Màn hình "Công việc quá hạn" (Overdue Task Center) quản lý các task quá hạn trên 7 ngày.
class OverdueTaskCenterScreen extends StatelessWidget {
  final List<StudyTask> archivedTasks;
  final List<StudySession> sessions;
  final DateTime? now;
  final Future<void> Function(StudyTask task) onRestoreTask;
  final Future<void> Function(StudyTask task, DateTime newDeadline)
      onRescheduleDeadline;
  final ValueChanged<StudyTask> onStartStudyTimer;
  final Future<void> Function(StudyTask task) onMarkCompleted;
  final Future<void> Function(StudyTask task) onDeletePermanently;

  const OverdueTaskCenterScreen({
    super.key,
    required this.archivedTasks,
    required this.sessions,
    this.now,
    required this.onRestoreTask,
    required this.onRescheduleDeadline,
    required this.onStartStudyTimer,
    required this.onMarkCompleted,
    required this.onDeletePermanently,
  });

  String _fmtDateTime(DateTime? dt) {
    if (dt == null) return 'Không có hạn';
    final l = dt.toLocal();
    final d = l.day.toString().padLeft(2, '0');
    final m = l.month.toString().padLeft(2, '0');
    final y = l.year.toString();
    final h = l.hour.toString().padLeft(2, '0');
    final min = l.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $h:$min';
  }

  Future<void> _pickNewDeadline(BuildContext context, StudyTask task) async {
    final base = now ?? DateTime.now();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: base.add(const Duration(days: 1)),
      firstDate: DateTime(base.year, base.month, base.day),
      lastDate: base.add(const Duration(days: 365)),
    );
    if (pickedDate == null || !context.mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: const TimeOfDay(hour: 23, minute: 59),
    );
    if (pickedTime == null || !context.mounted) return;

    final newDeadline = DateTime(
      pickedDate.year,
      pickedDate.month,
      pickedDate.day,
      pickedTime.hour,
      pickedTime.minute,
    );
    await onRescheduleDeadline(task, newDeadline);
  }

  Future<void> _confirmDelete(BuildContext context, StudyTask task) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Xóa vĩnh viễn công việc?'),
        content: Text(
          'Bạn có chắc muốn xóa vĩnh viễn "${task.title}"? Thao tác này không thể hoàn tác.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Xóa vĩnh viễn'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await onDeletePermanently(task);
    }
  }

  @override
  Widget build(BuildContext context) {
    final current = now ?? DateTime.now();
    return Scaffold(
      appBar: AppBar(
        title: const Text(
          'Công việc quá hạn',
          style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
        ),
      ),
      body: archivedTasks.isEmpty
          ? Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.inventory_2_outlined,
                      size: 48,
                      color: context.textSecondaryColor,
                    ),
                    const SizedBox(height: 12),
                    Text(
                      'Không có công việc quá hạn trên 7 ngày.',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w600,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ],
                ),
              ),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: archivedTasks.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                final task = archivedTasks[index];
                final overdueDays = OverdueTaskService.computeOverdueDays(
                  task,
                  now: current,
                );
                final verifiedMins =
                    OverdueTaskService.computeVerifiedMinutesForTask(
                  task.id,
                  sessions,
                );
                final remainingMins = OverdueTaskService.computeRemainingMinutes(
                  task,
                  sessions,
                );

                return Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: context.surfaceColor,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: context.borderColor),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              task.title,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: context.textPrimaryColor,
                              ),
                            ),
                          ),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: task.status.backgroundColor,
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              task.status.label,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: task.status.color,
                              ),
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Môn học: ${task.subject}',
                        style: TextStyle(
                          fontSize: 12.5,
                          color: context.textSecondaryColor,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Deadline ban đầu: ${_fmtDateTime(task.deadline)} • Quá hạn $overdueDays ngày',
                        style: const TextStyle(
                          fontSize: 12,
                          color: AppColors.error,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 10,
                        runSpacing: 4,
                        children: [
                          Text(
                            'Ước tính: ${task.estimatedMinutes}p',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.textSecondaryColor,
                            ),
                          ),
                          Text(
                            'Đã học: ${verifiedMins}p',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.textSecondaryColor,
                            ),
                          ),
                          Text(
                            'Còn lại: ${remainingMins}p',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimaryColor,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 6,
                        children: [
                          OutlinedButton.icon(
                            onPressed: () => onRestoreTask(task),
                            icon: const Icon(Icons.restore_rounded, size: 16),
                            label: const Text('Khôi phục'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _pickNewDeadline(context, task),
                            icon: const Icon(Icons.event_repeat_rounded, size: 16),
                            label: const Text('Đổi hạn / Chuyển lịch'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => onStartStudyTimer(task),
                            icon: const Icon(Icons.play_arrow_rounded, size: 16),
                            label: const Text('Học tiếp'),
                          ),
                          FilledButton.icon(
                            onPressed: () => onMarkCompleted(task),
                            icon: const Icon(Icons.check_rounded, size: 16),
                            label: const Text('Hoàn thành'),
                          ),
                          TextButton.icon(
                            onPressed: () => _confirmDelete(context, task),
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 16,
                              color: AppColors.error,
                            ),
                            label: const Text(
                              'Xóa vĩnh viễn',
                              style: TextStyle(color: AppColors.error),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                );
              },
            ),
    );
  }
}
