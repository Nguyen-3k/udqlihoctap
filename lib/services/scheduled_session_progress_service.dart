import 'dart:math';

import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/task_priority.dart';
import '../repositories/scheduled_session_repository.dart';
import 'smart_scheduling_engine.dart';

/// Ảnh chụp tiến độ thực tế của một `ScheduledStudySession` (tính từ `StudySession`).
class ScheduledSessionProgress {
  final ScheduledStudySession scheduledSession;
  final int verifiedMinutes;
  final int missingMinutes;
  final bool hasActiveTimer;
  final ScheduledStudySessionStatus effectiveStatus;

  const ScheduledSessionProgress({
    required this.scheduledSession,
    required this.verifiedMinutes,
    required this.missingMinutes,
    required this.hasActiveTimer,
    required this.effectiveStatus,
  });

  bool get needsMakeup =>
      effectiveStatus == ScheduledStudySessionStatus.missed ||
      (effectiveStatus == ScheduledStudySessionStatus.planned &&
          verifiedMinutes > 0 &&
          missingMinutes > 0);
}

/// Dịch vụ đồng bộ tiến độ thực tế từ `StudySession` sang `ScheduledStudySession`
/// và tạo đề xuất học bù (G9.0.4).
///
/// Nguyên tắc bắt buộc:
/// - Chỉ dùng `StudySession.verifiedStudySeconds`, không dùng thời gian nghỉ hay thời gian chưa xác minh.
/// - Không tự động đánh dấu `missed` vào DB chỉ vì mở app muộn hoặc tắt máy.
/// - Không tự động ghi lịch học bù; mọi đề xuất học bù phải qua bước xác nhận của người dùng.
class ScheduledSessionProgressService {
  final SmartSchedulingEngine schedulingEngine;

  const ScheduledSessionProgressService({
    this.schedulingEngine = const SmartSchedulingEngine(),
  });

  /// Tính tổng số phút học đã xác minh (`verifiedStudySeconds`) cho một `scheduledSessionId`.
  /// Hỗ trợ cộng dồn nhiều `StudySession` liên kết tới cùng một buổi dự kiến.
  static int computeVerifiedMinutes(
    String scheduledSessionId,
    List<StudySession> studySessions,
  ) {
    var totalSeconds = 0;
    for (final s in studySessions) {
      if (s.scheduledSessionId == scheduledSessionId &&
          s.verifiedStudySeconds > 0) {
        totalSeconds += s.verifiedStudySeconds;
      }
    }
    return totalSeconds ~/ 60;
  }

  /// Kiểm tra có phiên học `StudySession` nào đang hoạt động/chờ khôi phục gắn với buổi này không.
  static bool hasActiveLinkedSession(
    String scheduledSessionId,
    List<StudySession> studySessions,
  ) {
    return studySessions.any(
      (s) =>
          s.scheduledSessionId == scheduledSessionId &&
          s.status.isActiveOrPending,
    );
  }

  /// Đánh giá toàn diện tiến độ và trạng thái hiệu lực tại thời điểm [nowLocal] (không ghi DB).
  ScheduledSessionProgress evaluateProgress(
    ScheduledStudySession scheduledSession,
    List<StudySession> studySessions, {
    DateTime? nowLocal,
  }) {
    final now = (nowLocal ?? DateTime.now()).toLocal();
    final verifiedMinutes = computeVerifiedMinutes(
      scheduledSession.id,
      studySessions,
    );
    final missingMinutes = max(
      0,
      scheduledSession.durationMinutes - verifiedMinutes,
    );
    final active = hasActiveLinkedSession(scheduledSession.id, studySessions);

    final ScheduledStudySessionStatus effective;
    if (scheduledSession.status == ScheduledStudySessionStatus.cancelled) {
      effective = ScheduledStudySessionStatus.cancelled;
    } else if (active) {
      effective = ScheduledStudySessionStatus.inProgress;
    } else if (verifiedMinutes >= scheduledSession.durationMinutes &&
        scheduledSession.durationMinutes > 0) {
      effective = ScheduledStudySessionStatus.completed;
    } else if (scheduledSession.status == ScheduledStudySessionStatus.missed ||
        scheduledSession.isMissedAt(now)) {
      effective = ScheduledStudySessionStatus.missed;
    } else {
      effective = ScheduledStudySessionStatus.planned;
    }

    return ScheduledSessionProgress(
      scheduledSession: scheduledSession,
      verifiedMinutes: verifiedMinutes,
      missingMinutes: missingMinutes,
      hasActiveTimer: active,
      effectiveStatus: effective,
    );
  }

  /// Xác định trạng thái lưu trữ trong DB sau các sự kiện của `StudyTimerEngine`
  /// (bắt đầu, tạm dừng, tiếp tục, hoàn thành, hủy, khôi phục phiên gián đoạn).
  ///
  /// Lưu ý: Tuyệt đối không tự động ghi `missed` vào DB.
  static ScheduledStudySessionStatus resolvePersistentStatus({
    required ScheduledStudySession current,
    required List<StudySession> studySessions,
  }) {
    if (current.status == ScheduledStudySessionStatus.cancelled) {
      return ScheduledStudySessionStatus.cancelled;
    }
    if (current.status == ScheduledStudySessionStatus.completed) {
      return ScheduledStudySessionStatus.completed;
    }

    final active = hasActiveLinkedSession(current.id, studySessions);
    if (active) {
      return ScheduledStudySessionStatus.inProgress;
    }

    final verifiedMinutes = computeVerifiedMinutes(current.id, studySessions);
    if (verifiedMinutes >= current.durationMinutes &&
        current.durationMinutes > 0) {
      return ScheduledStudySessionStatus.completed;
    }

    // Nếu trước đó đang in_progress nhưng phiên đã dừng/hủy mà chưa đủ thời lượng -> quay về planned
    if (current.status == ScheduledStudySessionStatus.inProgress) {
      return ScheduledStudySessionStatus.planned;
    }

    return current.status;
  }

  /// Đồng bộ trạng thái `planned` / `in_progress` / `completed` xuống `ScheduledSessionRepository`.
  Future<List<ScheduledStudySession>> syncWithStudySessions({
    required ScheduledSessionRepository repository,
    required List<StudySession> studySessions,
    DateTime? nowUtc,
  }) async {
    final all = await repository.getAllSessions();
    final updatedList = <ScheduledStudySession>[];
    final stamp = (nowUtc ?? DateTime.now()).toUtc();

    for (final ss in all) {
      final targetStatus = resolvePersistentStatus(
        current: ss,
        studySessions: studySessions,
      );
      if (targetStatus != ss.status) {
        final saved = await repository.updateStatus(
          ss.id,
          targetStatus,
          updatedAt: stamp,
        );
        updatedList.add(saved);
      } else {
        updatedList.add(ss);
      }
    }
    return updatedList;
  }

  /// Tạo đề xuất học bù cho một buổi học bị bỏ lỡ hoặc hoàn thành một phần (G9.0.4).
  ///
  /// - Không tự động ghi vào CSDL.
  /// - Không thay đổi deadline của task gốc, không xóa lịch sử `StudySession` cũ.
  /// - Chỉ đề xuất đúng phần thời lượng còn thiếu (`missingMinutes`).
  SmartTimetableProposal generateMakeupProposal({
    required ScheduledStudySession missedOrPartialSession,
    required StudyTask? linkedTask,
    required String subjectName,
    required List<StudySession> studySessions,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> allTasks,
    required List<ScheduledStudySession> confirmedScheduledSessions,
    SmartSchedulingConfig config = const SmartSchedulingConfig(),
    DateTime? now,
  }) {
    final progress = evaluateProgress(
      missedOrPartialSession,
      studySessions,
      nowLocal: now,
    );

    if (progress.missingMinutes <= 0) {
      return SmartTimetableProposal(
        generatedAt: (now ?? DateTime.now()).toUtc(),
        proposedSessions: const [],
        unscheduledTasks: const [],
        warnings: const ['Buổi học này đã đạt đủ thời lượng dự kiến.'],
      );
    }

    // Tạo đối tượng task tạm thời đại diện cho phần thời lượng còn thiếu cần học bù
    // (không mutate `linkedTask` gốc, giữ nguyên `deadline` và `subjectId`).
    final makeupTask = StudyTask(
      id: linkedTask?.id ?? 'makeup_${missedOrPartialSession.id}',
      title: linkedTask != null
          ? '${linkedTask.title} (Học bù)'
          : 'Học bù $subjectName',
      subjectId: missedOrPartialSession.subjectId,
      subject: linkedTask?.subject ?? subjectName,
      deadline: linkedTask?.deadline,
      estimatedMinutes: progress.missingMinutes,
      priority: linkedTask?.priority ?? TaskPriority.high,
      understandingLevel: linkedTask?.understandingLevel,
    );

    // Chỉnh minSessionMinutes xuống tối đa bằng missingMinutes nếu phần thiếu < 30p
    final effectiveConfig = progress.missingMinutes < config.minSessionMinutes
        ? SmartSchedulingConfig(
            horizonDays: config.horizonDays,
            minSessionMinutes: max(10, progress.missingMinutes),
            preferredSessionMinutes: max(
              max(10, progress.missingMinutes),
              min(config.preferredSessionMinutes, config.maxSessionMinutes),
            ),
            maxSessionMinutes: config.maxSessionMinutes,
            breakGapMinutes: config.breakGapMinutes,
            maxDailyStudyMinutes: config.maxDailyStudyMinutes,
            leadTimeMinutes: config.leadTimeMinutes,
            studyWindows: config.studyWindows,
          )
        : config;

    // Truyền studySessions không chứa các phiên cũ của task này để engine không trừ lại lần 2
    // vì `makeupTask.estimatedMinutes` đã là `missingMinutes` chính xác!
    final otherStudySessions = studySessions
        .where((s) => s.taskId != makeupTask.id)
        .toList();
    // Đồng thời lọc bỏ các confirmedScheduledSessions của chính `makeupTask.id` nếu chính là buổi bị lỡ
    final otherConfirmed = confirmedScheduledSessions
        .where((s) => s.id != missedOrPartialSession.id)
        .toList();

    return schedulingEngine.generateProposal(
      tasks: [makeupTask],
      studySessions: otherStudySessions,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      confirmedScheduledSessions: otherConfirmed,
      config: effectiveConfig,
      now: now,
    );
  }
}
