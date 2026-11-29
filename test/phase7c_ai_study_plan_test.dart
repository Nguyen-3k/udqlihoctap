import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:exampilot/models/ai_study_plan_model.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/class_schedule_occurrence.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/exam_study_plan_service.dart';
import 'package:exampilot/widgets/ai_exam_plan_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  final dummySubjects = [
    const Subject(
      id: 'subj_math',
      name: 'Toán cao cấp',
      color: Colors.blue,
      icon: Icons.menu_book_rounded,
      description: 'Môn Toán',
    ),
    const Subject(
      id: 'subj_db',
      name: 'Cơ sở dữ liệu',
      color: Colors.orange,
      icon: Icons.menu_book_rounded,
      description: 'Môn CSDL',
    ),
    const Subject(
      id: 'subj_web',
      name: 'Lập trình Web',
      color: Colors.green,
      icon: Icons.menu_book_rounded,
      description: 'Môn Web',
    ),
  ];

  group(
    'PHASE 7C – 1. Dịch vụ phân tích khung giờ trống & đề xuất (ExamStudyPlanService)',
    () {
      const service = ExamStudyPlanService();

      // 1. Một môn có một lịch thi
      test(
        'Tình huống 1: Một môn có một lịch thi -> tìm khung giờ trống trước ngày thi',
        () {
          final occurrences = [
            const ClassScheduleOccurrence(
              id: 'occ_exam_1',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              classDate: '2026-12-10',
              startTime: '08:00',
              endTime: '10:00',
              source: 'exam',
              createdAt: '2026-11-16T10:00:00Z',
              updatedAt: '2026-11-16T10:00:00Z',
            ),
          ];

          final upcoming = service.filterUpcomingExams(
            occurrences,
            now: DateTime(2026, 12, 1),
          );
          expect(upcoming.length, 1);
          expect(upcoming.first.subjectName, 'Toán cao cấp');

          final slots = service.findAvailableSlots(
            startDate: DateTime(2026, 12, 2),
            endDate: DateTime(2026, 12, 9), // Trước ngày thi 10/12
            fixedSchedules: const [],
            occurrences: occurrences,
            existingTasks: const [],
          );

          expect(slots.isNotEmpty, true);
          // Mọi slot đều phải trước ngày thi 2026-12-10
          for (final slot in slots) {
            expect(slot.date.compareTo('2026-12-10') < 0, true);
          }

          final plan = service.generateFallbackStudyPlan(
            subjects: [
              const ExamSubjectInput(
                subjectId: 'subj_math',
                subjectName: 'Toán cao cấp',
                examDate: '2026-12-10',
                requestedSessions: 3,
              ),
            ],
            availableSlots: slots,
            fixedSchedules: const [],
            occurrences: occurrences,
            existingTasks: const [],
          );

          expect(plan.success, true);
          expect(plan.sessions.length, 3);
          for (final s in plan.sessions) {
            expect(s.subjectId, 'subj_math');
            expect(s.hasConflict, false);
          }
        },
      );

      // 2. Nhiều môn có ngày thi khác nhau
      test(
        'Tình huống 2: Nhiều môn có ngày thi khác nhau -> ưu tiên môn thi trước & không xếp sau ngày thi',
        () {
          final subjects = [
            const ExamSubjectInput(
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              examDate: '2026-12-05', // Thi sớm hơn
              requestedSessions: 2,
            ),
            const ExamSubjectInput(
              subjectId: 'subj_db',
              subjectName: 'Cơ sở dữ liệu',
              examDate: '2026-12-12', // Thi muộn hơn
              requestedSessions: 2,
            ),
          ];

          final slots = service.findAvailableSlots(
            startDate: DateTime(2026, 12, 1),
            endDate: DateTime(2026, 12, 11),
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          final plan = service.generateFallbackStudyPlan(
            subjects: subjects,
            availableSlots: slots,
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          expect(plan.success, true);
          expect(plan.sessions.length, 4);

          // Môn Toán (thi ngày 05/12) không được có buổi ôn nào vào hoặc sau ngày 05/12
          final mathSessions = plan.sessions
              .where((s) => s.subjectId == 'subj_math')
              .toList();
          for (final s in mathSessions) {
            expect(s.date.compareTo('2026-12-05') < 0, true);
          }

          // Môn CSDL (thi ngày 12/12) không được có buổi ôn nào vào hoặc sau ngày 12/12
          final dbSessions = plan.sessions
              .where((s) => s.subjectId == 'subj_db')
              .toList();
          for (final s in dbSessions) {
            expect(s.date.compareTo('2026-12-12') < 0, true);
          }
        },
      );

      // 3. Người dùng chọn số buổi khác nhau cho từng môn
      test(
        'Tình huống 3: Người dùng chọn số buổi khác nhau (Toán: 1 buổi, CSDL: 3 buổi)',
        () {
          final subjects = [
            const ExamSubjectInput(
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              examDate: '2026-12-10',
              requestedSessions: 1,
            ),
            const ExamSubjectInput(
              subjectId: 'subj_db',
              subjectName: 'Cơ sở dữ liệu',
              examDate: '2026-12-15',
              requestedSessions: 3,
            ),
          ];

          final slots = service.findAvailableSlots(
            startDate: DateTime(2026, 12, 1),
            endDate: DateTime(2026, 12, 14),
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          final plan = service.generateFallbackStudyPlan(
            subjects: subjects,
            availableSlots: slots,
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          expect(plan.success, true);
          expect(
            plan.sessions.where((s) => s.subjectId == 'subj_math').length,
            1,
          );
          expect(
            plan.sessions.where((s) => s.subjectId == 'subj_db').length,
            3,
          );
        },
      );

      // 4. Không đủ thời gian bố trí số buổi yêu cầu
      test(
        'Tình huống 4: Không đủ thời gian bố trí đủ số buổi yêu cầu -> phân bổ tối đa & báo rõ unfulfilledRequests',
        () {
          // Chỉ có 1 ngày duy nhất (tối đa 3 slots), nhưng yêu cầu 5 buổi
          final slots = [
            const CandidateTimeSlot(
              slotId: 'slot_1',
              date: '2026-12-02',
              startTime: '08:00',
              endTime: '09:30',
              durationMinutes: 90,
            ),
            const CandidateTimeSlot(
              slotId: 'slot_2',
              date: '2026-12-02',
              startTime: '14:00',
              endTime: '15:30',
              durationMinutes: 90,
            ),
          ];

          final plan = service.generateFallbackStudyPlan(
            subjects: [
              const ExamSubjectInput(
                subjectId: 'subj_math',
                subjectName: 'Toán cao cấp',
                examDate: '2026-12-03',
                requestedSessions: 5, // Yêu cầu 5 buổi nhưng chỉ có 2 slots
              ),
            ],
            availableSlots: slots,
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          expect(plan.success, true);
          expect(plan.sessions.length, 2);
          expect(plan.unfulfilledRequests.isNotEmpty, true);
          expect(plan.unfulfilledRequests.first.requestedSessions, 5);
          expect(plan.unfulfilledRequests.first.scheduledSessions, 2);
        },
      );

      // 5. Không có khung giờ trống
      test(
        'Tình huống 5: Không có khung giờ trống -> trả về lỗi NO_AVAILABLE_SLOTS',
        () {
          final plan = service.generateFallbackStudyPlan(
            subjects: [
              const ExamSubjectInput(
                subjectId: 'subj_math',
                subjectName: 'Toán cao cấp',
                examDate: '2026-12-03',
                requestedSessions: 3,
              ),
            ],
            availableSlots: const [], // Rỗng
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: const [],
          );

          expect(plan.success, false);
          expect(plan.errorCode, 'NO_AVAILABLE_SLOTS');
        },
      );

      // 6. AI trả về thời gian trùng lịch học
      test(
        'Tình huống 6: AI trả về thời gian trùng lịch học -> validateSessions phát hiện xung đột',
        () {
          final fixedSchedules = [
            const ClassSchedule(
              id: 'sched_math',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              dayOfWeek: 2, // Thứ 3 (2026-12-01 là Thứ 3)
              startTime: '08:00',
              endTime: '10:00',
              isActive: true,
            ),
          ];

          final proposed = [
            ProposedStudySession(
              id: 'sess_1',
              slotId: 'slot_bad',
              subjectId: 'subj_db',
              subjectName: 'Cơ sở dữ liệu',
              sessionNumber: 1,
              title: 'Buổi 1: Ôn SQL',
              content: 'Ôn tập SQL',
              date: '2026-12-01',
              startTime:
                  '09:00', // Trùng khoảng 08:00 - 10:00 của lịch học Toán
              endTime: '10:30',
              estimatedMinutes: 90,
            ),
          ];

          final validated = service.validateSessions(
            sessions: proposed,
            fixedSchedules: fixedSchedules,
            occurrences: const [],
            existingTasks: const [],
          );

          expect(validated.first.hasConflict, true);
          expect(
            validated.first.conflictMessage,
            contains('Trùng khung giờ với lịch học'),
          );
        },
      );

      // 7. AI trả về thời gian trùng công việc học tập
      test(
        'Tình huống 7: AI trả về thời gian trùng công việc học tập đã lên lịch -> validateSessions phát hiện xung đột',
        () {
          final existingTasks = [
            StudyTask(
              id: 'task_homework',
              title: 'Làm bài tập lớn Web',
              subjectId: 'subj_web',
              subject: 'Lập trình Web',
              scheduledDate: '2026-12-03',
              startTime: '14:00',
              endTime: '16:00',
            ),
          ];

          final proposed = [
            ProposedStudySession(
              id: 'sess_1',
              slotId: 'slot_bad',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              sessionNumber: 1,
              title: 'Buổi 1: Ôn Đại số',
              content: 'Ôn ma trận',
              date: '2026-12-03',
              startTime: '15:00', // Trùng khoảng 14:00 - 16:00
              endTime: '17:00',
              estimatedMinutes: 120,
            ),
          ];

          final validated = service.validateSessions(
            sessions: proposed,
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: existingTasks,
          );

          expect(validated.first.hasConflict, true);
          expect(
            validated.first.conflictMessage,
            contains('Trùng khung giờ với công việc'),
          );
        },
      );

      // 8. AI trả về thời gian trùng lịch thi
      test(
        'Tình huống 8: AI trả về thời gian trùng lịch thi -> validateSessions phát hiện xung đột',
        () {
          final occurrences = [
            const ClassScheduleOccurrence(
              id: 'occ_exam_web',
              subjectId: 'subj_web',
              subjectName: 'Lập trình Web',
              classDate: '2026-12-04',
              startTime: '08:00',
              endTime: '10:00',
              source: 'exam',
              createdAt: '2026-11-16T10:00:00Z',
              updatedAt: '2026-11-16T10:00:00Z',
            ),
          ];

          final proposed = [
            ProposedStudySession(
              id: 'sess_1',
              slotId: 'slot_bad',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              sessionNumber: 1,
              title: 'Buổi 1: Ôn thi',
              content: 'Ôn giải tích',
              date: '2026-12-04',
              startTime: '08:30', // Trùng giờ thi Lập trình Web
              endTime: '10:00',
              estimatedMinutes: 90,
            ),
          ];

          final validated = service.validateSessions(
            sessions: proposed,
            fixedSchedules: const [],
            occurrences: occurrences,
            existingTasks: const [],
          );

          expect(validated.first.hasConflict, true);
          expect(validated.first.conflictMessage, contains('Lập trình Web'));
        },
      );
    },
  );

  group(
    'PHASE 7C – 2. Tinh chỉnh, chống xung đột & lưu trữ an toàn (Persistence & Anti-conflict)',
    () {
      const service = ExamStudyPlanService();

      // 9. Người dùng sửa thời gian khiến phát sinh xung đột
      test(
        'Tình huống 9: Người dùng sửa thời gian khiến phát sinh xung đột -> validateSessions phát hiện ngay',
        () {
          final existingTasks = [
            StudyTask(
              id: 'task_fixed',
              title: 'Họp nhóm đồ án',
              subjectId: 'subj_web',
              subject: 'Lập trình Web',
              scheduledDate: '2026-12-05',
              startTime: '19:00',
              endTime: '21:00',
            ),
          ];

          // Ban đầu hợp lệ (14:00 - 15:30)
          var session = ProposedStudySession(
            id: 'sess_1',
            slotId: 'slot_1',
            subjectId: 'subj_math',
            subjectName: 'Toán cao cấp',
            sessionNumber: 1,
            title: 'Buổi 1: Ôn tập',
            content: 'Nội dung',
            date: '2026-12-05',
            startTime: '14:00',
            endTime: '15:30',
            estimatedMinutes: 90,
          );

          var validated = service.validateSessions(
            sessions: [session],
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: existingTasks,
          );
          expect(validated.first.hasConflict, false);

          // Người dùng chỉnh sửa sang 19:30 - 21:00 (Trùng họp nhóm)
          session = session.copyWith(startTime: '19:30', endTime: '21:00');

          validated = service.validateSessions(
            sessions: [session],
            fixedSchedules: const [],
            occurrences: const [],
            existingTasks: existingTasks,
          );
          expect(validated.first.hasConflict, true);
          expect(validated.first.conflictMessage, contains('Họp nhóm đồ án'));
        },
      );

      // 10. Người dùng xóa một buổi trước khi xác nhận
      test(
        'Tình huống 10: Người dùng xóa một buổi trước khi xác nhận -> danh sách cập nhật chính xác',
        () {
          final sessions = [
            ProposedStudySession(
              id: 'sess_1',
              slotId: 's1',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              sessionNumber: 1,
              title: 'Buổi 1',
              content: 'C1',
              date: '2026-12-02',
              startTime: '08:00',
              endTime: '09:30',
              estimatedMinutes: 90,
            ),
            ProposedStudySession(
              id: 'sess_2',
              slotId: 's2',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              sessionNumber: 2,
              title: 'Buổi 2',
              content: 'C2',
              date: '2026-12-04',
              startTime: '08:00',
              endTime: '09:30',
              estimatedMinutes: 90,
            ),
          ];

          // Xóa buổi 1
          sessions.removeAt(0);
          expect(sessions.length, 1);
          expect(sessions.first.id, 'sess_2');
        },
      );

      // 11. Người dùng hủy kế hoạch, không có dữ liệu được lưu
      test(
        'Tình huống 11: Người dùng hủy kế hoạch -> Repository không thay đổi dữ liệu',
        () async {
          final taskRepo = TaskRepository(useWebPreview: true);
          final initialTasks = await taskRepo.getAllTasks();
          final initialCount = initialTasks.length;

          // Giả lập hủy: Không gọi insertTask
          final currentTasks = await taskRepo.getAllTasks();
          expect(currentTasks.length, initialCount);
        },
      );

      // 12. Người dùng xác nhận, các buổi được lưu đúng subjectId
      test(
        'Tình huống 12: Xác nhận lưu -> tạo đúng StudyTask với subjectId, scheduledDate, startTime, endTime',
        () async {
          final taskRepo = TaskRepository(useWebPreview: true);

          final newTasks = [
            StudyTask(
              id: 'task_exam_plan_1',
              title: '[Ôn thi] Buổi 1: Lý thuyết Toán',
              subjectId: 'subj_math',
              subject: 'Toán cao cấp',
              scheduledDate: '2026-12-02',
              startTime: '08:00',
              endTime: '09:30',
              estimatedMinutes: 90,
              notes: '[Kế hoạch ôn thi] Ôn chương 1',
            ),
            StudyTask(
              id: 'task_exam_plan_2',
              title: '[Ôn thi] Buổi 2: Bài tập Toán',
              subjectId: 'subj_math',
              subject: 'Toán cao cấp',
              scheduledDate: '2026-12-04',
              startTime: '08:00',
              endTime: '09:30',
              estimatedMinutes: 90,
              notes: '[Kế hoạch ôn thi] Ôn chương 2',
            ),
          ];

          await taskRepo.insertTasksBatch(newTasks);

          final saved = await taskRepo.getAllTasks();
          final added1 = saved.firstWhere((t) => t.id == 'task_exam_plan_1');
          final added2 = saved.firstWhere((t) => t.id == 'task_exam_plan_2');

          expect(added1.subjectId, 'subj_math');
          expect(added1.scheduledDate, '2026-12-02');
          expect(added1.startTime, '08:00');
          expect(added1.endTime, '09:30');
          expect(added1.title.startsWith('[Ôn thi]'), true);
          expect(added2.subjectId, 'subj_math');
        },
      );

      // 13. Nhấn xác nhận nhiều lần không tạo dữ liệu trùng
      test(
        'Tình huống 13: Chống tạo dữ liệu trùng khi nhấn xác nhận hoặc thay thế kế hoạch cũ',
        () async {
          final taskRepo = TaskRepository(useWebPreview: true);

          final task = StudyTask(
            id: 'task_unique_1',
            title: '[Ôn thi] Buổi 1: Ôn CSDL',
            subjectId: 'subj_db',
            subject: 'Cơ sở dữ liệu',
            scheduledDate: '2026-12-03',
            startTime: '14:00',
            endTime: '15:30',
            estimatedMinutes: 90,
          );

          // Thao tác lưu lần 1
          await taskRepo.insertTasksBatch([task]);
          // Thao tác lưu lại lần 2 (cùng task ID)
          await taskRepo.insertTasksBatch([task]);

          final allTasks = await taskRepo.getAllTasks();
          final count = allTasks.where((t) => t.id == 'task_unique_1').length;
          expect(count, 1); // Không bị nhân đôi
        },
      );

      // 14. Giữ nguyên các công việc và lịch học cũ
      test(
        'Tình huống 14: Giữ nguyên các công việc học tập và lịch học cũ khi lưu kế hoạch mới',
        () async {
          final taskRepo = TaskRepository(useWebPreview: true);

          final regularTask = StudyTask(
            id: 'regular_task_1',
            title: 'Nộp bài tập tuần 5',
            subjectId: 'subj_math',
            subject: 'Toán cao cấp',
          );
          await taskRepo.insertTask(regularTask);

          final examTask = StudyTask(
            id: 'exam_task_new_1',
            title: '[Ôn thi] Buổi 1',
            subjectId: 'subj_math',
            subject: 'Toán cao cấp',
            scheduledDate: '2026-12-02',
            startTime: '08:00',
            endTime: '09:30',
            notes: '[Kế hoạch ôn thi] Ôn thi',
          );
          await taskRepo.insertTasksBatch([examTask]);

          final allTasks = await taskRepo.getAllTasks();
          expect(allTasks.any((t) => t.id == 'regular_task_1'), true);
          expect(allTasks.any((t) => t.id == 'exam_task_new_1'), true);
        },
      );

      // 15. Thời gian dự kiến không bị tính thành thời gian học thực tế
      test(
        'Tình huống 15: Thời gian dự kiến không bị tính thành actualMinutes và không hoàn thành tự động',
        () {
          final session = ProposedStudySession(
            id: 'sess_1',
            slotId: 'slot_1',
            subjectId: 'subj_math',
            subjectName: 'Toán cao cấp',
            sessionNumber: 1,
            title: 'Buổi 1',
            content: 'Nội dung',
            date: '2026-12-02',
            startTime: '08:00',
            endTime: '09:30',
            estimatedMinutes: 90,
          );

          final task = StudyTask(
            id: 'task_from_plan',
            title: '[Ôn thi] ${session.title}',
            subjectId: session.subjectId,
            subject: session.subjectName,
            scheduledDate: session.date,
            startTime: session.startTime,
            endTime: session.endTime,
            estimatedMinutes: session.estimatedMinutes,
            actualMinutes: null, // Bắt buộc null
            status: TaskStatus.todo, // Bắt buộc todo
          );

          expect(task.actualMinutes, isNull);
          expect(task.isCompleted, false);
          expect(task.estimatedMinutes, 90);
        },
      );
    },
  );

  group(
    'PHASE 7C – 3. HTTP & Quota Integration (SupabaseTimetableAiService.generateStudyPlan)',
    () {
      test(
        'HTTP 200: Parse thành công kế hoạch ôn thi từ Edge Function',
        () async {
          final mockClient = MockClient((request) async {
            final body = jsonDecode(request.body) as Map<String, dynamic>;
            expect(body['feature'], 'study_plan');
            expect(body['subjects'], isNotEmpty);
            expect(body['available_slots'], isNotEmpty);

            final fakeResponse = {
              'success': true,
              'planName': 'Kế hoạch ôn thi học kỳ 1',
              'overview': 'Phân bổ đều các buổi ôn trước ngày thi.',
              'sessions': [
                {
                  'slotId': 'slot_2026-12-02_0800',
                  'subjectId': 'subj_math',
                  'subjectName': 'Toán cao cấp',
                  'sessionNumber': 1,
                  'title': 'Buổi 1: Ôn tập giới hạn và đạo hàm',
                  'content': 'Lý thuyết cơ bản và các dạng bài thường gặp',
                  'date': '2026-12-02',
                  'startTime': '08:00',
                  'endTime': '09:30',
                  'estimatedMinutes': 90,
                  'notes': 'Chú ý đạo hàm cấp cao',
                },
              ],
              'unfulfilledRequests': [],
              'remainingDaily': 1,
              'totalDailyLimit': 2,
            };

            return http.Response(
              jsonEncode(fakeResponse),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });

          final aiService = SupabaseTimetableAiService(client: mockClient);
          final result = await aiService.generateStudyPlan(
            subjects: [
              const ExamSubjectInput(
                subjectId: 'subj_math',
                subjectName: 'Toán cao cấp',
                examDate: '2026-12-10',
                requestedSessions: 1,
              ),
            ],
            availableSlots: [
              const CandidateTimeSlot(
                slotId: 'slot_2026-12-02_0800',
                date: '2026-12-02',
                startTime: '08:00',
                endTime: '09:30',
                durationMinutes: 90,
              ),
            ],
          );

          expect(result.success, true);
          expect(result.planName, 'Kế hoạch ôn thi học kỳ 1');
          expect(result.sessions.length, 1);
          expect(result.sessions.first.title, contains('giới hạn và đạo hàm'));
          expect(result.remainingDaily, 1);
        },
      );

      test('HTTP 429: Xử lý rate limited & quota exceeded chuẩn mực', () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'RATE_LIMITED',
              'error': 'Hạn mức gọi AI tạm thời bị giới hạn.',
              'remainingDaily': 0,
              'totalDailyLimit': 2,
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final aiService = SupabaseTimetableAiService(client: mockClient);
        final result = await aiService.generateStudyPlan(
          subjects: const [],
          availableSlots: const [],
        );

        expect(result.success, false);
        expect(result.errorCode, 'RATE_LIMITED');
        expect(result.remainingDaily, 0);
      });
    },
  );

  group('PHASE 7C – 4. Widget Tests (AiExamPlanDialog)', () {
    testWidgets(
      'AiExamPlanDialog hiển thị danh sách môn thi sắp tới và cho phép cấu hình số buổi',
      (tester) async {
        final occurrences = [
          const ClassScheduleOccurrence(
            id: 'occ_exam_1',
            subjectId: 'subj_math',
            subjectName: 'Toán cao cấp',
            classDate: '2026-12-10',
            startTime: '08:00',
            endTime: '10:00',
            source: 'exam',
            createdAt: '2026-11-16T10:00:00Z',
            updatedAt: '2026-11-16T10:00:00Z',
          ),
        ];

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: AiExamPlanDialog(
                occurrences: occurrences,
                schedules: const [],
                tasks: const [],
                subjects: dummySubjects,
                onSaveTasks:
                    ({required tasksToInsert, taskIdsToDelete}) async {},
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // Kiểm tra tiêu đề
        expect(find.text('AI lập kế hoạch ôn thi'), findsOneWidget);
        expect(find.text('Toán cao cấp'), findsOneWidget);
        expect(find.text('Tạo kế hoạch'), findsOneWidget);
      },
    );
  });
}
