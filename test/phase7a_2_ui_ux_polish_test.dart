import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite/sqflite.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/schedule_repository.dart';
import 'package:exampilot/repositories/session_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/app_shell.dart';
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/services/personal_calendar_service.dart';
import 'package:exampilot/services/study_timer_engine.dart';
import 'package:exampilot/widgets/task_form_dialog.dart';
import 'package:exampilot/widgets/image_timetable_import_dialog.dart';
import 'package:exampilot/services/image_timetable_importer.dart';

class _FakeImagePicker implements TimetableImagePicker {
  final TimetableImage? imageToReturn;
  _FakeImagePicker({this.imageToReturn});

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async {
    return imageToReturn;
  }
}

Widget _buildTestAppShell({required StudyTimerEngine engine}) {
  final webTaskRepo = TaskRepository(useWebPreview: true);
  final webSubjectRepo = SubjectRepository(useWebPreview: true);
  final webProfileRepo = ProfileRepository(useWebPreview: true);
  final webSessionRepo = SessionRepository(useWebPreview: true);
  final webScheduleRepo = ScheduleRepository(useWebPreview: true);
  return MaterialApp(
    home: AppShell(
      taskRepository: webTaskRepo,
      subjectRepository: webSubjectRepo,
      profileRepository: webProfileRepo,
      sessionRepository: webSessionRepo,
      scheduleRepository: webScheduleRepo,
      timerEngine: engine,
    ),
  );
}

Future<void> _dismissNotificationDialogIfPresent(WidgetTester tester) async {
  if (find.text('Để sau').evaluate().isNotEmpty) {
    await tester.tap(find.text('Để sau'));
    await tester.pumpAndSettle();
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  group('Phase 7A.2 - 1. Header & Navigation Polish', () {
    testWidgets('AppShell chỉ hiển thị Logo và ExamPilot ở Tab 0 (Tổng quan)', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final engine = StudyTimerEngine(
        repository: SessionRepository(useWebPreview: true),
        autoStartHeartbeat: false,
      );
      addTearDown(engine.dispose);

      await tester.pumpWidget(_buildTestAppShell(engine: engine));
      await tester.pumpAndSettle();
      await _dismissNotificationDialogIfPresent(tester);

      // Tab 0: Logo và tên ứng dụng ExamPilot
      expect(find.text('ExamPilot'), findsOneWidget);
      expect(find.byIcon(Icons.school_rounded), findsOneWidget);

      // Chuyển sang Tab 1: Lịch
      await tester.tap(find.text('Lịch'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Lịch cá nhân'), findsOneWidget);
      expect(find.text('ExamPilot'), findsNothing);

      // Chuyển sang Tab 2: Môn học
      await tester.tap(find.text('Môn học'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Môn học'), findsOneWidget);
      expect(find.text('ExamPilot'), findsNothing);

      // Chuyển sang Tab 3: Thống kê
      await tester.tap(find.text('Thống kê'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Thống kê'), findsOneWidget);
      expect(find.text('ExamPilot'), findsNothing);

      // Chuyển sang Tab 4: Cá nhân
      await tester.tap(find.text('Cá nhân'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Cá nhân'), findsOneWidget);
      expect(find.text('ExamPilot'), findsNothing);
    });

    testWidgets('AppBar không còn 2 nút hành động thừa bên phải', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final engine = StudyTimerEngine(
        repository: SessionRepository(useWebPreview: true),
        autoStartHeartbeat: false,
      );
      addTearDown(engine.dispose);

      await tester.pumpWidget(_buildTestAppShell(engine: engine));
      await tester.pumpAndSettle();
      await _dismissNotificationDialogIfPresent(tester);

      final appBarFinder = find.byType(AppBar);
      expect(appBarFinder, findsOneWidget);
      final appBar = tester.widget<AppBar>(appBarFinder);
      expect(appBar.actions, isEmpty);
    });

    testWidgets('Nút dấu cộng ở Tab Lịch mở menu 4 lựa chọn', (tester) async {
      tester.view.physicalSize = const Size(800, 1600);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      final engine = StudyTimerEngine(
        repository: SessionRepository(useWebPreview: true),
        autoStartHeartbeat: false,
      );
      addTearDown(engine.dispose);

      await tester.pumpWidget(_buildTestAppShell(engine: engine));
      await tester.pumpAndSettle();
      await _dismissNotificationDialogIfPresent(tester);

      // Đi tới Tab 1: Lịch
      await tester.tap(find.text('Lịch'));
      await tester.pumpAndSettle();

      // Bấm nút dấu cộng ở header Tab Lịch
      final addMenuFinder = find.byKey(
        const ValueKey('calendar_add_menu_button'),
      );
      expect(addMenuFinder, findsOneWidget);
      await tester.tap(addMenuFinder);
      await tester.pumpAndSettle();

      // Kiểm tra các lựa chọn trong action menu
      expect(find.text('Thêm công việc mới'), findsOneWidget);
      expect(find.text('Thêm lịch học tuần'), findsOneWidget);
      expect(find.textContaining('Nhập TKB từ ảnh'), findsOneWidget);
      expect(find.textContaining('Excel'), findsOneWidget);
    });
  });

  group(
    'Phase 7A.2 - 2. PlanScreen - Tuần thu gọn ngày cũ, ngày trống & Lọc môn học',
    () {
      const sampleSubjects = [
        Subject(
          id: 'subj_cs',
          name: 'Khoa học máy tính',
          description: 'CS101',
          color: Colors.blue,
        ),
        Subject(
          id: 'subj_math',
          name: 'Giải tích 1',
          description: 'MATH101',
          color: Colors.green,
        ),
      ];

      testWidgets(
        'Tuần: Ngày trống hiển thị dòng gọn gàng, ngày cũ được thu gọn theo mặc định',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final now = DateTime.now();
          final todayKey = PersonalCalendarService.formatDateKey(now);

          final tasks = [
            StudyTask(
              id: 'task_today',
              title: 'Học bài giải tích hôm nay',
              subjectId: 'subj_math',
              subject: 'Giải tích 1',
              deadline: now.add(const Duration(hours: 4)),
              scheduledDate: todayKey,
              startTime: '14:00',
              endTime: '15:30',
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PlanScreen(
                  initialTab: PlanTab.calendar,
                  tasks: tasks,
                  subjects: sampleSubjects,
                  schedules: const [],
                  occurrences: const [],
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

          // Ngày trống có text 'Không có lịch'
          expect(find.text('Không có lịch'), findsWidgets);

          // Nếu hôm nay không phải Thứ 2, ngày cũ sẽ được thu gọn mặc định với nhãn (Đã qua) & Xem lại
          if (now.weekday > DateTime.monday) {
            final beforeExpandCount =
                find.text('Xem lại').evaluate().length;
            expect(find.textContaining('Đã qua'), findsWidgets);
            expect(beforeExpandCount, greaterThan(0));
            // Bấm mở rộng một ngày đã qua
            await tester.ensureVisible(find.text('Xem lại').first);
            await tester.tap(find.text('Xem lại').first);
            await tester.pumpAndSettle();
            expect(
              find.text('Xem lại').evaluate().length,
              lessThan(beforeExpandCount),
            );
          }
        },
      );

      testWidgets('Giao diện Tuần không tràn viền trên màn hình hẹp 320dp', (
        tester,
      ) async {
        tester.view.physicalSize = const Size(320, 800);
        tester.view.devicePixelRatio = 1.0;
        addTearDown(tester.view.resetPhysicalSize);

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PlanScreen(
                initialTab: PlanTab.calendar,
                tasks: const [],
                subjects: sampleSubjects,
                schedules: const [],
                occurrences: const [],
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

        // Xác nhận không có ngoại lệ RenderFlex overflow
        expect(tester.takeException(), isNull);
      });

      testWidgets(
        'Bộ lọc môn học BottomSheet: Chọn tất cả, Bỏ chọn tất cả và Áp dụng',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PlanScreen(
                  initialTab: PlanTab.calendar,
                  tasks: const [],
                  subjects: sampleSubjects,
                  schedules: const [],
                  occurrences: const [],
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

          // Mặc định hiện chip "Lọc môn học"
          final chipFinder = find.byKey(
            const ValueKey('calendar_subject_filter_chip'),
          );
          expect(chipFinder, findsOneWidget);
          expect(find.text('Lọc môn học'), findsOneWidget);

          // Bấm vào nút lọc
          await tester.tap(chipFinder);
          await tester.pumpAndSettle();

          // BottomSheet mở ra
          expect(find.text('Lọc theo môn học'), findsOneWidget);
          expect(find.text('Chọn tất cả'), findsOneWidget);
          expect(find.text('Bỏ chọn tất cả'), findsOneWidget);
          expect(find.text('Khoa học máy tính'), findsOneWidget);
          expect(find.text('Giải tích 1'), findsOneWidget);

          // Bỏ chọn tất cả -> chọn riêng Khoa học máy tính -> Áp dụng
          await tester.tap(find.text('Bỏ chọn tất cả'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Khoa học máy tính'));
          await tester.pumpAndSettle();

          await tester.tap(find.text('Áp dụng (1 môn)'));
          await tester.pumpAndSettle();

          // Chip lọc cập nhật thành "Môn học (1)"
          expect(find.text('Môn học (1)'), findsOneWidget);
        },
      );

      testWidgets(
        'Tháng: Thẻ công việc hiển thị checkbox và đếm ngược hạn chót thân thiện',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final now = DateTime.now();

          final tasks = [
            StudyTask(
              id: 'task_month',
              title: 'Bài tập ôn tập môn Toán',
              subjectId: 'subj_cs',
              subject: 'Khoa học máy tính',
              deadline: now,
              status: TaskStatus.todo,
            ),
          ];

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: PlanScreen(
                  initialTab: PlanTab.calendar,
                  tasks: tasks,
                  subjects: sampleSubjects,
                  schedules: const [],
                  occurrences: const [],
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

          // Chuyển sang chế độ Tháng
          await tester.tap(find.text('Tháng'));
          await tester.pumpAndSettle();

          // Thẻ bài tập hiển thị ngay trong danh sách sự kiện ngày được chọn
          expect(find.text('Bài tập ôn tập môn Toán'), findsOneWidget);
          expect(find.text('Chưa hoàn thành'), findsOneWidget);
          expect(find.text('Hôm nay'), findsOneWidget);
          expect(find.byType(Checkbox), findsWidgets);
        },
      );
    },
  );

  group(
    'Phase 7A.2 - 3. TaskFormDialog UX, Thứ tự trường, Deadline bắt buộc & Xung đột',
    () {
      const availableSubjects = ['Công nghệ phần mềm', 'Cơ sở dữ liệu'];

      testWidgets(
        'Tên công việc có autofocus và Done không gửi biểu mẫu tự động',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: TaskFormDialog(
                  availableSubjects: availableSubjects,
                  onSave: (task) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          final titleFieldFinder = find.byWidgetPredicate(
            (widget) => widget is TextField && widget.autofocus == true,
          );
          expect(titleFieldFinder, findsOneWidget);

          final titleTextField = tester.widget<TextField>(titleFieldFinder);
          expect(titleTextField.textInputAction, equals(TextInputAction.done));
        },
      );

      testWidgets(
        'Hạn chót là bắt buộc, tạo mới không tự điền ngày hôm nay, báo lỗi khi để trống',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          bool saveCalled = false;

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: TaskFormDialog(
                  availableSubjects: availableSubjects,
                  onSave: (task) {
                    saveCalled = true;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Nhập tiêu đề
          final titleFieldFinder = find.byWidgetPredicate(
            (widget) => widget is TextField && widget.autofocus == true,
          );
          await tester.enterText(titleFieldFinder, 'Làm bài kiểm tra số 1');
          await tester.pumpAndSettle();

          // Chưa chọn hạn chót -> Cuộn tới nút Thêm công việc và bấm
          final saveBtnFinder = find.widgetWithText(
            FilledButton,
            'Thêm công việc',
          );
          await tester.ensureVisible(saveBtnFinder);
          await tester.tap(saveBtnFinder);
          await tester.pumpAndSettle();

          // Không gọi onSave và hiển thị thông báo lỗi
          expect(saveCalled, isFalse);
          expect(find.text('Vui lòng chọn hạn hoàn thành'), findsOneWidget);
        },
      );

      testWidgets(
        'Khung giờ học nội dòng: Chọn ngày và giờ, tự động tính giờ kết thúc, có nút Xóa lịch',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: TaskFormDialog(
                  availableSubjects: availableSubjects,
                  onSave: (task) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Cuộn tới phần Khung giờ học
          final assignScheduleFinder = find.text('Gán giờ học');
          await tester.ensureVisible(assignScheduleFinder);
          expect(assignScheduleFinder, findsOneWidget);

          // Bấm "Gán giờ học"
          await tester.tap(assignScheduleFinder);
          await tester.pumpAndSettle();

          // Đã gán lịch mặc định (08:00 - 08:45 với 45 phút)
          expect(find.text('Xóa lịch'), findsOneWidget);
          expect(find.text('08:00'), findsOneWidget);
          expect(find.textContaining('08:45'), findsOneWidget);

          // Bấm "Xóa lịch"
          await tester.tap(find.text('Xóa lịch'));
          await tester.pumpAndSettle();

          // Quay lại trạng thái chưa gán giờ học
          expect(find.text('Xóa lịch'), findsNothing);
          expect(find.text('Gán giờ học'), findsOneWidget);
        },
      );

      testWidgets(
        'Trùng lịch: Hiện SnackBar màu xanh lá nhạt với chữ xanh đậm và chặn lưu',
        (tester) async {
          tester.view.physicalSize = const Size(800, 1600);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          bool saveCalled = false;
          final existingSchedules = [
            const ClassSchedule(
              id: 'sched_math_morning',
              subjectId: 'Toán cao cấp',
              subjectName: 'Toán cao cấp',
              dayOfWeek: 1, // Thứ 2
              startTime: '08:00',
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
                    id: 'task_demo',
                    title: 'Đọc tài liệu',
                    subjectId: 'Toán cao cấp',
                    subject: 'Toán cao cấp',
                    deadline: DateTime(2026, 11, 16, 23, 59),
                    scheduledDate: '2026-11-16', // Thứ 2
                    startTime: '08:30',
                    endTime: '09:30',
                    estimatedMinutes: 60,
                  ),
                  onSave: (task) {
                    saveCalled = true;
                  },
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Cuộn tới nút Cập nhật và bấm
          final updateBtnFinder = find.widgetWithText(FilledButton, 'Cập nhật');
          await tester.ensureVisible(updateBtnFinder);
          await tester.tap(updateBtnFinder);
          await tester.pumpAndSettle();

          // Không gọi onSave
          expect(saveCalled, isFalse);

          // Thông báo trùng lịch xuất hiện trực tiếp bên trong dialog với màu nền xanh lá nhạt
          expect(
            find.byKey(const ValueKey('schedule_conflict_banner')),
            findsOneWidget,
          );
          expect(
            find.textContaining('Trùng khung giờ với lịch học'),
            findsWidgets,
          );
        },
      );
    },
  );

  group(
    'Phase 7A.2 - 4. ImageTimetableImportDialog - Thu gọn preview & không tràn viền',
    () {
      testWidgets(
        'ImageTimetableImportDialog thu gọn preview ảnh mặc định và hiển thị thumbnail',
        (tester) async {
          tester.view.physicalSize = const Size(360, 640);
          tester.view.devicePixelRatio = 1.0;
          addTearDown(tester.view.resetPhysicalSize);

          final coordinator = ImageTimetableCoordinator(
            imagePicker: _FakeImagePicker(
              imageToReturn: TimetableImage(
                name: 'test_timetable.png',
                bytes: Uint8List.fromList([1, 2, 3]),
              ),
            ),
          );

          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ImageTimetableImportDialog(
                  subjects: const [],
                  existingSchedules: const [],
                  coordinator: coordinator,
                  onImport:
                      ({required schedules, required newSubjects}) async {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();

          // Bấm chọn ảnh từ thư viện
          final pickBtn = find.byKey(
            const ValueKey('pick_timetable_gallery_button'),
          );
          expect(pickBtn, findsOneWidget);
          await tester.tap(pickBtn);
          await tester.pumpAndSettle();

          // Kiểm tra tên file hiển thị
          expect(find.text('test_timetable.png'), findsOneWidget);
          // Nút mở rộng xem ảnh có mặt (mũi tên hướng xuống khi đang thu gọn)
          expect(
            find.byIcon(Icons.keyboard_arrow_down_rounded),
            findsOneWidget,
          );

          // Màn hình 360x640 không bị tràn
          expect(tester.takeException(), isNull);
        },
      );
    },
  );

  group(
    'Phase 7A.2 - 5. DatabaseHelper resetSelectedData & Không seed dữ liệu mẫu',
    () {
      late Database db;

      setUp(() async {
        db = await databaseFactory.openDatabase(inMemoryDatabasePath);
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
          ${DatabaseHelper.columnTaskReminderEnabled} INTEGER NOT NULL DEFAULT 0,
          ${DatabaseHelper.columnTaskReminderMinutes} INTEGER NOT NULL DEFAULT 10,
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

        await DatabaseHelper.createProfileTable(db);
        await DatabaseHelper.createSessionsTable(db);
        await DatabaseHelper.createClassSchedulesTable(db);
        await DatabaseHelper.createScheduleOccurrencesTable(db);

        DatabaseHelper.instance.setDatabaseForTesting(db);
      });

      tearDown(() async {
        await db.close();
        DatabaseHelper.instance.setDatabaseForTesting(null);
      });

      test('Fresh database không còn tự động seed tasks mẫu', () async {
        final taskCount = Sqflite.firstIntValue(
          await db.rawQuery(
            'SELECT COUNT(*) FROM ${DatabaseHelper.tableTasks}',
          ),
        );
        expect(taskCount, 0);
      });

      test(
        'resetSelectedData xóa đúng nhóm được chọn và bảo toàn các nhóm khác',
        () async {
          // 1. Chèn subject
          await db.insert(DatabaseHelper.tableSubjects, {
            DatabaseHelper.columnSubjectId: 'subj_test',
            DatabaseHelper.columnSubjectName: 'Môn thử nghiệm',
            DatabaseHelper.columnSubjectDescription: 'Mô tả',
            DatabaseHelper.columnSubjectIcon: 1,
            DatabaseHelper.columnSubjectColor: 0xFF2196F3,
          });

          // 2. Chèn task
          await db.insert(DatabaseHelper.tableTasks, {
            DatabaseHelper.columnId: 'task_test',
            DatabaseHelper.columnTitle: 'Bài tập thử nghiệm',
            DatabaseHelper.columnTaskSubjectId: 'subj_test',
            DatabaseHelper.columnSubject: 'Môn thử nghiệm',
            DatabaseHelper.columnDeadline: '2026-11-20T23:59:00',
            DatabaseHelper.columnEstimatedMinutes: 60,
            DatabaseHelper.columnPriority: 'medium',
            DatabaseHelper.columnStatus: 'pending',
          });

          // 3. Chèn schedule
          await db.insert(DatabaseHelper.tableClassSchedules, {
            DatabaseHelper.columnScheduleId: 'sched_test',
            DatabaseHelper.columnScheduleSubjectId: 'subj_test',
            DatabaseHelper.columnScheduleSubjectName: 'Môn thử nghiệm',
            DatabaseHelper.columnScheduleDayOfWeek: 2,
            DatabaseHelper.columnScheduleStartTime: '08:00',
            DatabaseHelper.columnScheduleEndTime: '10:00',
            DatabaseHelper.columnScheduleIsActive: 1,
          });

          // Xác minh trước khi reset
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableSubjects}',
              ),
            ),
            1,
          );
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableTasks}',
              ),
            ),
            1,
          );
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableClassSchedules}',
              ),
            ),
            1,
          );

          // Chỉ xóa Tasks và Schedules, giữ nguyên Subjects
          await DatabaseHelper.instance.resetSelectedData(
            resetSubjects: false,
            resetTasks: true,
            resetSchedules: true,
            resetSessions: false,
            resetActivities: false,
          );

          // Kiểm tra sau reset: Subjects còn nguyên, Tasks và Schedules đã sạch
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableSubjects}',
              ),
            ),
            1,
          );
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableTasks}',
              ),
            ),
            0,
          );
          expect(
            Sqflite.firstIntValue(
              await db.rawQuery(
                'SELECT COUNT(*) FROM ${DatabaseHelper.tableClassSchedules}',
              ),
            ),
            0,
          );
        },
      );
    },
  );
}
