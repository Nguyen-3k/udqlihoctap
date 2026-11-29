import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/ai_timetable_model.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/class_schedule_occurrence.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/timetable_import_model.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/schedule_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/services/backup_service.dart';
import 'package:exampilot/services/class_period_time_mapper.dart';
import 'package:exampilot/services/personal_calendar_service.dart';
import 'package:exampilot/services/schedule_conflict_service.dart';
import 'package:exampilot/widgets/task_form_dialog.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Phase 7A - 1. Loại bỏ dữ liệu giả mạo & Xử lý dữ liệu AI không đầy đủ', () {
    test(
      'AiTimetableClass.toOccurrence ném StateError nếu thiếu classDate',
      () {
        const item = AiTimetableClass(
          subject: 'Lập trình Flutter',
          startTime: '08:00',
          endTime: '10:00',
        );
        expect(
          () => item.toOccurrence(targetSubjectId: 'subj_flutter'),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'AiTimetableClass.toOccurrence ném StateError nếu thiếu giờ và không có số tiết hợp lệ',
      () {
        const item = AiTimetableClass(
          subject: 'Cơ sở dữ liệu',
          classDate: '2026-11-20',
        );
        expect(
          () => item.toOccurrence(targetSubjectId: 'subj_db'),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'AiTimetableClass.toOccurrence ném StateError nếu giờ bắt đầu >= giờ kết thúc',
      () {
        const item = AiTimetableClass(
          subject: 'Toán rời rạc',
          classDate: '2026-11-20',
          startTime: '10:00',
          endTime: '08:00',
        );
        expect(
          () => item.toOccurrence(targetSubjectId: 'subj_math'),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'ClassPeriodTimeMapper trả về null cho tiết 5 hoặc tiết 6 (không tự bịa giờ)',
      () {
        // Tiết 5 và tiết 6 không có cấu hình chính thức
        expect(ClassPeriodTimeMapper.mapPeriodsToTime(5, 5), isNull);
        expect(ClassPeriodTimeMapper.mapPeriodsToTime(6, 6), isNull);
        expect(ClassPeriodTimeMapper.mapPeriodsToTime(5, 6), isNull);
        expect(ClassPeriodTimeMapper.mapPeriodsToTime(1, 5), isNull);
        expect(ClassPeriodTimeMapper.mapPeriodsToTime(6, 7), isNull);
      },
    );

    test(
      'AiTimetableClass với tiết 5 hoặc 6 ném StateError khi gọi toOccurrence vì không có giờ hợp lệ',
      () {
        const itemPeriod5 = AiTimetableClass(
          subject: 'Môn thử nghiệm',
          classDate: '2026-11-20',
          startPeriod: 5,
          endPeriod: 6,
        );
        expect(itemPeriod5.resolvedStartTime, isNull);
        expect(itemPeriod5.resolvedEndTime, isNull);
        expect(
          () => itemPeriod5.toOccurrence(targetSubjectId: 'subj_test'),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'AiTimetableClass.toOccurrence chuyển đổi thành công khi có tiết học hợp lệ từ ClassPeriodTimeMapper',
      () {
        const item = AiTimetableClass(
          subject: 'Mạng máy tính',
          classDate: '2026-11-20',
          startPeriod: 1,
          endPeriod: 4,
        );
        final occ = item.toOccurrence(targetSubjectId: 'subj_net');
        expect(occ.startTime, '07:00');
        expect(occ.endTime, '10:30');
        expect(occ.classDate, '2026-11-20');
        expect(occ.subjectName, 'Mạng máy tính');
      },
    );

    test(
      'AiTimetableClass.toClassSchedule ném StateError nếu thiếu weekday và không suy ra được từ classDate',
      () {
        const item = AiTimetableClass(
          subject: 'Hệ điều hành',
          startTime: '07:00',
          endTime: '09:00',
        );
        expect(
          () => item.toClassSchedule(targetSubjectId: 'subj_os'),
          throwsA(isA<StateError>()),
        );
      },
    );

    test(
      'ImportedScheduleItem.isValidForOccurrenceSave từ chối khi thiếu ngày hoặc thiếu giờ',
      () {
        final noDate = ImportedScheduleItem(
          rowIndex: 1,
          rawSubjectName: 'Toán',
          matchedSubjectName: 'Toán',
          startTime: '07:00',
          endTime: '09:30',
          classDate: null,
        );
        expect(noDate.isValidForOccurrenceSave, isFalse);

        final noTime = ImportedScheduleItem(
          rowIndex: 2,
          rawSubjectName: 'Toán',
          matchedSubjectName: 'Toán',
          classDate: '2026-11-20',
          startTime: null,
          endTime: null,
        );
        expect(noTime.isValidForOccurrenceSave, isFalse);
      },
    );

    test(
      'ImportedScheduleItem.toOccurrence ném StateError nếu !isValidForOccurrenceSave',
      () {
        final invalidItem = ImportedScheduleItem(
          rowIndex: 2,
          rawSubjectName: 'Toán',
          matchedSubjectName: 'Toán',
          startTime: '10:00',
          endTime: '08:00', // start >= end
        );
        expect(
          () => invalidItem.toOccurrence(targetSubjectId: 'subj_math'),
          throwsA(isA<StateError>()),
        );
      },
    );
  });

  group(
    'Phase 7A - 2. ScheduleConflictService (Kiểm tra xung đột & Thứ tự ưu tiên)',
    () {
      const conflictService = ScheduleConflictService();

      final testDate = DateTime(2026, 11, 16); // Thứ 2

      final fixedSchedules = [
        const ClassSchedule(
          id: 'sched_1',
          subjectId: 'subj_db',
          subjectName: 'Cơ sở dữ liệu',
          dayOfWeek: 1, // Thứ 2
          startTime: '07:00',
          endTime: '10:30',
        ),
        const ClassSchedule(
          id: 'sched_2',
          subjectId: 'subj_ai',
          subjectName: 'Trí tuệ nhân tạo',
          dayOfWeek: 1, // Thứ 2
          startTime: '13:30',
          endTime: '17:00',
        ),
      ];

      test('Tạo task trùng thời khóa biểu: phải bị từ chối', () {
        final result = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '08:00',
          endTime: '09:30',
          fixedSchedules: fixedSchedules,
          occurrences: const [],
        );

        expect(result.hasConflict, isTrue);
        expect(result.conflictType, ConflictType.classSchedule);
        expect(result.conflictingTitle, 'Cơ sở dữ liệu');
        expect(
          result.errorMessage,
          contains('Trùng khung giờ với lịch học môn "Cơ sở dữ liệu"'),
        );
      });

      test(
        'Chỉnh sửa task giữ nguyên giờ: không tự xung đột với chính nó (ignoreTaskId)',
        () {
          final existingTasks = [
            StudyTask(
              id: 'task_current',
              title: 'Đọc sách Toán',
              subject: 'Toán cao cấp',
              scheduledDate: '2026-11-16',
              startTime: '11:00',
              endTime: '12:30',
            ),
          ];

          final result = conflictService.checkTaskConflict(
            taskDate: testDate,
            startTime: '11:00',
            endTime: '12:30',
            fixedSchedules: fixedSchedules,
            occurrences: const [],
            existingTasks: existingTasks,
            ignoreTaskId: 'task_current',
          );

          expect(result.hasConflict, isFalse);
        },
      );

      test('Chỉnh sửa task sang giờ trùng lịch học khác: phải bị từ chối', () {
        final existingTasks = [
          StudyTask(
            id: 'task_editing',
            title: 'Làm bài tập AI',
            subject: 'Trí tuệ nhân tạo',
            scheduledDate: '2026-11-16',
            startTime: '11:00',
            endTime: '12:00',
          ),
        ];

        // Đổi giờ sang 14:00 - 15:30 (trùng với sched_2 Trí tuệ nhân tạo 13:30 - 17:00)
        final result = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '14:00',
          endTime: '15:30',
          fixedSchedules: fixedSchedules,
          occurrences: const [],
          existingTasks: existingTasks,
          ignoreTaskId: 'task_editing',
        );

        expect(result.hasConflict, isTrue);
        expect(result.conflictType, ConflictType.classSchedule);
        expect(result.conflictingTitle, 'Trí tuệ nhân tạo');
      });

      test(
        'Hai khoảng thời gian tiếp xúc đầu mút (Abutting intervals): được phép',
        () {
          // Task 10:30 - 12:00 ngay sau buổi học 07:00 - 10:30
          final resultAfter = conflictService.checkTaskConflict(
            taskDate: testDate,
            startTime: '10:30',
            endTime: '12:00',
            fixedSchedules: fixedSchedules,
            occurrences: const [],
          );
          expect(resultAfter.hasConflict, isFalse);

          // Task 06:00 - 07:00 ngay trước buổi học 07:00 - 10:30
          final resultBefore = conflictService.checkTaskConflict(
            taskDate: testDate,
            startTime: '06:00',
            endTime: '07:00',
            fixedSchedules: fixedSchedules,
            occurrences: const [],
          );
          expect(resultBefore.hasConflict, isFalse);
        },
      );

      test('Lịch học đã hủy (cancelled): không chặn', () {
        final occurrences = [
          ClassScheduleOccurrence(
            id: 'occ_cancelled',
            scheduleId: 'sched_1',
            subjectId: 'subj_db',
            subjectName: 'Cơ sở dữ liệu',
            classDate: '2026-11-16',
            startTime: '07:00',
            endTime: '10:30',
            status: 'cancelled',
            createdAt: '2026-11-15T00:00:00Z',
            updatedAt: '2026-11-15T00:00:00Z',
          ),
        ];

        final result = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '08:00',
          endTime: '09:30',
          fixedSchedules: fixedSchedules,
          occurrences: occurrences,
        );

        // Vì buổi học đã báo nghỉ, task được phép lên lịch
        expect(result.hasConflict, isFalse);
      });

      test('Task chỉ có deadline: không chiếm khung giờ', () {
        final deadlineOnlyTasks = [
          StudyTask(
            id: 'task_deadline',
            title: 'Nộp báo cáo',
            subject: 'Kỹ năng mềm',
            deadline: DateTime(2026, 11, 16, 23, 59),
          ),
        ];

        final result = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '14:00',
          endTime: '16:00',
          fixedSchedules: const [],
          occurrences: const [],
          existingTasks: deadlineOnlyTasks,
        );

        expect(result.hasConflict, isFalse);
      });

      test('Task có giờ bắt đầu >= giờ kết thúc bị từ chối', () {
        final resultEqual = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '08:00',
          endTime: '08:00',
          fixedSchedules: const [],
          occurrences: const [],
        );
        expect(resultEqual.hasConflict, isTrue);

        final resultReversed = conflictService.checkTaskConflict(
          taskDate: testDate,
          startTime: '10:00',
          endTime: '08:00',
          fixedSchedules: const [],
          occurrences: const [],
        );
        expect(resultReversed.hasConflict, isTrue);
      });

      testWidgets(
        'TaskFormDialog kiểm tra xung đột và chặn lưu trước khi ghi CSDL',
        (tester) async {
          bool onSaveCalled = false;

          final existingSchedules = [
            const ClassSchedule(
              id: 's_morning',
              subjectId: 'subj_math',
              subjectName: 'Toán cao cấp',
              dayOfWeek: 1, // Thứ 2
              startTime: '07:00',
              endTime: '10:30',
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: TaskFormDialog(
                  availableSubjects: const ['Toán cao cấp'],
                  existingSchedules: existingSchedules,
                  initialTask: StudyTask(
                    id: 'task_new',
                    title: 'Làm bài tập trùng giờ',
                    subjectId: 'subj_math',
                    subject: 'Toán cao cấp',
                    deadline: DateTime(2026, 11, 16, 23, 59),
                    estimatedMinutes: 60,
                    scheduledDate: '2026-11-16', // Thứ 2
                    startTime: '08:00',
                    endTime: '09:30',
                  ),
                  onSave: (_) {
                    onSaveCalled = true;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Cuộn đến nút Cập nhật và bấm
          final updateBtnFinder = find.widgetWithText(FilledButton, 'Cập nhật');
          await tester.ensureVisible(updateBtnFinder);
          await tester.tap(updateBtnFinder);
          await tester.pumpAndSettle();

          // onSave KHÔNG được gọi vì có xung đột với Toán cao cấp 07:00 - 10:30
          expect(onSaveCalled, isFalse);
          expect(
            find.textContaining(
              'Trùng khung giờ với lịch học môn "Toán cao cấp"',
            ),
            findsWidgets,
          );
        },
      );
    },
  );

  group(
    'Phase 7A - 3. PersonalCalendarService (Tổng hợp sự kiện lịch cá nhân)',
    () {
      const calendarService = PersonalCalendarService();
      final testDate = DateTime(2026, 11, 16); // Thứ 2

      final fixedSchedules = [
        const ClassSchedule(
          id: 'sched_web',
          subjectId: 'subj_web',
          subjectName: 'Lập trình Web',
          dayOfWeek: 1,
          startTime: '07:00',
          endTime: '10:30',
          location: 'P.C101',
          teacher: 'ThS. Nguyễn Văn A',
        ),
      ];

      final tasks = [
        StudyTask(
          id: 'task_scheduled',
          title: 'Thực hành React Native',
          subjectId: 'subj_web',
          subject: 'Lập trình Web',
          scheduledDate: '2026-11-16',
          startTime: '14:00',
          endTime: '16:00',
        ),
        StudyTask(
          id: 'task_deadline',
          title: 'Nộp slide thuyết trình',
          subjectId: 'subj_web',
          subject: 'Lập trình Web',
          deadline: DateTime(2026, 11, 16, 23, 59),
        ),
      ];

      test(
        'getEventsForDate hợp nhất lịch học, công việc có giờ và deadline',
        () {
          final events = calendarService.getEventsForDate(
            date: testDate,
            fixedSchedules: fixedSchedules,
            occurrences: const [],
            tasks: tasks,
          );

          expect(events.length, 3);
          // Deadline ở đầu (isAllDay = true)
          expect(events.first.type, CalendarEventType.taskDeadline);
          expect(events.first.isAllDay, isTrue);

          // Buổi học 07:00
          expect(events[1].type, CalendarEventType.classSchedule);
          expect(events[1].title, 'Lập trình Web');
          expect(events[1].startTime, '07:00');

          // Công việc 14:00
          expect(events[2].type, CalendarEventType.studyTask);
          expect(events[2].title, 'Thực hành React Native');
          expect(events[2].startTime, '14:00');
        },
      );

      test('Lọc theo loại sự kiện', () {
        // Tắt hiển thị Lịch học
        final noClasses = calendarService.getEventsForDate(
          date: testDate,
          fixedSchedules: fixedSchedules,
          occurrences: const [],
          tasks: tasks,
          showClassSchedules: false,
        );
        expect(
          noClasses.any((e) => e.type == CalendarEventType.classSchedule),
          isFalse,
        );
        expect(noClasses.length, 2);

        // Tắt hiển thị Deadline
        final noDeadlines = calendarService.getEventsForDate(
          date: testDate,
          fixedSchedules: fixedSchedules,
          occurrences: const [],
          tasks: tasks,
          showDeadlines: false,
        );
        expect(
          noDeadlines.any((e) => e.type == CalendarEventType.taskDeadline),
          isFalse,
        );
        expect(noDeadlines.length, 2);
      });

      test('getDateIndicatorsForMonth tính toán đúng các chấm chỉ báo', () {
        final indicators = calendarService.getDateIndicatorsForMonth(
          year: 2026,
          month: 11,
          fixedSchedules: fixedSchedules,
          occurrences: const [],
          tasks: tasks,
        );

        final nov16 = indicators['2026-11-16'];
        expect(nov16, isNotNull);
        expect(nov16!.hasSchedule, isTrue);
        expect(nov16.hasTask, isTrue);
        expect(nov16.hasDeadline, isTrue);
        expect(nov16.eventCount, 3);

        final nov17 = indicators['2026-11-17'];
        expect(nov17, isNotNull);
        expect(nov17!.hasAny, isFalse);
      });
    },
  );

  group('Phase 7A - 4. Giao diện PlanScreen & Trải nghiệm Android', () {
    final sampleSubjects = [
      const Subject(
        id: 'subj_web',
        name: 'Lập trình Web',
        description: '',
        color: Colors.blue,
      ),
      const Subject(
        id: 'subj_db',
        name: 'Cơ sở dữ liệu',
        description: '',
        color: Colors.orange,
      ),
    ];

    final today = DateTime.now();
    final todayKey = PersonalCalendarService.formatDateKey(today);

    final sampleTasks = [
      StudyTask(
        id: 't1',
        title: 'Học Vue.js',
        subjectId: 'subj_web',
        subject: 'Lập trình Web',
        scheduledDate: todayKey,
        startTime: '08:00',
        endTime: '10:00',
        deadline: today.add(const Duration(hours: 4)),
      ),
      StudyTask(
        id: 't2',
        title: 'Ôn tập SQL JOIN',
        subjectId: 'subj_db',
        subject: 'Cơ sở dữ liệu',
        deadline: today.add(const Duration(hours: 2)),
      ),
    ];

    final sampleSchedules = [
      ClassSchedule(
        id: 's1',
        subjectId: 'subj_web',
        subjectName: 'Lập trình Web',
        dayOfWeek: today.weekday,
        startTime: '07:00',
        endTime: '10:30',
        location: 'Phòng A101',
        teacher: 'ThS. Hoàng Văn C',
      ),
    ];

    final sampleOccurrences = [
      ClassScheduleOccurrence(
        id: 'occ_cancelled_demo',
        scheduleId: 's1',
        subjectId: 'subj_web',
        subjectName: 'Lập trình Web',
        classDate: todayKey,
        startTime: '07:00',
        endTime: '10:30',
        status: 'cancelled',
        notes: 'Giảng viên bận công tác',
        createdAt: '2026-11-15T00:00:00Z',
        updatedAt: '2026-11-15T00:00:00Z',
      ),
    ];

    testWidgets(
      'PlanScreen hiển thị Lịch cá nhân và các chế độ xem Tuần, Tháng, Ngày',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Lịch cá nhân')),
              body: PlanScreen(
                initialTab: PlanTab.calendar,
                tasks: sampleTasks,
                subjects: sampleSubjects,
                schedules: sampleSchedules,
                onToggleComplete: (_) {},
                onTapTask: (_) {},
                onEditTask: (_) {},
                onDeleteTask: (_) {},
                onAddTask: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Kiểm tra tiêu đề Lịch cá nhân
        expect(find.text('Lịch cá nhân'), findsOneWidget);

        // Kiểm tra các chế độ xem trên SegmentedButton
        expect(find.text('Tuần'), findsOneWidget);
        expect(find.text('Tháng'), findsOneWidget);
        expect(find.text('Ngày'), findsOneWidget);

        // Kiểm tra nút Hôm nay
        expect(find.widgetWithText(TextButton, 'Hôm nay'), findsOneWidget);

        // Chuyển sang Tháng View
        await tester.tap(find.text('Tháng'));
        await tester.pumpAndSettle();
        expect(find.text('T2'), findsOneWidget);
        expect(find.text('CN'), findsOneWidget);

        // Chuyển sang Ngày View
        await tester.tap(find.text('Ngày'));
        await tester.pumpAndSettle();
        expect(find.text('06:00'), findsOneWidget);

        // Chuyển sang Tab Công việc
        await tester.tap(find.text('Công việc (2)'));
        await tester.pumpAndSettle();
        expect(find.text('Học Vue.js'), findsOneWidget);
      },
    );

    testWidgets(
      'PlanScreen responsive trên màn hình siêu hẹp 320dp và 360dp không bị overflow',
      (tester) async {
        // Test trên kích thước 320 x 640 (màn hình nhỏ nhất)
        tester.view.physicalSize = const Size(320 * 2.0, 640 * 2.0);
        tester.view.devicePixelRatio = 2.0;

        addTearDown(() {
          tester.view.resetPhysicalSize();
          tester.view.resetDevicePixelRatio();
        });

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Lịch cá nhân')),
              body: PlanScreen(
                initialTab: PlanTab.calendar,
                tasks: sampleTasks,
                subjects: sampleSubjects,
                schedules: sampleSchedules,
                occurrences: sampleOccurrences,
                onToggleComplete: (_) {},
                onTapTask: (_) {},
                onEditTask: (_) {},
                onDeleteTask: (_) {},
                onAddTask: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Xác minh không có lỗi RenderFlex overflow
        expect(tester.takeException(), isNull);
        expect(find.text('Lịch cá nhân'), findsOneWidget);

        // Test chế độ Ngày trên 320dp
        await tester.tap(find.text('Ngày'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        // Test chế độ Tháng trên 320dp
        await tester.tap(find.text('Tháng'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'PlanScreen hiển thị đúng trạng thái lịch cố định và lịch đã hủy',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              appBar: AppBar(title: const Text('Lịch cá nhân')),
              body: PlanScreen(
                initialTab: PlanTab.calendar,
                tasks: const [],
                subjects: sampleSubjects,
                schedules: sampleSchedules,
                occurrences: sampleOccurrences,
                onToggleComplete: (_) {},
                onTapTask: (_) {},
                onEditTask: (_) {},
                onDeleteTask: (_) {},
                onAddTask: () {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Chuyển sang Ngày View để xem chi tiết buổi học
        await tester.tap(find.text('Ngày'));
        await tester.pumpAndSettle();

        // Kiểm tra nhãn Báo nghỉ hiển thị cho buổi học bị hủy
        expect(find.text('Báo nghỉ'), findsOneWidget);
        expect(find.textContaining('Giảng viên bận công tác'), findsOneWidget);
      },
    );

    testWidgets('PlanScreen lọc môn học qua Subject Filter', (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            appBar: AppBar(title: const Text('Lịch cá nhân')),
            body: PlanScreen(
              initialTab: PlanTab.calendar,
              tasks: sampleTasks,
              subjects: sampleSubjects,
              schedules: sampleSchedules,
              onToggleComplete: (_) {},
              onTapTask: (_) {},
              onEditTask: (_) {},
              onDeleteTask: (_) {},
              onAddTask: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Chuyển sang Tab Công việc để xem rõ tác dụng lọc môn
      await tester.tap(find.text('Công việc (2)'));
      await tester.pumpAndSettle();
      expect(find.text('Học Vue.js'), findsOneWidget);
      expect(find.text('Ôn tập SQL JOIN'), findsOneWidget);

      // Chọn chip "Lập trình Web"
      await tester.tap(find.text('Lập trình Web').first);
      await tester.pumpAndSettle();

      // Khi chọn Lập trình Web, task "Học Vue.js" vẫn hiển thị, task "Ôn tập SQL JOIN" biến mất
      expect(find.text('Học Vue.js'), findsOneWidget);
      expect(find.text('Ôn tập SQL JOIN'), findsNothing);
    });
  });

  group('Phase 7A - 5. Backup & Restore toàn vẹn với SQLite Schema v11', () {
    late Database db;
    late TaskRepository taskRepo;
    late SubjectRepository subjectRepo;
    late ProfileRepository profileRepo;
    late ScheduleRepository scheduleRepo;
    late BackupService backupService;

    setUp(() async {
      db = await databaseFactory.openDatabase(inMemoryDatabasePath);

      // Tạo schema chuẩn v11
      await DatabaseHelper.createProfileTable(db);
      await DatabaseHelper.createClassSchedulesTable(db);
      await DatabaseHelper.createScheduleOccurrencesTable(db);

      await db.execute('''
        CREATE TABLE ${DatabaseHelper.tableSubjects} (
          ${DatabaseHelper.columnSubjectId} TEXT PRIMARY KEY,
          ${DatabaseHelper.columnSubjectName} TEXT NOT NULL,
          ${DatabaseHelper.columnSubjectDescription} TEXT NOT NULL,
          ${DatabaseHelper.columnSubjectIcon} INTEGER NOT NULL,
          ${DatabaseHelper.columnSubjectColor} INTEGER NOT NULL
        )
      ''');

      await db.execute('''
        CREATE TABLE ${DatabaseHelper.tableTasks} (
          ${DatabaseHelper.columnId} TEXT PRIMARY KEY,
          ${DatabaseHelper.columnTitle} TEXT NOT NULL,
          ${DatabaseHelper.columnTaskSubjectId} TEXT NOT NULL,
          ${DatabaseHelper.columnSubject} TEXT NOT NULL,
          ${DatabaseHelper.columnDeadline} TEXT NOT NULL,
          ${DatabaseHelper.columnEstimatedMinutes} INTEGER NOT NULL,
          ${DatabaseHelper.columnActualMinutes} INTEGER,
          ${DatabaseHelper.columnPriority} TEXT NOT NULL,
          ${DatabaseHelper.columnStatus} TEXT NOT NULL,
          ${DatabaseHelper.columnNotes} TEXT NOT NULL DEFAULT '',
          ${DatabaseHelper.columnUnderstandingLevel} TEXT,
          ${DatabaseHelper.columnReviewNotes} TEXT,
          ${DatabaseHelper.columnTaskReminderEnabled} INTEGER DEFAULT 0,
          ${DatabaseHelper.columnTaskReminderMinutes} INTEGER DEFAULT 10,
          ${DatabaseHelper.columnTaskScheduledDate} TEXT,
          ${DatabaseHelper.columnTaskStartTime} TEXT,
          ${DatabaseHelper.columnTaskEndTime} TEXT
        )
      ''');

      await db.execute('''
        CREATE TABLE ${DatabaseHelper.tableActivities} (
          ${DatabaseHelper.columnActivityId} TEXT PRIMARY KEY,
          ${DatabaseHelper.columnActivityDate} TEXT NOT NULL,
          ${DatabaseHelper.columnActivityTaskId} TEXT,
          ${DatabaseHelper.columnActivityCompletedAt} TEXT NOT NULL,
          ${DatabaseHelper.columnActivityActualMinutes} INTEGER DEFAULT 0,
          ${DatabaseHelper.columnActivitySubjectId} TEXT
        )
      ''');

      DatabaseHelper.instance.setDatabaseForTesting(db);
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      subjectRepo = SubjectRepository(dbHelper: DatabaseHelper.instance);
      profileRepo = ProfileRepository(
        dbHelper: DatabaseHelper.instance,
        useWebPreview: false,
      );
      scheduleRepo = ScheduleRepository(
        dbHelper: DatabaseHelper.instance,
        useWebPreview: false,
      );

      backupService = BackupService(
        taskRepository: taskRepo,
        subjectRepository: subjectRepo,
        profileRepository: profileRepo,
        scheduleRepository: scheduleRepo,
        dbHelper: DatabaseHelper.instance,
      );
    });

    tearDown(() async {
      await db.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    test(
      'Toàn bộ luồng Backup/Restore bảo toàn scheduledDate, startTime, endTime, ClassSchedule & Occurrence',
      () async {
        // 1. Thêm môn học
        const testSubject = Subject(
          id: 'subj_flutter_v11',
          name: 'Lập trình Flutter v11',
          description: 'Chuyên đề di động nâng cao',
          icon: Icons.flutter_dash,
          color: Colors.blue,
        );
        await subjectRepo.insertSubject(testSubject);

        // 2. Thêm task có lên lịch cụ thể
        final taskWithSchedule = StudyTask(
          id: 'task_v11_sched',
          title: 'Học Clean Architecture Flutter',
          subjectId: 'subj_flutter_v11',
          subject: 'Lập trình Flutter v11',
          deadline: DateTime(2026, 11, 25, 23, 59),
          estimatedMinutes: 90,
          priority: TaskPriority.high,
          status: TaskStatus.todo,
          notes: 'Thực hành Repository Pattern',
          scheduledDate: '2026-11-20',
          startTime: '14:00',
          endTime: '15:30',
        );
        await taskRepo.insertTask(taskWithSchedule);

        // 3. Thêm ClassSchedule
        const testSchedule = ClassSchedule(
          id: 'sched_v11_1',
          subjectId: 'subj_flutter_v11',
          subjectName: 'Lập trình Flutter v11',
          dayOfWeek: 5, // Thứ 6
          startTime: '07:00',
          endTime: '10:30',
          location: 'Phòng B205',
          teacher: 'TS. Nguyễn Văn B',
        );
        await scheduleRepo.insertSchedule(testSchedule);

        // 4. Thêm ClassScheduleOccurrence
        final testOcc = ClassScheduleOccurrence(
          id: 'occ_v11_1',
          scheduleId: 'sched_v11_1',
          subjectId: 'subj_flutter_v11',
          subjectName: 'Lập trình Flutter v11',
          classDate: '2026-11-20',
          startTime: '07:00',
          endTime: '10:30',
          startPeriod: 1,
          endPeriod: 4,
          teacher: 'TS. Nguyễn Văn B',
          location: 'Phòng B205',
          status: 'scheduled',
          source: 'image_import',
          createdAt: DateTime.now().toIso8601String(),
          updatedAt: DateTime.now().toIso8601String(),
        );
        await scheduleRepo.insertOccurrence(testOcc);

        // 5. Tạo Backup Data
        final backupData = await backupService.createBackupData();
        expect(backupData['formatVersion'], 1);
        final dataBlock = backupData['data'] as Map<String, dynamic>;
        final tasksExported = dataBlock['tasks'] as List;
        expect(tasksExported.length, 1);
        expect(tasksExported.first['scheduled_date'], '2026-11-20');
        expect(tasksExported.first['start_time'], '14:00');
        expect(tasksExported.first['end_time'], '15:30');

        // 6. Xóa sạch dữ liệu trong database
        await db.delete(DatabaseHelper.tableTasks);
        await db.delete(DatabaseHelper.tableSubjects);
        await db.delete(DatabaseHelper.tableClassSchedules);
        await db.delete(DatabaseHelper.tableScheduleOccurrences);

        final emptyTasks = await taskRepo.getAllTasks();
        expect(emptyTasks, isEmpty);

        // 7. Khôi phục từ Backup Data
        await backupService.restoreBackup(backupData);

        // 8. Xác minh tính toàn vẹn sau khi Restore
        final restoredTasks = await taskRepo.getAllTasks();
        expect(restoredTasks.length, 1);
        final rTask = restoredTasks.first;
        expect(rTask.id, 'task_v11_sched');
        expect(rTask.title, 'Học Clean Architecture Flutter');
        expect(rTask.scheduledDate, '2026-11-20');
        expect(rTask.startTime, '14:00');
        expect(rTask.endTime, '15:30');
        expect(rTask.hasScheduledTime, isTrue);

        final restoredSchedules = await scheduleRepo.getAllSchedules();
        expect(restoredSchedules.length, 1);
        expect(restoredSchedules.first.id, 'sched_v11_1');
        expect(restoredSchedules.first.subjectName, 'Lập trình Flutter v11');
        expect(restoredSchedules.first.teacher, 'TS. Nguyễn Văn B');

        final restoredOccurrences = await scheduleRepo.getAllOccurrences();
        expect(restoredOccurrences.length, 1);
        expect(restoredOccurrences.first.id, 'occ_v11_1');
        expect(restoredOccurrences.first.classDate, '2026-11-20');
        expect(restoredOccurrences.first.startTime, '07:00');
        expect(restoredOccurrences.first.endTime, '10:30');
      },
    );

    test(
      'Tương thích ngược: Restore bản sao lưu cũ (không có scheduledDate/startTime/endTime) thành công',
      () async {
        // Dữ liệu sao lưu từ phiên bản cũ (v8 / v10) không có 3 cột mới
        final legacyTasks = [
          {
            'id': 'task_legacy_1',
            'title': 'Đọc sách Lịch sử Đảng',
            'subject_id': 'subj_hist',
            'subject': 'Lịch sử Đảng',
            'deadline': '2026-11-20T23:59:00.000',
            'estimated_minutes': 45,
            'actual_minutes': null,
            'priority': 'medium',
            'status': 'todo',
            'notes': 'Chương 2',
            'understanding_level': null,
            'review_notes': null,
            'reminder_enabled': 0,
            'reminder_minutes': 10,
            // Không có scheduled_date, start_time, end_time
          },
        ];

        final legacySubjects = [
          {
            'id': 'subj_hist',
            'name': 'Lịch sử Đảng',
            'description': 'Lý luận chính trị',
            'icon_code': 0xe3ae,
            'color_value': 0xffe11d48,
          },
        ];

        final dataBlock = {
          'profile': const UserProfile(name: 'Sinh viên cũ').toMap(),
          'subjects': legacySubjects,
          'tasks': legacyTasks,
          'activities': [],
          'schedules': [],
          'occurrences': [],
        };

        final canonicalJson = jsonEncode(dataBlock);
        final checksum = BackupService.computeChecksum(canonicalJson);

        final legacyBackupMap = {
          'app': BackupService.appIdentifier,
          'formatVersion': 1,
          'appVersion': '0.9.0',
          'createdAt': '2026-01-01T00:00:00.000',
          'metadata': {
            'totalSubjects': 1,
            'totalTasks': 1,
            'totalActivities': 0,
            'totalSchedules': 0,
            'totalOccurrences': 0,
          },
          'data': dataBlock,
          'checksum': checksum,
        };

        // Thực hiện khôi phục
        await backupService.restoreBackup(legacyBackupMap);

        // Kiểm tra task được nạp thành công và có giá trị null an toàn cho các trường mới
        final restoredTasks = await taskRepo.getAllTasks();
        expect(restoredTasks.length, 1);
        final t = restoredTasks.first;
        expect(t.id, 'task_legacy_1');
        expect(t.title, 'Đọc sách Lịch sử Đảng');
        expect(t.scheduledDate, isNull);
        expect(t.startTime, isNull);
        expect(t.endTime, isNull);
        expect(t.hasScheduledTime, isFalse);
      },
    );
  });
}
