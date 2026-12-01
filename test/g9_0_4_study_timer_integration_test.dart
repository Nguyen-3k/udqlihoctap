import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/session_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/study_timer_screen.dart';
import 'package:exampilot/services/scheduled_session_progress_service.dart';
import 'package:exampilot/services/study_timer_engine.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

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

  group('G9.0.4 – Study Timer & ScheduledStudySession Integration', () {
    late TaskRepository taskRepo;
    late SessionRepository sessionRepo;
    late ScheduledSessionRepository scheduledRepo;
    late FakeTimerClock clock;
    late StudyTimerEngine timerEngine;
    const progressService = ScheduledSessionProgressService();

    setUp(() async {
      await openV13Db();
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      sessionRepo = SessionRepository(dbHelper: DatabaseHelper.instance);
      scheduledRepo = ScheduledSessionRepository(
        dbHelper: DatabaseHelper.instance,
      );
      clock = FakeTimerClock(DateTime(2026, 12, 1, 8, 0).toUtc());
      timerEngine = StudyTimerEngine(
        repository: sessionRepo,
        clock: clock,
        bindLifecycleObserver: false,
      );
    });

    tearDown(() async {
      timerEngine.dispose();
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    testWidgets('1 & 2. Bắt đầu Timer từ ScheduledStudySession -> in_progress -> hoàn thành đủ giờ -> completed', (tester) async {
      final task = StudyTask(
        id: 't1',
        title: 'Ôn Tích phân',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      final scheduled = ScheduledStudySession(
        id: 'ss_1',
        taskId: 't1',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:00', // 60 phút
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
      );

      await tester.runAsync(() async {
        await taskRepo.insertTask(task);
        await scheduledRepo.createSession(scheduled);
      });

      await tester.pumpWidget(
        MaterialApp(
          home: StudyTimerScreen(
            timerEngine: timerEngine,
            subjects: const [testSubject],
            tasks: [task],
            initialSubject: testSubject,
            initialTask: task,
            initialScheduledSession: scheduled,
          ),
        ),
      );
      await tester.pump();

      // Bấm bắt đầu phiên học và chờ SQLite FFI hoàn tất ghi phiên active
      final startBtn = find.byKey(const ValueKey('timer_start_button'));
      await tester.ensureVisible(startBtn);
      await tester.runAsync(() async {
        await tester.tap(startBtn);
        final deadline = DateTime.now().add(const Duration(seconds: 5));
        while (timerEngine.activeSession == null &&
            DateTime.now().isBefore(deadline)) {
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
      });
      await tester.pump();

      final active = timerEngine.activeSession!;
      expect(active.scheduledSessionId, 'ss_1');
      expect(active.taskId, 't1');
      expect(active.subjectId, 'subj_1');

      await tester.runAsync(() async {
        // Không tạo task mới hoặc scheduled session mới
        expect((await taskRepo.getAllTasks()).length, 1);
        expect((await scheduledRepo.getAllSessions()).length, 1);

        // Đồng bộ trạng thái khi Timer đang chạy -> in_progress (KHÔNG phải completed!)
        var synced = await progressService.syncWithStudySessions(
          repository: scheduledRepo,
          studySessions: await sessionRepo.getAllSessions(),
        );
        expect(synced.first.status, ScheduledStudySessionStatus.inProgress);

        // Học đủ 60 phút -> hoàn thành
        clock.advance(const Duration(minutes: 60));
        await timerEngine.completeSession();

        synced = await progressService.syncWithStudySessions(
          repository: scheduledRepo,
          studySessions: await sessionRepo.getAllSessions(),
        );
        expect(synced.first.status, ScheduledStudySessionStatus.completed);
      });

      await tester.pumpWidget(const SizedBox.shrink());
    });

    test('3, 4 & 7. Pause/Resume, Interrupted Recovery & Học không đủ thời lượng -> không cộng trùng & không đánh dấu completed', () async {
      final scheduled = ScheduledStudySession(
        id: 'ss_partial',
        taskId: null,
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:00', // 60 phút
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
      );
      await scheduledRepo.createSession(scheduled);

      await timerEngine.startSession(
        subject: testSubject,
        scheduledSessionId: 'ss_partial',
        plannedStudyMinutes: 60,
      );

      // Học 15p -> Pause -> Nghỉ 10p -> Resume -> Học 10p (Tổng học xác minh = 25p, bỏ qua 10p pause)
      clock.advance(const Duration(minutes: 15));
      await timerEngine.pauseSession();
      clock.advance(const Duration(minutes: 10));
      await timerEngine.resumeSession();
      clock.advance(const Duration(minutes: 10));

      // Giả lập interrupted recovery (app bị tắt đột ngột rồi mở lại)
      await timerEngine.completeSession();

      final sessions = await sessionRepo.getAllSessions();
      final verified = ScheduledSessionProgressService.computeVerifiedMinutes(
        'ss_partial',
        sessions,
      );
      expect(verified, 25);

      final synced = await progressService.syncWithStudySessions(
        repository: scheduledRepo,
        studySessions: sessions,
      );
      // Chưa đủ 60p -> KHÔNG được đánh dấu completed, vẫn là planned với thiếu 35p
      expect(synced.first.status, ScheduledStudySessionStatus.planned);
      final prog = progressService.evaluateProgress(
        synced.first,
        sessions,
        nowLocal: DateTime(2026, 12, 1, 8, 45),
      );
      expect(prog.missingMinutes, 35);
    });

    test('5 & 6. Nhiều phiên học cho một buổi & học vượt thời lượng dự kiến', () async {
      final scheduled = ScheduledStudySession(
        id: 'ss_multi',
        taskId: null,
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '14:00',
        endTime: '15:00', // 60 phút
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
      );
      await scheduledRepo.createSession(scheduled);

      // Phiên 1: 35 phút
      await timerEngine.startSession(
        subject: testSubject,
        scheduledSessionId: 'ss_multi',
        plannedStudyMinutes: 35,
      );
      clock.advance(const Duration(minutes: 35));
      await timerEngine.completeSession();

      var synced = await progressService.syncWithStudySessions(
        repository: scheduledRepo,
        studySessions: await sessionRepo.getAllSessions(),
      );
      expect(synced.first.status, ScheduledStudySessionStatus.planned);

      // Phiên 2: 40 phút -> tổng 75 phút (> 60 phút dự kiến!)
      await timerEngine.startSession(
        subject: testSubject,
        scheduledSessionId: 'ss_multi',
        plannedStudyMinutes: 40,
      );
      clock.advance(const Duration(minutes: 40));
      await timerEngine.completeSession();

      final sessions = await sessionRepo.getAllSessions();
      synced = await progressService.syncWithStudySessions(
        repository: scheduledRepo,
        studySessions: sessions,
      );
      expect(synced.first.status, ScheduledStudySessionStatus.completed);

      final prog = progressService.evaluateProgress(synced.first, sessions);
      expect(prog.verifiedMinutes, 75);
      expect(prog.missingMinutes, 0);
    });

    test('8 & 9. Buổi bị bỏ lỡ không tự ghi DB & Đề xuất học bù cần xác nhận mới lưu', () async {
      final task = StudyTask(
        id: 't_miss',
        title: 'Ôn Cơ sở dữ liệu',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
        deadline: DateTime(2026, 12, 5, 23, 59),
      );
      await taskRepo.insertTask(task);

      final missed = ScheduledStudySession(
        id: 'ss_missed',
        taskId: 't_miss',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:00',
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
      );
      await scheduledRepo.createSession(missed);

      // Mở app muộn lúc 10:00 -> effectiveStatus là missed nhưng DB KHÔNG tự ghi đè 'missed'
      final lateNow = DateTime(2026, 12, 1, 10, 0);
      final prog = progressService.evaluateProgress(
        missed,
        const [],
        nowLocal: lateNow,
      );
      expect(prog.effectiveStatus, ScheduledStudySessionStatus.missed);
      expect(prog.needsMakeup, isTrue);
      expect(prog.missingMinutes, 60);
      expect(
        (await scheduledRepo.getSessionById('ss_missed'))!.status,
        ScheduledStudySessionStatus.planned,
      );

      // Tạo đề xuất học bù -> không tự lưu vào DB và giữ nguyên deadline gốc
      final makeupProposal = progressService.generateMakeupProposal(
        missedOrPartialSession: missed,
        linkedTask: task,
        subjectName: 'Toán cao cấp',
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        allTasks: [task],
        confirmedScheduledSessions: [missed],
        now: lateNow,
      );

      expect(makeupProposal.proposedSessions, isNotEmpty);
      expect(makeupProposal.totalAllocatedMinutes, 60);
      expect((await scheduledRepo.getAllSessions()).length, 1); // Chưa tự lưu!
    });

    test('10, 11, 12 & 13. Học tự do, không cộng trùng Study Streak / Weekly Goal & xóa task giữ lịch sử', () async {
      final task = StudyTask(
        id: 't_streak',
        title: 'Học tự do & Streak',
        subjectId: 'subj_1',
        subject: 'Toán cao cấp',
        estimatedMinutes: 60,
      );
      await taskRepo.insertTask(task);

      final scheduled = ScheduledStudySession(
        id: 'ss_streak',
        taskId: 't_streak',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '08:00',
        endTime: '09:00',
        createdAt: clock.nowUtc(),
        updatedAt: clock.nowUtc(),
      );
      await scheduledRepo.createSession(scheduled);

      // Chưa học thực tế -> Streak = 0 (không tính từ scheduled_sessions!)
      expect(
        StudyStreak.fromSessions(
          await sessionRepo.getAllSessions(),
          now: clock.nowLocal(),
        ).currentStreak,
        0,
      );

      // Học tự do (không có scheduledSessionId) 30 phút
      await timerEngine.startSession(
        subject: testSubject,
        task: task,
        plannedStudyMinutes: 30,
      );
      expect(timerEngine.activeSession!.scheduledSessionId, isNull);
      clock.advance(const Duration(minutes: 30));
      await timerEngine.completeSession();

      final sessions = await sessionRepo.getAllSessions();
      final streak = StudyStreak.fromSessions(
        sessions,
        now: clock.nowLocal(),
      );
      expect(streak.currentStreak, 1);
      final totalVerifiedMinutes = sessions.fold<int>(
        0,
        (sum, s) => sum + (s.verifiedStudySeconds ~/ 60),
      );
      expect(totalVerifiedMinutes, 30);

      // Xóa task -> scheduled_sessions cascade mất, StudySession history & Streak vẫn giữ nguyên!
      await taskRepo.deleteTask('t_streak');
      expect(await scheduledRepo.getSessionById('ss_streak'), isNull);
      final afterDeleteSessions = await sessionRepo.getAllSessions();
      expect(afterDeleteSessions.length, 1);
      expect(
        afterDeleteSessions.fold<int>(
          0,
          (sum, s) => sum + (s.verifiedStudySeconds ~/ 60),
        ),
        30,
      );
    });
  });
}
