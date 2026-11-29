import 'package:flutter/foundation.dart';

/// Mô hình một môn học được trích xuất từ ảnh bằng Gemini Vision (Phase 7B.1)
@immutable
class AiSubjectItem {
  final String name;
  final bool isSelected;
  final bool isDuplicate;

  const AiSubjectItem({
    required this.name,
    this.isSelected = true,
    this.isDuplicate = false,
  });

  bool get isValid => name.trim().isNotEmpty;

  AiSubjectItem copyWith({
    String? name,
    bool? isSelected,
    bool? isDuplicate,
  }) {
    return AiSubjectItem(
      name: name ?? this.name,
      isSelected: isSelected ?? this.isSelected,
      isDuplicate: isDuplicate ?? this.isDuplicate,
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'name': name,
      'isSelected': isSelected,
      'isDuplicate': isDuplicate,
    };
  }

  factory AiSubjectItem.fromJson(Map<String, dynamic> json) {
    final rawName = (json['name'] ?? json['subjectName'] ?? json['subject'] ?? '').toString().trim();
    return AiSubjectItem(
      name: rawName,
      isSelected: json['isSelected'] is bool ? json['isSelected'] as bool : true,
      isDuplicate: json['isDuplicate'] is bool ? json['isDuplicate'] as bool : false,
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AiSubjectItem &&
          runtimeType == other.runtimeType &&
          name == other.name &&
          isSelected == other.isSelected &&
          isDuplicate == other.isDuplicate;

  @override
  int get hashCode => Object.hash(name, isSelected, isDuplicate);
}

/// Kết quả phản hồi nhận diện danh sách môn học từ Edge Function & Gemini Vision
class AiSubjectResult {
  final bool success;
  final String? message;
  final String? title;
  final List<AiSubjectItem> subjects;
  final String? errorCode;
  final int? remainingDaily;
  final int? totalDailyLimit;
  final String? resetAt;
  final int? retryAfterSeconds;
  final Map<String, dynamic>? tokenUsage;

  const AiSubjectResult({
    required this.success,
    this.message,
    this.title,
    this.subjects = const [],
    this.errorCode,
    this.remainingDaily,
    this.totalDailyLimit,
    this.resetAt,
    this.retryAfterSeconds,
    this.tokenUsage,
  });

  factory AiSubjectResult.fromJson(Map<String, dynamic> json) {
    final rawSubjects = json['subjects'];
    final list = <AiSubjectItem>[];
    if (rawSubjects is List) {
      for (final item in rawSubjects) {
        if (item is Map<String, dynamic>) {
          list.add(AiSubjectItem.fromJson(item));
        } else if (item is String && item.trim().isNotEmpty) {
          list.add(AiSubjectItem(name: item.trim()));
        }
      }
    }

    final tokenData = json['tokenUsage'];
    Map<String, dynamic>? parsedTokens;
    if (tokenData is Map<String, dynamic>) {
      parsedTokens = tokenData;
    }

    return AiSubjectResult(
      success: json['success'] == true,
      message: json['message']?.toString() ?? json['error']?.toString(),
      title: json['title']?.toString(),
      subjects: list,
      errorCode: json['errorCode']?.toString(),
      remainingDaily: (json['remainingDaily'] ?? json['remaining_daily'] as num?)?.toInt(),
      totalDailyLimit: (json['totalDailyLimit'] ?? json['total_daily_limit'] as num?)?.toInt(),
      resetAt: (json['resetAt'] ?? json['reset_at'])?.toString(),
      retryAfterSeconds: (json['retryAfterSeconds'] ?? json['retry_after_seconds'] as num?)?.toInt(),
      tokenUsage: parsedTokens,
    );
  }

  factory AiSubjectResult.error(
    String message, {
    String? errorCode,
    int? remainingDaily,
    int? totalDailyLimit,
    String? resetAt,
    int? retryAfterSeconds,
  }) {
    return AiSubjectResult(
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
