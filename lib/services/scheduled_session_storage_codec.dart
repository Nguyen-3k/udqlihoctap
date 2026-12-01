import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/scheduled_study_session.dart';

/// Tiện ích dùng chung cho cả Web (`localStorage`) và Stub để tuần tự hóa / giải mã
/// danh sách `ScheduledStudySession` đồng nhất, an toàn với JSON hỏng và có thứ tự ổn định.
class ScheduledSessionStorageCodec {
  static const String scheduledSessionsStorageKey =
      'exampilot_web_scheduled_sessions_v1';

  /// Sắp xếp ổn định theo ngày tăng dần, giờ bắt đầu tăng dần, cùng khung giờ xếp theo `id ASC`.
  static List<ScheduledStudySession> sortDeterministic(
    List<ScheduledStudySession> sessions,
  ) {
    final sorted = List<ScheduledStudySession>.from(sessions);
    sorted.sort((a, b) {
      final dateCmp = a.scheduledDate.compareTo(b.scheduledDate);
      if (dateCmp != 0) return dateCmp;
      final startCmp = a.startTime.compareTo(b.startTime);
      if (startCmp != 0) return startCmp;
      return a.id.compareTo(b.id);
    });
    return sorted;
  }

  /// Giải mã an toàn chuỗi JSON từ localStorage; trả về danh sách rỗng nếu JSON hỏng.
  static List<ScheduledStudySession> parseSessionsJson(String? raw) {
    if (raw == null || raw.trim().isEmpty) return [];

    try {
      final dynamic decoded = jsonDecode(raw);
      if (decoded is! List) return [];

      final parsed = <ScheduledStudySession>[];
      for (final item in decoded) {
        if (item is Map) {
          try {
            parsed.add(
              ScheduledStudySession.fromMap(Map<String, dynamic>.from(item)),
            );
          } catch (e) {
            debugPrint(
              'Bỏ qua bản ghi ScheduledStudySession hỏng trong WebStorage: $e',
            );
          }
        }
      }
      return sortDeterministic(parsed);
    } catch (e) {
      debugPrint('Lỗi giải mã JSON WebScheduledSessionStorage: $e');
      return [];
    }
  }

  /// Mã hóa danh sách `ScheduledStudySession` sang JSON chuẩn UTC.
  static String encodeSessionsJson(List<ScheduledStudySession> sessions) {
    final sorted = sortDeterministic(sessions);
    return jsonEncode(sorted.map((s) => s.toMap()).toList());
  }
}
