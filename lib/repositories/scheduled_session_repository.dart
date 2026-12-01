import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/scheduled_study_session.dart';
import '../services/scheduled_session_storage.dart';
import '../services/scheduled_session_storage_codec.dart';

/// Repository quản lý lưu trữ dữ liệu Buổi học dự kiến (`scheduled_sessions` - G9.0.1).
/// - Trên Android / SQLite: Thao tác qua bảng `scheduled_sessions` với khóa ngoại `ON DELETE CASCADE`
///   tới `study_tasks(id)` và `subjects(id)`.
/// - Trên Web Preview: Thao tác qua `WebScheduledSessionStorage` (namespace riêng trong `localStorage`).
/// - Không tự động tạo đề xuất hay chạy thuật toán lập lịch; chỉ thực hiện CRUD & truy vấn thuần túy.
class ScheduledSessionRepository {
  final DatabaseHelper? _dbHelper;
  final bool _isWebPreviewForced;

  ScheduledSessionRepository({
    DatabaseHelper? dbHelper,
    bool useWebPreview = false,
  }) : _isWebPreviewForced = useWebPreview,
       _dbHelper = useWebPreview
           ? null
           : (dbHelper ?? (kIsWeb ? null : DatabaseHelper.instance));

  bool get isWebPreview => _isWebPreviewForced || (kIsWeb && _dbHelper == null);
  DatabaseHelper? get dbHelper => _dbHelper;

  static const String _defaultOrderBy =
      '${DatabaseHelper.columnScheduledSessionDate} ASC, '
      '${DatabaseHelper.columnScheduledSessionStartTime} ASC, '
      '${DatabaseHelper.columnScheduledSessionId} ASC';

  Future<bool> _tableExists(Database db) async {
    final result = await db.rawQuery(
      "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
      [DatabaseHelper.tableScheduledSessions],
    );
    return result.isNotEmpty;
  }

  Future<List<ScheduledStudySession>> _querySql({
    String? where,
    List<Object?>? whereArgs,
    String orderBy = _defaultOrderBy,
  }) async {
    final db = await _dbHelper!.database;
    if (!db.isOpen || !await _tableExists(db)) {
      return [];
    }

    final maps = await db.query(
      DatabaseHelper.tableScheduledSessions,
      where: where,
      whereArgs: whereArgs,
      orderBy: orderBy,
    );
    return maps.map((m) => ScheduledStudySession.fromMap(m)).toList();
  }

  /// Tạo mới một buổi học dự kiến.
  Future<ScheduledStudySession> createSession(
    ScheduledStudySession session,
  ) async {
    session.validate();

    if (isWebPreview) {
      WebScheduledSessionStorage.createSession(session);
      return session;
    }

    try {
      final db = await _dbHelper!.database;
      await db.transaction((txn) async {
        await txn.insert(
          DatabaseHelper.tableScheduledSessions,
          session.toMap(),
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      });
      return session;
    } catch (e) {
      throw Exception('Không thể tạo buổi học dự kiến trong cơ sở dữ liệu: $e');
    }
  }

  /// Lưu hàng loạt nhiều buổi học dự kiến trong một transaction (dùng khi người dùng xác nhận đề xuất).
  Future<List<ScheduledStudySession>> createSessionsBatch(
    List<ScheduledStudySession> sessions,
  ) async {
    if (sessions.isEmpty) return const [];
    for (final session in sessions) {
      session.validate();
    }

    if (isWebPreview) {
      WebScheduledSessionStorage.createSessionsBatch(sessions);
      return sessions;
    }

    try {
      final db = await _dbHelper!.database;
      await db.transaction((txn) async {
        for (final session in sessions) {
          await txn.insert(
            DatabaseHelper.tableScheduledSessions,
            session.toMap(),
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }
      });
      return sessions;
    } catch (e) {
      throw Exception(
        'Không thể lưu danh sách buổi học dự kiến vào cơ sở dữ liệu: $e',
      );
    }
  }

  /// Lấy thông tin một buổi học dự kiến theo ID.
  Future<ScheduledStudySession?> getSessionById(String id) async {
    if (isWebPreview) {
      return WebScheduledSessionStorage.loadSessionById(id);
    }

    try {
      final list = await _querySql(
        where: '${DatabaseHelper.columnScheduledSessionId} = ?',
        whereArgs: [id],
      );
      return list.isEmpty ? null : list.first;
    } catch (e) {
      throw Exception('Không thể truy vấn buổi học dự kiến theo id $id: $e');
    }
  }

  /// Lấy toàn bộ danh sách buổi học dự kiến (tùy chọn lọc theo trạng thái).
  Future<List<ScheduledStudySession>> getAllSessions({
    ScheduledStudySessionStatus? status,
  }) async {
    if (isWebPreview) {
      final all = WebScheduledSessionStorage.loadSessions();
      if (status == null) return all;
      return ScheduledSessionStorageCodec.sortDeterministic(
        all.where((s) => s.status == status).toList(),
      );
    }

    try {
      return await _querySql(
        where: status != null
            ? '${DatabaseHelper.columnScheduledSessionStatus} = ?'
            : null,
        whereArgs: status != null ? [status.dbValue] : null,
      );
    } catch (e) {
      throw Exception('Không thể tải danh sách buổi học dự kiến: $e');
    }
  }

  /// Lấy danh sách buổi học dự kiến trong một ngày cụ thể (`YYYY-MM-DD`).
  Future<List<ScheduledStudySession>> getSessionsByDate(
    String scheduledDate,
  ) async {
    if (isWebPreview) {
      final all = WebScheduledSessionStorage.loadSessions();
      return ScheduledSessionStorageCodec.sortDeterministic(
        all.where((s) => s.scheduledDate == scheduledDate).toList(),
      );
    }

    try {
      return await _querySql(
        where: '${DatabaseHelper.columnScheduledSessionDate} = ?',
        whereArgs: [scheduledDate],
      );
    } catch (e) {
      throw Exception(
        'Không thể truy vấn buổi học dự kiến ngày $scheduledDate: $e',
      );
    }
  }

  /// Lấy danh sách buổi học dự kiến trong khoảng ngày `[startDate, endDate]` (`YYYY-MM-DD`).
  Future<List<ScheduledStudySession>> getSessionsInDateRange(
    String startDate,
    String endDate,
  ) async {
    if (isWebPreview) {
      final all = WebScheduledSessionStorage.loadSessions();
      return ScheduledSessionStorageCodec.sortDeterministic(
        all
            .where(
              (s) =>
                  s.scheduledDate.compareTo(startDate) >= 0 &&
                  s.scheduledDate.compareTo(endDate) <= 0,
            )
            .toList(),
      );
    }

    try {
      return await _querySql(
        where:
            '${DatabaseHelper.columnScheduledSessionDate} >= ? AND '
            '${DatabaseHelper.columnScheduledSessionDate} <= ?',
        whereArgs: [startDate, endDate],
      );
    } catch (e) {
      throw Exception(
        'Không thể truy vấn buổi học dự kiến từ $startDate đến $endDate: $e',
      );
    }
  }

  /// Lấy danh sách buổi học dự kiến gắn với một công việc (`taskId`).
  Future<List<ScheduledStudySession>> getSessionsByTaskId(String taskId) async {
    if (isWebPreview) {
      final all = WebScheduledSessionStorage.loadSessions();
      return ScheduledSessionStorageCodec.sortDeterministic(
        all.where((s) => s.taskId == taskId).toList(),
      );
    }

    try {
      return await _querySql(
        where: '${DatabaseHelper.columnScheduledSessionTaskId} = ?',
        whereArgs: [taskId],
      );
    } catch (e) {
      throw Exception(
        'Không thể truy vấn buổi học dự kiến của công việc $taskId: $e',
      );
    }
  }

  /// Lấy danh sách buổi học dự kiến của một môn học (`subjectId`).
  Future<List<ScheduledStudySession>> getSessionsBySubjectId(
    String subjectId,
  ) async {
    if (isWebPreview) {
      final all = WebScheduledSessionStorage.loadSessions();
      return ScheduledSessionStorageCodec.sortDeterministic(
        all.where((s) => s.subjectId == subjectId).toList(),
      );
    }

    try {
      return await _querySql(
        where: '${DatabaseHelper.columnScheduledSessionSubjectId} = ?',
        whereArgs: [subjectId],
      );
    } catch (e) {
      throw Exception(
        'Không thể truy vấn buổi học dự kiến của môn học $subjectId: $e',
      );
    }
  }

  /// Cập nhật toàn bộ thông tin một buổi học dự kiến đã tồn tại.
  Future<ScheduledStudySession> updateSession(
    ScheduledStudySession session,
  ) async {
    session.validate();

    if (isWebPreview) {
      WebScheduledSessionStorage.updateSession(session);
      return session;
    }

    try {
      final db = await _dbHelper!.database;
      final count = await db.update(
        DatabaseHelper.tableScheduledSessions,
        session.toMap(),
        where: '${DatabaseHelper.columnScheduledSessionId} = ?',
        whereArgs: [session.id],
      );
      if (count == 0) {
        throw Exception(
          'Không tìm thấy buổi học dự kiến với id "${session.id}" để cập nhật.',
        );
      }
      return session;
    } catch (e) {
      throw Exception('Không thể cập nhật buổi học dự kiến: $e');
    }
  }

  /// Cập nhật nhanh trạng thái của một buổi học dự kiến.
  Future<ScheduledStudySession> updateStatus(
    String id,
    ScheduledStudySessionStatus newStatus, {
    DateTime? updatedAt,
  }) async {
    final existing = await getSessionById(id);
    if (existing == null) {
      throw Exception(
        'Không tìm thấy buổi học dự kiến với id "$id" để đổi trạng thái.',
      );
    }
    final updated = existing.copyWith(
      status: newStatus,
      updatedAt: (updatedAt ?? DateTime.now()).toUtc(),
    );
    return updateSession(updated);
  }

  /// Xóa một buổi học dự kiến theo ID (không xóa lịch sử `study_sessions`).
  Future<void> deleteSession(String id) async {
    if (isWebPreview) {
      WebScheduledSessionStorage.deleteSession(id);
      return;
    }

    try {
      final db = await _dbHelper!.database;
      await db.delete(
        DatabaseHelper.tableScheduledSessions,
        where: '${DatabaseHelper.columnScheduledSessionId} = ?',
        whereArgs: [id],
      );
    } catch (e) {
      throw Exception('Không thể xóa buổi học dự kiến: $e');
    }
  }

  /// Xóa toàn bộ buổi học dự kiến thuộc một công việc.
  Future<void> deleteByTaskId(String taskId) async {
    if (isWebPreview) {
      WebScheduledSessionStorage.deleteByTaskId(taskId);
      return;
    }

    try {
      final db = await _dbHelper!.database;
      await db.delete(
        DatabaseHelper.tableScheduledSessions,
        where: '${DatabaseHelper.columnScheduledSessionTaskId} = ?',
        whereArgs: [taskId],
      );
    } catch (e) {
      throw Exception(
        'Không thể xóa buổi học dự kiến của công việc $taskId: $e',
      );
    }
  }

  /// Xóa toàn bộ buổi học dự kiến thuộc một môn học.
  Future<void> deleteBySubjectId(String subjectId) async {
    if (isWebPreview) {
      WebScheduledSessionStorage.deleteBySubjectId(subjectId);
      return;
    }

    try {
      final db = await _dbHelper!.database;
      await db.delete(
        DatabaseHelper.tableScheduledSessions,
        where: '${DatabaseHelper.columnScheduledSessionSubjectId} = ?',
        whereArgs: [subjectId],
      );
    } catch (e) {
      throw Exception(
        'Không thể xóa buổi học dự kiến của môn học $subjectId: $e',
      );
    }
  }

  /// Thay thế toàn bộ danh sách buổi học dự kiến (dùng cho khôi phục sao lưu trên Web Preview).
  Future<void> replaceAllSessions(List<ScheduledStudySession> sessions) async {
    for (final session in sessions) {
      session.validate();
    }

    if (isWebPreview) {
      WebScheduledSessionStorage.saveSessions(sessions);
      return;
    }

    try {
      final db = await _dbHelper!.database;
      await db.transaction((txn) async {
        await txn.delete(DatabaseHelper.tableScheduledSessions);
        for (final session in sessions) {
          await txn.insert(
            DatabaseHelper.tableScheduledSessions,
            session.toMap(),
            conflictAlgorithm: ConflictAlgorithm.replace,
          );
        }
      });
    } catch (e) {
      throw Exception('Không thể thay thế danh sách buổi học dự kiến: $e');
    }
  }
}
