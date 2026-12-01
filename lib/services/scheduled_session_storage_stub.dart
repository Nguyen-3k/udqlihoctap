import 'package:flutter/foundation.dart';
import '../models/scheduled_study_session.dart';
import 'scheduled_session_storage_codec.dart';

/// Lưu trữ danh sách `ScheduledStudySession` độc lập trên bộ nhớ giả lập localStorage
/// cho các nền tảng non-Web (Android/Desktop/Unit Test).
class WebScheduledSessionStorage {
  static const String storageKey =
      ScheduledSessionStorageCodec.scheduledSessionsStorageKey;

  static final Map<String, String> _simulatedLocalStorage = {};

  static List<ScheduledStudySession> loadSessions() {
    final raw = _simulatedLocalStorage[storageKey];
    return ScheduledSessionStorageCodec.parseSessionsJson(raw);
  }

  static void saveSessions(List<ScheduledStudySession> sessions) {
    _simulatedLocalStorage[storageKey] =
        ScheduledSessionStorageCodec.encodeSessionsJson(sessions);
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
    _simulatedLocalStorage.remove(storageKey);
  }

  @visibleForTesting
  static void setRawStorageValueForTesting(String key, String value) {
    _simulatedLocalStorage[key] = value;
  }

  @visibleForTesting
  static String? getRawStorageValueForTesting(String key) {
    return _simulatedLocalStorage[key];
  }

  @visibleForTesting
  static void resetAllSimulatedStorageForTesting() {
    _simulatedLocalStorage.clear();
  }
}
