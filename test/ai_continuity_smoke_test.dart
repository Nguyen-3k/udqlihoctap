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

  final fixedNow = DateTime(2026, 12, 2, 9, 0);

  AiAssistantDataSnapshot makeSnapshot() {
    final csdl = Subject(id: 'subj_3', name: 'Cơ sở dữ liệu', description: '');
    final task = StudyTask(
      id: 'task_sql',
      title: 'Ôn SQL & Chuẩn hóa',
      subjectId: 'subj_3',
      subject: 'Cơ sở dữ liệu',
      deadline: fixedNow.add(const Duration(days: 12)),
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

  group('Final AI Continuity Smoke Test', () {
    testWidgets('Scenario 1, 2 & 4: History restore, Pending Proposal restore & edit, New/Clear/Reopen on WebStorage', (tester) async {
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

      Widget buildApp() => MaterialApp(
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

      // Scenario 1: Open, send 3 related messages, exit, reopen
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      Future<void> sendUi(String text) async {
        await tester.enterText(find.byType(TextField), text);
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();
      }

      await sendUi('Mình còn việc nào chưa xong?');
      await sendUi('Mục tiêu tuần này của mình thế nào?');
      await sendUi('Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi');

      final convCountBeforeExit = WebAiChatStorage.loadConversations().length;
      expect(convCountBeforeExit, 1);

      // Exit & reopen
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // Verify all 3 user messages restored in order and no duplicate conversation
      final restoredConv = await repo.loadOrCreateLatestConversation();
      expect(restoredConv.messages.length, 6);
      expect(restoredConv.messages[0].content, 'Mình còn việc nào chưa xong?');
      expect(restoredConv.messages[0].role, AiChatRole.user);
      expect(restoredConv.messages[2].content, 'Mục tiêu tuần này của mình thế nào?');
      expect(restoredConv.messages[4].content, 'Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi');
      expect(WebAiChatStorage.loadConversations().length, 1);

      // Scroll up to verify first message is rendered in UI, then scroll back down
      await tester.drag(find.byType(ListView), const Offset(0, 600));
      await tester.pumpAndSettle();
      expect(find.text('Mình còn việc nào chưa xong?'), findsOneWidget);
      await tester.drag(find.byType(ListView), const Offset(0, -600));
      await tester.pumpAndSettle();

      // Scenario 2: Pending proposal restored, NOT saved yet, can be edited before confirm
      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      // Edit proposal (add 1 session via chat)
      await sendUi('Thêm 1 buổi nữa');
      expect((await scheduledRepo.getAllSessions()), isEmpty);
      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);

      // Scenario 4: New conversation -> Clear -> Reopen
      await tester.tap(find.byTooltip('Cuộc hội thoại mới'));
      await tester.pumpAndSettle();
      expect(WebAiChatStorage.loadConversations().length, 2);
      expect(find.text('Xin chào! Mình là ExamPilot AI'), findsOneWidget);

      await sendUi('Mình còn việc nào chưa xong?');
      await tester.tap(find.byTooltip('Xóa đoạn chat'));
      await tester.pumpAndSettle();
      expect(find.text('Xin chào! Mình là ExamPilot AI'), findsOneWidget);

      // Reopen app -> cleared state persists
      await tester.pumpWidget(const MaterialApp(home: SizedBox()));
      await tester.pumpAndSettle();
      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();
      expect(find.text('Xin chào! Mình là ExamPilot AI'), findsOneWidget);
    });

    test('Scenario 3: Exact context memory conversation flow', () async {
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot();
      final history = <AiChatMessage>[];
      var memory = const AiConversationMemory();
      var turn = 0;

      Future<AiChatMessage> send(String text) async {
        final t = fixedNow.add(Duration(minutes: turn * 2));
        turn++;
        final u = AiChatMessage(
          id: 'u_$turn',
          role: AiChatRole.user,
          content: text,
          createdAt: t,
        );
        final snapHistory = List<AiChatMessage>.from(history);
        history.add(u);
        final reply = await svc.sendMessage(
          userText: text,
          history: snapHistory,
          data: snap,
          memory: memory,
          now: t,
        );
        if (reply.proposal != null) {
          for (var i = 0; i < history.length; i++) {
            if (history[i].proposal != null &&
                !history[i].isConfirmed &&
                !history[i].isCancelled) {
              history[i] = history[i].copyWith(isCancelled: true);
            }
          }
        }
        history.add(reply);
        memory = svc.extractMemoryFromConversation(
          messages: history,
          subjects: snap.subjects,
          existingMemory: memory,
          now: t,
        );
        return reply;
      }

      // 1. "Tôi muốn dành thêm thời gian cho môn Cơ sở dữ liệu."
      final r1 = await send('Tôi muốn dành thêm thời gian cho môn Cơ sở dữ liệu.');
      expect(r1.isError, isFalse);
      expect(memory.activeSubjectId, 'subj_3');
      expect(r1.proposal, isNotNull);

      // 2. "Tôi thường rảnh vào buổi tối."
      final r2 = await send('Tôi thường rảnh vào buổi tối.');
      expect(r2.isError, isFalse);
      expect(memory.preferredPeriod, 'evening');
      expect(r2.proposal, isNotNull);
      for (final s in r2.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // 3. "Hãy tăng thêm hai buổi cho môn đó."
      final r3 = await send('Hãy tăng thêm hai buổi cho môn đó.');
      expect(r3.isError, isFalse);
      expect(r3.proposal, isNotNull);
      expect(
        r3.proposal!.proposedSessions.length,
        greaterThan(r2.proposal!.proposedSessions.length),
      );
      expect(
        r3.proposal!.proposedSessions.every((s) => s.session.subjectId == 'subj_3'),
        isTrue,
      );

      // 4. "Chuyển các buổi còn lại sang tuần sau."
      final r4 = await send('Chuyển các buổi còn lại sang tuần sau.');
      expect(r4.isError, isFalse);
      expect(r4.proposal, isNotNull);
      final minNextWeek = fixedNow.add(Duration(days: 8 - fixedNow.weekday));
      final minKey =
          '${minNextWeek.year}-${minNextWeek.month.toString().padLeft(2, '0')}-${minNextWeek.day.toString().padLeft(2, '0')}';
      expect(
        r4.proposal!.proposedSessions
            .every((s) => s.scheduledDate.compareTo(minKey) >= 0),
        isTrue,
      );
    });
  });
}
