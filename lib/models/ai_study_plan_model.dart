import 'package:flutter/foundation.dart';

/// Đại diện cho một khung giờ trống khả dụng được ứng dụng tính toán sẵn (Phase 7C)
@immutable
class CandidateTimeSlot {
  final String slotId;
  final String date; // YYYY-MM-DD
  final String startTime; // HH:mm
  final String endTime; // HH:mm
  final int durationMinutes;

  const CandidateTimeSlot({
    required this.slotId,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.durationMinutes,
  });

  Map<String, dynamic> toMap() => {
    'slotId': slotId,
    'date': date,
    'startTime': startTime,
    'endTime': endTime,
    'durationMinutes': durationMinutes,
  };

  factory CandidateTimeSlot.fromMap(Map<String, dynamic> map) {
    return CandidateTimeSlot(
      slotId: map['slotId']?.toString() ?? '',
      date: map['date']?.toString() ?? '',
      startTime: map['startTime']?.toString() ?? '',
      endTime: map['endTime']?.toString() ?? '',
      durationMinutes: (map['durationMinutes'] as num?)?.toInt() ?? 90,
    );
  }

  @override
  String toString() => '$date $startTime-$endTime ($durationMinutes phút)';
}

/// Thông tin môn học và lịch thi người dùng chọn để lập kế hoạch ôn tập (Phase 7C)
@immutable
class ExamSubjectInput {
  final String subjectId;
  final String subjectName;
  final String examDate; // YYYY-MM-DD
  final String? examTime; // HH:mm
  final int requestedSessions;
  final String? notes;

  const ExamSubjectInput({
    required this.subjectId,
    required this.subjectName,
    required this.examDate,
    this.examTime,
    required this.requestedSessions,
    this.notes,
  });

  Map<String, dynamic> toMap() => {
    'subjectId': subjectId,
    'subjectName': subjectName,
    'examDate': examDate,
    if (examTime != null && examTime!.isNotEmpty) 'examTime': examTime,
    'requestedSessions': requestedSessions,
    if (notes != null && notes!.isNotEmpty) 'notes': notes,
  };

  factory ExamSubjectInput.fromMap(Map<String, dynamic> map) {
    return ExamSubjectInput(
      subjectId: map['subjectId']?.toString() ?? '',
      subjectName: map['subjectName']?.toString() ?? '',
      examDate: map['examDate']?.toString() ?? '',
      examTime: map['examTime']?.toString(),
      requestedSessions: (map['requestedSessions'] as num?)?.toInt() ?? 3,
      notes: map['notes']?.toString(),
    );
  }
}

/// Đại diện cho một buổi ôn tập được AI đề xuất (Phase 7C)
class ProposedStudySession {
  final String id;
  String slotId;
  String subjectId;
  String subjectName;
  int sessionNumber;
  String title;
  String content;
  String date; // YYYY-MM-DD
  String startTime; // HH:mm
  String endTime; // HH:mm
  int estimatedMinutes;
  String notes;
  bool hasConflict;
  String? conflictMessage;

  ProposedStudySession({
    required this.id,
    required this.slotId,
    required this.subjectId,
    required this.subjectName,
    required this.sessionNumber,
    required this.title,
    required this.content,
    required this.date,
    required this.startTime,
    required this.endTime,
    required this.estimatedMinutes,
    this.notes = '',
    this.hasConflict = false,
    this.conflictMessage,
  });

  ProposedStudySession copyWith({
    String? id,
    String? slotId,
    String? subjectId,
    String? subjectName,
    int? sessionNumber,
    String? title,
    String? content,
    String? date,
    String? startTime,
    String? endTime,
    int? estimatedMinutes,
    String? notes,
    bool? hasConflict,
    String? conflictMessage,
  }) {
    return ProposedStudySession(
      id: id ?? this.id,
      slotId: slotId ?? this.slotId,
      subjectId: subjectId ?? this.subjectId,
      subjectName: subjectName ?? this.subjectName,
      sessionNumber: sessionNumber ?? this.sessionNumber,
      title: title ?? this.title,
      content: content ?? this.content,
      date: date ?? this.date,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      estimatedMinutes: estimatedMinutes ?? this.estimatedMinutes,
      notes: notes ?? this.notes,
      hasConflict: hasConflict ?? this.hasConflict,
      conflictMessage: conflictMessage ?? this.conflictMessage,
    );
  }

  Map<String, dynamic> toMap() => {
    'id': id,
    'slotId': slotId,
    'subjectId': subjectId,
    'subjectName': subjectName,
    'sessionNumber': sessionNumber,
    'title': title,
    'content': content,
    'date': date,
    'startTime': startTime,
    'endTime': endTime,
    'estimatedMinutes': estimatedMinutes,
    'notes': notes,
    'hasConflict': hasConflict,
    'conflictMessage': conflictMessage,
  };

  factory ProposedStudySession.fromMap(Map<String, dynamic> map) {
    return ProposedStudySession(
      id:
          map['id']?.toString() ??
          'session_${DateTime.now().microsecondsSinceEpoch}',
      slotId: map['slotId']?.toString() ?? '',
      subjectId: map['subjectId']?.toString() ?? '',
      subjectName: map['subjectName']?.toString() ?? '',
      sessionNumber: (map['sessionNumber'] as num?)?.toInt() ?? 1,
      title: map['title']?.toString() ?? '',
      content: map['content']?.toString() ?? '',
      date: map['date']?.toString() ?? '',
      startTime: map['startTime']?.toString() ?? '',
      endTime: map['endTime']?.toString() ?? '',
      estimatedMinutes: (map['estimatedMinutes'] as num?)?.toInt() ?? 90,
      notes: map['notes']?.toString() ?? '',
      hasConflict: map['hasConflict'] == true,
      conflictMessage: map['conflictMessage']?.toString(),
    );
  }
}

/// Đại diện cho môn học không thể xếp đủ số buổi do thiếu khung giờ trống (Phase 7C)
@immutable
class UnfulfilledSessionRequest {
  final String subjectName;
  final int requestedSessions;
  final int scheduledSessions;
  final String reason;

  const UnfulfilledSessionRequest({
    required this.subjectName,
    required this.requestedSessions,
    required this.scheduledSessions,
    required this.reason,
  });

  factory UnfulfilledSessionRequest.fromMap(Map<String, dynamic> map) {
    return UnfulfilledSessionRequest(
      subjectName: map['subjectName']?.toString() ?? '',
      requestedSessions: (map['requestedSessions'] as num?)?.toInt() ?? 0,
      scheduledSessions: (map['scheduledSessions'] as num?)?.toInt() ?? 0,
      reason: map['reason']?.toString() ?? '',
    );
  }
}

/// Kết quả phản hồi từ AI tạo kế hoạch ôn thi (Phase 7C)
@immutable
class AiStudyPlanResult {
  final bool success;
  final String planName;
  final String overview;
  final List<ProposedStudySession> sessions;
  final List<UnfulfilledSessionRequest> unfulfilledRequests;
  final List<String> warnings;
  final String? message;
  final String? errorCode;
  final int? remainingDaily;
  final int? totalDailyLimit;
  final String? resetAt;
  final int? retryAfterSeconds;
  final Map<String, dynamic>? tokenUsage;

  const AiStudyPlanResult({
    required this.success,
    this.planName = 'Kế hoạch ôn thi',
    this.overview = '',
    this.sessions = const [],
    this.unfulfilledRequests = const [],
    this.warnings = const [],
    this.message,
    this.errorCode,
    this.remainingDaily,
    this.totalDailyLimit,
    this.resetAt,
    this.retryAfterSeconds,
    this.tokenUsage,
  });

  factory AiStudyPlanResult.success({
    required String planName,
    required String overview,
    required List<ProposedStudySession> sessions,
    List<UnfulfilledSessionRequest> unfulfilledRequests = const [],
    List<String> warnings = const [],
    String? message,
    int? remainingDaily,
    int? totalDailyLimit,
    String? resetAt,
    Map<String, dynamic>? tokenUsage,
  }) {
    return AiStudyPlanResult(
      success: true,
      planName: planName,
      overview: overview,
      sessions: sessions,
      unfulfilledRequests: unfulfilledRequests,
      warnings: warnings,
      message: message ?? 'Đã tạo thành công ${sessions.length} buổi ôn tập.',
      remainingDaily: remainingDaily,
      totalDailyLimit: totalDailyLimit,
      resetAt: resetAt,
      tokenUsage: tokenUsage,
    );
  }

  factory AiStudyPlanResult.error(
    String message, {
    String? errorCode,
    int? remainingDaily,
    int? totalDailyLimit,
    String? resetAt,
    int? retryAfterSeconds,
  }) {
    return AiStudyPlanResult(
      success: false,
      message: message,
      errorCode: errorCode,
      remainingDaily: remainingDaily,
      totalDailyLimit: totalDailyLimit,
      resetAt: resetAt,
      retryAfterSeconds: retryAfterSeconds,
    );
  }

  factory AiStudyPlanResult.fromJson(Map<String, dynamic> json) {
    final success = json['success'] == true;
    final planName = json['planName']?.toString() ?? 'Kế hoạch ôn thi';
    final overview = json['overview']?.toString() ?? '';
    final message = json['message']?.toString();
    final errorCode = json['errorCode']?.toString();
    final remaining = (json['remainingDaily'] as num?)?.toInt();
    final totalLimit = (json['totalDailyLimit'] as num?)?.toInt();
    final resetAt = json['resetAt']?.toString();
    final retryAfter = (json['retryAfterSeconds'] as num?)?.toInt();
    final tokenUsage = json['tokenUsage'] as Map<String, dynamic>?;

    final rawSessions = json['sessions'] as List<dynamic>? ?? [];
    final sessions = rawSessions
        .map((e) => ProposedStudySession.fromMap(e as Map<String, dynamic>))
        .toList();

    final rawUnfulfilled = json['unfulfilledRequests'] as List<dynamic>? ?? [];
    final unfulfilled = rawUnfulfilled
        .map(
          (e) => UnfulfilledSessionRequest.fromMap(e as Map<String, dynamic>),
        )
        .toList();

    final warnings =
        (json['warnings'] as List<dynamic>?)
            ?.map((e) => e.toString())
            .toList() ??
        const [];

    return AiStudyPlanResult(
      success: success,
      planName: planName,
      overview: overview,
      sessions: sessions,
      unfulfilledRequests: unfulfilled,
      warnings: warnings,
      message: message,
      errorCode: errorCode,
      remainingDaily: remaining,
      totalDailyLimit: totalLimit,
      resetAt: resetAt,
      retryAfterSeconds: retryAfter,
      tokenUsage: tokenUsage,
    );
  }
}
