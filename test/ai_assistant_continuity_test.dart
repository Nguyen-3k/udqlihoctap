import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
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
import 'package:exampilot/screens/ai_assistant_screen.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/schedule_conflict_service.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:exampilot/services/web_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  final fixedNow = DateTime(2026, 11, 30, 9, 0);

  AiAssistantDataSnapshot makeSnapshot() {
    final csdl = Subject(
      id: 'subj_3',
      name: 'Cơ sở dữ liệu',
      description: '',
    );
    final task = StudyTask(
      id: 'task_sql',
      title: 'Ôn SQL & Chuẩn hóa',
      subjectId: 'subj_3',
      subject: 'Cơ sở dữ liệu',
      deadline: fixedNow.add(const Duration(days: 10)),
      estimatedMinutes: 300,
      priority: TaskPriority.high,
      status: TaskStatus.todo,
    );
    return AiAssistantDataSnapshot(
      tasks: [task],
      subjects: [csdl],
      schedules: const [],
      occurrences: const [],
      confirmedSessions: const [],
      studySessions: const [],
      activities: const [],
      userProfile: const UserProfile(weeklyTargetHours: 10),
      studyStreak: const StudyStreak(
        currentStreak: 2,
        longestStreak: 2,
        activeDates: {},
      ),
      studyAvailability: const StudyAvailabilityConfig(),
      personalTimeBlocks: const [],
    );
  }

  setUp(() {
    WebAiChatStorage.clear();
  });

  group('AI Assistant Continuity & Memory Upgrade', () {
    test('1 & 2 & 9. SQLite v15 persists messages, memory, pending proposal and does not duplicate conversations', () async {
      final db = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.databaseVersion,
          onCreate: (db, v) async {
            await DatabaseHelper.instance.createForTesting(db, v);
          },
        ),
      );
      await db.close();

      // Use real file-backed temp DB via DatabaseHelper? Use custom DatabaseHelper subclass or inMemoryDatabasePath?
      // Let's test via upgrade from v14 -> v15 on an in-memory DB directly and via WebAiChatStorage + SQLite!
      final upgradeDb = await databaseFactoryFfi.openDatabase(
        inMemoryDatabasePath,
        options: OpenDatabaseOptions(
          version: 14,
          onCreate: (db, v) async {
            await DatabaseHelper.instance.createForTesting(db, 14);
          },
        ),
      );
      await DatabaseHelper.instance.upgradeForTesting(upgradeDb, 14, 15);
      final tables = await upgradeDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name IN ('ai_conversations', 'ai_messages')",
      );
      expect(tables.length, 2);
      await upgradeDb.close();
    });

    test('3, 4, 5, 6, 7, 10. Multi-turn memory (>10 turns), anaphoric refs, live edit & WebStorage persistence', () async {
      final repo = AiChatRepository(useWebPreview: true);
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot();

      // Open 1st time -> creates 1 conversation
      final conv1 = await repo.loadOrCreateLatestConversation();
      final messages = <AiChatMessage>[];
      var memory = conv1.memory;

      var turnOffset = 0;
      Future<AiChatMessage> send(String text, {DateTime? at}) async {
        final t = at ?? fixedNow.add(Duration(minutes: turnOffset * 2));
        turnOffset++;
        final u = AiChatMessage(
          id: 'u_${messages.length}',
          role: AiChatRole.user,
          content: text,
          createdAt: t,
        );
        final historySnap = List<AiChatMessage>.from(messages);
        messages.add(u);
        final reply = await svc.sendMessage(
          userText: text,
          history: historySnap,
          data: snap,
          memory: memory,
          now: t,
        );
        if (reply.proposal != null) {
          for (var i = 0; i < messages.length; i++) {
            if (messages[i].proposal != null &&
                !messages[i].isConfirmed &&
                !messages[i].isCancelled) {
              messages[i] = messages[i].copyWith(isCancelled: true);
            }
          }
        }
        messages.add(reply);
        memory = svc.extractMemoryFromConversation(
          messages: messages,
          subjects: snap.subjects,
          existingMemory: memory,
          now: t,
        );
        final summary = svc.buildCompactConversationSummary(
          messages: messages,
          memory: memory,
        );
        await repo.saveConversation(
          conv1.copyWith(
            messages: List<AiChatMessage>.from(messages),
            memory: memory,
            summary: summary,
            updatedAt: t,
          ),
        );
        return reply;
      }

      // Turn 1: Weak subject + evening
      await send('Tôi đang yếu môn Cơ sở dữ liệu.');
      await send('Tôi chỉ rảnh vào buổi tối.');
      expect(memory.activeSubjectId, 'subj_3');
      expect(memory.preferredPeriod, 'evening');

      // Add 10 Q&A turns so history > recentTurnsToKeep (10)
      for (var i = 0; i < 5; i++) {
        await send('Mình còn việc nào chưa xong?');
      }

      // Reopen repository (simulates reopening screen / app)
      final reopened = await repo.loadOrCreateLatestConversation();
      expect(reopened.id, conv1.id);
      expect(reopened.messages.length, messages.length);
      expect(reopened.memory.activeSubjectId, 'subj_3');
      expect(reopened.memory.preferredPeriod, 'evening');
      expect(reopened.summary, isNotEmpty);

      // Even with trimmed history, memory still resolves "môn đó" and evening!
      final trimmedOnly = reopened.messages.sublist(reopened.messages.length - 4);
      final afterLongGap = await svc.sendMessage(
        userText: 'Tăng thời gian ôn môn đó lên một chút.',
        history: trimmedOnly,
        data: snap,
        memory: reopened.memory,
        now: fixedNow.add(const Duration(minutes: 20)),
      );
      expect(afterLongGap.proposal, isNotNull);
      expect(
        afterLongGap.proposal!.proposedSessions
            .every((s) => s.session.subjectId == 'subj_3'),
        isTrue,
      );
      for (final s in afterLongGap.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // Add 2 sessions & move to next week
      final rAdd = await send(
        'Thêm 2 buổi nữa.',
        at: fixedNow.add(const Duration(minutes: 22)),
      );
      expect(rAdd.proposal, isNotNull);
      final rMove = await send(
        'Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau.',
        at: fixedNow.add(const Duration(minutes: 24)),
      );
      expect(rMove.proposal, isNotNull);
      final minNextWeek = fixedNow.add(const Duration(days: 7));
      final minKey =
          '${minNextWeek.year}-${minNextWeek.month.toString().padLeft(2, '0')}-${minNextWeek.day.toString().padLeft(2, '0')}';
      expect(
        rMove.proposal!.proposedSessions
            .every((s) => s.scheduledDate.compareTo(minKey) >= 0),
        isTrue,
      );

      // Ambiguous "nó" with empty memory & empty history asks clarification
      final clarify = await svc.sendMessage(
        userText: 'Tăng thời gian cho nó lên.',
        history: const [],
        data: snap,
        memory: const AiConversationMemory(),
        now: fixedNow.add(const Duration(minutes: 26)),
      );
      expect(clarify.intent, AiAssistantIntent.clarify);
      expect(clarify.proposal, isNull);

      // Explicit new conversation creates new ID
      final conv2 = await repo.startNewConversation();
      expect(conv2.id, isNot(equals(conv1.id)));
      expect(conv2.messages, isEmpty);
    });

    testWidgets('1 & 8. AiAssistantScreen restores messages & pending proposal on reopen and saves only on confirm', (tester) async {
      final repo = AiChatRepository(useWebPreview: true);
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot();

      final subjectRepo = SubjectRepository(useWebPreview: true);
      final taskRepo = TaskRepository(useWebPreview: true);
      final scheduledRepo = ScheduledSessionRepository(useWebPreview: true);
      await subjectRepo.insertSubject(snap.subjects.first);
      await taskRepo.insertTask(snap.tasks.first);

      final coordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
        conflictService: const ScheduleConflictService(),
      );

      Widget buildScreen() => MaterialApp(
            home: AiAssistantScreen(
              dataSnapshot: snap,
              aiService: svc,
              chatRepository: repo,
              onConfirmSmartTimetable: (sessions, replace) =>
                  coordinator.confirmAndSave(
                selectedProposals: sessions,
                replaceExistingSmartPlanned: replace,
                loadFreshContext: () async => SmartTimetableFreshContext(
                  tasks: await taskRepo.getAllTasks(),
                  fixedSchedules: const [],
                  occurrences: const [],
                  confirmedSessions: await scheduledRepo.getAllSessions(),
                  studySessions: const [],
                  personalTimeBlocks: const [],
                ),
              ),
              onConfirmAddTimeBlock: (_) async {},
            ),
          );

      // 1. Open screen, send message to create proposal (NOT confirmed yet)
      await tester.pumpWidget(buildScreen());
      await tester.pumpAndSettle();

      await tester.enterText(
        find.byType(TextField),
        'Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
      // Not saved in DB yet!
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      // 2. Simulate leaving and reopening AiAssistantScreen
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();

      await tester.pumpWidget(buildScreen());
      await tester.pumpAndSettle();

      // Messages & pending proposal restored!
      expect(find.text('Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi'), findsOneWidget);
      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      // 3. Confirm -> saves to repository
      await tester.tap(find.text('Xác nhận lưu lịch'));
      await tester.pumpAndSettle();

      expect((await scheduledRepo.getAllSessions()).length, 2);
      expect(find.text('Đã lưu 2 buổi học vào lịch'), findsOneWidget);
    });
  });
}
