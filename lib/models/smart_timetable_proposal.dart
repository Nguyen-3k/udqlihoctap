import 'scheduled_study_session.dart';
import 'study_task.dart';

/// Khung giờ học khả dụng trong ngày (tính theo phút từ 00:00, hoặc chuỗi `HH:mm`).
class StudyTimeWindow {
  final int startMinutes;
  final int endMinutes;

  const StudyTimeWindow({
    required this.startMinutes,
    required this.endMinutes,
  }) : assert(startMinutes >= 0 && startMinutes < 1440),
       assert(endMinutes > startMinutes && endMinutes <= 1440);

  factory StudyTimeWindow.fromTimes(String startTime, String endTime) {
    final s = ScheduledStudySession.parseTimeToMinutes(startTime);
    final e = ScheduledStudySession.parseTimeToMinutes(endTime);
    if (s == null || e == null || e <= s) {
      throw ArgumentError(
        'Khung giờ học không hợp lệ: "$startTime" - "$endTime".',
      );
    }
    return StudyTimeWindow(startMinutes: s, endMinutes: e);
  }
}

/// Cấu hình thuật toán Smart Timetable (có thể tùy chỉnh, không hardcode cứng sở thích cá nhân).
class SmartSchedulingConfig {
  /// Số ngày tối đa tính từ ngày hiện tại để tìm khung giờ trống.
  final int horizonDays;

  /// Thời lượng tối thiểu của một buổi học dự kiến (phút).
  final int minSessionMinutes;

  /// Thời lượng ưu tiên cho mỗi buổi học (phút).
  final int preferredSessionMinutes;

  /// Thời lượng tối đa của một buổi học liên tục (phút).
  final int maxSessionMinutes;

  /// Khoảng nghỉ tối thiểu giữa 2 buổi học được đề xuất liên tiếp (phút).
  final int breakGapMinutes;

  /// Giới hạn tổng số phút học mỗi ngày (mặc định 240 phút = 4 giờ, có thể lấy từ UserProfile).
  final int maxDailyStudyMinutes;

  /// Khoảng đệm tối thiểu tính từ thời điểm hiện tại cho ngày hôm nay (phút).
  final int leadTimeMinutes;

  /// Danh sách khung giờ học mặc định có thể chỉnh sửa bởi người dùng/caller.
  final List<StudyTimeWindow> studyWindows;

  /// Các thứ trong tuần cho phép học (`1` = Thứ 2 .. `7` = Chủ Nhật).
  final Set<int> allowedWeekdays;

  /// Số buổi học tối đa/mục tiêu mà người dùng yêu cầu (tùy chọn).
  final int? requestedSessionCount;

  /// Số ngày dịch chuyển bắt đầu lập lịch tính từ hôm nay (mặc định `0`).
  final int startOffsetDays;

  const SmartSchedulingConfig({
    this.horizonDays = 14,
    this.minSessionMinutes = 30,
    this.preferredSessionMinutes = 60,
    this.maxSessionMinutes = 90,
    this.breakGapMinutes = 15,
    this.maxDailyStudyMinutes = 240,
    this.leadTimeMinutes = 5,
    this.studyWindows = defaultStudyWindows,
    this.allowedWeekdays = const {1, 2, 3, 4, 5, 6, 7},
    this.requestedSessionCount,
    this.startOffsetDays = 0,
  });

  static const List<StudyTimeWindow> defaultStudyWindows = [
    StudyTimeWindow(startMinutes: 6 * 60, endMinutes: 11 * 60 + 30),
    StudyTimeWindow(startMinutes: 13 * 60, endMinutes: 17 * 60 + 30),
    StudyTimeWindow(startMinutes: 18 * 60 + 30, endMinutes: 22 * 60 + 30),
  ];

  void validate() {
    if (horizonDays <= 0) {
      throw ArgumentError('horizonDays phải > 0.');
    }
    if (minSessionMinutes <= 0) {
      throw ArgumentError('minSessionMinutes phải > 0.');
    }
    if (maxSessionMinutes < minSessionMinutes) {
      throw ArgumentError('maxSessionMinutes phải >= minSessionMinutes.');
    }
    if (preferredSessionMinutes < minSessionMinutes ||
        preferredSessionMinutes > maxSessionMinutes) {
      throw ArgumentError(
        'preferredSessionMinutes phải nằm trong [minSessionMinutes, maxSessionMinutes].',
      );
    }
    if (breakGapMinutes < 0) {
      throw ArgumentError('breakGapMinutes phải >= 0.');
    }
    if (maxDailyStudyMinutes <= 0) {
      throw ArgumentError('maxDailyStudyMinutes phải > 0.');
    }
    if (requestedSessionCount != null && requestedSessionCount! <= 0) {
      throw ArgumentError('requestedSessionCount phải > 0.');
    }
    if (startOffsetDays < 0) {
      throw ArgumentError('startOffsetDays phải >= 0.');
    }
  }
}

/// Kết quả tính toán thời lượng còn lại và điểm ưu tiên của một `StudyTask`.
class TaskSchedulingAssessment {
  final StudyTask task;
  final int verifiedStudyMinutes;
  final int alreadyScheduledMinutes;
  final int remainingMinutes;
  final double priorityScore;
  final String scoreExplanation;

  const TaskSchedulingAssessment({
    required this.task,
    required this.verifiedStudyMinutes,
    required this.alreadyScheduledMinutes,
    required this.remainingMinutes,
    required this.priorityScore,
    required this.scoreExplanation,
  });
}

/// Một buổi học được Smart Timetable đề xuất (chưa lưu vào CSDL).
class ProposedStudySession {
  final ScheduledStudySession session;
  final StudyTask task;
  final double priorityScore;
  final String reason;

  const ProposedStudySession({
    required this.session,
    required this.task,
    required this.priorityScore,
    required this.reason,
  });

  String get scheduledDate => session.scheduledDate;
  String get startTime => session.startTime;
  String get endTime => session.endTime;
  int get durationMinutes => session.durationMinutes;

  Map<String, dynamic> toJson() => {
        'session': session.toMap(),
        'task': task.toMap(),
        'priorityScore': priorityScore,
        'reason': reason,
      };

  factory ProposedStudySession.fromJson(Map<String, dynamic> json) {
    return ProposedStudySession(
      session: ScheduledStudySession.fromMap(
        Map<String, dynamic>.from(json['session'] as Map),
      ),
      task: StudyTask.fromMap(
        Map<String, dynamic>.from(json['task'] as Map),
      ),
      priorityScore: (json['priorityScore'] as num?)?.toDouble() ?? 0.0,
      reason: json['reason']?.toString() ?? '',
    );
  }
}

/// Công việc hoặc phần thời lượng chưa thể xếp lịch kèm lý do rõ ràng.
class UnscheduledTaskItem {
  final StudyTask task;
  final int unallocatedMinutes;
  final String reason;

  const UnscheduledTaskItem({
    required this.task,
    required this.unallocatedMinutes,
    required this.reason,
  });

  Map<String, dynamic> toJson() => {
        'task': task.toMap(),
        'unallocatedMinutes': unallocatedMinutes,
        'reason': reason,
      };

  factory UnscheduledTaskItem.fromJson(Map<String, dynamic> json) {
    return UnscheduledTaskItem(
      task: StudyTask.fromMap(
        Map<String, dynamic>.from(json['task'] as Map),
      ),
      unallocatedMinutes: (json['unallocatedMinutes'] as num?)?.toInt() ?? 0,
      reason: json['reason']?.toString() ?? '',
    );
  }
}

/// Toàn bộ kế hoạch đề xuất độc lập do `SmartSchedulingEngine` tạo ra.
class SmartTimetableProposal {
  final String proposalId;
  final DateTime generatedAt;
  final List<ProposedStudySession> proposedSessions;
  final List<UnscheduledTaskItem> unscheduledTasks;
  final List<String> warnings;

  const SmartTimetableProposal({
    this.proposalId = '',
    required this.generatedAt,
    required this.proposedSessions,
    required this.unscheduledTasks,
    required this.warnings,
  });

  String get effectiveProposalId => proposalId.isNotEmpty
      ? proposalId
      : 'prop_${generatedAt.toUtc().microsecondsSinceEpoch}';

  int get totalAllocatedMinutes =>
      proposedSessions.fold(0, (sum, item) => sum + item.durationMinutes);

  int get totalUnallocatedMinutes =>
      unscheduledTasks.fold(0, (sum, item) => sum + item.unallocatedMinutes);

  bool get hasProposals => proposedSessions.isNotEmpty;
  bool get hasUnscheduled => unscheduledTasks.isNotEmpty;

  Map<String, dynamic> toJson() => {
        'proposalId': effectiveProposalId,
        'generatedAt': generatedAt.toUtc().toIso8601String(),
        'proposedSessions': proposedSessions.map((e) => e.toJson()).toList(),
        'unscheduledTasks': unscheduledTasks.map((e) => e.toJson()).toList(),
        'warnings': warnings,
      };

  factory SmartTimetableProposal.fromJson(Map<String, dynamic> json) {
    final sessionsRaw = json['proposedSessions'] as List? ?? const [];
    final unscheduledRaw = json['unscheduledTasks'] as List? ?? const [];
    final warningsRaw = json['warnings'] as List? ?? const [];
    return SmartTimetableProposal(
      proposalId: json['proposalId']?.toString() ?? '',
      generatedAt: DateTime.tryParse(json['generatedAt']?.toString() ?? '') ??
          DateTime.now(),
      proposedSessions: sessionsRaw
          .whereType<Map>()
          .map(
            (e) => ProposedStudySession.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
      unscheduledTasks: unscheduledRaw
          .whereType<Map>()
          .map(
            (e) => UnscheduledTaskItem.fromJson(
              Map<String, dynamic>.from(e),
            ),
          )
          .toList(),
      warnings: warningsRaw.map((e) => e.toString()).toList(),
    );
  }
}
