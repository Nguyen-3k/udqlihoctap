import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import '../models/scheduled_study_session.dart';
import 'scheduled_session_storage_codec.dart';

/// Lưu trữ bền vững danh sách `ScheduledStudySession` trên Web (`window.localStorage`)
/// sử dụng namespace riêng, hoàn toàn độc lập với `WebSessionStorage` và `WebStreakStorage`.
class WebScheduledSessionStorage {
  static const String storageKey =
      ScheduledSessionStorageCodec.scheduledSessionsStorageKey;

  static List<ScheduledStudySession> loadSessions() {
    try {
      final raw = web.window.localStorage.getItem(storageKey);
      return ScheduledSessionStorageCodec.parseSessionsJson(raw);
    } catch (_) {
      return [];
    }
  }

  static void saveSessions(List<ScheduledStudySession> sessions) {
    try {
      web.window.localStorage.setItem(
        storageKey,
        ScheduledSessionStorageCodec.encodeSessionsJson(sessions),
      );
    } catch (e) {
      debugPrint('Lỗi ghi WebScheduledSessionStorage vào localStorage: $e');
    }
  }

  static ScheduledStudySession? loadSessionById(String id) {
    for (final s in loadSessions()) {
      if (s.id == id) return s;
    }
    return null;
  }

  static void createSession(ScheduledStudySession session) {
    final current = loadSessions();
    if (current.any((s) => s.id == session.id)) {
      throw StateError(
        'Buổi học dự kiến với id "${session.id}" đã tồn tại.',
      );
    }
    current.add(session);
    saveSessions(current);
  }

  static void createSessionsBatch(List<ScheduledStudySession> sessions) {
    if (sessions.isEmpty) return;
    final current = loadSessions();
    final existingIds = current.map((s) => s.id).toSet();
    for (final s in sessions) {
      if (existingIds.contains(s.id)) {
        throw StateError('Buổi học dự kiến với id "${s.id}" đã tồn tại.');
      }
      existingIds.add(s.id);
    }
    current.addAll(sessions);
    saveSessions(current);
  }

  static void updateSession(ScheduledStudySession session) {
    final current = loadSessions();
    final idx = current.indexWhere((s) => s.id == session.id);
    if (idx == -1) {
      throw StateError(
        'Không tìm thấy buổi học dự kiến với id "${session.id}" để cập nhật.',
      );
    }
    current[idx] = session;
    saveSessions(current);
  }

  static void deleteSession(String id) {
    final current = loadSessions();
    current.removeWhere((s) => s.id == id);
    saveSessions(current);
  }

  static void deleteByTaskId(String taskId) {
    final current = loadSessions();
    final before = current.length;
    current.removeWhere((s) => s.taskId == taskId);
    if (current.length != before) {
      saveSessions(current);
    }
  }

  static void deleteBySubjectId(String subjectId) {
    final current = loadSessions();
    final before = current.length;
    current.removeWhere((s) => s.subjectId == subjectId);
    if (current.length != before) {
      saveSessions(current);
    }
  }

  static void clearSessions() {
    try {
      web.window.localStorage.removeItem(storageKey);
    } catch (_) {}
  }

  @visibleForTesting
  static void setRawStorageValueForTesting(String key, String value) {
    try {
      web.window.localStorage.setItem(key, value);
    } catch (_) {}
  }

  @visibleForTesting
  static String? getRawStorageValueForTesting(String key) {
    try {
      return web.window.localStorage.getItem(key);
    } catch (_) {
      return null;
    }
  }

  @visibleForTesting
  static void resetAllSimulatedStorageForTesting() {
    clearSessions();
  }
}
