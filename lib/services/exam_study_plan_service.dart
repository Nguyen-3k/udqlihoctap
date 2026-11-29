import 'dart:math';

import '../models/ai_study_plan_model.dart';
import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/study_task.dart';
import 'class_schedule_resolver.dart';
import 'schedule_conflict_service.dart';

/// Đại diện cho một khoảng thời gian [start, end] tính theo số phút từ 00:00
class TimeInterval {
  final int start;
  final int end;
  const TimeInterval(this.start, this.end);
  int get duration => end - start;
}

/// Dịch vụ hỗ trợ lập kế hoạch ôn thi và xác định khung giờ trống (Phase 7C).
///
/// Tuân thủ nguyên tắc:
/// 1. Ứng dụng là nguồn chân lý về lịch học và công việc.
/// 2. AI chỉ được phân bổ buổi ôn vào các khung giờ trống hợp lệ do ứng dụng cung cấp.
/// 3. Kiểm tra xung đột chặt chẽ trước khi hiển thị xem trước và trước khi lưu.
class ExamStudyPlanService {
  final ClassScheduleResolver scheduleResolver;
  final ScheduleConflictService conflictService;

  const ExamStudyPlanService({
    this.scheduleResolver = const ClassScheduleResolver(),
    this.conflictService = const ScheduleConflictService(),
  });

  /// Chuyển chuỗi "HH:mm" thành số phút từ 00:00
  static int? timeToMinutes(String? time) {
    if (time == null) return null;
    final parts = time.trim().split(':');
    if (parts.length < 2) return null;
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null) return null;
    return h * 60 + m;
  }

  /// Chuyển số phút từ 00:00 thành chuỗi "HH:mm"
  static String minutesToTime(int minutes) {
    final h = (minutes ~/ 60).clamp(0, 23);
    final m = (minutes % 60).clamp(0, 59);
    final hStr = h.toString().padLeft(2, '0');
    final mStr = m.toString().padLeft(2, '0');
    return '$hStr:$mStr';
  }

  /// Định dạng DateTime thành "YYYY-MM-DD"
  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Lọc các buổi thi sắp tới (ngày thi >= hôm nay) từ danh sách occurrences
  List<ClassScheduleOccurrence> filterUpcomingExams(
    List<ClassScheduleOccurrence> occurrences, {
    DateTime? now,
  }) {
    final effectiveNow = now ?? DateTime.now();
    final todayStr = formatDateKey(effectiveNow);

    final list = occurrences.where((occ) {
      if (occ.source != 'exam' || occ.isCancelled) return false;
      return occ.classDate.compareTo(todayStr) >= 0;
    }).toList();

    list.sort((a, b) {
      final dComp = a.classDate.compareTo(b.classDate);
      if (dComp != 0) return dComp;
      return a.startTime.compareTo(b.startTime);
    });

    return list;
  }

  /// Xác định danh sách các khung giờ trống khả dụng từ [startDate] đến [endDate].
  ///
  /// Khung giờ trống được tính bằng cách:
  /// 1. Lấy toàn bộ các buổi học (cố định + riêng theo ngày + lịch thi) trong ngày qua ClassScheduleResolver.
  /// 2. Lấy toàn bộ công việc học tập có khung giờ cụ thể trong ngày từ [existingTasks].
  /// 3. Hợp nhất các khoảng thời gian bận [busyStart, busyEnd].
  /// 4. Đối soát với các khung giờ học lý tưởng của sinh viên:
  ///    - Sáng: 08:00 – 11:30 (480 – 690 phút)
  ///    - Chiều: 14:00 – 17:30 (840 – 1050 phút)
  ///    - Tối: 19:00 – 21:30 (1140 – 1290 phút)
  /// 5. Lọc ra các khoảng trống liên tục >= 60 phút và cắt thành các khung giờ ôn tập từ 60 – 120 phút.
  List<CandidateTimeSlot> findAvailableSlots({
    required DateTime startDate,
    required DateTime endDate,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> existingTasks,
    int slotDurationMinutes = 90,
  }) {
    final candidateSlots = <CandidateTimeSlot>[];

    // Chuẩn hóa ngày bắt đầu và kết thúc (bỏ phần giờ/phút)
    var curr = DateTime(startDate.year, startDate.month, startDate.day);
    final last = DateTime(endDate.year, endDate.month, endDate.day);

    if (curr.isAfter(last)) {
      return candidateSlots;
    }

    // Các khoảng thời gian học lý tưởng trong ngày
    const dailyWindows = [
      TimeInterval(480, 690), // 08:00 - 11:30 (Sáng: 210 phút)
      TimeInterval(840, 1050), // 14:00 - 17:30 (Chiều: 210 phút)
      TimeInterval(1140, 1290), // 19:00 - 21:30 (Tối: 150 phút)
    ];

    while (!curr.isAfter(last)) {
      final dateKey = formatDateKey(curr);

      // 1. Lấy các khoảng bận từ Thời khóa biểu & Lịch thi
      final resolvedClasses = scheduleResolver.resolveForDate(
        date: curr,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        includeCancelled: false,
      );

      final busyIntervals = <TimeInterval>[];

      for (final cls in resolvedClasses) {
        if (cls.isCancelled) continue;
        final s = timeToMinutes(cls.startTime);
        final e = timeToMinutes(cls.endTime);
        if (s != null && e != null && s < e) {
          busyIntervals.add(TimeInterval(s, e));
        }
      }

      // 2. Lấy các khoảng bận từ Công việc học tập đã lên lịch
      for (final task in existingTasks) {
        if (task.isCompleted) continue;
        if (task.scheduledDate != dateKey) continue;
        if (!task.hasScheduledTime) continue;

        final s = timeToMinutes(task.startTime);
        final e = timeToMinutes(task.endTime);
        if (s != null && e != null && s < e) {
          busyIntervals.add(TimeInterval(s, e));
        }
      }

      // Hợp nhất các khoảng bận trùng nhau
      final mergedBusy = _mergeIntervals(busyIntervals);

      // 3. Trừ các khoảng bận khỏi 3 khung giờ học lý tưởng
      for (final window in dailyWindows) {
        var freeIntervals = [TimeInterval(window.start, window.end)];

        for (final busy in mergedBusy) {
          final nextFree = <TimeInterval>[];
          for (final free in freeIntervals) {
            // Không giao nhau
            if (busy.end <= free.start || busy.start >= free.end) {
              nextFree.add(free);
            } else {
              // Có giao nhau: Cắt thành 2 phần trước và sau
              if (busy.start > free.start) {
                nextFree.add(TimeInterval(free.start, busy.start));
              }
              if (busy.end < free.end) {
                nextFree.add(TimeInterval(busy.end, free.end));
              }
            }
          }
          freeIntervals = nextFree;
        }

        // 4. Chia các khoảng trống lớn thành các slot ôn tập
        for (final interval in freeIntervals) {
          final duration = interval.duration;
          if (duration < 60) continue; // Bỏ qua nếu ít hơn 60 phút

          final actualSlotDuration = min(duration, slotDurationMinutes);
          final slotStart = interval.start;
          final slotEnd = slotStart + actualSlotDuration;

          final startStr = minutesToTime(slotStart);
          final endStr = minutesToTime(slotEnd);
          final slotId = 'slot_${dateKey}_${startStr.replaceAll(':', '')}';

          candidateSlots.add(
            CandidateTimeSlot(
              slotId: slotId,
              date: dateKey,
              startTime: startStr,
              endTime: endStr,
              durationMinutes: actualSlotDuration,
            ),
          );

          // Nếu khoảng trống còn dư >= 75 phút nữa, tạo thêm slot thứ hai
          if (interval.end - slotEnd >= 75) {
            final secondStart = slotEnd + 15; // 15 phút giải lao
            final secondDuration = min(
              interval.end - secondStart,
              slotDurationMinutes,
            );
            if (secondDuration >= 60) {
              final secondEnd = secondStart + secondDuration;
              final s2Str = minutesToTime(secondStart);
              final e2Str = minutesToTime(secondEnd);
              final s2Id = 'slot_${dateKey}_${s2Str.replaceAll(':', '')}';

              candidateSlots.add(
                CandidateTimeSlot(
                  slotId: s2Id,
                  date: dateKey,
                  startTime: s2Str,
                  endTime: e2Str,
                  durationMinutes: secondDuration,
                ),
              );
            }
          }
        }
      }

      curr = curr.add(const Duration(days: 1));
    }

    return candidateSlots;
  }

  /// Kiểm tra xung đột toàn diện cho danh sách các buổi ôn tập được đề xuất
  List<ProposedStudySession> validateSessions({
    required List<ProposedStudySession> sessions,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> existingTasks,
    Map<String, String>? subjectExamDates, // subjectId -> examDate (YYYY-MM-DD)
  }) {
    final validated = <ProposedStudySession>[];

    for (int i = 0; i < sessions.length; i++) {
      final s = sessions[i];
      var hasConflict = false;
      String? message;

      final sessionDate = DateTime.tryParse(s.date);
      if (sessionDate == null) {
        hasConflict = true;
        message = 'Ngày học không đúng định dạng YYYY-MM-DD.';
      } else {
        // 1. Kiểm tra không được xếp sau hoặc trùng ngày thi của môn đó
        if (subjectExamDates != null &&
            subjectExamDates.containsKey(s.subjectId)) {
          final examDateStr = subjectExamDates[s.subjectId]!;
          if (s.date.compareTo(examDateStr) >= 0) {
            hasConflict = true;
            message =
                'Buổi ôn môn "${s.subjectName}" diễn ra vào hoặc sau ngày thi ($examDateStr).';
          }
        }

        // 2. Kiểm tra xung đột với Thời khóa biểu và Công việc hiện có bằng Conflict Service
        if (!hasConflict) {
          final conflictResult = conflictService.checkTaskConflict(
            taskDate: sessionDate,
            startTime: s.startTime,
            endTime: s.endTime,
            fixedSchedules: fixedSchedules,
            occurrences: occurrences,
            existingTasks: existingTasks,
          );

          if (conflictResult.hasConflict) {
            hasConflict = true;
            message = conflictResult.errorMessage;
          }
        }

        // 3. Kiểm tra xung đột với các buổi ôn tập khác trong cùng kế hoạch
        if (!hasConflict) {
          final sStart = timeToMinutes(s.startTime) ?? 0;
          final sEnd = timeToMinutes(s.endTime) ?? 0;

          for (int j = 0; j < i; j++) {
            final prev = validated[j];
            if (prev.date == s.date) {
              final pStart = timeToMinutes(prev.startTime) ?? 0;
              final pEnd = timeToMinutes(prev.endTime) ?? 0;

              if (ScheduleConflictService.isOverlapping(
                sStart,
                sEnd,
                pStart,
                pEnd,
              )) {
                hasConflict = true;
                message =
                    'Trùng giờ với buổi ôn "${prev.title}" (${prev.startTime} - ${prev.endTime}).';
                break;
              }
            }
          }
        }
      }

      validated.add(
        s.copyWith(hasConflict: hasConflict, conflictMessage: message),
      );
    }

    return validated;
  }

  /// Thuật toán đề xuất kế hoạch ngoại tuyến dự phòng (Fallback Offline Study Plan Generator)
  /// Phục vụ khi không có kết nối internet hoặc kiểm thử nội bộ mà không cần gọi API.
  AiStudyPlanResult generateFallbackStudyPlan({
    required List<ExamSubjectInput> subjects,
    required List<CandidateTimeSlot> availableSlots,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> existingTasks,
  }) {
    if (subjects.isEmpty) {
      return AiStudyPlanResult.error('Vui lòng chọn ít nhất một môn thi.');
    }

    if (availableSlots.isEmpty) {
      return AiStudyPlanResult.error(
        'Không tìm thấy khung giờ trống nào trước ngày thi.',
        errorCode: 'NO_AVAILABLE_SLOTS',
      );
    }

    // Sắp xếp môn theo ngày thi gần nhất trước
    final sortedSubjects = List<ExamSubjectInput>.from(subjects)
      ..sort((a, b) => a.examDate.compareTo(b.examDate));

    final sessions = <ProposedStudySession>[];
    final unfulfilled = <UnfulfilledSessionRequest>[];
    final usedSlotIds = <String>{};

    for (final sub in sortedSubjects) {
      // Lọc các slot diễn ra TRƯỚC ngày thi của môn này
      final eligibleSlots = availableSlots.where((s) {
        return !usedSlotIds.contains(s.slotId) &&
            s.date.compareTo(sub.examDate) < 0;
      }).toList();

      final countNeeded = sub.requestedSessions;
      int scheduledCount = 0;

      // Phân bổ cách đều các slot
      if (eligibleSlots.isNotEmpty) {
        final step = max(1, eligibleSlots.length ~/ max(1, countNeeded));
        for (
          int i = 0;
          i < countNeeded && i * step < eligibleSlots.length;
          i++
        ) {
          final slot = eligibleSlots[i * step];
          usedSlotIds.add(slot.slotId);
          scheduledCount++;

          final sessionNum = scheduledCount;
          String title;
          String content;

          if (sessionNum == 1) {
            title = 'Buổi $sessionNum: Ôn tập lý thuyết cốt lõi';
            content =
                'Hệ thống hóa kiến thức trọng tâm, khái niệm cơ bản môn ${sub.subjectName}.';
          } else if (sessionNum == countNeeded) {
            title = 'Buổi $sessionNum: Tổng ôn & luyện đề thi mẫu';
            content =
                'Làm bài tập tổng hợp, rà soát lại các điểm hay nhầm lẫn.';
          } else {
            title = 'Buổi $sessionNum: Luyện giải bài tập dạng $sessionNum';
            content =
                'Thực hành các dạng bài tập điển hình môn ${sub.subjectName}.';
          }

          sessions.add(
            ProposedStudySession(
              id: 'session_${sub.subjectId}_$sessionNum',
              slotId: slot.slotId,
              subjectId: sub.subjectId,
              subjectName: sub.subjectName,
              sessionNumber: sessionNum,
              title: title,
              content: content,
              date: slot.date,
              startTime: slot.startTime,
              endTime: slot.endTime,
              estimatedMinutes: slot.durationMinutes,
              notes: sub.notes ?? '',
            ),
          );
        }
      }

      if (scheduledCount < countNeeded) {
        unfulfilled.add(
          UnfulfilledSessionRequest(
            subjectName: sub.subjectName,
            requestedSessions: countNeeded,
            scheduledSessions: scheduledCount,
            reason: scheduledCount == 0
                ? 'Không còn khung giờ trống nào trước ngày thi (${sub.examDate}).'
                : 'Chỉ có thể bố trí $scheduledCount/$countNeeded buổi do quỹ thời gian trống có hạn.',
          ),
        );
      }
    }

    // Kiểm tra xung đột lại
    final examDates = {for (final s in subjects) s.subjectId: s.examDate};
    final validated = validateSessions(
      sessions: sessions,
      fixedSchedules: fixedSchedules,
      occurrences: occurrences,
      existingTasks: existingTasks,
      subjectExamDates: examDates,
    );

    return AiStudyPlanResult.success(
      planName: 'Kế hoạch ôn thi ${subjects.length} môn',
      overview:
          'Đề xuất phân bổ ${validated.length} buổi ôn tập dựa trên các khung giờ trống khả dụng.',
      sessions: validated,
      unfulfilledRequests: unfulfilled,
    );
  }

  /// Hợp nhất các khoảng thời gian bị chồng lấn
  List<TimeInterval> _mergeIntervals(List<TimeInterval> intervals) {
    if (intervals.isEmpty) return const [];

    final sorted = List<TimeInterval>.from(intervals)
      ..sort((a, b) => a.start.compareTo(b.start));

    final merged = <TimeInterval>[sorted.first];

    for (int i = 1; i < sorted.length; i++) {
      final current = sorted[i];
      final last = merged.last;

      if (current.start <= last.end) {
        // Giao nhau hoặc tiếp giáp: Mở rộng khoảng
        merged[merged.length - 1] = TimeInterval(
          last.start,
          max(last.end, current.end),
        );
      } else {
        merged.add(current);
      }
    }

    return merged;
  }
}
