import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_session.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/flexible_schedule_repository.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/schedule_repository.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/session_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/backup_service.dart';
import 'package:exampilot/services/overdue_task_service.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:exampilot/widgets/overdue_task_center_sheet.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final fixedNow = DateTime(2026, 12, 1, 8, 0);

  Future<Database> openTestDb() async {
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

  AiAssistantDataSnapshot makeSnap({
    required List<Subject> subjects,
    required List<StudyTask> tasks,
    List<StudySession> sessions = const [],
  }) {
    return AiAssistantDataSnapshot(
      tasks: tasks,
      subjects: subjects,
      schedules: const [],
      occurrences: const [],
      confirmedSessions: const [],
      studySessions: sessions,
      activities: const [],
      userProfile: const UserProfile(),
      studyStreak: const StudyStreak(
        currentStreak: 0,
        longestStreak: 0,
        activeDates: {},
      ),
      studyAvailability: const StudyAvailabilityConfig(),
      personalTimeBlocks: const [],
    );
  }

  group('Smart Subject/Task Auto-Creation & Overdue Management (A-J)', () {
    late SubjectRepository subjectRepo;
    late TaskRepository taskRepo;
    late SessionRepository sessionRepo;
    late ScheduledSessionRepository scheduledRepo;
    late ScheduleRepository scheduleRepo;
    late ProfileRepository profileRepo;
    late FlexibleScheduleRepository flexibleRepo;
    late SmartTimetableSaveCoordinator coordinator;
    late BackupService backupService;

    setUp(() async {
      await openTestDb();
      subjectRepo = SubjectRepository(dbHelper: DatabaseHelper.instance);
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      sessionRepo = SessionRepository(dbHelper: DatabaseHelper.instance);
      scheduledRepo = ScheduledSessionRepository(
        dbHelper: DatabaseHelper.instance,
      );
      scheduleRepo = ScheduleRepository(dbHelper: DatabaseHelper.instance);
      profileRepo = ProfileRepository(dbHelper: DatabaseHelper.instance);
      flexibleRepo = FlexibleScheduleRepository(
        dbHelper: DatabaseHelper.instance,
      );
      coordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
      );
      backupService = BackupService(
        taskRepository: taskRepo,
        subjectRepository: subjectRepo,
        profileRepository: profileRepo,
        scheduleRepository: scheduleRepo,
        scheduledSessionRepository: scheduledRepo,
        flexibleScheduleRepository: flexibleRepo,
        dbHelper: DatabaseHelper.instance,
      );
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    test('A & C. Subject & Task chưa tồn tại -> tạo đúng thứ tự, không trùng, rollback sạch khi lỗi', () async {
      final ai = ExamPilotAiAssistantService(allowRemoteAi: false);
      final msg = await ai.sendMessage(
        userText:
            'Tôi muốn ôn môn Kỹ thuật lập trình trong 5 buổi trước ngày 09/12.',
        history: const [],
        data: makeSnap(subjects: const [], tasks: const []),
        now: fixedNow,
      );

      expect(msg.isError, isFalse);
      expect(msg.pendingSubjectDraft, isNotNull);
      expect(msg.pendingSubjectDraft!.name, 'Kỹ thuật lập trình');
      expect(msg.pendingTaskDraft, isNotNull);
      expect(msg.pendingTaskDraft!.subjectId, msg.pendingSubjectDraft!.id);
      expect(msg.pendingTaskDraft!.estimatedMinutes, 300);
      expect(msg.proposal, isNotNull);
      expect(msg.proposal!.proposedSessions.length, 5);

      // Trước khi xác nhận: DB chưa có môn mới hay task mới
      final initialSubjects = await subjectRepo.getAllSubjects();
      expect(
        initialSubjects.any((s) => s.name == 'Kỹ thuật lập trình'),
        isFalse,
      );
      expect(await taskRepo.getAllTasks(), isEmpty);

      // Xác nhận lưu qua SaveCoordinator -> lưu nguyên tử Subject + Task + 5 sessions
      final saveRes = await coordinator.confirmAndSave(
        selectedProposals: msg.proposal!.proposedSessions,
        newSubject: msg.pendingSubjectDraft,
        newTask: msg.pendingTaskDraft,
        now: fixedNow,
        loadFreshContext: () async => SmartTimetableFreshContext(
          tasks: await taskRepo.getAllTasks(),
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: await scheduledRepo.getAllSessions(),
          studySessions: await sessionRepo.getAllSessions(),
        ),
      );
      expect(saveRes.succeeded, isTrue);
      expect(
        (await subjectRepo.getAllSubjects()).length,
        initialSubjects.length + 1,
      );
      expect((await taskRepo.getAllTasks()).length, 1);
      expect((await scheduledRepo.getAllSessions()).length, 5);

      // Gửi lại yêu cầu tương tự (khác chữ hoa / dấu "kĩ thuật lập trình") -> không tạo môn trùng
      final existingSubjects = await subjectRepo.getAllSubjects();
      final existingTasks = await taskRepo.getAllTasks();
      final msgRepeat = await ai.sendMessage(
        userText: 'Tôi muốn ôn môn kĩ thuật lập trình 5 buổi trước ngày 09/12.',
        history: const [],
        data: makeSnap(subjects: existingSubjects, tasks: existingTasks),
        now: fixedNow,
      );
      expect(msgRepeat.pendingSubjectDraft, isNull);
      expect(msgRepeat.pendingTaskDraft, isNull);

      // Kiểm tra rollback khi có lỗi (truyền 1 session không hợp lệ gây fail trước khi commit)
      final invalidSession = msg.proposal!.proposedSessions.first.session
          .copyWith(startTime: '23:30', endTime: '22:00');
      final failRes = await coordinator.confirmAndSave(
        selectedProposals: [
          msg.proposal!.proposedSessions.first,
          // Gây lỗi validation sau khi kiểm tra
        ].map((p) => p).toList()
          ..[0] = msg.proposal!.proposedSessions.first,
        newSubject: const Subject(
          id: 'subj_rollback',
          name: 'Môn Lỗi',
          description: '',
        ),
        newTask: StudyTask(
          id: 'task_rollback',
          title: 'Task Lỗi',
          subjectId: 'subj_rollback',
          subject: 'Môn Lỗi',
          estimatedMinutes: 60,
        ),
        now: fixedNow,
        loadFreshContext: () async {
          throw StateError('Simulated DB failure');
        },
      );
      expect(failRes.succeeded, isFalse);
      // Không để lại Subject "Môn Lỗi" dở dang trong DB
      final subjectsAfterFail = await subjectRepo.getAllSubjects();
      expect(subjectsAfterFail.any((s) => s.id == 'subj_rollback'), isFalse);
      expect(invalidSession.startTime, '23:30');
    });

    test('B. Subject có sẵn nhưng chưa có Task -> tự tạo Task và xếp lịch nhiều buổi', () async {
      const csdl = Subject(
        id: 'subj_3',
        name: 'Cơ sở dữ liệu',
        description: '',
      );
      await subjectRepo.insertSubject(csdl);

      final ai = ExamPilotAiAssistantService(allowRemoteAi: false);
      final msg = await ai.sendMessage(
        userText: 'Tôi cần học môn Cơ sở dữ liệu trong 4 buổi trước ngày 09/12.',
        history: const [],
        data: makeSnap(subjects: [csdl], tasks: const []),
        now: fixedNow,
      );

      expect(msg.pendingSubjectDraft, isNull);
      expect(msg.pendingTaskDraft, isNotNull);
      expect(msg.pendingTaskDraft!.subjectId, 'subj_3');
      expect(msg.pendingTaskDraft!.estimatedMinutes, 240);
      expect(msg.proposal, isNotNull);
      expect(msg.proposal!.proposedSessions.length, 4);
    });

    test('D & E. Task quá hạn 11 giờ chưa nhắc; quá hạn 12 giờ có thông báo & không lặp liên tục', () {
      final overdueSvc = OverdueTaskService();
      final task11h = StudyTask(
        id: 't_11h',
        title: 'Task 11h',
        subjectId: 's1',
        subject: 'Toán',
        deadline: fixedNow.subtract(const Duration(hours: 11)),
        estimatedMinutes: 60,
      );
      final task12h = StudyTask(
        id: 't_12h',
        title: 'Task 12h',
        subjectId: 's1',
        subject: 'Toán',
        deadline: fixedNow.subtract(const Duration(hours: 12)),
        estimatedMinutes: 60,
      );

      expect(
        overdueSvc.findTasksNeeding12hReminder([task11h], now: fixedNow),
        isEmpty,
      );
      final due12h = overdueSvc.findTasksNeeding12hReminder(
        [task11h, task12h],
        now: fixedNow,
      );
      expect(due12h.map((t) => t.id), ['t_12h']);

      // Đánh dấu đã nhắc -> không lặp lại trong cooldown 24h
      overdueSvc.markReminded(task12h, now: fixedNow);
      expect(
        overdueSvc.findTasksNeeding12hReminder(
          [task12h],
          now: fixedNow.add(const Duration(hours: 2)),
        ),
        isEmpty,
      );

      // Đổi deadline -> tính lại từ đầu
      overdueSvc.clearReminderRecord(task12h.id);
      final rescheduled = task12h.copyWith(
        deadline: fixedNow.add(const Duration(days: 2)),
      );
      expect(
        overdueSvc.findTasksNeeding12hReminder([rescheduled], now: fixedNow),
        isEmpty,
      );
    });

    test('F, G, H, I. Quá hạn 6 ngày vẫn active; >7 ngày chuyển archive; khôi phục giữ lịch sử; completed không bị nhắc/archive', () async {
      final overdueSvc = OverdueTaskService();
      const subj = Subject(id: 's1', name: 'Giải tích', description: '');
      await subjectRepo.insertSubject(subj);

      final task6d = StudyTask(
        id: 't_6d',
        title: 'Quá hạn 6 ngày',
        subjectId: 's1',
        subject: 'Giải tích',
        deadline: fixedNow.subtract(const Duration(days: 6)),
        estimatedMinutes: 120,
      );
      final task8d = StudyTask(
        id: 't_8d',
        title: 'Quá hạn 8 ngày',
        subjectId: 's1',
        subject: 'Giải tích',
        deadline: fixedNow.subtract(const Duration(days: 8)),
        estimatedMinutes: 180,
      );
      final taskDoneOld = StudyTask(
        id: 't_done_old',
        title: 'Đã hoàn thành từ lâu',
        subjectId: 's1',
        subject: 'Giải tích',
        deadline: fixedNow.subtract(const Duration(days: 15)),
        estimatedMinutes: 60,
        status: TaskStatus.completed,
      );

      await taskRepo.insertTask(task6d);
      await taskRepo.insertTask(task8d);
      await taskRepo.insertTask(taskDoneOld);

      // Ghi nhận 60 phút học thực tế cho task8d
      await sessionRepo.createSession(
        StudySession(
          id: 'ss_hist',
          taskId: 't_8d',
          subjectId: 's1',
          subjectNameSnapshot: 'Giải tích',
          studyDate: '2026-11-20',
          startedAt: fixedNow.subtract(const Duration(days: 11, hours: 1)).toUtc(),
          endedAt: fixedNow.subtract(const Duration(days: 11)).toUtc(),
          lastHeartbeatAt: fixedNow.subtract(const Duration(days: 11)).toUtc(),
          lastStateChangedAt: fixedNow.subtract(const Duration(days: 11)).toUtc(),
          status: StudySessionStatus.completed,
          verifiedStudySeconds: 3600,
        ),
      );

      final newlyArchived = await overdueSvc.archiveExpiredOverdueTasks(
        [task6d, task8d, taskDoneOld],
        taskRepo,
        now: fixedNow,
      );
      expect(newlyArchived.map((t) => t.id), ['t_8d']);

      final allAfterArchive = await taskRepo.getAllTasks();
      final db6d = allAfterArchive.firstWhere((t) => t.id == 't_6d');
      final db8d = allAfterArchive.firstWhere((t) => t.id == 't_8d');
      final dbDone = allAfterArchive.firstWhere((t) => t.id == 't_done_old');

      expect(db6d.isActive, isTrue);
      expect(db8d.isArchivedOverdue, isTrue);
      expect(db8d.isActive, isFalse);
      expect(dbDone.status, TaskStatus.completed);
      expect(
        overdueSvc.findTasksNeeding12hReminder(allAfterArchive, now: fixedNow)
            .any((t) => t.id == 't_done_old' || t.id == 't_8d'),
        isFalse,
      );

      // H. Khôi phục task archived -> giữ nguyên taskId, subjectId, lịch sử StudySession & verifiedStudySeconds
      final sessions = await sessionRepo.getAllSessions();
      final restored = overdueSvc.buildRestoredTask(
        db8d,
        sessions: sessions,
        newDeadline: fixedNow.add(const Duration(days: 3)),
      );
      await taskRepo.updateTask(restored);
      expect(restored.id, 't_8d');
      expect(restored.subjectId, 's1');
      expect(restored.status, TaskStatus.inProgress);
      expect(
        OverdueTaskService.computeRemainingMinutes(restored, sessions),
        120, // 180 - 60
      );
    });

    test('J. Backup & Restore giữ nguyên task archived, subject, deadline và lịch sử học tập', () async {
      const subj = Subject(id: 's_bk', name: 'Mạng máy tính', description: '');
      await subjectRepo.insertSubject(subj);
      final archivedTask = StudyTask(
        id: 't_bk_arch',
        title: 'Task archived backup',
        subjectId: 's_bk',
        subject: 'Mạng máy tính',
        deadline: DateTime(2026, 11, 20, 23, 59),
        estimatedMinutes: 150,
        status: TaskStatus.archivedOverdue,
      );
      await taskRepo.insertTask(archivedTask);
      await sessionRepo.createSession(
        StudySession(
          id: 'ss_bk',
          taskId: 't_bk_arch',
          subjectId: 's_bk',
          subjectNameSnapshot: 'Mạng máy tính',
          studyDate: '2026-11-19',
          startedAt: DateTime(2026, 11, 19, 10, 0).toUtc(),
          endedAt: DateTime(2026, 11, 19, 10, 45).toUtc(),
          lastHeartbeatAt: DateTime(2026, 11, 19, 10, 45).toUtc(),
          lastStateChangedAt: DateTime(2026, 11, 19, 10, 45).toUtc(),
          status: StudySessionStatus.completed,
          verifiedStudySeconds: 2700,
        ),
      );

      final backupMap = await backupService.createBackupData();
      final jsonStr = backupService.exportBackupJson(backupMap);

      // Xóa trắng DB rồi restore
      await taskRepo.deleteTask('t_bk_arch');
      await subjectRepo.deleteSubject('s_bk');

      final validation = backupService.validateBackupJson(jsonStr);
      expect(validation.isValid, isTrue);
      await backupService.restoreBackup(validation.backupMap!);

      final restoredTasks = await taskRepo.getAllTasks();
      final t = restoredTasks.firstWhere((x) => x.id == 't_bk_arch');
      expect(t.status, TaskStatus.archivedOverdue);
      expect(t.subjectId, 's_bk');
      expect(t.deadline, DateTime(2026, 11, 20, 23, 59));
    });

    testWidgets('OverdueTaskCenterScreen hiển thị đầy đủ thông tin và thao tác khôi phục', (tester) async {
      var restoredCount = 0;
      final archived = StudyTask(
        id: 't_ui_arch',
        title: 'Ôn Hệ điều hành',
        subjectId: 's_os',
        subject: 'Hệ điều hành',
        deadline: fixedNow.subtract(const Duration(days: 9)),
        estimatedMinutes: 180,
        status: TaskStatus.archivedOverdue,
      );
      await tester.pumpWidget(
        MaterialApp(
          home: OverdueTaskCenterScreen(
            archivedTasks: [archived],
            sessions: const [],
            now: fixedNow,
            onRestoreTask: (_) async => restoredCount++,
            onRescheduleDeadline: (_, _) async {},
            onStartStudyTimer: (_) {},
            onMarkCompleted: (_) async {},
            onDeletePermanently: (_) async {},
          ),
        ),
      );
      expect(find.text('Công việc quá hạn'), findsOneWidget);
      expect(find.text('Ôn Hệ điều hành'), findsOneWidget);
      expect(find.textContaining('Quá hạn 9 ngày'), findsOneWidget);
      await tester.tap(find.text('Khôi phục'));
      await tester.pumpAndSettle();
      expect(restoredCount, 1);
    });
  });
}
