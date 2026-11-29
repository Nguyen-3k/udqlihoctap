import 'package:flutter/foundation.dart';

/// Mô hình một buổi thi được trích xuất từ ảnh lịch thi bằng Gemini Vision (Phase 7B.1)
@immutable
class AiExamScheduleItem {
  final String subjectName;
  final String examDate; // YYYY-MM-DD
  final String startTime; // HH:mm
  final String? endTime; // HH:mm (optional)
  final String? location; // Phòng thi / Địa điểm (optional)
  final String? format; // Hình thức thi: Tự luận, Trắc nghiệm... (optional)
  final String? notes; // Ghi chú thêm
  final bool needsReview;
  final List<String> reviewReasons;
  final bool isSelected;

  const AiExamScheduleItem({
    required this.subjectName,
    required this.examDate,
    required this.startTime,
    this.endTime,
    this.location,
    this.format,
    this.notes,
    this.needsReview = false,
    this.reviewReasons = const [],
    this.isSelected = true,
  });

  /// Kiểm tra dữ liệu bắt buộc cơ bản (Tên môn, Ngày thi, Giờ bắt đầu)
  bool get isValid =>
      subjectName.trim().isNotEmpty &&
      examDate.trim().isNotEmpty &&
      startTime.trim().isNotEmpty;

  /// Hiển thị khung giờ
  String get timeRangeDisplay {
    if (startTime.isEmpty) return 'Chưa có giờ';
    if (endTime != null && endTime!.isNotEmpty) {
      return '$startTime - $endTime';
    }
    return 'Từ $startTime';
  }

  AiExamScheduleItem copyWith({
    String? subjectName,
    String? examDate,
    String? startTime,
    String? endTime,
    String? location,
    String? format,
    String? notes,
    bool? needsReview,
    List<String>? reviewReasons,
    bool? isSelected,
  }) {
    return AiExamScheduleItem(
      subjectName: subjectName ?? this.subjectName,
      examDate: examDate ?? this.examDate,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      location: location ?? this.location,
      format: format ?? this.format,
      notes: notes ?? this.notes,
      needsReview: needsReview ?? this.needsReview,
      reviewReasons: reviewReasons ?? this.reviewReasons,
      isSelected: isSelected ?? this.isSelected,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'subjectName': subjectName,
      'examDate': examDate,
      'startTime': startTime,
      if (endTime != null) 'endTime': endTime,
      if (location != null) 'location': location,
      if (format != null) 'format': format,
      if (notes != null) 'notes': notes,
      'needsReview': needsReview,
      'reviewReasons': reviewReasons,
      'isSelected': isSelected,
    };
  }

  factory AiExamScheduleItem.fromJson(Map<String, dynamic> json) {
    final reasonsRaw = json['reviewReasons'];
    final reasons = reasonsRaw is List
        ? reasonsRaw.map((e) => e.toString().trim()).where((e) => e.isNotEmpty).toList()
        : <String>[];

    final date = (json['examDate'] ?? json['date'] ?? '').toString().trim();
    final start = (json['startTime'] ?? json['start'] ?? '').toString().trim();
    final name = (json['subjectName'] ?? json['subject'] ?? json['name'] ?? '').toString().trim();

    final needsRev = json['needsReview'] == true ||
        date.isEmpty ||
        start.isEmpty ||
        name.isEmpty;

    return AiExamScheduleItem(
      subjectName: name,
      examDate: date,
      startTime: start,
      endTime: json['endTime']?.toString().trim(),
      location: json['location']?.toString().trim() ?? json['room']?.toString().trim(),
      format: json['format']?.toString().trim(),
      notes: json['notes']?.toString().trim(),
      needsReview: needsRev,
      reviewReasons: reasons,
      isSelected: json['isSelected'] is bool ? json['isSelected'] as bool : true,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiExamScheduleItem &&
          runtimeType == other.runtimeType &&
          subjectName == other.subjectName &&
          examDate == other.examDate &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          location == other.location &&
          format == other.format &&
          notes == other.notes &&
          needsReview == other.needsReview &&
          isSelected == other.isSelected;

  @override
  int get hashCode => Object.hash(
        subjectName,
        examDate,
        startTime,
        endTime,
        location,
        format,
        notes,
        needsReview,
        isSelected,
      );
}

/// Kết quả phản hồi nhận diện lịch thi từ Edge Function & Gemini Vision
class AiExamResult {
  final bool success;
  final String? message;
  final String? title;
  final List<AiExamScheduleItem> exams;
  final String? errorCode;
  final int? remainingDaily;
  final int? totalDailyLimit;
  final String? resetAt;
  final int? retryAfterSeconds;
  final Map<String, dynamic>? tokenUsage;

  const AiExamResult({
    required this.success,
    this.message,
    this.title,
    this.exams = const [],
    this.errorCode,
    this.remainingDaily,
    this.totalDailyLimit,
    this.resetAt,
    this.retryAfterSeconds,
    this.tokenUsage,
  });

  factory AiExamResult.fromJson(Map<String, dynamic> json) {
    final rawExams = json['exams'];
    final examList = <AiExamScheduleItem>[];
    if (rawExams is List) {
      for (final item in rawExams) {
        if (item is Map<String, dynamic>) {
          examList.add(AiExamScheduleItem.fromJson(item));
        }
      }
    }

    final tokenData = json['tokenUsage'];
    Map<String, dynamic>? parsedTokens;
    if (tokenData is Map<String, dynamic>) {
      parsedTokens = tokenData;
    }

    return AiExamResult(
      success: json['success'] == true,
      message: json['message']?.toString() ?? json['error']?.toString(),
      title: json['title']?.toString(),
      exams: examList,
      errorCode: json['errorCode']?.toString(),
      remainingDaily: (json['remainingDaily'] ?? json['remaining_daily'] as num?)?.toInt(),
      totalDailyLimit: (json['totalDailyLimit'] ?? json['total_daily_limit'] as num?)?.toInt(),
      resetAt: (json['resetAt'] ?? json['reset_at'])?.toString(),
      retryAfterSeconds: (json['retryAfterSeconds'] ?? json['retry_after_seconds'] as num?)?.toInt(),
      tokenUsage: parsedTokens,
    );
  }

  factory AiExamResult.error(
    String message, {
    String? errorCode,
    int? remainingDaily,
    int? totalDailyLimit,
    String? resetAt,
    int? retryAfterSeconds,
  }) {
    return AiExamResult(
      success: false,
      message: message,
      errorCode: errorCode,
      remainingDaily: remainingDaily,
      totalDailyLimit: totalDailyLimit,
      resetAt: resetAt,
      retryAfterSeconds: retryAfterSeconds,
    );
  }
}
