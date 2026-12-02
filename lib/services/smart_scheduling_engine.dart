import 'dart:math';

import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/personal_time_block.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/task_priority.dart';
import '../models/understanding_level.dart';
import 'class_schedule_resolver.dart';
import 'schedule_conflict_service.dart';

class _MinuteInterval {
  final int start;
  final int end;
  const _MinuteInterval(this.start, this.end);
  int get length => end - start;
}

class _SchedulableTaskItem {
  final TaskSchedulingAssessment assessment;
  final DateTime? effectiveCutoffLocal;
  final String? examCutoffLabel;
  int remainingToPlan;

  _SchedulableTaskItem({
    required this.assessment,
    required this.effectiveCutoffLocal,
    required this.examCutoffLabel,
    required this.remainingToPlan,
  });
}

/// Engine lập lịch thông minh ngoại tuyến cho ExamPilot (G9.0.2).
///
/// Đặc điểm bắt buộc:
/// - 100% offline, xác định (deterministic), không dùng random, không gọi Gemini.
/// - Không sửa dữ liệu gốc và không tự động ghi bất kỳ buổi học nào vào CSDL.
/// - Tái sử dụng `ClassScheduleResolver` và `ScheduleConflictService`.
class SmartSchedulingEngine {
  final ClassScheduleResolver scheduleResolver;
  final ScheduleConflictService conflictService;

  const SmartSchedulingEngine({
    this.scheduleResolver = const ClassScheduleResolver(),
    this.conflictService = const ScheduleConflictService(),
  });

  /// Tính tổng số phút học ĐÃ ĐƯỢC XÁC MINH (`verifiedStudySeconds`) của một công việc.
  ///
  /// Tuyệt đối không dùng:
  /// - Thời gian nghỉ (`accumulatedBreakSeconds`)
  /// - Thời gian Timer chưa chốt sổ
  /// - `StudyTask.actualMinutes` do người dùng tự nhập tay
  static int calculateVerifiedStudyMinutes(
    String taskId,
    List<StudySession> studySessions,
  ) {
    var totalSeconds = 0;
    for (final session in studySessions) {
      if (session.taskId == taskId && session.verifiedStudySeconds > 0) {
        totalSeconds += session.verifiedStudySeconds;
      }
    }
    return totalSeconds ~/ 60;
  }

  /// Tính thời lượng còn lại (`estimatedMinutes - verifiedStudyMinutes`, chặn dưới ở 0).
  static int calculateRemainingMinutes(
    StudyTask task,
    List<StudySession> studySessions,
  ) {
    if (task.isCompleted || task.estimatedMinutes <= 0) return 0;
    final verifiedMinutes = calculateVerifiedStudyMinutes(
      task.id,
      studySessions,
    );
    final remaining = task.estimatedMinutes - verifiedMinutes;
    return remaining > 0 ? remaining : 0;
  }

  /// Đổi phút trong ngày `[0..1439]` thành `HH:mm`.
  static String formatMinutes(int minutes) {
    final clamped = minutes.clamp(0, 1439);
    final h = (clamped ~/ 60).toString().padLeft(2, '0');
    final m = (clamped % 60).toString().padLeft(2, '0');
    return '$h:$m';
  }

  /// Tạo kế hoạch đề xuất độc lập từ dữ liệu hiện tại mà không ghi vào CSDL.
  SmartTimetableProposal generateProposal({
    required List<StudyTask> tasks,
    required List<StudySession> studySessions,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    List<ScheduledStudySession> confirmedScheduledSessions = const [],
    List<PersonalTimeBlock> personalTimeBlocks = const [],
    SmartSchedulingConfig config = const SmartSchedulingConfig(),
    DateTime? now,
  }) {
    config.validate();
    final nowLocal = (now ?? DateTime.now()).toLocal();
    final todayDate = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);

    final warnings = <String>[];
    final unscheduled = <UnscheduledTaskItem>[];

    // 1. Tìm thời điểm thi sớm nhất (từ hiện tại trở đi) cho từng môn học
    final examCutoffBySubject = _findEarliestExamCutoffs(occurrences, nowLocal);

    // 2. Tính tổng thời lượng đã được xác nhận trong `scheduled_sessions` theo từng task
    final confirmedMinutesByTask = <String, int>{};
    for (final ss in confirmedScheduledSessions) {
      if (ss.taskId != null && ss.status.isActive) {
        confirmedMinutesByTask[ss.taskId!] =
            (confirmedMinutesByTask[ss.taskId!] ?? 0) + ss.durationMinutes;
      }
    }

    // 3. Đánh giá và chấm điểm từng StudyTask
    final schedulableItems = <_SchedulableTaskItem>[];
    for (final task in tasks) {
      if (!task.isActive) {
        continue;
      }

      if (task.hasScheduledTime) {
        // Task đã có lịch cụ thể (legacy schedule) -> không xếp đè thêm buổi mới
        continue;
      }

      if (task.estimatedMinutes <= 0) {
        const msg =
            'Công việc chưa có thời lượng ước tính hợp lệ (estimatedMinutes <= 0).';
        unscheduled.add(
          UnscheduledTaskItem(
            task: task,
            unallocatedMinutes: 0,
            reason: msg,
          ),
        );
        warnings.add('Bỏ qua "${task.title}": $msg');
        continue;
      }

      final verifiedMinutes = calculateVerifiedStudyMinutes(
        task.id,
        studySessions,
      );
      final remainingMinutes = max(0, task.estimatedMinutes - verifiedMinutes);
      if (remainingMinutes == 0) {
        continue; // Đã học đủ thời lượng ước tính
      }

      final alreadyScheduledMinutes = confirmedMinutesByTask[task.id] ?? 0;
      final remainingToPlan = remainingMinutes - alreadyScheduledMinutes;
      if (remainingToPlan <= 0) {
        continue; // Đã được phân bổ đủ qua các buổi xác nhận trước đó
      }

      final deadlineLocal = task.deadline?.toLocal();
      if (deadlineLocal != null && !deadlineLocal.isAfter(nowLocal)) {
        final msg =
            'Công việc đã quá hạn chót (${_formatDateTimeLabel(deadlineLocal)}), không thể xếp lịch trước deadline.';
        unscheduled.add(
          UnscheduledTaskItem(
            task: task,
            unallocatedMinutes: remainingToPlan,
            reason: msg,
          ),
        );
        warnings.add('Không thể xếp "${task.title}": $msg');
        continue;
      }

      final examCutoff = examCutoffBySubject[task.subjectId];
      if (examCutoff != null && !examCutoff.isAfter(nowLocal)) {
        final msg =
            'Môn học đã tới hoặc qua giờ thi (${_formatDateTimeLabel(examCutoff)}), không thể xếp lịch ôn sau giờ thi.';
        unscheduled.add(
          UnscheduledTaskItem(
            task: task,
            unallocatedMinutes: remainingToPlan,
            reason: msg,
          ),
        );
        warnings.add('Không thể xếp "${task.title}": $msg');
        continue;
      }

      DateTime? effectiveCutoff = deadlineLocal;
      String? examLabel;
      if (examCutoff != null &&
          (effectiveCutoff == null || examCutoff.isBefore(effectiveCutoff))) {
        effectiveCutoff = examCutoff;
        examLabel = _formatDateTimeLabel(examCutoff);
      }

      final assessment = _scoreTask(
        task: task,
        verifiedMinutes: verifiedMinutes,
        alreadyScheduledMinutes: alreadyScheduledMinutes,
        remainingMinutes: remainingToPlan,
        examCutoff: examCutoff,
        nowLocal: nowLocal,
      );

      schedulableItems.add(
        _SchedulableTaskItem(
          assessment: assessment,
          effectiveCutoffLocal: effectiveCutoff,
          examCutoffLabel: examLabel,
          remainingToPlan: remainingToPlan,
        ),
      );
    }

    // Sắp xếp xác định theo điểm ưu tiên giảm dần, sau đó tie-breaker ổn định
    schedulableItems.sort(_compareSchedulableItems);

    // 4. Chuẩn bị khung giờ trống và ngân sách phút/ngày cho từng ngày trong horizon
    final freeIntervalsByDay = <String, List<_MinuteInterval>>{};
    final dayRemainingBudget = <String, int>{};
    final dayDates = <DateTime>[];

    for (var dayIdx = 0; dayIdx < config.horizonDays; dayIdx++) {
      final offset = config.startOffsetDays + dayIdx;
      final day = todayDate.add(Duration(days: offset));
      final dateKey = ScheduleConflictService.formatDateKey(day);
      dayDates.add(day);

      if (!config.allowedWeekdays.contains(day.weekday) ||
          config.studyWindows.isEmpty) {
        dayRemainingBudget[dateKey] = 0;
        freeIntervalsByDay[dateKey] = <_MinuteInterval>[];
        continue;
      }

      final isToday = offset == 0;
      final minStartToday = isToday
          ? _roundUpToStep(
              nowLocal.hour * 60 + nowLocal.minute + config.leadTimeMinutes,
              5,
            )
          : 0;

      final busy = _collectBusyIntervalsForDay(
        day: day,
        dateKey: dateKey,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        tasks: tasks,
        confirmedScheduledSessions: confirmedScheduledSessions,
        activeStudySessions: studySessions,
        personalTimeBlocks: personalTimeBlocks,
      );

      // Tính số phút học đã có trong ngày (confirmed scheduled + legacy tasks)
      final existingStudyMinutesToday = _computeExistingStudyMinutesForDay(
        dateKey: dateKey,
        tasks: tasks,
        confirmedScheduledSessions: confirmedScheduledSessions,
      );
      dayRemainingBudget[dateKey] = max(
        0,
        config.maxDailyStudyMinutes - existingStudyMinutesToday,
      );

      freeIntervalsByDay[dateKey] = _buildFreeIntervalsForDay(
        studyWindows: config.studyWindows,
        busyIntervals: busy,
        minStartMinute: minStartToday,
        minSessionMinutes: config.minSessionMinutes,
      );
    }

    // 5. Phân bổ thời lượng từng task vào các khung giờ trống hợp lệ
    final proposedSessions = <ProposedStudySession>[];
    final createdTimestampUtc = nowLocal.toUtc();
    var sequenceCounter = 1;

    for (final item in schedulableItems) {
      if (config.requestedSessionCount != null &&
          proposedSessions.length >= config.requestedSessionCount!) {
        break;
      }
      final task = item.assessment.task;

      for (final day in dayDates) {
        if (item.remainingToPlan <= 0) break;
        if (config.requestedSessionCount != null &&
            proposedSessions.length >= config.requestedSessionCount!) {
          break;
        }

        final dateKey = ScheduleConflictService.formatDateKey(day);
        final budget = dayRemainingBudget[dateKey] ?? 0;
        if (budget < config.minSessionMinutes) {
          continue;
        }

        // Kiểm tra ranh giới deadline / giờ thi trên ngày này
        var dayCutoffMinute = 1440;
        if (item.effectiveCutoffLocal != null) {
          final cutoff = item.effectiveCutoffLocal!;
          final cutoffDay = DateTime(cutoff.year, cutoff.month, cutoff.day);
          if (day.isAfter(cutoffDay)) {
            break; // Quá deadline/giờ thi
          }
          if (day.year == cutoffDay.year &&
              day.month == cutoffDay.month &&
              day.day == cutoffDay.day) {
            dayCutoffMinute = cutoff.hour * 60 + cutoff.minute;
            if (dayCutoffMinute <= 0) break;
          }
        }

        final intervals = freeIntervalsByDay[dateKey]!;
        var i = 0;
        while (i < intervals.length && item.remainingToPlan > 0) {
          final currentBudget = dayRemainingBudget[dateKey] ?? 0;
          if (currentBudget < config.minSessionMinutes) break;

          final slot = intervals[i];
          final effectiveEnd = min(slot.end, dayCutoffMinute);
          final availableInSlot = effectiveEnd - slot.start;

          if (availableInSlot < config.minSessionMinutes) {
            i++;
            continue;
          }

          final allocMinutes = _chooseSessionDuration(
            remainingToPlan: item.remainingToPlan,
            availableInSlot: availableInSlot,
            dailyBudgetLeft: currentBudget,
            config: config,
          );

          if (allocMinutes < config.minSessionMinutes) {
            i++;
            continue;
          }

          final sStart = slot.start;
          final sEnd = sStart + allocMinutes;
          final startStr = formatMinutes(sStart);
          final endStr = formatMinutes(sEnd);

          final sessionId =
              'smart_${dateKey.replaceAll('-', '')}_${startStr.replaceAll(':', '')}_${sequenceCounter.toString().padLeft(3, '0')}';
          sequenceCounter++;

          final session = ScheduledStudySession(
            id: sessionId,
            taskId: task.id,
            subjectId: task.subjectId,
            scheduledDate: dateKey,
            startTime: startStr,
            endTime: endStr,
            status: ScheduledStudySessionStatus.planned,
            source: ScheduledStudySessionSource.smartTimetable,
            isLocked: false,
            createdAt: createdTimestampUtc,
            updatedAt: createdTimestampUtc,
          );

          final reasonParts = <String>[item.assessment.scoreExplanation];
          if (item.examCutoffLabel != null) {
            reasonParts.add('xếp trước giờ thi (${item.examCutoffLabel})');
          }

          proposedSessions.add(
            ProposedStudySession(
              session: session,
              task: task,
              priorityScore: item.assessment.priorityScore,
              reason: reasonParts.join(' • '),
            ),
          );

          item.remainingToPlan -= allocMinutes;
          dayRemainingBudget[dateKey] = currentBudget - allocMinutes;

          // Cập nhật lại khoảng trống: chừa thêm breakGapMinutes sau buổi vừa xếp
          final nextFreeStart = min(slot.end, sEnd + config.breakGapMinutes);
          if (slot.end - nextFreeStart >= config.minSessionMinutes) {
            intervals[i] = _MinuteInterval(nextFreeStart, slot.end);
          } else {
            intervals.removeAt(i);
          }
          if (config.requestedSessionCount != null &&
              proposedSessions.length >= config.requestedSessionCount!) {
            break;
          }
        }
      }

      if (item.remainingToPlan > 0 &&
          (config.requestedSessionCount == null ||
              proposedSessions.length < config.requestedSessionCount!)) {
        final reason = item.effectiveCutoffLocal != null
            ? 'Không đủ khung giờ trống trước hạn ${_formatDateTimeLabel(item.effectiveCutoffLocal!)} (còn thiếu ${item.remainingToPlan} phút).'
            : 'Không đủ khung giờ trống trong ${config.horizonDays} ngày tới (còn thiếu ${item.remainingToPlan} phút).';
        unscheduled.add(
          UnscheduledTaskItem(
            task: task,
            unallocatedMinutes: item.remainingToPlan,
            reason: reason,
          ),
        );
        warnings.add('Chưa xếp đủ "${task.title}": $reason');
      }
    }

    if (config.requestedSessionCount != null &&
        proposedSessions.length < config.requestedSessionCount!) {
      warnings.add(
        'Mình tìm được ${proposedSessions.length} khung giờ phù hợp trong thời gian hiện tại. Bạn có thể xem trước hoặc mở rộng thời gian học để mình xếp đủ ${config.requestedSessionCount} buổi nhé.',
      );
    }

    // 6. Kiểm tra xung đột lần cuối bằng ScheduleConflictService trước khi trả đề xuất
    final proposalId = 'prop_${createdTimestampUtc.microsecondsSinceEpoch}';
    final rawProposal = SmartTimetableProposal(
      proposalId: proposalId,
      generatedAt: createdTimestampUtc,
      proposedSessions: proposedSessions,
      unscheduledTasks: unscheduled,
      warnings: warnings,
    );

    final conflicts = conflictService.validateProposalConflicts(
      proposal: rawProposal,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      existingTasks: tasks,
      confirmedSessions: confirmedScheduledSessions,
      activeStudySessions: studySessions,
      personalTimeBlocks: personalTimeBlocks,
    );

    if (conflicts.isEmpty) {
      return rawProposal;
    }

    // Nếu phát hiện bất kỳ xung đột nào, loại khỏi danh sách đề xuất và báo cảnh báo rõ ràng
    final safeSessions = <ProposedStudySession>[];
    final extraUnscheduled = List<UnscheduledTaskItem>.from(unscheduled);
    final extraWarnings = List<String>.from(warnings);

    for (final p in proposedSessions) {
      final conflict = conflicts[p.session.id];
      if (conflict == null) {
        safeSessions.add(p);
      } else {
        extraWarnings.add(
          'Loại bỏ buổi đề xuất "${p.task.title}" (${p.scheduledDate} ${p.startTime}-${p.endTime}): ${conflict.errorMessage ?? "Xung đột lịch"}',
        );
        extraUnscheduled.add(
          UnscheduledTaskItem(
            task: p.task,
            unallocatedMinutes: p.durationMinutes,
            reason: conflict.errorMessage ?? 'Xung đột với lịch nền.',
          ),
        );
      }
    }

    return SmartTimetableProposal(
      proposalId: proposalId,
      generatedAt: createdTimestampUtc,
      proposedSessions: safeSessions,
      unscheduledTasks: extraUnscheduled,
      warnings: extraWarnings,
    );
  }

  static int _roundUpToStep(int minutes, int step) {
    if (minutes <= 0) return 0;
    final rem = minutes % step;
    return rem == 0 ? minutes : minutes + (step - rem);
  }

  static int _chooseSessionDuration({
    required int remainingToPlan,
    required int availableInSlot,
    required int dailyBudgetLeft,
    required SmartSchedulingConfig config,
  }) {
    final maxAllowed = min(
      config.maxSessionMinutes,
      min(availableInSlot, dailyBudgetLeft),
    );
    if (maxAllowed < config.minSessionMinutes) return 0;

    // Nếu phần còn lại vừa trong một buổi hợp lệ, xếp gọn thành 1 buổi
    if (remainingToPlan <= maxAllowed) {
      return max(config.minSessionMinutes, remainingToPlan);
    }

    var chosen = min(config.preferredSessionMinutes, maxAllowed);

    // Tối ưu tỷ lệ lấp đầy (high-utilization): nếu sau preferred + breakGap
    // phần còn lại của slot hoặc ngân sách ngày không đủ thêm 1 buổi tối thiểu,
    // mở rộng tới maxAllowed (vẫn <= maxSessionMinutes) để tránh bỏ phí khoảng trống lẻ.
    final slotLeftAfterPreferred =
        availableInSlot - chosen - config.breakGapMinutes;
    final budgetLeftAfterPreferred = dailyBudgetLeft - chosen;
    if (chosen < maxAllowed &&
        (slotLeftAfterPreferred < config.minSessionMinutes ||
            budgetLeftAfterPreferred < config.minSessionMinutes)) {
      chosen = maxAllowed;
    }

    // Tránh để lại phần dư cuối cùng của task nhỏ hơn minSessionMinutes
    final tail = remainingToPlan - chosen;
    if (tail > 0 && tail < config.minSessionMinutes) {
      final adjusted = remainingToPlan - config.minSessionMinutes;
      if (adjusted >= config.minSessionMinutes && adjusted <= maxAllowed) {
        return adjusted;
      }
    }

    return chosen;
  }

  Map<String, DateTime> _findEarliestExamCutoffs(
    List<ClassScheduleOccurrence> occurrences,
    DateTime nowLocal,
  ) {
    final result = <String, DateTime>{};
    for (final occ in occurrences) {
      if (occ.source != 'exam' || occ.isCancelled) continue;
      if (!ScheduledStudySession.isValidDateKey(occ.classDate)) continue;
      final startMin = ScheduledStudySession.parseTimeToMinutes(occ.startTime);
      if (startMin == null) continue;

      final parts = occ.classDate.split('-').map(int.parse).toList();
      final examStart = DateTime(
        parts[0],
        parts[1],
        parts[2],
        startMin ~/ 60,
        startMin % 60,
      );

      // Giữ lại cả buổi thi hôm nay đã/sắp diễn ra để chặn xếp lịch sau giờ thi
      final todayStart = DateTime(nowLocal.year, nowLocal.month, nowLocal.day);
      if (examStart.isBefore(todayStart)) continue;

      final existing = result[occ.subjectId];
      if (existing == null || examStart.isBefore(existing)) {
        result[occ.subjectId] = examStart;
      }
    }
    return result;
  }

  TaskSchedulingAssessment _scoreTask({
    required StudyTask task,
    required int verifiedMinutes,
    required int alreadyScheduledMinutes,
    required int remainingMinutes,
    required DateTime? examCutoff,
    required DateTime nowLocal,
  }) {
    // 1. Điểm Deadline / Hạn thi
    double urgencyScore;
    final deadlineLocal = task.deadline?.toLocal();
    if (deadlineLocal != null) {
      final daysUntil = deadlineLocal.difference(nowLocal).inMinutes / 1440.0;
      urgencyScore = 500.0 / (max(0.1, daysUntil) + 1.0);
    } else if (examCutoff != null) {
      final daysUntilExam = examCutoff.difference(nowLocal).inMinutes / 1440.0;
      urgencyScore = 300.0 / (max(0.1, daysUntilExam) + 1.0);
    } else {
      urgencyScore = 20.0;
    }

    // 2. Điểm Priority
    final double priorityWeight;
    switch (task.priority) {
      case TaskPriority.high:
        priorityWeight = 120.0;
      case TaskPriority.medium:
        priorityWeight = 60.0;
      case TaskPriority.low:
        priorityWeight = 20.0;
    }

    // 3. Điểm UnderstandingLevel
    final double understandingWeight;
    switch (task.understandingLevel) {
      case UnderstandingLevel.notUnderstood:
        understandingWeight = 80.0;
      case UnderstandingLevel.partiallyUnderstood:
        understandingWeight = 45.0;
      case UnderstandingLevel.mastered:
        understandingWeight = 10.0;
      case null:
        understandingWeight = 30.0;
    }

    // 4. Điểm trễ tiến độ
    final progressRatio = task.estimatedMinutes > 0
        ? (verifiedMinutes / task.estimatedMinutes).clamp(0.0, 1.0)
        : 0.0;
    double lagScore = (1.0 - progressRatio) * 30.0;
    if (deadlineLocal != null) {
      final daysLeft = max(
        0.5,
        deadlineLocal.difference(nowLocal).inMinutes / 1440.0,
      );
      final requiredDaily = remainingMinutes / daysLeft;
      lagScore += min(100.0, requiredDaily * 0.5);
    }

    // 5. Điểm thời gian còn lại
    final remainingScore = min(50.0, remainingMinutes / 10.0);

    final totalScore = double.parse(
      (urgencyScore +
              priorityWeight +
              understandingWeight +
              lagScore +
              remainingScore)
          .toStringAsFixed(2),
    );

    final explanationParts = <String>[
      'Điểm ưu tiên: ${totalScore.toStringAsFixed(1)}',
      'Ưu tiên: ${task.priority.label}',
      if (deadlineLocal != null)
        'Hạn: ${_formatDateTimeLabel(deadlineLocal)}'
      else
        'Không có deadline',
      'Còn lại: $remainingMinutes phút',
    ];

    return TaskSchedulingAssessment(
      task: task,
      verifiedStudyMinutes: verifiedMinutes,
      alreadyScheduledMinutes: alreadyScheduledMinutes,
      remainingMinutes: remainingMinutes,
      priorityScore: totalScore,
      scoreExplanation: explanationParts.join(' • '),
    );
  }

  static int _compareSchedulableItems(
    _SchedulableTaskItem a,
    _SchedulableTaskItem b,
  ) {
    final scoreCmp = b.assessment.priorityScore.compareTo(
      a.assessment.priorityScore,
    );
    if (scoreCmp != 0) return scoreCmp;

    final da = a.assessment.task.deadline;
    final db = b.assessment.task.deadline;
    if (da != null && db != null) {
      final dCmp = da.compareTo(db);
      if (dCmp != 0) return dCmp;
    } else if (da != null) {
      return -1;
    } else if (db != null) {
      return 1;
    }

    final pCmp = b.assessment.task.priority.index.compareTo(
      a.assessment.task.priority.index,
    );
    if (pCmp != 0) return pCmp;

    final remCmp = b.remainingToPlan.compareTo(a.remainingToPlan);
    if (remCmp != 0) return remCmp;

    return a.assessment.task.id.compareTo(b.assessment.task.id);
  }

  List<_MinuteInterval> _collectBusyIntervalsForDay({
    required DateTime day,
    required String dateKey,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> tasks,
    required List<ScheduledStudySession> confirmedScheduledSessions,
    required List<StudySession> activeStudySessions,
    List<PersonalTimeBlock> personalTimeBlocks = const [],
  }) {
    final busy = <_MinuteInterval>[];

    // 1. Lịch cố định, lịch riêng theo ngày, lịch điều chỉnh & lịch thi qua ClassScheduleResolver
    final resolvedClasses = scheduleResolver.resolveForDate(
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      date: day,
      includeCancelled: false,
    );
    for (final cls in resolvedClasses) {
      if (cls.isCancelled) continue;
      final s = ScheduleConflictService.parseTimeToMinutes(cls.startTime);
      final e = ScheduleConflictService.parseTimeToMinutes(cls.endTime);
      if (s != null && e != null && e > s) {
        busy.add(_MinuteInterval(s, e));
      }
    }

    // 2. ScheduledStudySession đã xác nhận (`planned` / `in_progress`)
    for (final ss in confirmedScheduledSessions) {
      if (!ss.status.isActive || ss.scheduledDate != dateKey) continue;
      final s = ScheduleConflictService.parseTimeToMinutes(ss.startTime);
      final e = ScheduleConflictService.parseTimeToMinutes(ss.endTime);
      if (s != null && e != null && e > s) {
        busy.add(_MinuteInterval(s, e));
      }
    }

    // 3. Các StudyTask cũ có lịch cụ thể (`scheduledDate`, `startTime`, `endTime`)
    for (final task in tasks) {
      if (task.isCompleted || !task.hasScheduledTime) continue;
      if (task.scheduledDate != dateKey) continue;
      final s = ScheduleConflictService.parseTimeToMinutes(task.startTime);
      final e = ScheduleConflictService.parseTimeToMinutes(task.endTime);
      if (s != null && e != null && e > s) {
        busy.add(_MinuteInterval(s, e));
      }
    }

    // 4. Các phiên StudySession đang diễn ra nếu có giờ dự kiến phù hợp
    for (final active in activeStudySessions) {
      if (!active.status.isActiveOrPending) continue;
      if (active.studyDate != dateKey) continue;
      final localStart = active.startedAt.toLocal();
      final s = localStart.hour * 60 + localStart.minute;
      final span = active.plannedStudyMinutes > 0
          ? active.plannedStudyMinutes
          : 30;
      final e = (s + span).clamp(s + 1, 1440);
      busy.add(_MinuteInterval(s, e));
    }

    // 5. Khoảng thời gian bận cá nhân (`personal_time_blocks`)
    for (final block in personalTimeBlocks) {
      if (block.date != dateKey) continue;
      final s = ScheduleConflictService.parseTimeToMinutes(block.startTime);
      final e = ScheduleConflictService.parseTimeToMinutes(block.endTime);
      if (s != null && e != null && e > s) {
        busy.add(_MinuteInterval(s, e));
      }
    }

    return _mergeIntervals(busy);
  }

  int _computeExistingStudyMinutesForDay({
    required String dateKey,
    required List<StudyTask> tasks,
    required List<ScheduledStudySession> confirmedScheduledSessions,
  }) {
    var total = 0;
    for (final ss in confirmedScheduledSessions) {
      if (ss.status.isActive && ss.scheduledDate == dateKey) {
        total += ss.durationMinutes;
      }
    }
    for (final task in tasks) {
      if (!task.isCompleted &&
          task.hasScheduledTime &&
          task.scheduledDate == dateKey) {
        final s = ScheduleConflictService.parseTimeToMinutes(task.startTime);
        final e = ScheduleConflictService.parseTimeToMinutes(task.endTime);
        if (s != null && e != null && e > s) {
          total += (e - s);
        }
      }
    }
    return total;
  }

  List<_MinuteInterval> _buildFreeIntervalsForDay({
    required List<StudyTimeWindow> studyWindows,
    required List<_MinuteInterval> busyIntervals,
    required int minStartMinute,
    required int minSessionMinutes,
  }) {
    // Chuẩn hóa và gộp các khung giờ học cấu hình, cắt phần trong quá khứ nếu là hôm nay
    final rawWindows = <_MinuteInterval>[];
    for (final w in studyWindows) {
      final s = max(w.startMinutes, minStartMinute);
      final e = min(w.endMinutes, 1440);
      if (e - s >= minSessionMinutes) {
        rawWindows.add(_MinuteInterval(s, e));
      }
    }
    final mergedWindows = _mergeIntervals(rawWindows);

    final free = <_MinuteInterval>[];
    for (final window in mergedWindows) {
      var cursor = window.start;
      for (final busy in busyIntervals) {
        if (busy.end <= cursor) continue;
        if (busy.start >= window.end) break;

        if (busy.start > cursor) {
          final gap = _MinuteInterval(cursor, min(busy.start, window.end));
          if (gap.length >= minSessionMinutes) {
            free.add(gap);
          }
        }
        cursor = max(cursor, busy.end);
      }
      if (cursor < window.end) {
        final tail = _MinuteInterval(cursor, window.end);
        if (tail.length >= minSessionMinutes) {
          free.add(tail);
        }
      }
    }

    return free;
  }

  static List<_MinuteInterval> _mergeIntervals(List<_MinuteInterval> input) {
    if (input.isEmpty) return const [];
    final sorted = List<_MinuteInterval>.from(input)
      ..sort((a, b) {
        final cmp = a.start.compareTo(b.start);
        return cmp != 0 ? cmp : a.end.compareTo(b.end);
      });

    final merged = <_MinuteInterval>[sorted.first];
    for (var i = 1; i < sorted.length; i++) {
      final cur = sorted[i];
      final last = merged.last;
      if (cur.start <= last.end) {
        merged[merged.length - 1] = _MinuteInterval(
          last.start,
          max(last.end, cur.end),
        );
      } else {
        merged.add(cur);
      }
    }
    return merged;
  }

  static String _formatDateTimeLabel(DateTime dt) {
    final d = dt.day.toString().padLeft(2, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final h = dt.hour.toString().padLeft(2, '0');
    final min = dt.minute.toString().padLeft(2, '0');
    return '$d/$m $h:$min';
  }
}
