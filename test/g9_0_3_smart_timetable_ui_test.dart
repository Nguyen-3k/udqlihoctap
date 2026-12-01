import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/class_schedule_occurrence.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/smart_timetable_proposal.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/services/smart_scheduling_engine.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';

class _FailingBatchRepository extends ScheduledSessionRepository {
  _FailingBatchRepository({required super.dbHelper});

  @override
  Future<List<ScheduledStudySession>> createSessionsBatch(
    List<ScheduledStudySession> sessions,
  ) async {
    throw Exception('Simulated SQLite transaction failure');
  }
}

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final fixedNow = DateTime(2026, 12, 1, 8, 0);

  const testSubject = Subject(
    id: 'subj_1',
    name: 'Toán cao cấp',
    description: '',
    icon: Icons.functions_rounded,
    color: Color(0xFF3B5BDB),
  );

  Future<Database> openV13Db() async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: DatabaseHelper.databaseVersion,
        onConfigure: DatabaseHelper.configureDatabase,
        onCreate: (db, version) =>
            DatabaseHelper.instance.createForTesting(db, version),
      ),
    );
    DatabaseHelper.instance.setDatabaseForTesting(db);
    return db;
  }

  Widget buildPlanScreenHost({
    required List<StudyTask> tasks,
    List<ScheduledStudySession> scheduledSessions = const [],
    List<ClassScheduleOccurrence> occurrences = const [],
    Future<SmartTimetableConfirmResult> Function(
      List<ProposedStudySession> sessions,
      bool replaceExistingSmartPlanned,
    )?
    onConfirm,
  }) {
    return MaterialApp(
      home: Scaffold(
        body: PlanScreen(
          initialTab: PlanTab.calendar,
          tasks: tasks,
          subjects: const [testSubject],
          schedules: const [],
          occurrences: occurrences,
          scheduledSessions: scheduledSessions,
          nowProvider: () => fixedNow,
          onConfirmSmartTimetable: onConfirm,
          onToggleComplete: (_) {},
          onTapTask: (_) {},
          onEditTask: (_) {},
          onDeleteTask: (_) {},
          onAddTask: () {},
        ),
      ),
    );
  }

  group('G9.0.3 – Smart Timetable UI Flow Tests', () {
    testWidgets('1 & 2 & 6. Mở, đóng thiết lập, tạo đề xuất và Hủy -> không ghi dữ liệu', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      int confirmCallCount = 0;
      final task = StudyTask(
        id: 't1',
        title: 'Ôn Giải tích',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 90,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );

      await tester.pumpWidget(
        buildPlanScreenHost(
          tasks: [task],
          onConfirm: (sessions, _) async {
            confirmCallCount++;
            return const SmartTimetableConfirmResult(
              succeeded: true,
              savedCount: 1,
              message: 'ok',
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('smart_timetable_section')), findsOneWidget);

      // Mở Setup Dialog và bấm Hủy -> không ghi gì
      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart_timetable_setup_dialog')), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('setup_cancel_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart_timetable_setup_dialog')), findsNothing);
      expect(confirmCallCount, 0);

      // Mở lại Setup -> Tạo đề xuất -> Mở Preview -> Hủy toàn bộ đề xuất
      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup_generate_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('smart_timetable_preview_dialog')), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('preview_cancel_button')));
      await tester.pumpAndSettle();

      expect(find.byKey(const ValueKey('smart_timetable_preview_dialog')), findsNothing);
      expect(confirmCallCount, 0);
    });

    testWidgets('3, 4, 5 & 7. Sửa buổi, xóa buổi, tạo lại & xác nhận lưu', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      List<ProposedStudySession> saved = [];
      final task = StudyTask(
        id: 't1',
        title: 'Ôn Đại số',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 150,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );

      final existingConfirmed = ScheduledStudySession(
        id: 'old_confirmed_1',
        taskId: 't1',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:00',
        source: ScheduledStudySessionSource.smartTimetable,
        createdAt: fixedNow.toUtc(),
        updatedAt: fixedNow.toUtc(),
      );

      await tester.pumpWidget(
        buildPlanScreenHost(
          tasks: [task],
          scheduledSessions: [existingConfirmed],
          onConfirm: (sessions, replaceOld) async {
            saved = sessions;
            return SmartTimetableConfirmResult(
              succeeded: true,
              savedCount: sessions.length,
              message: 'Đã lưu ${sessions.length} buổi.',
            );
          },
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup_generate_button')));
      await tester.pumpAndSettle();

      // Tạo lại đề xuất không xóa bản cũ và vẫn ở màn hình xem trước
      await tester.tap(find.byKey(const ValueKey('preview_regenerate_button')));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('smart_timetable_preview_dialog')), findsOneWidget);

      // Sửa buổi đầu tiên (đổi thời lượng sang 45 phút)
      final editButtons = find.byTooltip('Sửa buổi');
      expect(editButtons, findsWidgets);
      await tester.tap(editButtons.first);
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('edit_session_duration_dropdown')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('45 phút').last);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('edit_session_apply_button')));
      await tester.pumpAndSettle();
      expect(find.textContaining('(45p)'), findsOneWidget);

      // Xóa buổi thứ hai nếu có > 1 buổi
      final deleteButtons = find.byTooltip('Xóa buổi');
      final beforeDeleteCount = tester.widgetList(deleteButtons).length;
      if (beforeDeleteCount > 1) {
        await tester.tap(deleteButtons.last);
        await tester.pumpAndSettle();
        expect(tester.widgetList(find.byTooltip('Xóa buổi')).length, beforeDeleteCount - 1);
      }

      // Xác nhận lưu
      await tester.tap(find.byKey(const ValueKey('preview_confirm_button')));
      await tester.pumpAndSettle();

      expect(saved, isNotEmpty);
      expect(saved.first.durationMinutes, 45);
    });

    testWidgets('11 & 12. Không đủ giờ trống hiển thị thiếu phút & không có task hợp lệ vô hiệu nút tạo', (tester) async {
      tester.view.physicalSize = const Size(800, 1400);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);

      // 12. Không có task hợp lệ -> nút Tạo đề xuất bị vô hiệu
      await tester.pumpWidget(
        buildPlanScreenHost(
          tasks: [
            StudyTask(
              id: 'done_1',
              title: 'Đã xong',
              subjectId: 'subj_1',
              subject: 'Toán cao cấp',
              status: TaskStatus.completed,
              estimatedMinutes: 60,
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();

      final generateBtn = tester.widget<FilledButton>(
        find.byKey(const ValueKey('setup_generate_button')),
      );
      expect(generateBtn.onPressed, isNull);
      await tester.tap(find.byKey(const ValueKey('setup_cancel_button')));
      await tester.pumpAndSettle();

      // 11. Không đủ giờ trống (hạn ngay 01/12 lúc 09:00, cần 300 phút)
      await tester.pumpWidget(
        buildPlanScreenHost(
          tasks: [
            StudyTask(
              id: 'tight_1',
              title: 'Gấp quá',
              subjectId: 'subj_1',
              subject: 'Toán cao cấp',
              estimatedMinutes: 300,
              deadline: DateTime(2026, 12, 1, 9, 0),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const ValueKey('setup_generate_button')));
      await tester.pumpAndSettle();

      expect(find.textContaining('Chưa xếp được đủ thời lượng'), findsOneWidget);
    });
  });

  group('G9.0.3 – SmartTimetableSaveCoordinator Validation & Atomic Persistence', () {
    late TaskRepository taskRepo;
    late ScheduledSessionRepository schedRepo;
    late SmartTimetableSaveCoordinator coordinator;

    setUp(() async {
      await openV13Db();
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      schedRepo = ScheduledSessionRepository(dbHelper: DatabaseHelper.instance);
      coordinator = SmartTimetableSaveCoordinator(repository: schedRepo);
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    test('8. Chống bấm xác nhận 2 lần đồng thời -> không chèn trùng dữ liệu', () async {
      final task = StudyTask(
        id: 't_double',
        title: 'Chống double click',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      await taskRepo.insertTask(task);

      final proposal = const SmartSchedulingEngine().generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: fixedNow,
      );

      final loaderGate = Completer<void>();
      Future<SmartTimetableFreshContext> slowLoader() async {
        await loaderGate.future;
        return SmartTimetableFreshContext(
          tasks: await taskRepo.getAllTasks(),
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: await schedRepo.getAllSessions(),
          studySessions: const [],
        );
      }

      final f1 = coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: slowLoader,
        now: fixedNow,
      );
      final f2 = coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: slowLoader,
        now: fixedNow,
      );

      loaderGate.complete();
      final results = await Future.wait([f1, f2]);

      expect(results[0].succeeded, isTrue);
      expect(results[1].succeeded, isFalse);
      expect((await schedRepo.getAllSessions()).length, 1);
    });

    test('9. Lịch nền thay đổi trước khi xác nhận -> chặn lưu hoàn toàn', () async {
      final task = StudyTask(
        id: 't_bg',
        title: 'Task xung đột nền',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      await taskRepo.insertTask(task);

      final proposal = const SmartSchedulingEngine().generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: fixedNow,
      );
      final first = proposal.proposedSessions.first;

      // Giả lập lịch họp mới được thêm trước khi bấm xác nhận
      final result = await coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        now: fixedNow,
        loadFreshContext: () async => SmartTimetableFreshContext(
          tasks: [task],
          fixedSchedules: const [],
          occurrences: [
            ClassScheduleOccurrence(
              id: 'occ_new',
              subjectId: 'subj_1',
              subjectName: 'Học bù đột xuất',
              classDate: first.scheduledDate,
              startTime: first.startTime,
              endTime: first.endTime,
              createdAt: fixedNow.toIso8601String(),
              updatedAt: fixedNow.toIso8601String(),
            ),
          ],
          confirmedSessions: const [],
          studySessions: const [],
        ),
      );

      expect(result.succeeded, isFalse);
      expect(await schedRepo.getAllSessions(), isEmpty);
    });

    test('10. Task bị xóa hoặc hoàn thành trước khi xác nhận -> chặn lưu', () async {
      final task = StudyTask(
        id: 't_gone',
        title: 'Task sắp hoàn thành',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      final proposal = const SmartSchedulingEngine().generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: fixedNow,
      );

      // Trường hợp A: Task bị xóa
      final resDeleted = await coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        now: fixedNow,
        loadFreshContext: () async => const SmartTimetableFreshContext(
          tasks: [],
          fixedSchedules: [],
          occurrences: [],
          confirmedSessions: [],
          studySessions: [],
        ),
      );
      expect(resDeleted.succeeded, isFalse);
      expect(resDeleted.message, contains('đã bị xóa'));

      // Trường hợp B: Task đã hoàn thành
      final resCompleted = await coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        now: fixedNow,
        loadFreshContext: () async => SmartTimetableFreshContext(
          tasks: [task.copyWith(status: TaskStatus.completed)],
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: const [],
          studySessions: const [],
        ),
      );
      expect(resCompleted.succeeded, isFalse);
      expect(resCompleted.message, contains('hoàn thành'));
      expect(await schedRepo.getAllSessions(), isEmpty);
    });

    test('13. Lỗi lưu transaction -> không để lại kế hoạch nửa vời', () async {
      final failingRepo = _FailingBatchRepository(
        dbHelper: DatabaseHelper.instance,
      );
      final failingCoordinator = SmartTimetableSaveCoordinator(
        repository: failingRepo,
      );

      final task = StudyTask(
        id: 't_tx_fail',
        title: 'Task lỗi DB',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      await taskRepo.insertTask(task);

      final proposal = const SmartSchedulingEngine().generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        now: fixedNow,
      );

      final res = await failingCoordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        now: fixedNow,
        loadFreshContext: () async => SmartTimetableFreshContext(
          tasks: [task],
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: const [],
          studySessions: const [],
        ),
      );

      expect(res.succeeded, isFalse);
      expect(res.message, contains('Lưu kế hoạch thất bại'));
      expect(await schedRepo.getAllSessions(), isEmpty);
    });
  });
}
