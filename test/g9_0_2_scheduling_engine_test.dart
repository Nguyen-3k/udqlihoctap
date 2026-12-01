import 'package:flutter_test/flutter_test.dart';

import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/class_schedule_occurrence.dart';
import 'package:exampilot/models/personal_time_block.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/smart_timetable_proposal.dart';
import 'package:exampilot/models/study_session.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/understanding_level.dart';
import 'package:exampilot/services/schedule_conflict_service.dart';
import 'package:exampilot/services/smart_scheduling_engine.dart';

void main() {
  const engine = SmartSchedulingEngine();
  const conflictService = ScheduleConflictService();

  // Mốc thời gian chuẩn: Thứ Hai, 01/12/2026 lúc 08:00 local
  final baseNow = DateTime(2026, 12, 1, 8, 0);

  group('G9.0.2 – SmartSchedulingEngine', () {
    test('1. Không có lịch cố định: phân bổ nhiều buổi và tôn trọng breakGapMinutes', () {
      final task = StudyTask(
        id: 't1',
        title: 'Ôn Giải tích 1',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 150,
        deadline: DateTime(2026, 12, 3, 23, 59),
        priority: TaskPriority.high,
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.proposedSessions.length, greaterThanOrEqualTo(2));
      expect(proposal.totalAllocatedMinutes, 150);
      expect(proposal.unscheduledTasks, isEmpty);

      // Kiểm tra hai đề xuất không chồng nhau và có khoảng nghỉ >= breakGapMinutes (15p)
      for (var i = 0; i < proposal.proposedSessions.length - 1; i++) {
        final a = proposal.proposedSessions[i];
        final b = proposal.proposedSessions[i + 1];
        if (a.scheduledDate == b.scheduledDate) {
          final endA = ScheduleConflictService.parseTimeToMinutes(a.endTime)!;
          final startB = ScheduleConflictService.parseTimeToMinutes(
            b.startTime,
          )!;
          expect(startB - endA, greaterThanOrEqualTo(15));
        }
      }
    });

    test('2. Có lịch cố định: tránh hoàn toàn khung giờ học trên lớp', () {
      // Thứ Hai (weekday=1 -> ExamPilot dayOfWeek = 2? Lưu ý: DateTime(2026,12,1) là Thứ Ba -> weekday=2)
      final fixed = ClassSchedule(
        id: 'cs_1',
        subjectId: 'subj_1',
        subjectName: 'Toán cao cấp',
        dayOfWeek: baseNow.weekday,
        startTime: '07:00',
        endTime: '11:30', // Chặn toàn bộ khung sáng Thứ Ba
      );

      final task = StudyTask(
        id: 't1',
        title: 'Làm bài tập',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 2, 23, 59),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: [fixed],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 60);
      final first = proposal.proposedSessions.first;
      expect(first.scheduledDate, '2026-12-01');
      // Phải đẩy sang buổi chiều (>= 13:00) do buổi sáng đã bị lịch cố định chiếm
      final startMin = ScheduleConflictService.parseTimeToMinutes(
        first.startTime,
      )!;
      expect(startMin, greaterThanOrEqualTo(13 * 60));
    });

    test('3. Có lịch riêng theo ngày (override & cancellation)', () {
      final fixed = ClassSchedule(
        id: 'cs_1',
        subjectId: 'subj_1',
        subjectName: 'Toán cao cấp',
        dayOfWeek: baseNow.weekday,
        startTime: '07:00',
        endTime: '11:30',
      );

      // Buổi học sáng 01/12 được báo nghỉ -> giải phóng khung sáng!
      // Buổi chiều 01/12 có lịch học bù riêng 13:30 - 17:30 -> chặn khung chiều!
      final occs = [
        ClassScheduleOccurrence(
          id: 'occ_cancel',
          scheduleId: 'cs_1',
          subjectId: 'subj_1',
          subjectName: 'Toán cao cấp',
          classDate: '2026-12-01',
          startTime: '07:00',
          endTime: '11:30',
          status: 'cancelled',
          createdAt: baseNow.toIso8601String(),
          updatedAt: baseNow.toIso8601String(),
        ),
        ClassScheduleOccurrence(
          id: 'occ_extra',
          scheduleId: null,
          subjectId: 'subj_2',
          subjectName: 'Lập trình Web',
          classDate: '2026-12-01',
          startTime: '13:30',
          endTime: '17:30',
          status: 'scheduled',
          createdAt: baseNow.toIso8601String(),
          updatedAt: baseNow.toIso8601String(),
        ),
      ];

      final task = StudyTask(
        id: 't1',
        title: 'Ôn buổi sáng được nghỉ',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 1, 18, 0),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: [fixed],
        occurrences: occs,
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 60);
      final s = proposal.proposedSessions.first;
      expect(s.scheduledDate, '2026-12-01');
      final startMin = ScheduleConflictService.parseTimeToMinutes(s.startTime)!;
      expect(startMin, lessThan(11 * 60 + 30));
    });

    test('4. Có lịch thi: chặn giờ thi và không xếp lịch sau thời điểm thi của môn đó', () {
      // Môn subj_1 thi lúc 13:30 ngày 01/12, nhưng task có deadline 05/12
      final exam = ClassScheduleOccurrence(
        id: 'exam_1',
        subjectId: 'subj_1',
        subjectName: 'Toán cao cấp',
        classDate: '2026-12-01',
        startTime: '13:30',
        endTime: '15:30',
        source: 'exam',
        status: 'scheduled',
        createdAt: baseNow.toIso8601String(),
        updatedAt: baseNow.toIso8601String(),
      );

      // Cần 300 phút trước 13:30 ngày 01/12 (sáng 08:05-11:30 chỉ đủ ~205 phút)
      final task = StudyTask(
        id: 't_exam',
        title: 'Ôn thi Toán',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 300,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: [exam],
        now: baseNow,
      );

      // Mọi buổi được xếp phải kết thúc <= 13:30 ngày 01/12
      for (final p in proposal.proposedSessions) {
        expect(p.scheduledDate, '2026-12-01');
        final endMin = ScheduleConflictService.parseTimeToMinutes(p.endTime)!;
        expect(endMin, lessThanOrEqualTo(13 * 60 + 30));
      }
      // Phần dư không thể xếp sau giờ thi phải nằm trong unscheduledTasks
      expect(proposal.unscheduledTasks.length, 1);
      expect(proposal.totalUnallocatedMinutes, greaterThan(0));
    });

    test('5 & 6. Ưu tiên task có deadline gần hơn & hỗ trợ task không có deadline', () {
      final noDeadline = StudyTask(
        id: 't_no_dl',
        title: 'Đọc thêm tài liệu',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        priority: TaskPriority.high,
        deadline: null,
      );
      final farDeadline = StudyTask(
        id: 't_far',
        title: 'Bài tập tuần sau',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        priority: TaskPriority.high,
        deadline: DateTime(2026, 12, 10, 23, 59),
      );
      final nearDeadline = StudyTask(
        id: 't_near',
        title: 'Nộp gấp hôm nay',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        priority: TaskPriority.medium,
        understandingLevel: UnderstandingLevel.notUnderstood,
        deadline: DateTime(2026, 12, 1, 22, 0),
      );

      final proposal = engine.generateProposal(
        tasks: [noDeadline, farDeadline, nearDeadline],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 180);
      // Buổi đầu tiên phải dành cho t_near
      expect(proposal.proposedSessions.first.task.id, 't_near');
      // Cả t_far và t_no_dl đều được xếp lịch
      final scheduledTaskIds = proposal.proposedSessions
          .map((e) => e.task.id)
          .toSet();
      expect(scheduledTaskIds, {'t_near', 't_far', 't_no_dl'});
    });

    test('7. Task đã học một phần: chỉ tính verifiedStudySeconds, bỏ qua break & actualMinutes', () {
      final task = StudyTask(
        id: 't_partial',
        title: 'Học một phần',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 120,
        actualMinutes: 100, // Phải bị bỏ qua!
        deadline: DateTime(2026, 12, 3, 23, 59),
      );

      final studySessions = [
        StudySession(
          id: 'ss_1',
          subjectId: 'subj_1',
          subjectNameSnapshot: 'Toán cao cấp',
          taskId: 't_partial',
          startedAt: baseNow.subtract(const Duration(hours: 2)).toUtc(),
          endedAt: baseNow.subtract(const Duration(hours: 1)).toUtc(),
          lastHeartbeatAt: baseNow.subtract(const Duration(hours: 1)).toUtc(),
          lastStateChangedAt: baseNow
              .subtract(const Duration(hours: 1))
              .toUtc(),
          studyDate: '2026-12-01',
          verifiedStudySeconds: 3600, // Đúng 60 phút học đã xác minh
          accumulatedBreakSeconds: 1800, // 30 phút nghỉ - phải bị bỏ qua!
          status: StudySessionStatus.completed,
        ),
      ];

      final remaining = SmartSchedulingEngine.calculateRemainingMinutes(
        task,
        studySessions,
      );
      expect(remaining, 60); // 120 - 60 = 60

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: studySessions,
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 60);
    });

    test('8 & 9. Task đã hoàn thành & task đã có lịch cụ thể không bị xếp lại, nhưng task có lịch vẫn chặn giờ', () {
      final completedTask = StudyTask(
        id: 't_done',
        title: 'Đã xong',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        status: TaskStatus.completed,
      );
      final scheduledLegacyTask = StudyTask(
        id: 't_legacy',
        title: 'Lịch cũ cố định',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 90,
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:30',
      );
      final newTask = StudyTask(
        id: 't_new',
        title: 'Cần xếp lịch',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 2, 23, 59),
      );

      final proposal = engine.generateProposal(
        tasks: [completedTask, scheduledLegacyTask, newTask],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.proposedSessions.length, 1);
      final p = proposal.proposedSessions.first;
      expect(p.task.id, 't_new');
      // Không được trùng 08:00 - 09:30 của t_legacy
      final startMin = ScheduleConflictService.parseTimeToMinutes(p.startTime)!;
      expect(startMin, greaterThanOrEqualTo(9 * 60 + 30));
    });

    test('10. Không đủ giờ trống: báo cáo phần chưa phân bổ và cảnh báo rõ ràng', () {
      // Cần 300 phút trong cùng ngày 01/12 nhưng maxDailyStudyMinutes = 120
      final task = StudyTask(
        id: 't_heavy',
        title: 'Đồ án lớn',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 300,
        deadline: DateTime(2026, 12, 1, 23, 59),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        config: const SmartSchedulingConfig(maxDailyStudyMinutes: 120),
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 120);
      expect(proposal.totalUnallocatedMinutes, 180);
      expect(proposal.unscheduledTasks.length, 1);
      expect(proposal.warnings, isNotEmpty);
    });

    test('11 & 16. Nhiều task cùng ưu tiên cho kết quả xác định, ổn định khi lặp lại', () {
      final tasks = [
        StudyTask(
          id: 'task_b',
          title: 'Task B',
          subjectId: 'subj_1',
          subject: 'Toán cao cấp',
          estimatedMinutes: 60,
          priority: TaskPriority.medium,
          deadline: DateTime(2026, 12, 5, 20, 0),
        ),
        StudyTask(
          id: 'task_a',
          title: 'Task A',
          subjectId: 'subj_1',
          subject: 'Toán cao cấp',
          estimatedMinutes: 60,
          priority: TaskPriority.medium,
          deadline: DateTime(2026, 12, 5, 20, 0),
        ),
      ];

      final p1 = engine.generateProposal(
        tasks: tasks,
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );
      final p2 = engine.generateProposal(
        tasks: tasks,
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(p1.proposedSessions.length, 2);
      // Tie-breaker theo id tăng dần -> task_a trước task_b
      expect(p1.proposedSessions[0].task.id, 'task_a');
      expect(p1.proposedSessions[1].task.id, 'task_b');

      // Lặp lại với cùng đầu vào phải cho kết quả giống hệt nhau
      expect(
        p1.proposedSessions.map((e) => e.session).toList(),
        equals(p2.proposedSessions.map((e) => e.session).toList()),
      );
    });

    test('13, 14 & 15. Qua ngày, ranh giới 23:59, không xếp vào quá khứ & phản ứng đúng khi đổi ngày hệ thống', () {
      final lateNight = DateTime(2026, 12, 1, 23, 45);
      final task = StudyTask(
        id: 't_night',
        title: 'Học sáng mai',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 4, 23, 59),
      );

      final nightProposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        config: SmartSchedulingConfig(
          studyWindows: [
            StudyTimeWindow.fromTimes('07:00', '11:30'),
            StudyTimeWindow.fromTimes('22:00', '23:59'),
          ],
        ),
        now: lateNight,
      );

      // Lúc 23:45 ngày 01/12 chỉ còn 14 phút tới 23:59 (< 30p) -> phải sang 02/12!
      expect(nightProposal.proposedSessions.length, 1);
      expect(nightProposal.proposedSessions.first.scheduledDate, '2026-12-02');
      expect(nightProposal.proposedSessions.first.startTime, '07:00');

      // Đổi ngày hệ thống sang 02/12 lúc 10:00 -> không tạo buổi trước 10:05 của 02/12
      final nextDayNow = DateTime(2026, 12, 2, 10, 0);
      final nextDayProposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        config: SmartSchedulingConfig(
          studyWindows: [StudyTimeWindow.fromTimes('07:00', '11:30')],
        ),
        now: nextDayNow,
      );
      expect(nextDayProposal.proposedSessions.first.scheduledDate, '2026-12-02');
      final startMin = ScheduleConflictService.parseTimeToMinutes(
        nextDayProposal.proposedSessions.first.startTime,
      )!;
      expect(startMin, greaterThanOrEqualTo(10 * 60 + 5));
    });

    test('17. Kiểm tra lại xung đột trước khi xác nhận lưu phát hiện lịch nền mới chèn vào', () {
      final task = StudyTask(
        id: 't_recheck',
        title: 'Kiểm tra xung đột lần 2',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 3, 23, 59),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );
      expect(proposal.proposedSessions.length, 1);

      // Lần 1 (lúc tạo đề xuất): không xung đột
      final initialConflicts = conflictService.validateProposalConflicts(
        proposal: proposal,
        fixedSchedules: const [],
        occurrences: const [],
      );
      expect(initialConflicts, isEmpty);

      // Giả lập lịch nền thay đổi ngay trước lúc người dùng bấm xác nhận
      final proposed = proposal.proposedSessions.first;
      final newOccurrence = ClassScheduleOccurrence(
        id: 'occ_new_conflict',
        subjectId: 'subj_2',
        subjectName: 'Lịch họp đột xuất',
        classDate: proposed.scheduledDate,
        startTime: proposed.startTime,
        endTime: proposed.endTime,
        createdAt: baseNow.toIso8601String(),
        updatedAt: baseNow.toIso8601String(),
      );

      final recheckConflicts = conflictService.validateProposalConflicts(
        proposal: proposal,
        fixedSchedules: const [],
        occurrences: [newOccurrence],
      );
      expect(recheckConflicts, isNotEmpty);
      expect(recheckConflicts.containsKey(proposed.session.id), isTrue);
    });
  });

  group('G9.0.2-HU – High-Utilization Scheduling', () {
    test('1. Một task 300 phút, deadline 09/12, nhiều khung giờ trống -> phân bổ đủ 300 phút thành nhiều buổi', () {
      final task = StudyTask(
        id: 'hu_1',
        title: 'Ôn thi cuối kỳ Giải tích',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 300,
        deadline: DateTime(2026, 12, 9, 23, 59),
        priority: TaskPriority.high,
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 300);
      expect(proposal.totalUnallocatedMinutes, 0);
      expect(proposal.unscheduledTasks, isEmpty);
      expect(proposal.proposedSessions.length, greaterThanOrEqualTo(4));
      for (final p in proposal.proposedSessions) {
        expect(p.durationMinutes, inInclusiveRange(30, 90));
        expect(p.scheduledDate.compareTo('2026-12-09') <= 0, isTrue);
      }
      // Không vượt maxDailyStudyMinutes (240) trên từng ngày
      final byDay = <String, int>{};
      for (final p in proposal.proposedSessions) {
        byDay[p.scheduledDate] = (byDay[p.scheduledDate] ?? 0) + p.durationMinutes;
      }
      for (final mins in byDay.values) {
        expect(mins, lessThanOrEqualTo(240));
      }
    });

    test('2. Ba task có deadline khác nhau -> ưu tiên deadline gần, không bỏ sót task', () {
      final tEarly = StudyTask(
        id: 'hu_early',
        title: 'Task deadline sớm (03/12)',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 180,
        deadline: DateTime(2026, 12, 3, 23, 59),
        priority: TaskPriority.medium,
      );
      final tMid = StudyTask(
        id: 'hu_mid',
        title: 'Task deadline giữa (05/12)',
        subjectId: 'subj_2',
        subject: 'Cơ sở dữ liệu',
        estimatedMinutes: 180,
        deadline: DateTime(2026, 12, 5, 23, 59),
        priority: TaskPriority.high,
      );
      final tLate = StudyTask(
        id: 'hu_late',
        title: 'Task deadline muộn (08/12)',
        subjectId: 'subj_3',
        subject: 'Mạng máy tính',
        estimatedMinutes: 180,
        deadline: DateTime(2026, 12, 8, 23, 59),
        priority: TaskPriority.low,
      );

      final proposal = engine.generateProposal(
        tasks: [tLate, tMid, tEarly],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 540);
      expect(proposal.totalUnallocatedMinutes, 0);
      expect(proposal.unscheduledTasks, isEmpty);

      // Mỗi task nhận đủ 180 phút và được xếp trước deadline của chính nó
      final allocatedByTask = <String, int>{};
      for (final p in proposal.proposedSessions) {
        allocatedByTask[p.task.id] =
            (allocatedByTask[p.task.id] ?? 0) + p.durationMinutes;
      }
      expect(allocatedByTask['hu_early'], 180);
      expect(allocatedByTask['hu_mid'], 180);
      expect(allocatedByTask['hu_late'], 180);

      // Buổi đầu tiên phải thuộc task deadline sớm nhất (03/12)
      expect(proposal.proposedSessions.first.task.id, 'hu_early');
    });

    test('3. Khối lượng công việc vượt quá thời gian khả dụng -> tận dụng >= 80% thời gian khả dụng & báo phần dư', () {
      // 2 ngày (01/12, 02/12), mỗi ngày có 2 khung: 19:00-20:30 (90m) và 20:45-22:25 (100m) => 190m/ngày => 380m khả dụng
      final config = SmartSchedulingConfig(
        horizonDays: 2,
        minSessionMinutes: 30,
        preferredSessionMinutes: 60,
        maxSessionMinutes: 90,
        breakGapMinutes: 15,
        maxDailyStudyMinutes: 240,
        studyWindows: const [
          StudyTimeWindow(startMinutes: 19 * 60, endMinutes: 20 * 60 + 30),
          StudyTimeWindow(startMinutes: 20 * 60 + 45, endMinutes: 22 * 60 + 25),
        ],
      );

      final task1 = StudyTask(
        id: 'hu_over_1',
        title: 'Đề cương Giải tích',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 360,
        deadline: DateTime(2026, 12, 2, 23, 59),
        priority: TaskPriority.high,
      );
      final task2 = StudyTask(
        id: 'hu_over_2',
        title: 'Đề cương Xác suất',
        subjectId: 'subj_2',
        subject: 'Xác suất',
        estimatedMinutes: 240,
        deadline: DateTime(2026, 12, 2, 23, 59),
        priority: TaskPriority.medium,
      );

      final proposal = engine.generateProposal(
        tasks: [task1, task2],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        config: config,
        now: baseNow,
      );

      const availableWindowMinutes = 380; // (90 + 100) * 2
      final utilization = proposal.totalAllocatedMinutes / availableWindowMinutes;

      // Nhờ slot-packing: mỗi slot 90m -> 90m, 100m -> 90m => 180m/ngày => 360/380 = 94.7%!
      expect(proposal.proposedSessions.length, 4);
      expect(proposal.totalAllocatedMinutes, 360);
      expect(utilization, greaterThanOrEqualTo(0.80));
      expect(proposal.totalUnallocatedMinutes, 240);
      expect(proposal.unscheduledTasks, isNotEmpty);
    });

    test('4. Task đã có 120 phút học thực tế trong tổng 300 phút -> chỉ phân bổ 180 phút còn lại', () {
      final task = StudyTask(
        id: 'hu_verified',
        title: 'Ôn Cấu trúc dữ liệu',
        subjectId: 'subj_1',
        subject: 'CTDL',
        estimatedMinutes: 300,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );

      final completedSession = StudySession(
        id: 'ss_done_120',
        taskId: 'hu_verified',
        subjectId: 'subj_1',
        subjectNameSnapshot: 'CTDL',
        studyDate: '2026-11-30',
        startedAt: baseNow.subtract(const Duration(days: 1, hours: 2)).toUtc(),
        endedAt: baseNow.subtract(const Duration(days: 1)).toUtc(),
        lastHeartbeatAt: baseNow.subtract(const Duration(days: 1)).toUtc(),
        lastStateChangedAt: baseNow.subtract(const Duration(days: 1)).toUtc(),
        status: StudySessionStatus.completed,
        verifiedStudySeconds: 120 * 60,
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: [completedSession],
        fixedSchedules: const [],
        occurrences: const [],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 180);
      expect(proposal.totalUnallocatedMinutes, 0);
      expect(proposal.unscheduledTasks, isEmpty);
    });

    test('5. Có confirmed sessions, lớp học và personal time blocks -> tránh hoàn toàn & không đụng lịch đã xác nhận', () {
      final task = StudyTask(
        id: 'hu_busy',
        title: 'Ôn Cơ sở dữ liệu',
        subjectId: 'subj_1',
        subject: 'CSDL',
        estimatedMinutes: 240,
        deadline: DateTime(2026, 12, 3, 23, 59),
      );

      // Lớp học sáng Thứ Ba (01/12): 07:30 - 11:30
      final fixedClass = ClassSchedule(
        id: 'cs_tue',
        subjectId: 'subj_2',
        subjectName: 'Lập trình',
        dayOfWeek: baseNow.weekday,
        startTime: '07:30',
        endTime: '11:30',
      );

      // PersonalTimeBlock chiều 01/12: 13:00 - 16:00
      final block = PersonalTimeBlock(
        id: 'ptb_1',
        title: 'Họp nhóm',
        date: '2026-12-01',
        startTime: '13:00',
        endTime: '16:00',
        createdAt: baseNow.toUtc(),
        updatedAt: baseNow.toUtc(),
      );

      // Confirmed session tối 01/12: 18:30 - 19:30 (60m đã dùng trong maxDailyStudyMinutes = 240m)
      final confirmed = ScheduledStudySession(
        id: 'ss_conf_1',
        taskId: 'other_task',
        subjectId: 'subj_2',
        scheduledDate: '2026-12-01',
        startTime: '18:30',
        endTime: '19:30',
        status: ScheduledStudySessionStatus.planned,
        source: ScheduledStudySessionSource.manual,
        createdAt: baseNow.toUtc(),
        updatedAt: baseNow.toUtc(),
      );

      final proposal = engine.generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: [fixedClass],
        occurrences: const [],
        confirmedScheduledSessions: [confirmed],
        personalTimeBlocks: [block],
        now: baseNow,
      );

      expect(proposal.totalAllocatedMinutes, 240);
      expect(proposal.totalUnallocatedMinutes, 0);

      // Kiểm tra 0 xung đột với lớp học, personalTimeBlock và confirmedSession
      final conflicts = conflictService.validateProposalConflicts(
        proposal: proposal,
        fixedSchedules: [fixedClass],
        occurrences: const [],
        confirmedSessions: [confirmed],
        personalTimeBlocks: [block],
      );
      expect(conflicts, isEmpty);

      // Ngày 01/12 chỉ được xếp tối đa 240 - 60 = 180 phút
      final dec1Minutes = proposal.proposedSessions
          .where((p) => p.scheduledDate == '2026-12-01')
          .fold<int>(0, (sum, p) => sum + p.durationMinutes);
      expect(dec1Minutes, lessThanOrEqualTo(180));
    });
  });
}
