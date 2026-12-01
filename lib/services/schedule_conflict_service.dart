import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/personal_time_block.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import 'class_schedule_resolver.dart';

/// Loại đối tượng gây ra xung đột lịch
enum ConflictType {
  /// Xung đột với Thời khóa biểu chính thức (ClassSchedule hoặc ClassScheduleOccurrence)
  classSchedule('Thời khóa biểu'),

  /// Xung đột với một Công việc học tập khác đã được lên lịch cụ thể
  studyTask('Công việc học tập'),

  /// Xung đột với một Buổi học dự kiến đã được xác nhận (`scheduled_sessions`)
  scheduledSession('Buổi học dự kiến'),

  /// Xung đột với Khoảng thời gian bận cá nhân (`personal_time_blocks`)
  personalTimeBlock('Thời gian bận cá nhân');

  final String label;
  const ConflictType(this.label);
}

/// Kết quả kiểm tra xung đột lịch học
class ConflictCheckResult {
  final bool hasConflict;
  final ConflictType? conflictType;
  final String? conflictingTitle;
  final String? conflictingTimeRange;
  final String? errorMessage;

  const ConflictCheckResult({
    required this.hasConflict,
    this.conflictType,
    this.conflictingTitle,
    this.conflictingTimeRange,
    this.errorMessage,
  });

  const ConflictCheckResult.noConflict()
    : hasConflict = false,
      conflictType = null,
      conflictingTitle = null,
      conflictingTimeRange = null,
      errorMessage = null;

  factory ConflictCheckResult.conflict({
    required ConflictType type,
    required String conflictingTitle,
    required String conflictingTimeRange,
    required String message,
  }) {
    return ConflictCheckResult(
      hasConflict: true,
      conflictType: type,
      conflictingTitle: conflictingTitle,
      conflictingTimeRange: conflictingTimeRange,
      errorMessage: message,
    );
  }
}

/// Dịch vụ quản lý thứ tự ưu tiên và phát hiện xung đột lịch (Phase 7A).
/// Thứ tự ưu tiên:
/// 1. Thời khóa biểu chính thức (ClassSchedule / ClassScheduleOccurrence)
/// 2. Sự kiện cá nhân cố định
/// 3. Công việc học tập có khung giờ cụ thể (StudyTask có scheduledDate, startTime, endTime)
/// 4. Hạn chót công việc (Deadline cả ngày không chiếm giờ cố định - Không chặn lịch)
class ScheduleConflictService {
  final ClassScheduleResolver scheduleResolver;

  const ScheduleConflictService({
    this.scheduleResolver = const ClassScheduleResolver(),
  });

  /// Đổi chuỗi "HH:mm" thành số phút tính từ 00:00 (hoặc null nếu không hợp lệ)
  static int? parseTimeToMinutes(String? time) {
    if (time == null) return null;
    final match = RegExp(r'^(\d{1,2}):(\d{2})$').firstMatch(time.trim());
    if (match == null) return null;
    final h = int.tryParse(match.group(1)!);
    final m = int.tryParse(match.group(2)!);
    if (h == null || h < 0 || h > 23) return null;
    if (m == null || m < 0 || m > 59) return null;
    return h * 60 + m;
  }

  /// Định dạng DateTime thành "YYYY-MM-DD"
  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Kiểm tra xem 2 khoảng thời gian [startA, endA] và [startB, endB] có giao nhau không.
  /// Quy tắc: `startA < endB && endA > startB`.
  /// Tiếp xúc đầu mút (e.g. 08:00–09:00 và 09:00–10:00) KHÔNG coi là trùng lặp.
  static bool isOverlapping(int startA, int endA, int startB, int endB) {
    return startA < endB && endA > startB;
  }

  /// Kiểm tra xung đột khi một công việc học tập được lên lịch vào [taskDate] từ [startTime] đến [endTime].
  ///
  /// - Nếu khung giờ không hợp lệ (start >= end hoặc format sai): trả về xung đột kèm lỗi định dạng.
  /// - Ưu tiên 1: Kiểm tra với các buổi học thời khóa biểu (đã giải quyết ghi đè/hủy bằng ClassScheduleResolver).
  /// - Ưu tiên 2: Kiểm tra với các công việc học tập khác đã lên lịch trong ngày (bỏ qua task có id == [ignoreTaskId]).
  /// - Các task chỉ có deadline (không có giờ cụ thể) KHÔNG gây xung đột.
  ConflictCheckResult checkTaskConflict({
    required DateTime taskDate,
    required String startTime,
    required String endTime,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    List<StudyTask>? existingTasks,
    String? ignoreTaskId,
  }) {
    final taskStartMin = parseTimeToMinutes(startTime);
    final taskEndMin = parseTimeToMinutes(endTime);

    if (taskStartMin == null || taskEndMin == null) {
      return ConflictCheckResult.conflict(
        type: ConflictType.studyTask,
        conflictingTitle: 'Định dạng giờ không hợp lệ',
        conflictingTimeRange: '$startTime - $endTime',
        message: 'Định dạng thời gian không đúng chuẩn HH:mm.',
      );
    }

    if (taskStartMin >= taskEndMin) {
      return ConflictCheckResult.conflict(
        type: ConflictType.studyTask,
        conflictingTitle: 'Khung giờ không hợp lệ',
        conflictingTimeRange: '$startTime - $endTime',
        message: 'Giờ bắt đầu ($startTime) phải trước giờ kết thúc ($endTime).',
      );
    }

    // 1. Kiểm tra với Thời khóa biểu (ClassSchedule & ClassScheduleOccurrence)
    final resolvedClasses = scheduleResolver.resolveForDate(
      date: taskDate,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      includeCancelled: true,
    );

    for (final cls in resolvedClasses) {
      if (cls.isCancelled) continue; // Buổi học đã báo nghỉ thì không gây trùng

      final clsStartMin = parseTimeToMinutes(cls.startTime);
      final clsEndMin = parseTimeToMinutes(cls.endTime);
      if (clsStartMin == null || clsEndMin == null) continue;

      if (isOverlapping(taskStartMin, taskEndMin, clsStartMin, clsEndMin)) {
        return ConflictCheckResult.conflict(
          type: ConflictType.classSchedule,
          conflictingTitle: cls.subjectName,
          conflictingTimeRange: '${cls.startTime} - ${cls.endTime}',
          message:
              'Trùng khung giờ với lịch học môn "${cls.subjectName}" (${cls.startTime} - ${cls.endTime}). Vui lòng chọn thời gian khác.',
        );
      }
    }

    // 2. Kiểm tra với các Công việc học tập khác đã có khung giờ cụ thể
    if (existingTasks != null && existingTasks.isNotEmpty) {
      final dateStr = formatDateKey(taskDate);

      for (final otherTask in existingTasks) {
        if (ignoreTaskId != null && otherTask.id == ignoreTaskId) continue;
        if (otherTask.isCompleted) {
          continue; // Công việc đã xong không chặn lịch mới
        }
        if (otherTask.scheduledDate != dateStr) continue;
        if (!otherTask.hasScheduledTime) {
          continue; // Task chỉ có deadline không chặn
        }

        final otherStartMin = parseTimeToMinutes(otherTask.startTime);
        final otherEndMin = parseTimeToMinutes(otherTask.endTime);
        if (otherStartMin == null || otherEndMin == null) continue;

        if (isOverlapping(
          taskStartMin,
          taskEndMin,
          otherStartMin,
          otherEndMin,
        )) {
          return ConflictCheckResult.conflict(
            type: ConflictType.studyTask,
            conflictingTitle: otherTask.title,
            conflictingTimeRange:
                '${otherTask.startTime} - ${otherTask.endTime}',
            message:
                'Trùng khung giờ với công việc "${otherTask.title}" (${otherTask.startTime} - ${otherTask.endTime}). Vui lòng chọn thời gian khác.',
          );
        }
      }
    }

    return const ConflictCheckResult.noConflict();
  }

  /// Kiểm tra xung đột cho một `ScheduledStudySession` dự kiến trước khi lưu / xác nhận.
  ///
  /// Kiểm tra lần lượt:
  /// 1. Định dạng ngày `YYYY-MM-DD` và khung giờ `HH:mm` (`startTime < endTime`).
  /// 2. Thời khóa biểu (lịch cố định, lịch riêng, điều chỉnh, lịch thi qua `ClassScheduleResolver`).
  /// 3. Các `StudyTask` cũ đang có `hasScheduledTime` và chưa hoàn thành.
  /// 4. Các `ScheduledStudySession` đã được xác nhận (`planned` / `in_progress`).
  /// 5. Các phiên `StudySession` đang diễn ra (`isActiveOrPending`) nếu có khung giờ dự kiến.
  ConflictCheckResult checkScheduledSessionConflict({
    required ScheduledStudySession candidate,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    List<StudyTask> existingTasks = const [],
    List<ScheduledStudySession> confirmedSessions = const [],
    List<StudySession> activeStudySessions = const [],
    List<PersonalTimeBlock> personalTimeBlocks = const [],
    String? ignoreScheduledSessionId,
  }) {
    if (!ScheduledStudySession.isValidDateKey(candidate.scheduledDate)) {
      return ConflictCheckResult.conflict(
        type: ConflictType.scheduledSession,
        conflictingTitle: 'Ngày học không hợp lệ',
        conflictingTimeRange: candidate.scheduledDate,
        message: 'Ngày học "${candidate.scheduledDate}" không đúng định dạng YYYY-MM-DD.',
      );
    }

    final candDate = DateTime.parse(candidate.scheduledDate);
    final baseConflict = checkTaskConflict(
      taskDate: candDate,
      startTime: candidate.startTime,
      endTime: candidate.endTime,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      existingTasks: existingTasks,
    );
    if (baseConflict.hasConflict) {
      return baseConflict;
    }

    final candStart = parseTimeToMinutes(candidate.startTime)!;
    final candEnd = parseTimeToMinutes(candidate.endTime)!;

    for (final existing in confirmedSessions) {
      if (ignoreScheduledSessionId != null &&
          existing.id == ignoreScheduledSessionId) {
        continue;
      }
      if (!existing.status.isActive) continue;
      if (existing.scheduledDate != candidate.scheduledDate) continue;

      final exStart = parseTimeToMinutes(existing.startTime);
      final exEnd = parseTimeToMinutes(existing.endTime);
      if (exStart == null || exEnd == null) continue;

      if (isOverlapping(candStart, candEnd, exStart, exEnd)) {
        return ConflictCheckResult.conflict(
          type: ConflictType.scheduledSession,
          conflictingTitle: 'Buổi học dự kiến (${existing.startTime} - ${existing.endTime})',
          conflictingTimeRange: '${existing.startTime} - ${existing.endTime}',
          message:
              'Trùng khung giờ với buổi học dự kiến đã xác nhận (${existing.startTime} - ${existing.endTime}).',
        );
      }
    }

    for (final active in activeStudySessions) {
      if (!active.status.isActiveOrPending) continue;
      if (active.studyDate != candidate.scheduledDate) continue;
      final localStart = active.startedAt.toLocal();
      final actStart = localStart.hour * 60 + localStart.minute;
      final spanMinutes = active.plannedStudyMinutes > 0
          ? active.plannedStudyMinutes
          : 30;
      final actEnd = (actStart + spanMinutes).clamp(actStart + 1, 1440);

      if (isOverlapping(candStart, candEnd, actStart, actEnd)) {
        return ConflictCheckResult.conflict(
          type: ConflictType.scheduledSession,
          conflictingTitle: active.subjectNameSnapshot,
          conflictingTimeRange: candidate.scheduledDate,
          message:
              'Trùng với phiên học đang diễn ra môn "${active.subjectNameSnapshot}".',
        );
      }
    }

    for (final block in personalTimeBlocks) {
      if (block.date != candidate.scheduledDate) continue;
      final bStart = parseTimeToMinutes(block.startTime);
      final bEnd = parseTimeToMinutes(block.endTime);
      if (bStart == null || bEnd == null) continue;
      if (isOverlapping(candStart, candEnd, bStart, bEnd)) {
        return ConflictCheckResult.conflict(
          type: ConflictType.personalTimeBlock,
          conflictingTitle: block.title,
          conflictingTimeRange: '${block.startTime} - ${block.endTime}',
          message:
              'Trùng khoảng thời gian bận "${block.title}" (${block.startTime} - ${block.endTime}).',
        );
      }
    }

    return const ConflictCheckResult.noConflict();
  }

  /// Kiểm tra lại toàn bộ danh sách buổi học đề xuất ngay trước khi người dùng xác nhận lưu (G9.0.2).
  /// Nếu bất kỳ buổi học nào bị xung đột do lịch nền thay đổi hoặc trùng nhau nội bộ, trả về chi tiết xung đột.
  Map<String, ConflictCheckResult> validateProposalConflicts({
    required SmartTimetableProposal proposal,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    List<StudyTask> existingTasks = const [],
    List<ScheduledStudySession> confirmedSessions = const [],
    List<StudySession> activeStudySessions = const [],
    List<PersonalTimeBlock> personalTimeBlocks = const [],
  }) {
    final conflicts = <String, ConflictCheckResult>{};
    final accumulated = List<ScheduledStudySession>.from(confirmedSessions);

    for (final item in proposal.proposedSessions) {
      final result = checkScheduledSessionConflict(
        candidate: item.session,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        existingTasks: existingTasks,
        confirmedSessions: accumulated,
        activeStudySessions: activeStudySessions,
        personalTimeBlocks: personalTimeBlocks,
      );
      if (result.hasConflict) {
        conflicts[item.session.id] = result;
      } else {
        accumulated.add(item.session);
      }
    }

    return conflicts;
  }
}
