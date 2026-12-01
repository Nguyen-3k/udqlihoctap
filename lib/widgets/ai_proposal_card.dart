import 'package:flutter/material.dart';

import '../models/ai_assistant_models.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../theme/app_colors.dart';

/// Card xem trước & chỉnh sửa đề xuất Smart Timetable ngay trong luồng chat AI.
/// Không tự động lưu vào DB — chỉ lưu khi người dùng bấm "Xác nhận lưu lịch".
class AiProposalCard extends StatelessWidget {
  final SmartTimetableProposal proposal;
  final Subject? pendingSubjectDraft;
  final StudyTask? pendingTaskDraft;
  final bool isConfirmed;
  final bool isCancelled;
  final bool isBusy;
  final ValueChanged<int>? onDeleteSession;
  final ValueChanged<int>? onEditSession;
  final VoidCallback? onRegenerate;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  const AiProposalCard({
    super.key,
    required this.proposal,
    this.pendingSubjectDraft,
    this.pendingTaskDraft,
    this.isConfirmed = false,
    this.isCancelled = false,
    this.isBusy = false,
    this.onDeleteSession,
    this.onEditSession,
    this.onRegenerate,
    this.onConfirm,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    if (isCancelled) {
      return Container(
        margin: const EdgeInsets.only(top: 8),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          color: context.surfaceMutedColor,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: context.borderColor),
        ),
        child: Row(
          children: [
            Icon(
              Icons.history_toggle_off_rounded,
              size: 16,
              color: context.textSecondaryColor,
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Đề xuất trước đã được thay thế hoặc hủy',
                style: TextStyle(
                  fontSize: 12,
                  fontStyle: FontStyle.italic,
                  color: context.textSecondaryColor,
                ),
              ),
            ),
          ],
        ),
      );
    }

    final sessions = proposal.proposedSessions;

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isConfirmed
              ? AppColors.success
              : isCancelled
                  ? context.borderColor
                  : AppColors.primary.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isConfirmed
                    ? Icons.check_circle_rounded
                    : Icons.auto_awesome_rounded,
                size: 18,
                color: isConfirmed ? AppColors.success : AppColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isConfirmed
                      ? 'Đã lưu ${sessions.length} buổi học vào lịch'
                      : isCancelled
                          ? 'Đã hủy đề xuất lịch học'
                          : 'Đề xuất lịch học (${sessions.length} buổi • ${proposal.totalAllocatedMinutes} phút)',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimaryColor,
                  ),
                ),
              ),
            ],
          ),
          if (!isConfirmed &&
              (pendingSubjectDraft != null || pendingTaskDraft != null)) ...[
            const SizedBox(height: 8),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.25),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (pendingSubjectDraft != null)
                    Text(
                      '📚 Sẽ tạo môn học mới: ${pendingSubjectDraft!.name}',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.textPrimaryColor,
                      ),
                    ),
                  if (pendingTaskDraft != null)
                    Text(
                      '📝 Sẽ tạo công việc mới: ${pendingTaskDraft!.title} (${pendingTaskDraft!.estimatedMinutes} phút)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w600,
                        color: context.textPrimaryColor,
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (proposal.unscheduledTasks.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              'Chưa xếp được ${proposal.unscheduledTasks.length} công việc do giới hạn giờ trống.',
              style: const TextStyle(fontSize: 11, color: AppColors.warning),
            ),
          ],
          if (proposal.warnings.isNotEmpty) ...[
            const SizedBox(height: 4),
            ...proposal.warnings.map(
              (w) => Text(
                '⚠️ $w',
                style: const TextStyle(fontSize: 11, color: AppColors.warning),
              ),
            ),
          ],
          const SizedBox(height: 8),
          if (sessions.isEmpty)
            Text(
              'Không có buổi học nào trong đề xuất.',
              style: TextStyle(fontSize: 12, color: context.textSecondaryColor),
            )
          else
            ...sessions.asMap().entries.map((entry) {
              final idx = entry.key;
              final s = entry.value;
              return Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: context.surfaceMutedColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            s.task.title,
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimaryColor,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${s.scheduledDate} • ${s.startTime}–${s.endTime} (${s.durationMinutes}p)',
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (!isConfirmed && !isCancelled) ...[
                      if (onEditSession != null)
                        IconButton(
                          icon: const Icon(Icons.edit_outlined, size: 17),
                          tooltip: 'Sửa buổi học',
                          visualDensity: VisualDensity.compact,
                          onPressed: isBusy ? null : () => onEditSession!(idx),
                        ),
                      if (onDeleteSession != null)
                        IconButton(
                          icon: const Icon(
                            Icons.delete_outline_rounded,
                            size: 17,
                            color: AppColors.error,
                          ),
                          tooltip: 'Xóa buổi học',
                          visualDensity: VisualDensity.compact,
                          onPressed: isBusy ? null : () => onDeleteSession!(idx),
                        ),
                    ],
                  ],
                ),
              );
            }),
          if (!isConfirmed && !isCancelled) ...[
            const SizedBox(height: 6),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (sessions.isNotEmpty && onConfirm != null)
                  FilledButton.icon(
                    onPressed: isBusy ? null : onConfirm,
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: const Text('Xác nhận lưu lịch'),
                  ),
                if (onRegenerate != null)
                  OutlinedButton.icon(
                    onPressed: isBusy ? null : onRegenerate,
                    icon: const Icon(Icons.refresh_rounded, size: 16),
                    label: const Text('Tạo lại'),
                  ),
                if (onCancel != null)
                  TextButton(
                    onPressed: isBusy ? null : onCancel,
                    child: const Text('Hủy'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// Card xác nhận thêm khoảng thời gian bận cá nhân từ hội thoại AI.
class AiBusyBlockCard extends StatelessWidget {
  final AiBusyBlockDraft draft;
  final bool isConfirmed;
  final bool isCancelled;
  final bool isBusy;
  final VoidCallback? onConfirm;
  final VoidCallback? onCancel;

  const AiBusyBlockCard({
    super.key,
    required this.draft,
    this.isConfirmed = false,
    this.isCancelled = false,
    this.isBusy = false,
    this.onConfirm,
    this.onCancel,
  });

  @override
  Widget build(BuildContext context) {
    final b = draft.block;

    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: isConfirmed
              ? AppColors.success
              : draft.hasConfirmedScheduleConflict
                  ? AppColors.warning
                  : AppColors.primary.withValues(alpha: 0.4),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                isConfirmed
                    ? Icons.check_circle_rounded
                    : draft.hasConfirmedScheduleConflict
                        ? Icons.warning_amber_rounded
                        : Icons.event_busy_rounded,
                size: 18,
                color: isConfirmed
                    ? AppColors.success
                    : draft.hasConfirmedScheduleConflict
                        ? AppColors.warning
                        : AppColors.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  isConfirmed
                      ? 'Đã lưu khoảng bận: ${b.title}'
                      : isCancelled
                          ? 'Đã hủy thêm khoảng bận'
                          : 'Khoảng bận đề xuất: ${b.title}',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimaryColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            'Ngày ${b.date} • ${b.startTime}–${b.endTime} (${b.durationMinutes} phút)',
            style: TextStyle(fontSize: 12, color: context.textSecondaryColor),
          ),
          if (draft.hasConfirmedScheduleConflict &&
              draft.suggestedAlternatives.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              'Gợi ý thay thế:',
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w600,
                color: context.textPrimaryColor,
              ),
            ),
            ...draft.suggestedAlternatives.map(
              (alt) => Text(
                '• $alt',
                style: TextStyle(
                  fontSize: 11,
                  color: context.textSecondaryColor,
                ),
              ),
            ),
          ],
          if (!isConfirmed && !isCancelled) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                if (onConfirm != null)
                  FilledButton.icon(
                    onPressed: isBusy ? null : onConfirm,
                    icon: const Icon(Icons.check_rounded, size: 16),
                    label: const Text('Xác nhận thêm'),
                  ),
                if (onCancel != null)
                  TextButton(
                    onPressed: isBusy ? null : onCancel,
                    child: const Text('Hủy'),
                  ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
