import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/personal_time_block.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../repositories/scheduled_session_repository.dart';
import '../repositories/subject_repository.dart';
import '../repositories/task_repository.dart';
import 'ai/exam_pilot_ai_assistant_service.dart';
import 'schedule_conflict_service.dart';

/// Ảnh chụp dữ liệu nền mới nhất dùng để tái xác thực trước khi lưu Smart Timetable.
class SmartTimetableFreshContext {
  final List<StudyTask> tasks;
  final List<ClassSchedule> fixedSchedules;
  final List<ClassScheduleOccurrence> occurrences;
  final List<ScheduledStudySession> confirmedSessions;
  final List<StudySession> studySessions;
  final List<PersonalTimeBlock> personalTimeBlocks;

  const SmartTimetableFreshContext({
    required this.tasks,
    required this.fixedSchedules,
    required this.occurrences,
    required this.confirmedSessions,
    required this.studySessions,
    this.personalTimeBlocks = const [],
  });
}

/// Kết quả xác nhận lưu kế hoạch Smart Timetable.
class SmartTimetableConfirmResult {
  final bool succeeded;
  final int savedCount;
  final String message;
  final List<String> blockingReasons;

  const SmartTimetableConfirmResult({
    required this.succeeded,
    required this.savedCount,
    required this.message,
    this.blockingReasons = const [],
  });
}

/// Điều phối viên xác nhận và lưu kế hoạch Smart Timetable (G9.0.3).
///
/// Đảm bảo:
/// - Chống double-click / gọi đồng thời (`isConfirming`).
/// - Tải lại dữ liệu nền mới nhất ngay trước khi lưu.
/// - Kiểm tra xung đột, sự tồn tại/trạng thái của task và deadline/giờ thi.
/// - Lưu toàn bộ trong một transaction duy nhất (hoặc rollback sạch nếu lỗi).
class SmartTimetableSaveCoordinator {
  final ScheduledSessionRepository repository;
  final SubjectRepository? subjectRepository;
  final TaskRepository? taskRepository;
  final ScheduleConflictService conflictService;

  bool _isConfirming = false;
  bool get isConfirming => _isConfirming;
  final Set<String> _confirmedProposalIds = <String>{};

  bool isProposalConfirmed(String? proposalId) =>
      proposalId != null &&
      proposalId.isNotEmpty &&
      _confirmedProposalIds.contains(proposalId);

  SmartTimetableSaveCoordinator({
    required this.repository,
    this.subjectRepository,
    this.taskRepository,
    this.conflictService = const ScheduleConflictService(),
  });

  Future<SmartTimetableConfirmResult> confirmAndSave({
    required List<ProposedStudySession> selectedProposals,
    required Future<SmartTimetableFreshContext> Function() loadFreshContext,
    DateTime? now,
    bool replaceExistingSmartPlanned = false,
    Subject? newSubject,
    StudyTask? newTask,
    String? proposalId,
  }) async {
    if (_isConfirming) {
      return const SmartTimetableConfirmResult(
        succeeded: false,
        savedCount: 0,
        message: 'Đang xử lý lưu kế hoạch, vui lòng đợi...',
        blockingReasons: ['Đang có thao tác lưu đang chạy.'],
      );
    }

    if (proposalId != null &&
        proposalId.isNotEmpty &&
        (_confirmedProposalIds.contains(proposalId) ||
            await _isProposalConfirmedInPersistence(proposalId))) {
      _confirmedProposalIds.add(proposalId);
      debugPrint(
        '[SmartTimetableSave] Idempotent skip: proposalId=$proposalId already confirmed.',
      );
      return const SmartTimetableConfirmResult(
        succeeded: true,
        savedCount: 0,
        message: 'Kế hoạch này đã được xác nhận lưu trước đó.',
      );
    }

    if (selectedProposals.isEmpty) {
      return const SmartTimetableConfirmResult(
        succeeded: false,
        savedCount: 0,
        message: 'Không có buổi học nào được chọn để lưu.',
        blockingReasons: ['Danh sách buổi học được chọn đang trống.'],
      );
    }

    _isConfirming = true;
    debugPrint(
      '[SmartTimetableSave] Start commit: proposalId=${proposalId ?? "none"}, '
      'sessions=${selectedProposals.length}, replaceOld=$replaceExistingSmartPlanned',
    );
    try {
      final nowLocal = (now ?? DateTime.now()).toLocal();

      // 1. Tải lại toàn bộ dữ liệu nền mới nhất
      final fresh = await loadFreshContext();

      // 1b. Kiểm tra idempotency sau restart: nếu toàn bộ session trong proposal đã tồn tại
      // nguyên vẹn trong SQLite (`scheduled_sessions`) thì không chèn trùng.
      if (proposalId != null &&
          proposalId.isNotEmpty &&
          _allSessionsAlreadyPersisted(
            selectedProposals,
            fresh.confirmedSessions,
          )) {
        _confirmedProposalIds.add(proposalId);
        debugPrint(
          '[SmartTimetableSave] Post-restart idempotent skip: all ${selectedProposals.length} sessions of proposalId=$proposalId already exist in SQLite.',
        );
        return const SmartTimetableConfirmResult(
          succeeded: true,
          savedCount: 0,
          message: 'Kế hoạch này đã được xác nhận lưu trước đó.',
        );
      }

      // Chuẩn hóa và chống tạo trùng Subject / Task nếu đi kèm bản nháp mới từ AI Assistant
      Subject? subjectToInsert = newSubject;
      StudyTask? taskToInsert = newTask;
      var effectiveProposals = selectedProposals;

      if (subjectToInsert != null && subjectRepository != null) {
        final existingSubjects = await subjectRepository!.getAllSubjects();
        final newKey =
            ExamPilotAiAssistantService.normalizeSubjectKey(subjectToInsert.name);
        final dup = existingSubjects
            .where(
              (s) =>
                  ExamPilotAiAssistantService.normalizeSubjectKey(s.name) ==
                  newKey,
            )
            .firstOrNull;
        if (dup != null) {
          final oldSubjId = subjectToInsert.id;
          subjectToInsert = null;
          if (taskToInsert != null && taskToInsert.subjectId == oldSubjId) {
            taskToInsert = taskToInsert.copyWith(
              subjectId: dup.id,
              subject: dup.name,
            );
          }
          effectiveProposals = effectiveProposals.map((p) {
            if (p.session.subjectId == oldSubjId) {
              return ProposedStudySession(
                session: p.session.copyWith(subjectId: dup.id),
                task: taskToInsert ?? p.task,
                priorityScore: p.priorityScore,
                reason: p.reason,
              );
            }
            return p;
          }).toList();
        }
      }

      if (taskToInsert != null) {
        final targetKey =
            ExamPilotAiAssistantService.normalizeSubjectKey(taskToInsert.title);
        final dupTask = fresh.tasks
            .where(
              (t) =>
                  t.isActive &&
                  t.subjectId == taskToInsert!.subjectId &&
                  ExamPilotAiAssistantService.normalizeSubjectKey(t.title) ==
                      targetKey &&
                  t.deadline == taskToInsert.deadline,
            )
            .firstOrNull;
        if (dupTask != null) {
          final oldTaskId = taskToInsert.id;
          taskToInsert = null;
          effectiveProposals = effectiveProposals.map((p) {
            if (p.session.taskId == oldTaskId) {
              return ProposedStudySession(
                session: p.session.copyWith(taskId: dupTask.id),
                task: dupTask,
                priorityScore: p.priorityScore,
                reason: p.reason,
              );
            }
            return p;
          }).toList();
        }
      }

      final taskById = {
        for (final t in fresh.tasks) t.id: t,
        if (taskToInsert != null) taskToInsert.id: taskToInsert,
      };

      // Nếu người dùng đã xác nhận riêng việc thay thế lịch smart_timetable cũ,
      // loại bỏ các buổi cũ đó khỏi tập kiểm tra xung đột nền.
      final idsToReplace = replaceExistingSmartPlanned
          ? fresh.confirmedSessions
                .where(
                  (s) =>
                      s.source == ScheduledStudySessionSource.smartTimetable &&
                      s.status == ScheduledStudySessionStatus.planned &&
                      !s.isLocked,
                )
                .map((s) => s.id)
                .toSet()
          : <String>{};

      final activeBackgroundSessions = fresh.confirmedSessions
          .where((s) => !idsToReplace.contains(s.id))
          .toList();

      final blockingReasons = <String>[];

      // 2. Kiểm tra task còn tồn tại, chưa hoàn thành & không vượt deadline
      for (final item in effectiveProposals) {
        final s = item.session;
        try {
          s.validate();
        } catch (e) {
          blockingReasons.add(
            'Buổi "${item.task.title}" (${s.scheduledDate} ${s.startTime}) không hợp lệ: $e',
          );
          continue;
        }

        if (s.taskId != null) {
          final latestTask = taskById[s.taskId!];
          if (latestTask == null) {
            blockingReasons.add(
              'Công việc "${item.task.title}" đã bị xóa trước khi xác nhận.',
            );
            continue;
          }
          if (latestTask.isCompleted) {
            blockingReasons.add(
              'Công việc "${latestTask.title}" đã được đánh dấu hoàn thành.',
            );
            continue;
          }

          final dl = latestTask.deadline?.toLocal();
          if (dl != null) {
            if (!dl.isAfter(nowLocal)) {
              blockingReasons.add(
                'Công việc "${latestTask.title}" đã quá hạn chót.',
              );
              continue;
            }
            final sessionEnd = s.localEndDateTime;
            if (sessionEnd != null && sessionEnd.isAfter(dl)) {
              blockingReasons.add(
                'Buổi "${latestTask.title}" (${s.scheduledDate} ${s.endTime}) vượt quá hạn chót mới nhất.',
              );
              continue;
            }
          }
        }
      }

      // 3. Kiểm tra lại xung đột với dữ liệu nền mới nhất
      final proposalWrapper = SmartTimetableProposal(
        generatedAt: nowLocal.toUtc(),
        proposedSessions: effectiveProposals,
        unscheduledTasks: const [],
        warnings: const [],
      );

      final conflicts = conflictService.validateProposalConflicts(
        proposal: proposalWrapper,
        fixedSchedules: fresh.fixedSchedules,
        occurrences: fresh.occurrences,
        existingTasks: fresh.tasks,
        confirmedSessions: activeBackgroundSessions,
        activeStudySessions: fresh.studySessions,
        personalTimeBlocks: fresh.personalTimeBlocks,
      );

      for (final entry in conflicts.entries) {
        blockingReasons.add(
          entry.value.errorMessage ?? 'Phát hiện xung đột lịch (${entry.key}).',
        );
      }

      // Chống trùng ID và trùng (taskId, date, startTime, endTime) trong batch & với dữ liệu đã lưu
      final existingIds = activeBackgroundSessions.map((e) => e.id).toSet();
      final existingSlotKeys = activeBackgroundSessions
          .map(
            (e) =>
                '${e.taskId ?? ""}|${e.scheduledDate}|${e.startTime}|${e.endTime}',
          )
          .toSet();
      final seenBatchIds = <String>{};
      final seenBatchSlotKeys = <String>{};
      for (final item in effectiveProposals) {
        final s = item.session;
        if (existingIds.contains(s.id) || !seenBatchIds.add(s.id)) {
          blockingReasons.add(
            'Phát hiện mã buổi học bị trùng (${s.id}).',
          );
        }
        final slotKey =
            '${s.taskId ?? ""}|${s.scheduledDate}|${s.startTime}|${s.endTime}';
        if (existingSlotKeys.contains(slotKey) ||
            !seenBatchSlotKeys.add(slotKey)) {
          blockingReasons.add(
            'Buổi "${item.task.title}" (${s.scheduledDate} ${s.startTime}-${s.endTime}) bị trùng với lịch đã có.',
          );
        }
      }

      if (blockingReasons.isNotEmpty) {
        debugPrint(
          '[SmartTimetableSave] Validation failed: proposalId=${proposalId ?? "none"}, '
          'reasons=${blockingReasons.length}',
        );
        return SmartTimetableConfirmResult(
          succeeded: false,
          savedCount: 0,
          message: blockingReasons.first,
          blockingReasons: blockingReasons,
        );
      }

      // 4. Lưu toàn bộ Subject mới (nếu có), Task mới (nếu có), xóa buổi cũ nếu thay thế,
      // và lưu các buổi học mới trong một transaction duy nhất
      final sessionsToSave = effectiveProposals.map((e) => e.session).toList();
      if ((subjectToInsert != null || taskToInsert != null) &&
          !repository.isWebPreview &&
          repository.dbHelper != null) {
        final db = await repository.dbHelper!.database;
        await db.transaction((txn) async {
          if (replaceExistingSmartPlanned && idsToReplace.isNotEmpty) {
            final placeholders = List.filled(idsToReplace.length, '?').join(',');
            await txn.delete(
              DatabaseHelper.tableScheduledSessions,
              where: '${DatabaseHelper.columnScheduledSessionId} IN ($placeholders)',
              whereArgs: idsToReplace.toList(),
            );
          }
          if (subjectToInsert != null) {
            await txn.insert(
              DatabaseHelper.tableSubjects,
              subjectToInsert.toMap(),
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          }
          if (taskToInsert != null) {
            await txn.insert(
              DatabaseHelper.tableTasks,
              taskToInsert.toMap(),
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          }
          for (final session in sessionsToSave) {
            await txn.insert(
              DatabaseHelper.tableScheduledSessions,
              session.toMap(),
              conflictAlgorithm: ConflictAlgorithm.abort,
            );
          }
        });
      } else {
        String? createdSubjId;
        String? createdTaskId;
        try {
          if (subjectToInsert != null) {
            if (subjectRepository == null) {
              throw StateError('Thiếu SubjectRepository để lưu môn học mới.');
            }
            await subjectRepository!.insertSubject(subjectToInsert);
            createdSubjId = subjectToInsert.id;
          }
          if (taskToInsert != null) {
            if (taskRepository == null) {
              throw StateError('Thiếu TaskRepository để lưu công việc mới.');
            }
            await taskRepository!.insertTask(taskToInsert);
            createdTaskId = taskToInsert.id;
          }

          if (replaceExistingSmartPlanned && idsToReplace.isNotEmpty) {
            final merged = [
              ...activeBackgroundSessions,
              ...sessionsToSave,
            ];
            await repository.replaceAllSessions(merged);
          } else {
            await repository.createSessionsBatch(sessionsToSave);
          }
        } catch (_) {
          // Rollback thủ công cho chế độ Web Preview / mock nếu bước sau thất bại
          if (createdTaskId != null && taskRepository != null) {
            try {
              await taskRepository!.deleteTask(createdTaskId);
            } catch (_) {}
          }
          if (createdSubjId != null && subjectRepository != null) {
            try {
              await subjectRepository!.deleteSubject(createdSubjId);
            } catch (_) {}
          }
          rethrow;
        }
      }

      // 5. Đọc lại từ repository để xác minh dữ liệu thực sự đã được lưu
      final persisted = await repository.getAllSessions();
      final persistedIds = persisted.map((e) => e.id).toSet();
      final verifiedCount = sessionsToSave
          .where((s) => persistedIds.contains(s.id))
          .length;
      if (verifiedCount != sessionsToSave.length) {
        throw StateError(
          'Xác minh sau khi lưu thất bại: chỉ tìm thấy $verifiedCount/${sessionsToSave.length} buổi học trong cơ sở dữ liệu.',
        );
      }

      if (proposalId != null && proposalId.isNotEmpty) {
        _confirmedProposalIds.add(proposalId);
      }
      debugPrint(
        '[SmartTimetableSave] Commit verified: proposalId=${proposalId ?? "none"}, '
        'saved=$verifiedCount/${sessionsToSave.length}',
      );

      return SmartTimetableConfirmResult(
        succeeded: true,
        savedCount: sessionsToSave.length,
        message:
            'Đã lưu ${sessionsToSave.length} buổi học thông minh vào lịch cá nhân.',
      );
    } catch (e) {
      debugPrint(
        '[SmartTimetableSave] Commit failed: proposalId=${proposalId ?? "none"}, error=$e',
      );
      return SmartTimetableConfirmResult(
        succeeded: false,
        savedCount: 0,
        message: 'Lưu kế hoạch thất bại (đã hoàn tác an toàn): $e',
        blockingReasons: [e.toString()],
      );
    } finally {
      _isConfirming = false;
    }
  }

  Future<bool> _isProposalConfirmedInPersistence(String proposalId) async {
    if (repository.isWebPreview || repository.dbHelper == null) {
      return false;
    }
    try {
      final db = await repository.dbHelper!.database;
      if (!db.isOpen) return false;
      final tables = await db.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [DatabaseHelper.tableAiMessages],
      );
      if (tables.isEmpty) return false;

      final rows = await db.query(
        DatabaseHelper.tableAiMessages,
        columns: ['payload_json'],
        where: 'payload_json LIKE ?',
        whereArgs: ['%"proposalId":"$proposalId"%'],
      );
      for (final row in rows) {
        final raw = row['payload_json']?.toString();
        if (raw == null || raw.isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is Map &&
            decoded['isConfirmed'] == true &&
            decoded['proposal'] is Map &&
            decoded['proposal']['proposalId']?.toString() == proposalId) {
          return true;
        }
      }
    } catch (e) {
      debugPrint('[SmartTimetableSave] Persistence check skipped: $e');
    }
    return false;
  }

  bool _allSessionsAlreadyPersisted(
    List<ProposedStudySession> proposals,
    List<ScheduledStudySession> confirmedSessions,
  ) {
    if (proposals.isEmpty || confirmedSessions.isEmpty) return false;
    final byId = {for (final s in confirmedSessions) s.id: s};
    for (final p in proposals) {
      final existing = byId[p.session.id];
      if (existing == null ||
          existing.status == ScheduledStudySessionStatus.cancelled ||
          existing.scheduledDate != p.session.scheduledDate ||
          existing.startTime != p.session.startTime ||
          existing.endTime != p.session.endTime) {
        return false;
      }
    }
    return true;
  }
}
