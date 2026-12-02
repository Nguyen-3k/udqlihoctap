import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/smart_timetable_proposal.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/ai_chat_repository.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/ai/ollama_chat_provider.dart';
import 'package:exampilot/services/personal_calendar_service.dart';
import 'package:exampilot/services/smart_scheduling_engine.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Future<Database> openFreshSqliteDb() async {
    final db = await databaseFactoryFfi.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: 15,
        singleInstance: false,
        onConfigure: (d) async {
          await d.execute('PRAGMA foreign_keys = ON');
        },
      ),
    );
    await DatabaseHelper.instance.createForTesting(db, 15);
    DatabaseHelper.instance.setDatabaseForTesting(db);
    return db;
  }

  tearDown(() async {
    DatabaseHelper.instance.setDatabaseForTesting(null);
  });

  group('Nhóm A & B: Unified Planning Flow & Stable Proposal ID', () {
    test('generateProposalWithAdvice produces stable proposalId and works even if Ollama is offline', () async {
      final service = ExamPilotAiAssistantService(
        ollamaProvider: OllamaChatProvider(
          httpClient: MockClient((_) async => http.Response('offline', 503)),
        ),
      );

      final subject = Subject(
        id: 'subj_1',
        name: 'Cơ sở dữ liệu',
        description: '',
        color: Colors.blue,
        icon: Icons.storage,
      );
      final task = StudyTask(
        id: 'task_1',
        title: 'Ôn SQL & Chuẩn hóa',
        subjectId: subject.id,
        subject: subject.name,
        estimatedMinutes: 180,
        priority: TaskPriority.high,
        status: TaskStatus.todo,
      );

      final result = await service.generateProposalWithAdvice(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: [
          ClassSchedule(
            id: 'cls_1',
            subjectId: subject.id,
            subjectName: subject.name,
            dayOfWeek: 3, // Thứ 4
            startTime: '08:00',
            endTime: '11:00',
          ),
        ],
        occurrences: const [],
        confirmedScheduledSessions: const [],
        personalTimeBlocks: const [],
        config: const StudyAvailabilityConfig().toSchedulingConfig(horizonDays: 7),
        now: DateTime(2026, 12, 2, 8, 0),
      );

      expect(result.proposal.proposalId, startsWith('prop_'));
      expect(result.proposal.effectiveProposalId, result.proposal.proposalId);
      expect(result.proposal.proposedSessions, isNotEmpty);
      expect(result.aiAdvice, isNull);

      // Serialization round-trip preserves proposalId
      final decoded = SmartTimetableProposal.fromJson(result.proposal.toJson());
      expect(decoded.proposalId, result.proposal.proposalId);
    });

    test('Chatbot study plan uses SmartSchedulingEngine and handles "mỗi ngày 2 tiếng"', () async {
      final service = ExamPilotAiAssistantService(
        ollamaProvider: OllamaChatProvider(
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      final snapshot = AiAssistantDataSnapshot(
        subjects: [
          Subject(id: 'subj_db', name: 'Cơ sở dữ liệu', description: ''),
        ],
        tasks: const [],
        schedules: const [],
        occurrences: const [],
        confirmedSessions: const [],
        studySessions: const [],
        activities: const [],
        userProfile: const UserProfile(weeklyTargetHours: 14),
        studyStreak: const StudyStreak(
          currentStreak: 0,
          longestStreak: 0,
          activeDates: {},
        ),
        personalTimeBlocks: const [],
        studyAvailability: const StudyAvailabilityConfig(),
      );

      final msg = await service.sendMessage(
        userText: 'Lập kế hoạch ôn Cơ sở dữ liệu trong 3 ngày, mỗi ngày 2 tiếng',
        history: const [],
        data: snapshot,
        now: DateTime(2026, 12, 2, 8, 0),
      );

      expect(msg.proposal, isNotNull);
      expect(msg.proposal!.proposalId, startsWith('prop_'));
      expect(msg.proposal!.proposedSessions, isNotEmpty);
      expect(msg.proposal!.totalAllocatedMinutes, 360);
    });
  });

  group('Nhóm C: SQLite Transaction, Persistence & Idempotency', () {
    test('Confirming proposal inserts Subject, StudyTask, and ScheduledStudySessions into real SQLite and blocks duplicates', () async {
      final db = await openFreshSqliteDb();
      final scheduledRepo = ScheduledSessionRepository(dbHelper: DatabaseHelper.instance);
      final subjectRepo = SubjectRepository();
      final taskRepo = TaskRepository();
      final coordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
      );

      final newSubject = Subject(
        id: 'subj_new_1',
        name: 'Hệ điều hành phân tán',
        description: '',
      );
      final newTask = StudyTask(
        id: 'task_new_1',
        title: 'Ôn tập môn Hệ điều hành phân tán',
        subjectId: newSubject.id,
        subject: newSubject.name,
        estimatedMinutes: 120,
        priority: TaskPriority.medium,
        status: TaskStatus.todo,
      );

      const engine = SmartSchedulingEngine();
      final proposal = engine.generateProposal(
        tasks: [newTask],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        confirmedScheduledSessions: const [],
        config: const StudyAvailabilityConfig().toSchedulingConfig(horizonDays: 3),
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(proposal.proposedSessions.length, 2);

      Future<SmartTimetableFreshContext> loadFresh() async {
        return SmartTimetableFreshContext(
          tasks: await taskRepo.getAllTasks(),
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: await scheduledRepo.getAllSessions(),
          studySessions: const [],
          personalTimeBlocks: const [],
        );
      }

      final confirmRes = await coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: loadFresh,
        newSubject: newSubject,
        newTask: newTask,
        proposalId: proposal.effectiveProposalId,
        now: DateTime(2026, 12, 2, 8, 0),
      );

      expect(confirmRes.succeeded, isTrue);
      expect(confirmRes.savedCount, 2);

      // Verify directly in SQLite table
      final sqlRows = await db.query(DatabaseHelper.tableScheduledSessions);
      expect(sqlRows.length, 2);
      final readBack = await scheduledRepo.getAllSessions();
      expect(readBack.length, 2);
      expect(readBack.first.subjectId, newSubject.id);
      expect(readBack.first.taskId, newTask.id);

      // Idempotent re-confirm with same proposalId does NOT insert duplicates
      final secondConfirm = await coordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: loadFresh,
        proposalId: proposal.effectiveProposalId,
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(secondConfirm.succeeded, isTrue);
      expect(secondConfirm.savedCount, 0);
      expect((await scheduledRepo.getAllSessions()).length, 2);

      // Different proposalId & different session IDs with overlapping/duplicate slot is blocked
      final overlappingProposals = proposal.proposedSessions
          .map(
            (p) => ProposedStudySession(
              session: p.session.copyWith(id: '${p.session.id}_dup'),
              task: p.task,
              priorityScore: p.priorityScore,
              reason: p.reason,
            ),
          )
          .toList();
      final dupSlotConfirm = await coordinator.confirmAndSave(
        selectedProposals: overlappingProposals,
        loadFreshContext: loadFresh,
        proposalId: 'prop_another',
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(dupSlotConfirm.succeeded, isFalse);
      expect((await scheduledRepo.getAllSessions()).length, 2);

      await db.close();
    });

    test('SQLite transaction rolls back completely on FK failure (no partial rows)', () async {
      final db = await openFreshSqliteDb();
      final scheduledRepo = ScheduledSessionRepository(dbHelper: DatabaseHelper.instance);
      final coordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
      );

      final missingSubjectSession = ScheduledStudySession(
        id: 'ss_orphan_1',
        taskId: null,
        subjectId: 'non_existent_subject',
        scheduledDate: '2026-12-03',
        startTime: '09:00',
        endTime: '10:00',
        status: ScheduledStudySessionStatus.planned,
        source: ScheduledStudySessionSource.smartTimetable,
        createdAt: DateTime(2026, 12, 2).toUtc(),
        updatedAt: DateTime(2026, 12, 2).toUtc(),
      );
      final dummyTask = StudyTask(
        id: 't_dummy',
        title: 'Test',
        subjectId: 'non_existent_subject',
        subject: 'Unknown',
        estimatedMinutes: 60,
        priority: TaskPriority.low,
        status: TaskStatus.todo,
      );

      final res = await coordinator.confirmAndSave(
        selectedProposals: [
          ProposedStudySession(
            session: missingSubjectSession,
            task: dummyTask,
            priorityScore: 10,
            reason: 'test',
          ),
        ],
        loadFreshContext: () async => const SmartTimetableFreshContext(
          tasks: [],
          fixedSchedules: [],
          occurrences: [],
          confirmedSessions: [],
          studySessions: [],
        ),
        now: DateTime(2026, 12, 2, 8, 0),
      );

      expect(res.succeeded, isFalse);
      expect((await db.query(DatabaseHelper.tableScheduledSessions)), isEmpty);
      await db.close();
    });
  });

  group('Nhóm D: Calendar UI Visibility & Chat Persistence', () {
    test('PersonalCalendarService surfaces confirmed ScheduledStudySessions in date events and month indicators', () {
      const calendarService = PersonalCalendarService();
      final subject = Subject(id: 'subj_1', name: 'Cơ sở dữ liệu', description: '');
      final task = StudyTask(
        id: 'task_1',
        title: 'Ôn chương 3',
        subjectId: subject.id,
        subject: subject.name,
        estimatedMinutes: 60,
        priority: TaskPriority.medium,
        status: TaskStatus.todo,
      );
      final ssActive = ScheduledStudySession(
        id: 'ss_1',
        taskId: task.id,
        subjectId: subject.id,
        scheduledDate: '2026-12-03',
        startTime: '19:00',
        endTime: '20:00',
        status: ScheduledStudySessionStatus.planned,
        source: ScheduledStudySessionSource.smartTimetable,
        createdAt: DateTime(2026, 12, 2).toUtc(),
        updatedAt: DateTime(2026, 12, 2).toUtc(),
      );
      final ssCancelled = ssActive.copyWith(
        id: 'ss_cancelled',
        status: ScheduledStudySessionStatus.cancelled,
      );

      final events = calendarService.getEventsForDate(
        date: DateTime(2026, 12, 3),
        fixedSchedules: const [],
        occurrences: const [],
        tasks: [task],
        scheduledSessions: [ssActive, ssCancelled],
        subjects: [subject],
      );

      expect(events.length, 1);
      expect(events.first.id, 'ss_1');
      expect(events.first.type, CalendarEventType.studyTask);
      expect(events.first.title, 'Ôn chương 3');
      expect(events.first.startTime, '19:00');
      expect(events.first.endTime, '20:00');
      expect(events.first.originalItem, isA<ScheduledStudySession>());

      final indicators = calendarService.getDateIndicatorsForMonth(
        year: 2026,
        month: 12,
        fixedSchedules: const [],
        occurrences: const [],
        tasks: [task],
        scheduledSessions: [ssActive],
        subjects: [subject],
      );
      expect(indicators['2026-12-03']?.hasTask, isTrue);
      expect(indicators['2026-12-03']?.eventCount, 1);
    });

    test('AiChatRepository persists confirmed status & proposalId in SQLite and does not revert to pending', () async {
      final db = await openFreshSqliteDb();
      final chatRepo = AiChatRepository(dbHelper: DatabaseHelper.instance);
      final conv = await chatRepo.loadOrCreateLatestConversation();

      final proposal = SmartTimetableProposal(
        proposalId: 'prop_test_123',
        generatedAt: DateTime(2026, 12, 2, 8, 0).toUtc(),
        proposedSessions: const [],
        unscheduledTasks: const [],
        warnings: const [],
      );

      final msg = AiChatMessage(
        id: 'msg_1',
        role: AiChatRole.assistant,
        content: 'Đề xuất test',
        createdAt: DateTime(2026, 12, 2, 8, 0),
        intent: AiAssistantIntent.createStudyPlan,
        proposal: proposal,
        isConfirmed: true,
      );

      await chatRepo.saveConversation(conv.copyWith(messages: [msg]));
      final reloaded = await chatRepo.loadOrCreateLatestConversation();
      expect(reloaded.messages.length, 1);
      expect(reloaded.messages.first.isConfirmed, isTrue);
      expect(reloaded.messages.first.proposal?.proposalId, 'prop_test_123');

      await db.close();
    });

    test('Post-restart idempotency: new SmartTimetableSaveCoordinator instance skips duplicate commit via SQLite state', () async {
      final db = await openFreshSqliteDb();
      final scheduledRepo = ScheduledSessionRepository(dbHelper: DatabaseHelper.instance);
      final subjectRepo = SubjectRepository();
      final taskRepo = TaskRepository();
      final chatRepo = AiChatRepository(dbHelper: DatabaseHelper.instance);

      final firstCoordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
      );

      final subject = Subject(id: 'subj_restart', name: 'Mạng máy tính', description: '');
      final task = StudyTask(
        id: 'task_restart',
        title: 'Ôn TCP/IP',
        subjectId: subject.id,
        subject: subject.name,
        estimatedMinutes: 120,
        priority: TaskPriority.high,
        status: TaskStatus.todo,
      );
      final proposal = const SmartSchedulingEngine().generateProposal(
        tasks: [task],
        studySessions: const [],
        fixedSchedules: const [],
        occurrences: const [],
        config: const StudyAvailabilityConfig().toSchedulingConfig(horizonDays: 3),
        now: DateTime(2026, 12, 2, 8, 0),
      );

      Future<SmartTimetableFreshContext> loadFresh() async => SmartTimetableFreshContext(
            tasks: await taskRepo.getAllTasks(),
            fixedSchedules: const [],
            occurrences: const [],
            confirmedSessions: await scheduledRepo.getAllSessions(),
            studySessions: const [],
          );

      final res1 = await firstCoordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: loadFresh,
        newSubject: subject,
        newTask: task,
        proposalId: proposal.effectiveProposalId,
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(res1.succeeded, isTrue);
      expect(res1.savedCount, 2);

      // Simulate app restart with brand-new coordinator (empty RAM _confirmedProposalIds)
      // Case A: ai_messages NOT yet updated (e.g. crash right after commit) -> scheduled_sessions check blocks duplicate
      final restartedCoordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
      );
      final resRestarted = await restartedCoordinator.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: loadFresh,
        proposalId: proposal.effectiveProposalId,
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(resRestarted.succeeded, isTrue);
      expect(resRestarted.savedCount, 0);
      expect((await scheduledRepo.getAllSessions()).length, 2);

      // Case B: ai_messages has isConfirmed=true -> persistence check skips immediately
      final conv = await chatRepo.loadOrCreateLatestConversation();
      await chatRepo.saveConversation(
        conv.copyWith(
          messages: [
            AiChatMessage(
              id: 'm_conf',
              role: AiChatRole.assistant,
              content: 'Đã lưu',
              createdAt: DateTime(2026, 12, 2, 8, 0),
              intent: AiAssistantIntent.createStudyPlan,
              proposal: proposal,
              isConfirmed: true,
            ),
          ],
        ),
      );
      final restartedCoordinator2 = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
      );
      final resRestarted2 = await restartedCoordinator2.confirmAndSave(
        selectedProposals: proposal.proposedSessions,
        loadFreshContext: loadFresh,
        proposalId: proposal.effectiveProposalId,
        now: DateTime(2026, 12, 2, 8, 0),
      );
      expect(resRestarted2.succeeded, isTrue);
      expect(resRestarted2.savedCount, 0);
      expect((await scheduledRepo.getAllSessions()).length, 2);

      await db.close();
    });

    test('PersonalCalendarService deduplicates identical ScheduledStudySession IDs', () {
      const calendarService = PersonalCalendarService();
      final subject = Subject(id: 'subj_dup', name: 'Toán', description: '');
      final ss = ScheduledStudySession(
        id: 'ss_same_id',
        taskId: null,
        subjectId: subject.id,
        scheduledDate: '2026-12-04',
        startTime: '19:00',
        endTime: '20:00',
        status: ScheduledStudySessionStatus.planned,
        source: ScheduledStudySessionSource.smartTimetable,
        createdAt: DateTime(2026, 12, 2).toUtc(),
        updatedAt: DateTime(2026, 12, 2).toUtc(),
      );

      final events = calendarService.getEventsForDate(
        date: DateTime(2026, 12, 4),
        fixedSchedules: const [],
        occurrences: const [],
        tasks: const [],
        scheduledSessions: [ss, ss],
        subjects: [subject],
      );
      expect(events.length, 1);
    });
  });
}
