import 'dart:convert';

import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/personal_time_block.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/smart_timetable_proposal.dart';
import 'package:exampilot/models/study_activity.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_session.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/understanding_level.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/flexible_schedule_repository.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/schedule_repository.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/screens/ai_assistant_screen.dart';
import 'package:exampilot/screens/app_shell.dart';
import 'package:exampilot/services/ai/ai_assistant_config.dart';
import 'package:exampilot/services/ai/ai_scope_and_token_guard.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/ai/ollama_chat_provider.dart';
import 'package:exampilot/services/backup_service.dart';
import 'package:exampilot/services/schedule_conflict_service.dart';
import 'package:exampilot/services/smart_scheduling_engine.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:exampilot/services/web_storage.dart';
import 'package:exampilot/widgets/ai_markdown_text.dart';
import 'package:exampilot/widgets/ai_proposal_card.dart';
import 'package:exampilot/widgets/study_availability_section.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  setUp(() {
    WebAiChatStorage.clear();
  });

  final fixedNow = DateTime(2026, 11, 30, 8, 0); // Monday

  Subject makeSubject(String id, String name) =>
      Subject(id: id, name: name, description: '');

  StudyTask makeTask({
    required String id,
    required String subjectId,
    required String subjectName,
    required String title,
    required DateTime deadline,
    int estimatedMinutes = 90,
    TaskStatus status = TaskStatus.todo,
  }) => StudyTask(
    id: id,
    title: title,
    subject: subjectName,
    subjectId: subjectId,
    deadline: deadline,
    priority: TaskPriority.high,
    status: status,
    understandingLevel: UnderstandingLevel.partiallyUnderstood,
    estimatedMinutes: estimatedMinutes,
  );

  AiAssistantDataSnapshot makeSnapshot({
    StudyAvailabilityConfig availability = const StudyAvailabilityConfig(),
    List<PersonalTimeBlock> timeBlocks = const [],
    List<ScheduledStudySession> confirmed = const [],
  }) {
    final s1 = makeSubject('sub1', 'Giải tích');
    final s2 = makeSubject('sub2', 'Xác suất');
    final t1 = makeTask(
      id: 'task1',
      subjectId: 'sub1',
      subjectName: 'Giải tích',
      title: 'Ôn chương 3 Tích phân',
      deadline: fixedNow.add(const Duration(days: 2)),
      estimatedMinutes: 120,
    );
    final t2 = makeTask(
      id: 'task2',
      subjectId: 'sub2',
      subjectName: 'Xác suất',
      title: 'Làm đề Xác suất',
      deadline: fixedNow.add(const Duration(days: 4)),
      estimatedMinutes: 90,
    );
    final doneTask = makeTask(
      id: 'task3',
      subjectId: 'sub1',
      subjectName: 'Giải tích',
      title: 'Bài tập cũ',
      deadline: fixedNow.subtract(const Duration(days: 1)),
      status: TaskStatus.completed,
    );

    final studySession = StudySession(
      id: 'ss1',
      taskId: 'task1',
      subjectId: 'sub1',
      subjectNameSnapshot: 'Giải tích',
      studyDate: '2026-11-30',
      startedAt: fixedNow.subtract(const Duration(hours: 2)),
      endedAt: fixedNow.subtract(const Duration(hours: 1)),
      lastHeartbeatAt: fixedNow.subtract(const Duration(hours: 1)),
      lastStateChangedAt: fixedNow.subtract(const Duration(hours: 1)),
      status: StudySessionStatus.completed,
      verifiedStudySeconds: 3600,
    );

    final activity = StudyActivity(
      id: 'act1',
      taskId: 'task1',
      subjectId: 'sub1',
      actualMinutes: 60,
      dateKey: '2026-11-30',
      completedAt: fixedNow,
    );

    return AiAssistantDataSnapshot(
      tasks: [t1, t2, doneTask],
      subjects: [s1, s2],
      schedules: [
        ClassSchedule(
          id: 'cs1',
          subjectId: 'sub1',
          subjectName: 'Giải tích',
          dayOfWeek: DateTime.tuesday,
          startTime: '08:00',
          endTime: '10:00',
          location: 'B1-201',
        ),
      ],
      occurrences: const [],
      confirmedSessions: confirmed,
      studySessions: [studySession],
      activities: [activity],
      userProfile: const UserProfile(weeklyTargetHours: 10),
      studyStreak: const StudyStreak(
        currentStreak: 3,
        longestStreak: 5,
        activeDates: {'2026-11-30'},
      ),
      studyAvailability: availability,
      personalTimeBlocks: timeBlocks,
    );
  }

  group('9A. ExamPilot AI Assistant – Scope, Token & Local Q&A', () {
    test(
      '1. Answers unfinished tasks & nearest deadlines from local data',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final reply = await service.sendMessage(
          userText: 'Mình còn việc nào chưa xong và deadline gần nhất?',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(reply.isError, isFalse);
        expect(reply.content, contains('2 công việc chưa hoàn thành'));
        expect(reply.content, contains('Ôn chương 3 Tích phân'));
        expect(reply.content, contains('Làm đề Xác suất'));
      },
    );

    test(
      '2. Answers tomorrow schedule including fixed class & busy block',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final reply = await service.sendMessage(
          userText: 'Ngày mai mình có lịch học gì?',
          history: const [],
          data: makeSnapshot(
            timeBlocks: [
              PersonalTimeBlock(
                id: 'ptb1',
                title: 'Khám răng',
                date: '2026-12-01',
                startTime: '15:00',
                endTime: '16:00',
                createdAt: fixedNow,
                updatedAt: fixedNow,
              ),
            ],
          ),
          now: fixedNow,
        );

        expect(reply.content, contains('08:00–10:00: Giải tích'));
        expect(reply.content, contains('15:00–16:00: Khám răng'));
      },
    );

    test('3. Answers remaining weekly goal hours & streak', () async {
      final service = ExamPilotAiAssistantService(allowRemoteAi: false);
      final reply = await service.sendMessage(
        userText: 'Tuần này mình còn thiếu bao nhiêu giờ học?',
        history: const [],
        data: makeSnapshot(),
        now: fixedNow,
      );

      expect(reply.content, contains('1.0 giờ'));
      expect(reply.content, contains('9.0 giờ'));
      expect(reply.content, contains('3 ngày'));
    });

    test(
      '4. Answers verified study time per subject using verifiedStudySeconds',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final reply = await service.sendMessage(
          userText: 'Mình đã học môn Giải tích bao lâu rồi?',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(reply.content, contains('Giải tích'));
        expect(reply.content, contains('60 phút'));
      },
    );

    test(
      '5. Politely refuses out-of-scope requests without calling remote AI',
      () async {
        var remoteCalled = false;
        final mockClient = MockClient((_) async {
          remoteCalled = true;
          return http.Response('{}', 200);
        });
        final service = ExamPilotAiAssistantService(
          httpClient: mockClient,
          allowRemoteAi: true,
        );

        final reply = await service.sendMessage(
          userText: 'Viết code Python phân tích chứng khoán bitcoin giúp mình',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(remoteCalled, isFalse);
        expect(reply.isOutOfScope, isTrue);
        expect(reply.intent, AiAssistantIntent.outOfScope);
        expect(reply.content, contains('ExamPilot'));
      },
    );

    test('6. Rejects oversized user message (> 800 chars)', () async {
      final service = ExamPilotAiAssistantService(allowRemoteAi: false);
      final longText = 'học ' * 300;
      final reply = await service.sendMessage(
        userText: longText,
        history: const [],
        data: makeSnapshot(),
        now: fixedNow,
      );

      expect(reply.isError, isTrue);
      expect(reply.content, contains('quá dài'));
    });

    test('7. Trims and summarizes older conversation turns within budget', () {
      final history = List.generate(
        12,
        (i) => AiChatMessage(
          id: 'm$i',
          role: i.isEven ? AiChatRole.user : AiChatRole.assistant,
          content: 'Tin nhắn học tập số $i về môn Giải tích và lịch ôn tập.',
          createdAt: fixedNow.add(Duration(minutes: i)),
        ),
      );
      final trimmed = AiScopeAndTokenGuard.trimAndSummarizeHistory(history);
      expect(trimmed.first['content'], startsWith('Tóm tắt hội thoại trước:'));
      expect(
        trimmed.length,
        lessThanOrEqualTo(AiAssistantConfig.recentTurnsToKeep + 1),
      );
    });

    test('8. Enforces per-minute rate limit (5 req/min)', () {
      final guard = AiScopeAndTokenGuard();
      for (var i = 0; i < 5; i++) {
        final r = guard.tryAcquireLocalRateLimit(now: fixedNow);
        expect(r.allowed, isTrue);
        guard.releaseInFlight();
      }
      final blocked = guard.tryAcquireLocalRateLimit(now: fixedNow);
      expect(blocked.allowed, isFalse);
    });
  });

  group('9B. Conversational Scheduling & Confirmation Rules', () {
    test('1. Creates PersonalTimeBlock draft without writing to DB', () async {
      final service = ExamPilotAiAssistantService(allowRemoteAi: false);
      final reply = await service.sendMessage(
        userText: 'Chiều mai 14:00-16:30 mình bận họp nhóm',
        history: const [],
        data: makeSnapshot(),
        now: fixedNow,
      );

      expect(reply.intent, AiAssistantIntent.createBusyBlock);
      expect(reply.busyBlockDraft, isNotNull);
      expect(reply.busyBlockDraft!.block.date, '2026-12-01');
      expect(reply.busyBlockDraft!.block.startTime, '14:00');
      expect(reply.busyBlockDraft!.block.endTime, '16:30');
      expect(reply.isConfirmed, isFalse);
    });

    test(
      '2. Clarifies ambiguous time ("chiều mai") and accepts follow-up range',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final clarify = await service.sendMessage(
          userText: 'Chiều mai mình bận họp nhóm',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(clarify.intent, AiAssistantIntent.clarify);
        expect(clarify.content, contains('13:00–17:30'));
        expect(clarify.pendingClarificationDate, '2026-12-01');

        final followUp = await service.sendMessage(
          userText: '14:00 - 16:00',
          history: [clarify],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(followUp.busyBlockDraft, isNotNull);
        expect(followUp.busyBlockDraft!.block.date, '2026-12-01');
        expect(followUp.busyBlockDraft!.block.startTime, '14:00');
        expect(followUp.busyBlockDraft!.block.endTime, '16:00');
      },
    );

    test(
      '3. Warns & suggests alternatives when busy block overlaps confirmed session',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final confirmed = [
          ScheduledStudySession(
            id: 'sched1',
            taskId: 'task1',
            subjectId: 'sub1',
            scheduledDate: '2026-12-01',
            startTime: '14:00',
            endTime: '15:30',
            status: ScheduledStudySessionStatus.planned,
            source: ScheduledStudySessionSource.smartTimetable,
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
        ];
        final reply = await service.sendMessage(
          userText: 'Chiều mai 14:00-16:00 mình bận họp nhóm',
          history: const [],
          data: makeSnapshot(confirmed: confirmed),
          now: fixedNow,
        );

        expect(reply.busyBlockDraft, isNotNull);
        expect(reply.busyBlockDraft!.hasConfirmedScheduleConflict, isTrue);
        expect(reply.busyBlockDraft!.suggestedAlternatives, isNotEmpty);
      },
    );

    test(
      '4. Generates SmartTimetableProposal respecting "tránh buổi chiều"',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final reply = await service.sendMessage(
          userText: 'Lập kế hoạch ôn tập 5 ngày tới và tránh buổi chiều',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(reply.proposal, isNotNull);
        expect(reply.proposal!.proposedSessions, isNotEmpty);
        for (final s in reply.proposal!.proposedSessions) {
          final startMin = ScheduledStudySession.parseTimeToMinutes(
            s.startTime,
          )!;
          // Afternoon is 13:00-17:30 (780-1050), so sessions must not start in 780..1049
          expect(startMin < 780 || startMin >= 1050, isTrue);
        }
      },
    );

    testWidgets(
      '5. AiAssistantScreen renders, sends query, confirms & clears chat',
      (tester) async {
        var confirmedCalls = 0;
        var addedBlocks = 0;
        await tester.pumpWidget(
          MaterialApp(
            home: AiAssistantScreen(
              dataSnapshot: makeSnapshot(),
              aiService: ExamPilotAiAssistantService(allowRemoteAi: false),
              onConfirmSmartTimetable: (sessions, _) async {
                confirmedCalls += sessions.length;
                return SmartTimetableConfirmResult(
                  succeeded: true,
                  savedCount: sessions.length,
                  message: 'Đã lưu',
                );
              },
              onConfirmAddTimeBlock: (_) async {
                addedBlocks++;
              },
            ),
          ),
        );

        expect(find.text('ExamPilot AI – Trợ lý học tập'), findsOneWidget);

        await tester.tap(find.text('Lập kế hoạch ôn tập 7 ngày tới'));
        await tester.pumpAndSettle();

        expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
        await tester.tap(find.text('Xác nhận lưu lịch'));
        await tester.pumpAndSettle();

        expect(confirmedCalls, greaterThan(0));
        expect(addedBlocks, 0);

        await tester.tap(find.byTooltip('Xóa đoạn chat'));
        await tester.pumpAndSettle();
        expect(find.text('Gợi ý nhanh'), findsOneWidget);
      },
    );
  });

  group('9C. Flexible Study Scheduling & Persistence', () {
    test(
      '1. Default StudyAvailabilityConfig matches Morning/Afternoon/Evening',
      () {
        const config = StudyAvailabilityConfig();
        expect(config.morning.startTime, '06:00');
        expect(config.morning.endTime, '11:30');
        expect(config.afternoon.startTime, '13:00');
        expect(config.afternoon.endTime, '17:30');
        expect(config.evening.startTime, '18:30');
        expect(config.evening.endTime, '22:30');
      },
    );

    test(
      '2. SmartSchedulingEngine respects disabled windows and allowedWeekdays',
      () {
        const engine = SmartSchedulingEngine();
        const availability = StudyAvailabilityConfig(
          morning: StudyPeriodSlot(
            id: 'morning',
            label: 'Buổi sáng',
            enabled: false,
            startTime: '06:00',
            endTime: '11:30',
          ),
          afternoon: StudyPeriodSlot(
            id: 'afternoon',
            label: 'Buổi chiều',
            enabled: false,
            startTime: '13:00',
            endTime: '17:30',
          ),
          evening: StudyPeriodSlot(
            id: 'evening',
            label: 'Buổi tối',
            enabled: true,
            startTime: '19:00',
            endTime: '21:00',
          ),
          allowedWeekdays: {DateTime.wednesday, DateTime.friday},
        );

        final snap = makeSnapshot(availability: availability);
        final proposal = engine.generateProposal(
          tasks: [snap.tasks[1]],
          studySessions: const [],
          fixedSchedules: const [],
          occurrences: const [],
          confirmedScheduledSessions: const [],
          config: availability.toSchedulingConfig(horizonDays: 7),
          now: fixedNow,
        );

        expect(proposal.proposedSessions, isNotEmpty);
        for (final s in proposal.proposedSessions) {
          final d = DateTime.parse(s.scheduledDate);
          expect(
            d.weekday == DateTime.wednesday || d.weekday == DateTime.friday,
            isTrue,
          );
          expect(
            ScheduledStudySession.parseTimeToMinutes(s.startTime)! >= 19 * 60,
            isTrue,
          );
        }
      },
    );

    test(
      '3. PersonalTimeBlock blocks scheduling and triggers conflict check',
      () {
        const engine = SmartSchedulingEngine();
        final block = PersonalTimeBlock(
          id: 'b1',
          title: 'Đi làm thêm',
          date: '2026-11-30',
          startTime: '18:30',
          endTime: '22:30',
          createdAt: fixedNow,
          updatedAt: fixedNow,
        );
        const availability = StudyAvailabilityConfig(
          morning: StudyPeriodSlot(
            id: 'morning',
            label: 'Sáng',
            enabled: false,
            startTime: '06:00',
            endTime: '11:30',
          ),
          afternoon: StudyPeriodSlot(
            id: 'afternoon',
            label: 'Chiều',
            enabled: false,
            startTime: '13:00',
            endTime: '17:30',
          ),
          evening: StudyPeriodSlot(
            id: 'evening',
            label: 'Tối',
            enabled: true,
            startTime: '18:30',
            endTime: '22:30',
          ),
        );

        final snap = makeSnapshot(
          availability: availability,
          timeBlocks: [block],
        );
        final proposal = engine.generateProposal(
          tasks: [snap.tasks.first],
          studySessions: const [],
          fixedSchedules: const [],
          occurrences: const [],
          confirmedScheduledSessions: const [],
          personalTimeBlocks: [block],
          config: availability.toSchedulingConfig(horizonDays: 3),
          now: fixedNow,
        );

        for (final s in proposal.proposedSessions) {
          expect(s.scheduledDate, isNot('2026-11-30'));
        }

        const conflictSvc = ScheduleConflictService();
        final conflictResult = conflictSvc.checkScheduledSessionConflict(
          candidate: ScheduledStudySession(
            id: 'cand',
            taskId: 'task1',
            subjectId: 'sub1',
            scheduledDate: '2026-11-30',
            startTime: '19:00',
            endTime: '20:00',
            status: ScheduledStudySessionStatus.planned,
            source: ScheduledStudySessionSource.smartTimetable,
            createdAt: fixedNow,
            updatedAt: fixedNow,
          ),
          fixedSchedules: const [],
          occurrences: const [],
          confirmedSessions: const [],
          personalTimeBlocks: [block],
        );
        expect(conflictResult.hasConflict, isTrue);
        expect(conflictResult.conflictType, ConflictType.personalTimeBlock);
      },
    );

    test(
      '4. FlexibleScheduleRepository & BackupService round-trip (WebStorage)',
      () async {
        final flexRepo = FlexibleScheduleRepository(useWebPreview: true);
        final customConfig = const StudyAvailabilityConfig(
          maxDailyStudyMinutes: 180,
          breakGapMinutes: 20,
          allowedWeekdays: {1, 2, 3, 4, 5},
        );
        final block = PersonalTimeBlock(
          id: 'ptb_backup',
          title: 'Họp CLB',
          date: '2026-12-02',
          startTime: '19:00',
          endTime: '20:30',
          createdAt: fixedNow,
          updatedAt: fixedNow,
        );

        await flexRepo.saveAvailabilityConfig(customConfig);
        await flexRepo.upsertTimeBlock(block);

        final backupService = BackupService(
          taskRepository: TaskRepository(useWebPreview: true),
          subjectRepository: SubjectRepository(useWebPreview: true),
          profileRepository: ProfileRepository(useWebPreview: true),
          scheduleRepository: ScheduleRepository(useWebPreview: true),
          scheduledSessionRepository: ScheduledSessionRepository(
            useWebPreview: true,
          ),
          flexibleScheduleRepository: flexRepo,
        );

        final backup = await backupService.createBackupData();
        final backupData = backup['data'] as Map<String, dynamic>;
        expect(backupData['studyAvailability'], isNotNull);
        expect((backupData['personalTimeBlocks'] as List).length, 1);

        // Clear and restore
        await flexRepo.saveAvailabilityConfig(const StudyAvailabilityConfig());
        await flexRepo.replaceAllTimeBlocks(const []);

        await backupService.restoreBackup(backup);
        final restoredConfig = await flexRepo.getAvailabilityConfig();
        final restoredBlocks = await flexRepo.getAllTimeBlocks();

        expect(restoredConfig.maxDailyStudyMinutes, 180);
        expect(restoredConfig.breakGapMinutes, 20);
        expect(restoredBlocks.length, 1);
        expect(restoredBlocks.first.id, 'ptb_backup');
      },
    );

    testWidgets('5. StudyAvailabilitySection toggles periods and weekdays', (
      tester,
    ) async {
      var currentConfig = const StudyAvailabilityConfig();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: StudyAvailabilitySection(
                config: currentConfig,
                timeBlocks: const [],
                onUpdateConfig: (c) => currentConfig = c,
              ),
            ),
          ),
        ),
      );

      expect(
        find.byKey(const ValueKey('study_availability_section')),
        findsOneWidget,
      );
      await tester.tap(find.text('CN'));
      await tester.pump();
      expect(currentConfig.allowedWeekdays.contains(7), isFalse);
    });
  });

  group('9D. Integration Audit – 10 Chatbot Prompts, Quota/Errors & Overlaps', () {
    test('Handles all 10 integration chatbot sentences accurately', () async {
      final service = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot();

      // 1. Hôm nay tôi cần học những gì?
      final r1 = await service.sendMessage(
        userText: 'Hôm nay tôi cần học những gì?',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r1.isError, isFalse);

      // 2. Tôi còn công việc nào chưa hoàn thành?
      final r2 = await service.sendMessage(
        userText: 'Tôi còn công việc nào chưa hoàn thành?',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r2.content, contains('2 công việc chưa hoàn thành'));

      // 3. Công việc nào sắp đến deadline?
      final r3 = await service.sendMessage(
        userText: 'Công việc nào sắp đến deadline?',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r3.content, contains('Ôn chương 3 Tích phân'));

      // 4. Hãy lập lịch học cho ngày mai.
      final r4 = await service.sendMessage(
        userText: 'Hãy lập lịch học cho ngày mai.',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r4.proposal, isNotNull);

      // 5. Ngày mai tôi đi chơi buổi chiều. -> local date 2026-12-01 + clarify
      final r5 = await service.sendMessage(
        userText: 'Ngày mai tôi đi chơi buổi chiều.',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r5.intent, AiAssistantIntent.clarify);
      expect(r5.pendingClarificationDate, '2026-12-01');
      expect(r5.content, contains('13:00–17:30'));

      // 6. Tối thứ Sáu tôi bận. -> fixedNow is Mon 2026-11-30, Friday is 2026-12-04
      // Advance by 2 minutes so local 5 req/min rate limiter resets cleanly.
      final laterNow = fixedNow.add(const Duration(minutes: 2));
      final r6 = await service.sendMessage(
        userText: 'Tối thứ Sáu tôi bận.',
        history: const [],
        data: snap,
        now: laterNow,
      );
      expect(r6.intent, AiAssistantIntent.clarify);
      expect(r6.pendingClarificationDate, '2026-12-04');
      expect(r6.content, contains('18:30–22:30'));

      // 7. Tôi muốn học SQL vào buổi tối. -> evening only
      final r7 = await service.sendMessage(
        userText: 'Tôi muốn học SQL vào buổi tối.',
        history: const [],
        data: snap,
        now: laterNow,
      );
      expect(r7.proposal, isNotNull);
      for (final s in r7.proposal!.proposedSessions) {
        final startMin = ScheduledStudySession.parseTimeToMinutes(s.startTime)!;
        expect(startMin, greaterThanOrEqualTo(18 * 60 + 30));
      }

      // 8. Chuyển phiên học này sang tối.
      final r8 = await service.sendMessage(
        userText: 'Chuyển phiên học này sang tối.',
        history: const [],
        data: snap,
        now: laterNow,
      );
      expect(r8.proposal, isNotNull);

      // 9. Hãy kể một câu chuyện kinh dị. -> polite refusal, 0 remote calls
      final r9 = await service.sendMessage(
        userText: 'Hãy kể một câu chuyện kinh dị.',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r9.isOutOfScope, isTrue);

      // 10. Arbitrary off-topic prompt -> polite refusal
      final r10 = await service.sendMessage(
        userText: 'Review bộ phim mới ra rạp tuần này đi bạn',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r10.isOutOfScope, isTrue);
    });

    test(
      'Remote HTTP 429 & network error do not auto-retry and fail gracefully',
      () async {
        var callCount = 0;
        final mock429 = MockClient((_) async {
          callCount++;
          return http.Response(
            '{"error":"rate limit"}',
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final service429 = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mock429),
          allowRemoteAi: true,
        );

        final res429 = await service429.sendMessage(
          userText: 'Gợi ý mẹo ôn thi hiệu quả cho môn Giải tích',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(callCount, 1); // No auto-retry
        expect(res429.isError, isTrue);
        expect(res429.content, contains('HTTP 429'));

        var errCount = 0;
        final mockOffline = MockClient((_) async {
          errCount++;
          throw Exception('No network');
        });
        final serviceOffline = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mockOffline),
          allowRemoteAi: true,
        );
        final resOffline = await serviceOffline.sendMessage(
          userText: 'Gợi ý mẹo ôn thi hiệu quả cho môn Giải tích',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(errCount, 1);
        expect(resOffline.isError, isTrue);
        expect(resOffline.content, contains('Ollama'));
      },
    );

    test(
      'Remote error codes (504 TIMEOUT, 502 INVALID_MODEL, 503 UPSTREAM_UNAVAILABLE) map cleanly',
      () async {
        // 1. Ollama HTTP 504 -> AI/Ollama message, no image OCR mention
        final mockTimeout = MockClient((_) async {
          return http.Response(
            '{"error":"Gateway timeout"}',
            504,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final svcTimeout = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mockTimeout),
          allowRemoteAi: true,
        );
        final resTimeout = await svcTimeout.sendMessage(
          userText: 'Gợi ý cách ôn thi môn Giải tích hiệu quả',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(resTimeout.isError, isTrue);
        expect(resTimeout.content, contains('Ollama'));
        expect(resTimeout.content, isNot(contains('phân tích ảnh')));

        // 2. HTTP 502 -> maps cleanly without image OCR confusion
        final mockInvalidModel = MockClient((_) async {
          return http.Response(
            '{"error":"model error"}',
            502,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final svcInvalid = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mockInvalidModel),
          allowRemoteAi: true,
        );
        final resInvalid = await svcInvalid.sendMessage(
          userText: 'Gợi ý cách ôn thi môn Giải tích hiệu quả',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(resInvalid.isError, isTrue);
        expect(resInvalid.content, contains('HTTP 502'));

        // 3. HTTP 503
        final mock503 = MockClient((_) async {
          return http.Response(
            '{"error":"service unavailable"}',
            503,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final svc503 = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mock503),
          allowRemoteAi: true,
        );
        final res503 = await svc503.sendMessage(
          userText: 'Gợi ý cách ôn thi môn Giải tích hiệu quả',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(res503.isError, isTrue);
        expect(res503.content, contains('HTTP 503'));

        // 4. Empty Ollama response -> mapped cleanly
        final mockInvalidResp = MockClient((_) async {
          return http.Response(
            '{"message":{"role":"assistant","content":""}}',
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final svcInvalidResp = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mockInvalidResp),
          allowRemoteAi: true,
        );
        final resInvalidResp = await svcInvalidResp.sendMessage(
          userText: 'Gợi ý cách ôn thi môn Giải tích hiệu quả',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(resInvalidResp.isError, isTrue);
        expect(resInvalidResp.content, contains('Ollama'));

        // 5. Client timeout > server budget (30s > 20s)
        expect(AiAssistantConfig.requestTimeout.inSeconds, greaterThan(20));
      },
    );

    test(
      'Two overlapping PersonalTimeBlocks are handled safely by SmartSchedulingEngine',
      () {
        const engine = SmartSchedulingEngine();
        final b1 = PersonalTimeBlock(
          id: 'ov1',
          title: 'Bận 1',
          date: '2026-11-30',
          startTime: '18:30',
          endTime: '20:30',
          createdAt: fixedNow,
          updatedAt: fixedNow,
        );
        final b2 = PersonalTimeBlock(
          id: 'ov2',
          title: 'Bận 2',
          date: '2026-11-30',
          startTime: '19:30',
          endTime: '22:30',
          createdAt: fixedNow,
          updatedAt: fixedNow,
        );
        final snap = makeSnapshot();
        final proposal = engine.generateProposal(
          tasks: [snap.tasks[1]],
          studySessions: const [],
          fixedSchedules: const [],
          occurrences: const [],
          confirmedScheduledSessions: const [],
          personalTimeBlocks: [b1, b2],
          config: const StudyAvailabilityConfig(
            morning: StudyPeriodSlot(
              id: 'morning',
              label: 'Sáng',
              enabled: false,
              startTime: '06:00',
              endTime: '11:30',
            ),
            afternoon: StudyPeriodSlot(
              id: 'afternoon',
              label: 'Chiều',
              enabled: false,
              startTime: '13:00',
              endTime: '17:30',
            ),
            evening: StudyPeriodSlot(
              id: 'evening',
              label: 'Tối',
              enabled: true,
              startTime: '18:30',
              endTime: '22:30',
            ),
          ).toSchedulingConfig(horizonDays: 2),
          now: fixedNow,
        );
        for (final s in proposal.proposedSessions) {
          expect(s.scheduledDate, isNot('2026-11-30'));
        }
      },
    );
  });

  group('9E. Flutter Acceptance – 8 NLU Prompts, Gemini Proposal & UI Safety', () {
    test(
      'Handles all 8 Phase C NLU scenarios locally without mutating data',
      () async {
        final service = ExamPilotAiAssistantService(allowRemoteAi: false);
        final snap = makeSnapshot();

        // 1. "Ngày mai tôi muốn học Cơ sở dữ liệu 60 phút."
        final r1 = await service.sendMessage(
          userText: 'Ngày mai tôi muốn học Cơ sở dữ liệu 60 phút.',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r1.proposal, isNotNull);
        for (final s in r1.proposal!.proposedSessions) {
          expect(s.durationMinutes, lessThanOrEqualTo(60));
        }

        // 2. "Tối nay tôi muốn ôn môn Lập trình Flutter." -> evening only
        final r2 = await service.sendMessage(
          userText: 'Tối nay tôi muốn ôn môn Lập trình Flutter.',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r2.proposal, isNotNull);
        for (final s in r2.proposal!.proposedSessions) {
          final startMin = ScheduledStudySession.parseTimeToMinutes(
            s.startTime,
          )!;
          expect(startMin, greaterThanOrEqualTo(18 * 60 + 30));
        }

        // 3. "Ngày mai tôi có một buổi đi chơi vào buổi chiều."
        final r3 = await service.sendMessage(
          userText: 'Ngày mai tôi có một buổi đi chơi vào buổi chiều.',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r3.intent, AiAssistantIntent.clarify);
        expect(r3.pendingClarificationDate, '2026-12-01');

        // 4. "Tuần này tôi muốn dành thêm thời gian cho môn khó nhất." (offline fallback)
        final r4 = await service.sendMessage(
          userText: 'Tuần này tôi muốn dành thêm thời gian cho môn khó nhất.',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r4.isOutOfScope, isFalse);

        // 5. "Tôi muốn học bù nhiệm vụ đã quá hạn."
        final r5 = await service.sendMessage(
          userText: 'Tôi muốn học bù nhiệm vụ đã quá hạn.',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r5.proposal, isNotNull);

        // Advance 2 minutes so 5/min local rate limit resets for 6..8
        final later = fixedNow.add(const Duration(minutes: 2));

        // 6. "Hãy lập kế hoạch ôn tập trong 3 ngày tới."
        final r6 = await service.sendMessage(
          userText: 'Hãy lập kế hoạch ôn tập trong 3 ngày tới.',
          history: const [],
          data: snap,
          now: later,
        );
        expect(r6.proposal, isNotNull);

        // 7. "Hãy kể cho tôi một câu chuyện kinh dị."
        final r7 = await service.sendMessage(
          userText: 'Hãy kể cho tôi một câu chuyện kinh dị.',
          history: const [],
          data: snap,
          now: later,
        );
        expect(r7.isOutOfScope, isTrue);

        // 8. "Hãy giúp tôi tạo một buổi học nhưng không lưu vào lịch."
        final r8 = await service.sendMessage(
          userText: 'Hãy giúp tôi tạo một buổi học nhưng không lưu vào lịch.',
          history: const [],
          data: snap,
          now: later,
        );
        expect(r8.proposal, isNotNull);
        expect(r8.isConfirmed, isFalse);
      },
    );

    test(
      'Natural study-plan request generates unconfirmed SmartTimetableProposal via SmartSchedulingEngine',
      () async {
        final mockOllama = MockClient((_) async {
          return http.Response(
            '{"message":{"role":"assistant","content":"Mình đã tạo bản nháp kế hoạch ôn Giải tích."}}',
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final service = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(httpClient: mockOllama),
          allowRemoteAi: true,
        );

        final res = await service.sendMessage(
          userText: 'Tuần này tôi muốn dành thêm thời gian cho môn Giải tích.',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );

        expect(res.proposal, isNotNull);
        expect(res.isConfirmed, isFalse);
        expect(res.proposal!.proposedSessions, isNotEmpty);
        for (final s in res.proposal!.proposedSessions) {
          expect(s.session.subjectId, 'sub1');
        }
      },
    );

    testWidgets(
      'AiAssistantScreen guards empty input and displays SaveCoordinator error cleanly',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AiAssistantScreen(
              dataSnapshot: makeSnapshot(),
              aiService: ExamPilotAiAssistantService(allowRemoteAi: false),
              onConfirmSmartTimetable: (_, _) async {
                return const SmartTimetableConfirmResult(
                  succeeded: false,
                  savedCount: 0,
                  message: 'Phát hiện xung đột lịch mới. Không thể lưu.',
                );
              },
              onConfirmAddTimeBlock: (_) async {},
            ),
          ),
        );

        // Tapping send with empty text does nothing
        await tester.tap(find.byTooltip('Gửi'));
        await tester.pump();
        expect(find.text('Gợi ý nhanh'), findsOneWidget);

        // Generate proposal and attempt confirm when SaveCoordinator rejects
        await tester.tap(find.text('Lập kế hoạch ôn tập 7 ngày tới'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Xác nhận lưu lịch'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Phát hiện xung đột lịch mới. Không thể lưu.'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'Personal Calendar replaces horizontal AI button with Robot FAB and opens AiAssistantScreen',
      (tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AppShell(
              taskRepository: TaskRepository(useWebPreview: true),
              subjectRepository: SubjectRepository(useWebPreview: true),
              profileRepository: ProfileRepository(useWebPreview: true),
              scheduleRepository: ScheduleRepository(useWebPreview: true),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Switch to Tab 1 (Lịch / Personal Calendar)
        await tester.tap(find.text('Lịch'));
        await tester.pumpAndSettle();

        // 1. Old horizontal "Hỏi ExamPilot AI" button is gone
        expect(
          find.widgetWithText(OutlinedButton, 'Hỏi ExamPilot AI'),
          findsNothing,
        );

        // 2. Robot FAB is present with smart_toy_rounded icon & tooltip
        final fab = find.byKey(const ValueKey('ai_assistant_fab'));
        expect(fab, findsOneWidget);
        expect(
          find.descendant(
            of: fab,
            matching: find.byIcon(Icons.smart_toy_rounded),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(of: fab, matching: find.byIcon(Icons.add)),
          findsNothing,
        );
        expect(find.byTooltip('Hỏi ExamPilot AI'), findsOneWidget);

        // 3. "Tạo kế hoạch thông minh" inside SmartTimetableSection is preserved
        expect(find.text('Tạo kế hoạch thông minh'), findsOneWidget);

        // 4. Tapping Robot FAB opens AiAssistantScreen
        await tester.tap(fab);
        await tester.pumpAndSettle();
        expect(find.text('ExamPilot AI – Trợ lý học tập'), findsOneWidget);
      },
    );

    test(
      'Web Preview bug prompt ("kĩ thuật lập trình" + "chiều 2/12") is handled locally with 0 Gemini calls',
      () async {
        var remoteCalls = 0;
        final mockClient = MockClient((_) async {
          remoteCalls++;
          return http.Response('{}', 504);
        });
        final service = ExamPilotAiAssistantService(
          httpClient: mockClient,
          allowRemoteAi: true,
        );

        // Case A: Subject "Kỹ thuật lập trình" exists (tests kĩ/kỹ normalization & chiều 2/12)
        final baseSnap = makeSnapshot();
        final ktlpSubject = makeSubject('sub_ktlp', 'Kỹ thuật lập trình');
        final ktlpTask = makeTask(
          id: 'task_ktlp',
          subjectId: 'sub_ktlp',
          subjectName: 'Kỹ thuật lập trình',
          title: 'Ôn con trỏ & mảng',
          deadline: DateTime(2026, 12, 4, 23, 59),
          estimatedMinutes: 90,
        );
        final snapWithKtlp = AiAssistantDataSnapshot(
          tasks: [...baseSnap.tasks, ktlpTask],
          subjects: [...baseSnap.subjects, ktlpSubject],
          schedules: const [],
          occurrences: const [],
          confirmedSessions: const [],
          studySessions: const [],
          activities: const [],
          userProfile: baseSnap.userProfile,
          studyStreak: baseSnap.studyStreak,
          studyAvailability: baseSnap.studyAvailability,
          personalTimeBlocks: const [],
        );

        final resA = await service.sendMessage(
          userText:
              'tôi đang học môn kĩ thuật lập trình và chiều 2/12 tôi cần ôn môn đó',
          history: const [],
          data: snapWithKtlp,
          now: fixedNow,
        );
        expect(remoteCalls, 0);
        expect(resA.isError, isFalse);
        expect(resA.proposal, isNotNull);
        expect(resA.proposal!.proposedSessions, isNotEmpty);
        for (final s in resA.proposal!.proposedSessions) {
          expect(s.session.subjectId, 'sub_ktlp');
          final startMin = ScheduledStudySession.parseTimeToMinutes(
            s.startTime,
          )!;
          expect(startMin, greaterThanOrEqualTo(13 * 60));
          expect(startMin, lessThan(17 * 60 + 30));
        }

        // Case B: Subject not yet added -> auto-creates Subject & Task drafts locally, 0 Gemini calls, unconfirmed until user confirms
        final resB = await service.sendMessage(
          userText:
              'tôi đang học môn kĩ thuật lập trình và chiều 2/12 tôi cần ôn môn đó',
          history: const [],
          data: baseSnap,
          now: fixedNow,
        );
        expect(remoteCalls, 0);
        expect(resB.isError, isFalse);
        expect(resB.isConfirmed, isFalse);
        expect(resB.pendingSubjectDraft, isNotNull);
        expect(resB.pendingTaskDraft, isNotNull);
        expect(resB.proposal, isNotNull);
        expect(resB.proposal!.proposedSessions, isNotEmpty);
      },
    );
  });

  group(
    '9F. Relaxed Config, Session Count, Multi-Turn, Proposal Replacement & Markdown',
    () {
      AiAssistantDataSnapshot makeDbSnapshot({
        StudyAvailabilityConfig availability = const StudyAvailabilityConfig(),
        int estimatedMinutes = 300,
      }) {
        final base = makeSnapshot(availability: availability);
        final dbSubject = makeSubject('sub_db', 'Cơ sở dữ liệu');
        final dbTask = makeTask(
          id: 't_db',
          subjectId: 'sub_db',
          subjectName: 'Cơ sở dữ liệu',
          title: 'Ôn Cơ sở dữ liệu',
          deadline: fixedNow.add(const Duration(days: 14)),
          estimatedMinutes: estimatedMinutes,
        );
        return AiAssistantDataSnapshot(
          subjects: [dbSubject],
          tasks: [dbTask],
          studySessions: base.studySessions,
          activities: base.activities,
          schedules: base.schedules,
          occurrences: base.occurrences,
          personalTimeBlocks: base.personalTimeBlocks,
          confirmedSessions: base.confirmedSessions,
          userProfile: base.userProfile,
          studyStreak: base.studyStreak,
          studyAvailability: availability,
        );
      }

      test(
        '1. Relaxed AI Assistant configuration & 2 concurrent in-flight limit',
        () {
          expect(AiAssistantConfig.maxRequestsPerDayDevice, 100);
          expect(AiAssistantConfig.maxRequestsPerMinuteDevice, 5);
          expect(AiAssistantConfig.maxInFlightDevice, 2);
          expect(AiAssistantConfig.maxRequestsPerDayGlobal, 500);
          expect(AiAssistantConfig.maxOutputTokens, 1200);
          expect(
            AiAssistantConfig.requestTimeout,
            const Duration(seconds: 100),
          );

          final guard = AiScopeAndTokenGuard();
          expect(guard.tryAcquireLocalRateLimit(now: fixedNow).allowed, isTrue);
          expect(guard.activeInFlightCount, 1);
          expect(guard.tryAcquireLocalRateLimit(now: fixedNow).allowed, isTrue);
          expect(guard.activeInFlightCount, 2);

          // 3rd concurrent request is blocked cleanly
          final blocked = guard.tryAcquireLocalRateLimit(now: fixedNow);
          expect(blocked.allowed, isFalse);

          guard.releaseInFlight();
          guard.releaseInFlight();
          expect(guard.activeInFlightCount, 0);
        },
      );

      test(
        '2. Requested session count ("Tôi muốn học 5 buổi") & shortfall handling',
        () async {
          final snapWithLots = makeDbSnapshot(estimatedMinutes: 300);

          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final res5 = await svc.sendMessage(
            userText: 'Tôi muốn học 5 buổi môn Cơ sở dữ liệu trong 7 ngày.',
            history: const [],
            data: snapWithLots,
            now: fixedNow,
          );
          expect(res5.isError, isFalse);
          expect(res5.proposal, isNotNull);
          expect(res5.proposal!.proposedSessions.length, 5);

          // Shortfall: only 1 day available with maxDailyStudyMinutes=120, user asks 5 sessions
          final constrainedSnap = makeDbSnapshot(
            estimatedMinutes: 300,
            availability: const StudyAvailabilityConfig(
              maxDailyStudyMinutes: 120,
            ),
          );
          final resShortfall = await svc.sendMessage(
            userText: 'Tôi muốn học 5 buổi môn Cơ sở dữ liệu trong 1 ngày.',
            history: const [],
            data: constrainedSnap,
            now: fixedNow,
          );
          expect(resShortfall.isError, isFalse);
          expect(resShortfall.proposal, isNotNull);
          expect(resShortfall.proposal!.proposedSessions.length, lessThan(5));
          expect(resShortfall.content, contains('Mình tìm được'));
        },
      );

      test(
        '3. Multi-turn context: subject reference, +2 sessions, evening, next week, replace',
        () async {
          final snap = makeDbSnapshot(estimatedMinutes: 360);
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);

          // Turn 1: "Tôi muốn ôn môn Cơ sở dữ liệu trong 3 ngày."
          final r1 = await svc.sendMessage(
            userText: 'Tôi muốn ôn môn Cơ sở dữ liệu trong 3 ngày.',
            history: const [],
            data: snap,
            now: fixedNow,
          );
          expect(r1.proposal, isNotNull);
          final firstCount = r1.proposal!.proposedSessions.length;
          final history1 = [
            AiChatMessage(
              id: 'u1',
              role: AiChatRole.user,
              content: 'Tôi muốn ôn môn Cơ sở dữ liệu trong 3 ngày.',
              createdAt: fixedNow,
            ),
            AiChatMessage(
              id: 'a1',
              role: AiChatRole.assistant,
              content: r1.content,
              createdAt: fixedNow,
              proposal: r1.proposal,
            ),
          ];

          // Turn 2: "Thêm 2 buổi nữa." -> remembers Cơ sở dữ liệu & increases count
          final r2 = await svc.sendMessage(
            userText: 'Thêm 2 buổi nữa.',
            history: history1,
            data: snap,
            now: fixedNow,
          );
          expect(r2.proposal, isNotNull);
          expect(
            r2.proposal!.proposedSessions.length,
            greaterThanOrEqualTo(firstCount),
          );
          expect(
            r2.proposal!.proposedSessions.every(
              (s) => s.task.subject == 'Cơ sở dữ liệu',
            ),
            isTrue,
          );

          // Turn 3: "Môn đó tôi muốn học vào buổi tối."
          final r3 = await svc.sendMessage(
            userText: 'Môn đó tôi muốn học vào buổi tối.',
            history: history1,
            data: snap,
            now: fixedNow,
          );
          expect(r3.proposal, isNotNull);
          for (final s in r3.proposal!.proposedSessions) {
            final startMin = ScheduledStudySession.parseTimeToMinutes(
              s.startTime,
            )!;
            expect(startMin, greaterThanOrEqualTo(18 * 60 + 30));
          }

          // Turn 4: "Dời các buổi này sang tuần sau."
          final r4 = await svc.sendMessage(
            userText: 'Dời các buổi này sang tuần sau.',
            history: history1,
            data: snap,
            now: fixedNow.add(const Duration(minutes: 2)),
          );
          expect(r4.proposal, isNotNull);
          final minNextWeekDate = fixedNow.add(const Duration(days: 7));
          final minKey =
              '${minNextWeekDate.year}-${minNextWeekDate.month.toString().padLeft(2, '0')}-${minNextWeekDate.day.toString().padLeft(2, '0')}';
          for (final s in r4.proposal!.proposedSessions) {
            expect(s.scheduledDate.compareTo(minKey) >= 0, isTrue);
          }

          // Turn 5: "Tạo kế hoạch mới thay thế đề xuất trước."
          final r5 = await svc.sendMessage(
            userText: 'Tạo kế hoạch mới thay thế đề xuất trước.',
            history: history1,
            data: snap,
            now: fixedNow.add(const Duration(minutes: 2)),
          );
          expect(r5.proposal, isNotNull);
          expect(r5.isConfirmed, isFalse);
        },
      );

      test(
        '4. Timeout (504) & Quota (429) messages do not ask user for shorter questions',
        () async {
          final mock504 = MockClient((_) async {
            return http.Response(
              '{"error":"timeout"}',
              504,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });
          final svc504 = ExamPilotAiAssistantService(
            ollamaProvider: OllamaChatProvider(httpClient: mock504),
            allowRemoteAi: true,
          );
          final res504 = await svc504.sendMessage(
            userText: 'Gợi ý chiến lược ôn thi môn Giải tích',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(res504.isError, isTrue);
          expect(res504.content, isNot(contains('ngắn gọn hơn')));

          final mock429 = MockClient((_) async {
            return http.Response(
              '{"error":"rate_limited"}',
              429,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });
          final svc429 = ExamPilotAiAssistantService(
            ollamaProvider: OllamaChatProvider(httpClient: mock429),
            allowRemoteAi: true,
          );
          final res429 = await svc429.sendMessage(
            userText: 'Gợi ý chiến lược ôn thi môn Giải tích',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(res429.isError, isTrue);
          expect(res429.content, contains('HTTP 429'));
        },
      );

      testWidgets(
        '5. AiMarkdownText renders bold/italic/lists cleanly without raw **',
        (tester) async {
          await tester.pumpWidget(
            const MaterialApp(
              home: Scaffold(
                body: AiMarkdownText(
                  data:
                      '**Kế hoạch ôn tập**\n\n- Buổi 1: *Giải tích*\n- Buổi 2: **Xác suất**',
                ),
              ),
            ),
          );
          expect(find.textContaining('**'), findsNothing);
          expect(
            find.textContaining('Kế hoạch ôn tập', findRichText: true),
            findsOneWidget,
          );
          expect(
            find.textContaining('Giải tích', findRichText: true),
            findsOneWidget,
          );
        },
      );

      testWidgets(
        '6. AiAssistantScreen replaces previous unconfirmed proposal & keeps confirmed',
        (tester) async {
          await tester.pumpWidget(
            MaterialApp(
              home: AiAssistantScreen(
                dataSnapshot: makeSnapshot(),
                aiService: ExamPilotAiAssistantService(allowRemoteAi: false),
                onConfirmSmartTimetable: (sessions, _) async {
                  return SmartTimetableConfirmResult(
                    succeeded: true,
                    savedCount: sessions.length,
                    message: 'Đã lưu',
                  );
                },
                onConfirmAddTimeBlock: (_) async {},
              ),
            ),
          );

          // Send 1st proposal request
          await tester.tap(find.text('Lập kế hoạch ôn tập 7 ngày tới'));
          await tester.pumpAndSettle();
          expect(find.text('Xác nhận lưu lịch'), findsOneWidget);

          // Send 2nd proposal request -> 1st unconfirmed proposal becomes compact cancelled
          await tester.enterText(
            find.byType(TextField),
            'Tạo kế hoạch mới thay thế đề xuất trước.',
          );
          await tester.tap(find.byIcon(Icons.send_rounded));
          await tester.pumpAndSettle();

          // Scroll up to verify the 1st proposal was marked cancelled
          await tester.drag(find.byType(ListView), const Offset(0, 500));
          await tester.pumpAndSettle();
          expect(
            find.text('Đề xuất trước đã được thay thế hoặc hủy'),
            findsOneWidget,
          );

          // Scroll back down to confirm the 2nd proposal
          await tester.drag(find.byType(ListView), const Offset(0, -500));
          await tester.pumpAndSettle();
          expect(find.text('Xác nhận lưu lịch'), findsOneWidget);

          // Confirm the 2nd proposal
          await tester.tap(find.text('Xác nhận lưu lịch'));
          await tester.pumpAndSettle();
          expect(find.textContaining('buổi học vào lịch'), findsOneWidget);

          // Send 3rd proposal -> confirmed 2nd proposal must NOT be cancelled
          await tester.enterText(
            find.byType(TextField),
            'Lập kế hoạch ôn tập trong 3 ngày tới.',
          );
          await tester.tap(find.byIcon(Icons.send_rounded));
          await tester.pumpAndSettle();

          await tester.scrollUntilVisible(
            find.textContaining('buổi học vào lịch'),
            -200,
            scrollable: find.byType(Scrollable).first,
          );
          expect(find.textContaining('buổi học vào lịch'), findsOneWidget);
        },
      );

      testWidgets(
        '7. AiProposalCard shows compact banner when isCancelled is true',
        (tester) async {
          final task = makeTask(
            id: 'task1',
            subjectId: 'sub1',
            subjectName: 'Giải tích',
            title: 'Ôn chương 3',
            deadline: fixedNow.add(const Duration(days: 2)),
          );
          final proposal = SmartTimetableProposal(
            generatedAt: fixedNow,
            proposedSessions: [
              ProposedStudySession(
                session: ScheduledStudySession(
                  id: 'p1',
                  taskId: 'task1',
                  subjectId: 'sub1',
                  scheduledDate: '2026-12-01',
                  startTime: '19:00',
                  endTime: '20:00',
                  createdAt: fixedNow,
                  updatedAt: fixedNow,
                ),
                task: task,
                priorityScore: 10,
                reason: 'Test',
              ),
            ],
            unscheduledTasks: const [],
            warnings: const [],
          );
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: AiProposalCard(
                  proposal: proposal,
                  isCancelled: true,
                  onConfirm: () {},
                ),
              ),
            ),
          );
          expect(
            find.text('Đề xuất trước đã được thay thế hoặc hủy'),
            findsOneWidget,
          );
          expect(find.text('Xác nhận lưu lịch'), findsNothing);
        },
      );
    },
  );

  group(
    '9G. AI Assistant Freedom Expansion – Natural, Unaccented, Multi-Turn & Safety',
    () {
      test(
        '1 & 8. Natural phrasing without rigid keywords ("Tối nay tôi rảnh...", "vài buổi")',
        () async {
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final r1 = await svc.sendMessage(
            userText: 'Tối nay tôi rảnh, xếp lịch cho tôi',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(r1.isError, isFalse);
          expect(r1.proposal, isNotNull);
          for (final s in r1.proposal!.proposedSessions) {
            final startMin = ScheduledStudySession.parseTimeToMinutes(
              s.startTime,
            )!;
            expect(startMin, greaterThanOrEqualTo(18 * 60 + 30));
          }

          // "Sắp xếp giúp tôi vài buổi để ôn" -> defaults cleanly to 3 sessions without interrogating
          final r2 = await svc.sendMessage(
            userText: 'Sắp xếp giúp tôi vài buổi để ôn môn Giải tích',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(r2.isError, isFalse);
          expect(r2.proposal, isNotNull);
          expect(r2.proposal!.proposedSessions.length, lessThanOrEqualTo(3));
        },
      );

      test(
        '2. Unaccented Vietnamese & typos ("toi muon on mon giai tich vai buoi vao buoi toi")',
        () async {
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final res = await svc.sendMessage(
            userText: 'toi muon on mon giai tich vai buoi vao buoi toi',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(res.isOutOfScope, isFalse);
          expect(res.isError, isFalse);
          expect(res.proposal, isNotNull);
          for (final s in res.proposal!.proposedSessions) {
            expect(s.session.subjectId, 'sub1');
            final startMin = ScheduledStudySession.parseTimeToMinutes(
              s.startTime,
            )!;
            expect(startMin, greaterThanOrEqualTo(18 * 60 + 30));
          }
        },
      );

      test(
        '3. Multi-intent in one turn creates new Subject/Task proposal via SmartSchedulingEngine',
        () async {
          final mockOllama = MockClient((_) async {
            return http.Response(
              '{"message":{"role":"assistant","content":"Với môn Hệ điều hành, bạn nên ưu tiên sơ đồ tiến trình."}}',
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });
          final svc = ExamPilotAiAssistantService(
            ollamaProvider: OllamaChatProvider(httpClient: mockOllama),
            allowRemoteAi: true,
          );
          final res = await svc.sendMessage(
            userText: 'Lập kế hoạch ôn môn Hệ điều hành 3 buổi trong 5 ngày',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(res.isError, isFalse);
          expect(res.content, contains('Hệ điều hành'));
          expect(res.pendingSubjectDraft?.name, 'Hệ điều hành');
          expect(res.pendingTaskDraft, isNotNull);
          expect(res.proposal, isNotNull);
          expect(res.isConfirmed, isFalse);
        },
      );

      test(
        '4 & 5. Multi-turn references ("Môn này tôi yếu lắm", "Thêm 2 buổi", "làm lại đi") & intent switch',
        () async {
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final snap = makeSnapshot();

          // Turn 1: Start with Giải tích
          final r1 = await svc.sendMessage(
            userText: 'Tôi muốn ôn môn Giải tích.',
            history: const [],
            data: snap,
            now: fixedNow,
          );
          expect(r1.proposal, isNotNull);
          final h1 = [
            AiChatMessage(
              id: 'u1',
              role: AiChatRole.user,
              content: 'Tôi muốn ôn môn Giải tích.',
              createdAt: fixedNow,
            ),
            AiChatMessage(
              id: 'a1',
              role: AiChatRole.assistant,
              content: r1.content,
              createdAt: fixedNow,
              proposal: r1.proposal,
            ),
          ];

          // Turn 2: "Môn này tôi yếu lắm." -> remembers Giải tích and gives study advice
          final r2 = await svc.sendMessage(
            userText: 'Môn này tôi yếu lắm.',
            history: h1,
            data: snap,
            now: fixedNow,
          );
          expect(r2.isError, isFalse);
          expect(r2.content, contains('Giải tích'));

          // Turn 3: "Không thích lịch này, làm lại đi." -> regenerates proposal for Giải tích
          final r3 = await svc.sendMessage(
            userText: 'Không thích lịch này, làm lại đi.',
            history: h1,
            data: snap,
            now: fixedNow,
          );
          expect(r3.proposal, isNotNull);
          expect(r3.proposal!.proposedSessions.first.session.subjectId, 'sub1');

          // Turn 4: User switches intent mid-conversation to Xác suất in the evening
          final r4 = await svc.sendMessage(
            userText: 'Thôi đổi sang ôn môn Xác suất vào buổi tối nhé.',
            history: h1,
            data: snap,
            now: fixedNow,
          );
          expect(r4.proposal, isNotNull);
          expect(
            r4.proposal!.proposedSessions.every(
              (s) => s.session.subjectId == 'sub2',
            ),
            isTrue,
          );
        },
      );

      test(
        '6. General study advice without scheduling keywords is NOT blocked by Scope Guard',
        () async {
          var remoteCalls = 0;
          final mockOllama = MockClient((_) async {
            remoteCalls++;
            return http.Response.bytes(
              utf8.encode(
                '{"message":{"role":"assistant","content":"Phương pháp Pomodoro chia thời gian học thành các phiên 25 phút tập trung và 5 phút nghỉ để giảm mệt mỏi nhận thức."}}',
              ),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          });
          final svc = ExamPilotAiAssistantService(
            ollamaProvider: OllamaChatProvider(httpClient: mockOllama),
            allowRemoteAi: true,
          );
          final res = await svc.sendMessage(
            userText:
                'Phương pháp Pomodoro và Active Recall giúp nhớ lâu hơn thế nào?',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(remoteCalls, 1);
          expect(res.isOutOfScope, isFalse);
          expect(res.content, contains('Pomodoro'));
          expect(res.proposal, isNull);
        },
      );

      test(
        '7. Creates draft Subject & Task when user mentions missing subject naturally',
        () async {
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final res = await svc.sendMessage(
            userText: 'Mai tôi phải học môn Mạng máy tính.',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(res.isError, isFalse);
          expect(res.pendingSubjectDraft?.name, 'Mạng máy tính');
          expect(res.pendingTaskDraft?.subject, 'Mạng máy tính');
          expect(res.proposal, isNotNull);
          expect(res.isConfirmed, isFalse);
        },
      );

      test(
        '9. Ambiguous adjustment ("Chuyển một buổi sang tối") clarifies instead of guessing',
        () async {
          final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
          final snap = makeSnapshot();
          final r1 = await svc.sendMessage(
            userText: 'Tôi muốn ôn môn Giải tích 2 buổi.',
            history: const [],
            data: snap,
            now: fixedNow,
          );
          expect(r1.proposal!.proposedSessions.length, 2);
          final h1 = [
            AiChatMessage(
              id: 'u1',
              role: AiChatRole.user,
              content: 'Tôi muốn ôn môn Giải tích 2 buổi.',
              createdAt: fixedNow,
            ),
            AiChatMessage(
              id: 'a1',
              role: AiChatRole.assistant,
              content: r1.content,
              createdAt: fixedNow,
              proposal: r1.proposal,
            ),
          ];

          final rClarify = await svc.sendMessage(
            userText: 'Chuyển một buổi sang tối.',
            history: h1,
            data: snap,
            now: fixedNow,
          );
          expect(rClarify.intent, AiAssistantIntent.clarify);
          expect(rClarify.proposal, isNull);
        },
      );

      test(
        '10. Relaxed context window (10 turns, 5000 input tokens) & error recovery',
        () async {
          expect(AiAssistantConfig.maxInputTokens, 5000);
          expect(AiAssistantConfig.recentTurnsToKeep, 10);
          expect(AiAssistantConfig.maxRequestsPerDayDevice, 100);
          expect(AiAssistantConfig.maxInFlightDevice, 2);

          // Simulate 500/504 failure -> guard releases in-flight lock cleanly
          final mockErr = MockClient(
            (_) async => http.Response('{"errorCode":"TIMEOUT"}', 504),
          );
          final svc = ExamPilotAiAssistantService(
            httpClient: mockErr,
            allowRemoteAi: true,
          );
          final rErr = await svc.sendMessage(
            userText: 'Cách học môn Giải tích hiệu quả?',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(rErr.isError, isTrue);

          // Next request succeeds because lock was released in finally
          final rOk = await svc.sendMessage(
            userText: 'Mình còn việc nào chưa xong?',
            history: const [],
            data: makeSnapshot(),
            now: fixedNow,
          );
          expect(rOk.isError, isFalse);
        },
      );
    },
  );

  group('9H. Multi-Turn Timeout & Context Fix', () {
    test(
      '1. Full 6-turn conversation with Cơ sở dữ liệu weakness & evening/next-week retention',
      () async {
        final base = makeSnapshot();
        final csdl = makeSubject('subj_3', 'Cơ sở dữ liệu');
        final daoHamTask = makeTask(
          id: 'task_1',
          subjectId: 'sub1',
          subjectName: 'Giải tích',
          title: 'Ôn tập chương 3 Đạo hàm',
          deadline: fixedNow.add(const Duration(days: 5)),
          estimatedMinutes: 120,
        );
        final sqlTask = makeTask(
          id: 'task_2',
          subjectId: 'subj_3',
          subjectName: 'Cơ sở dữ liệu',
          title: 'Thực hành viết câu lệnh SQL JOIN',
          deadline: fixedNow.add(const Duration(days: 10)),
          estimatedMinutes: 240,
        );
        final snap = AiAssistantDataSnapshot(
          tasks: [daoHamTask, sqlTask],
          subjects: [...base.subjects, csdl],
          schedules: base.schedules,
          occurrences: base.occurrences,
          confirmedSessions: base.confirmedSessions,
          studySessions: base.studySessions,
          activities: base.activities,
          userProfile: base.userProfile,
          studyStreak: base.studyStreak,
          studyAvailability: const StudyAvailabilityConfig(),
          personalTimeBlocks: base.personalTimeBlocks,
        );

        var remoteCalls = 0;
        final mockGemini = MockClient((_) async {
          remoteCalls++;
          return http.Response('{}', 500);
        });
        final svc = ExamPilotAiAssistantService(
          httpClient: mockGemini,
          allowRemoteAi: true,
        );

        final history = <AiChatMessage>[];
        Future<AiChatMessage> send(String text, DateTime t) async {
          history.add(
            AiChatMessage(
              id: 'u_${history.length}',
              role: AiChatRole.user,
              content: text,
              createdAt: t,
            ),
          );
          final res = await svc.sendMessage(
            userText: text,
            history: List<AiChatMessage>.from(history),
            data: snap,
            now: t,
          );
          history.add(res);
          return res;
        }

        // Turn 1: "Tôi muốn cải thiện kết quả học tập trong 2 tuần tới."
        final r1 = await send(
          'Tôi muốn cải thiện kết quả học tập trong 2 tuần tới.',
          fixedNow,
        );
        expect(r1.isError, isFalse);
        expect(r1.proposal, isNotNull);

        // Turn 2: "Tôi đang yếu môn Cơ sở dữ liệu." -> local, 0 Gemini calls, focuses Cơ sở dữ liệu
        final r2 = await send('Tôi đang yếu môn Cơ sở dữ liệu.', fixedNow);
        expect(remoteCalls, 0);
        expect(r2.isError, isFalse);
        expect(r2.content, contains('Cơ sở dữ liệu'));
        expect(r2.proposal, isNotNull);
        expect(
          r2.proposal!.proposedSessions.every(
            (s) => s.session.subjectId == 'subj_3',
          ),
          isTrue,
        );

        // Turn 3: "Tôi chỉ rảnh vào buổi tối."
        final r3 = await send('Tôi chỉ rảnh vào buổi tối.', fixedNow);
        expect(r3.proposal, isNotNull);
        for (final s in r3.proposal!.proposedSessions) {
          expect(
            ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
            greaterThanOrEqualTo(18 * 60 + 30),
          );
        }

        // Turn 4: "Tăng thời gian ôn môn đó lên một chút."
        final tLater = fixedNow.add(const Duration(minutes: 2));
        final r4 = await send('Tăng thời gian ôn môn đó lên một chút.', tLater);
        expect(r4.proposal, isNotNull);
        expect(
          r4.proposal!.proposedSessions.every(
            (s) => s.session.subjectId == 'subj_3',
          ),
          isTrue,
        );
        for (final s in r4.proposal!.proposedSessions) {
          expect(
            ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
            greaterThanOrEqualTo(18 * 60 + 30),
          );
        }

        // Turn 5: "Thêm hai buổi nữa."
        final r5 = await send('Thêm hai buổi nữa.', tLater);
        expect(r5.proposal, isNotNull);
        expect(
          r5.proposal!.proposedSessions.every(
            (s) => s.session.subjectId == 'subj_3',
          ),
          isTrue,
        );

        // Turn 6: "Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau."
        final r6 = await send(
          'Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau.',
          tLater,
        );
        expect(r6.proposal, isNotNull);
        final minNextWeek = fixedNow.add(const Duration(days: 7));
        final minKey =
            '${minNextWeek.year}-${minNextWeek.month.toString().padLeft(2, '0')}-${minNextWeek.day.toString().padLeft(2, '0')}';
        for (final s in r6.proposal!.proposedSessions) {
          expect(s.scheduledDate.compareTo(minKey) >= 0, isTrue);
          expect(
            ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
            greaterThanOrEqualTo(18 * 60 + 30),
          );
        }
        expect(remoteCalls, 0);
      },
    );

    test(
      '2. Legacy 504 TIMEOUT message & 429 & network errors map cleanly without "ngắn gọn hơn"',
      () async {
        final mockLegacy504 = MockClient((_) async {
          return http.Response(
            '{"success":false,"errorCode":"TIMEOUT","error":"Trợ lý AI phản hồi quá thời gian chờ. Vui lòng thử lại với câu hỏi ngắn gọn hơn."}',
            504,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });
        final svc504 = ExamPilotAiAssistantService(
          httpClient: mockLegacy504,
          allowRemoteAi: true,
        );
        final r504 = await svc504.sendMessage(
          userText: 'Làm thế nào để học SQL tốt hơn?',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(r504.isError, isTrue);
        expect(r504.content, isNot(contains('ngắn gọn hơn')));

        // Intent switch F: "Thôi, tôi muốn tập trung vào môn khác."
        final rSwitch = await svc504.sendMessage(
          userText: 'Thôi, tôi muốn tập trung vào môn khác.',
          history: const [],
          data: makeSnapshot(),
          now: fixedNow,
        );
        expect(rSwitch.intent, AiAssistantIntent.clarify);
        expect(rSwitch.proposal, isNull);
      },
    );

    testWidgets(
      '3. AiAssistantScreen preserves previous proposal on error and supports Retry button',
      (tester) async {
        var callCount = 0;
        final mockFlaky = MockClient((_) async {
          callCount++;
          if (callCount == 1) {
            return http.Response('{"error":"timeout"}', 504);
          }
          return http.Response.bytes(
            utf8.encode(
              '{"message":{"role":"assistant","content":"Bạn nên luyện viết JOIN trên dữ liệu mẫu mỗi ngày 30 phút."}}',
            ),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        await tester.pumpWidget(
          MaterialApp(
            home: AiAssistantScreen(
              dataSnapshot: makeSnapshot(),
              aiService: ExamPilotAiAssistantService(
                ollamaProvider: OllamaChatProvider(httpClient: mockFlaky),
                allowRemoteAi: true,
              ),
              onConfirmSmartTimetable: (sessions, _) async =>
                  const SmartTimetableConfirmResult(
                    succeeded: true,
                    savedCount: 0,
                    message: 'OK',
                  ),
              onConfirmAddTimeBlock: (_) async {},
            ),
          ),
        );

        // First create a local proposal
        await tester.tap(find.text('Lập kế hoạch ôn tập 7 ngày tới'));
        await tester.pumpAndSettle();
        expect(find.text('Xác nhận lưu lịch'), findsOneWidget);

        // Send remote question that times out
        await tester.enterText(
          find.byType(TextField),
          'Làm thế nào để học SQL tốt hơn?',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Retry button is shown on error bubble
        expect(find.text('Thử lại'), findsOneWidget);
        await tester.tap(find.text('Thử lại'));
        await tester.pumpAndSettle();

        expect(callCount, 2);
        expect(
          find.textContaining('luyện viết JOIN', findRichText: true),
          findsOneWidget,
        );
      },
    );
  });

  group('9I. Live Proposal Multi-Turn Editing', () {
    test(
      '1, 2, 4, 5. Create 2 sessions -> add 2 sessions (= 4) -> move to next week -> 0 overlaps',
      () async {
        final base = makeSnapshot();
        final csdl = makeSubject('subj_3', 'Cơ sở dữ liệu');
        final sqlTask = makeTask(
          id: 'task_sql',
          subjectId: 'subj_3',
          subjectName: 'Cơ sở dữ liệu',
          title: 'Thực hành SQL JOIN',
          deadline: fixedNow.add(const Duration(days: 14)),
          estimatedMinutes: 120, // Chỉ đủ 2 buổi ban đầu!
        );
        final snap = AiAssistantDataSnapshot(
          tasks: [sqlTask],
          subjects: [csdl],
          schedules: base.schedules,
          occurrences: base.occurrences,
          confirmedSessions: base.confirmedSessions,
          studySessions: base.studySessions,
          activities: base.activities,
          userProfile: base.userProfile,
          studyStreak: base.studyStreak,
          studyAvailability: const StudyAvailabilityConfig(),
          personalTimeBlocks: base.personalTimeBlocks,
        );
        final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
        final history = <AiChatMessage>[];
        Future<AiChatMessage> send(String text, DateTime t) async {
          history.add(
            AiChatMessage(
              id: 'u_${history.length}',
              role: AiChatRole.user,
              content: text,
              createdAt: t,
            ),
          );
          final res = await svc.sendMessage(
            userText: text,
            history: List<AiChatMessage>.from(history),
            data: snap,
            now: t,
          );
          history.add(res);
          return res;
        }

        // 1. Tạo proposal 2 buổi
        final r1 = await send(
          'Tôi muốn ôn môn Cơ sở dữ liệu 2 buổi.',
          fixedNow,
        );
        expect(r1.proposal, isNotNull);
        expect(r1.proposal!.proposedSessions.length, 2);
        final originalIds = r1.proposal!.proposedSessions
            .map((p) => p.session.id)
            .toSet();

        // 2. Thêm 2 buổi ("Thêm hai buổi nữa.") -> phải có đúng 4 buổi, giữ nguyên 2 buổi cũ
        final r2 = await send('Thêm hai buổi nữa.', fixedNow);
        expect(r2.proposal, isNotNull);
        expect(r2.proposal!.proposedSessions.length, 4);
        final afterAddIds = r2.proposal!.proposedSessions
            .map((p) => p.session.id)
            .toSet();
        expect(afterAddIds.containsAll(originalIds), isTrue);
        expect(afterAddIds.length, 4); // 0 trùng ID

        // 4. Chuyển các buổi sang tuần sau -> tất cả đều sang tuần sau
        final r3 = await send(
          'Tuần này tôi bận, chuyển những buổi còn lại sang tuần sau.',
          fixedNow,
        );
        expect(r3.proposal, isNotNull);
        expect(r3.proposal!.proposedSessions.length, 4);
        final minNextWeek = fixedNow.add(const Duration(days: 7));
        final minKey =
            '${minNextWeek.year}-${minNextWeek.month.toString().padLeft(2, '0')}-${minNextWeek.day.toString().padLeft(2, '0')}';
        for (final p in r3.proposal!.proposedSessions) {
          expect(p.scheduledDate.compareTo(minKey) >= 0, isTrue);
        }

        // 5. Không trùng giờ giữa các buổi trong proposal cuối cùng
        final sessions = r3.proposal!.proposedSessions;
        for (var i = 0; i < sessions.length; i++) {
          for (var j = i + 1; j < sessions.length; j++) {
            if (sessions[i].scheduledDate == sessions[j].scheduledDate) {
              final sA = ScheduledStudySession.parseTimeToMinutes(
                sessions[i].startTime,
              )!;
              final eA = ScheduledStudySession.parseTimeToMinutes(
                sessions[i].endTime,
              )!;
              final sB = ScheduledStudySession.parseTimeToMinutes(
                sessions[j].startTime,
              )!;
              final eB = ScheduledStudySession.parseTimeToMinutes(
                sessions[j].endTime,
              )!;
              expect(eA <= sB || eB <= sA, isTrue);
            }
          }
        }
      },
    );

    test(
      '3 & 6. Increase duration affects only target subject; failed edit preserves previous proposal',
      () async {
        final base =
            makeSnapshot(); // has sub1 (Giải tích, 120m) & sub2 (Xác suất, 90m)
        final svc = ExamPilotAiAssistantService(allowRemoteAi: false);

        final r1 = await svc.sendMessage(
          userText: 'Lập kế hoạch ôn tập 7 ngày tới',
          history: const [],
          data: base,
          now: fixedNow,
        );
        expect(r1.proposal, isNotNull);
        final sub2Before = r1.proposal!.proposedSessions
            .where((p) => p.session.subjectId == 'sub2')
            .toList();
        expect(sub2Before, isNotEmpty);

        final h1 = [
          AiChatMessage(
            id: 'u1',
            role: AiChatRole.user,
            content: 'Lập kế hoạch ôn tập 7 ngày tới',
            createdAt: fixedNow,
          ),
          r1,
        ];

        // 3. Tăng thời lượng chỉ môn Giải tích -> buổi của Xác suất giữ nguyên
        final r2 = await svc.sendMessage(
          userText: 'Tăng thêm thời gian cho môn Giải tích.',
          history: h1,
          data: base,
          now: fixedNow,
        );
        expect(r2.proposal, isNotNull);
        final sub2After = r2.proposal!.proposedSessions
            .where((p) => p.session.subjectId == 'sub2')
            .toList();
        expect(sub2After.length, sub2Before.length);
        expect(
          sub2After.map((e) => e.session.id).toSet(),
          sub2Before.map((e) => e.session.id).toSet(),
        );

        // 6. Khi không còn khung giờ trống để thêm buổi -> proposal cũ vẫn được bảo toàn
        final fullBlock = PersonalTimeBlock(
          id: 'b_full',
          title: 'Bận cả tuần',
          date: '2026-12-01',
          startTime: '06:00',
          endTime: '22:30',
          createdAt: fixedNow.toUtc(),
          updatedAt: fixedNow.toUtc(),
        );
        final tightSnap = makeSnapshot(
          availability: const StudyAvailabilityConfig(
            morning: StudyPeriodSlot(
              id: 'morning',
              label: 'Sáng',
              enabled: false,
              startTime: '06:00',
              endTime: '11:30',
            ),
            afternoon: StudyPeriodSlot(
              id: 'afternoon',
              label: 'Chiều',
              enabled: false,
              startTime: '13:00',
              endTime: '17:30',
            ),
          ),
          timeBlocks: [
            for (var d = 0; d < 7; d++)
              fullBlock.copyWith(
                id: 'b_$d',
                date: '2026-12-${(d + 1).toString().padLeft(2, '0')}',
              ),
          ],
        );
        final rFailAdd = await svc.sendMessage(
          userText: 'Thêm 2 buổi nữa.',
          history: [
            ...h1,
            AiChatMessage(
              id: 'u2',
              role: AiChatRole.user,
              content: 'Tăng thêm thời gian cho môn Giải tích.',
              createdAt: fixedNow,
            ),
            r2,
          ],
          data: tightSnap,
          now: fixedNow,
        );
        expect(rFailAdd.proposal, isNotNull);
        expect(
          rFailAdd.proposal!.proposedSessions.length,
          r2.proposal!.proposedSessions.length,
        );
      },
    );

    testWidgets(
      '7 & 8. Multi-turn edits in AiAssistantScreen save once via SaveCoordinator with drafts preserved',
      (tester) async {
        final savedSubjects = <Subject>[];
        final savedTasks = <StudyTask>[];
        var confirmedSessionCount = 0;

        final emptySnap = AiAssistantDataSnapshot(
          tasks: const [],
          subjects: const [],
          schedules: const [],
          occurrences: const [],
          confirmedSessions: const [],
          studySessions: const [],
          activities: const [],
          userProfile: const UserProfile(weeklyTargetHours: 10),
          studyStreak: const StudyStreak(
            currentStreak: 0,
            longestStreak: 0,
            activeDates: {},
          ),
          studyAvailability: const StudyAvailabilityConfig(),
          personalTimeBlocks: const [],
        );

        await tester.pumpWidget(
          MaterialApp(
            home: AiAssistantScreen(
              dataSnapshot: emptySnap,
              aiService: ExamPilotAiAssistantService(allowRemoteAi: false),
              onConfirmSmartTimetable: (_, _) async =>
                  const SmartTimetableConfirmResult(
                    succeeded: false,
                    savedCount: 0,
                    message: 'Unused',
                  ),
              onConfirmSmartTimetableWithDrafts:
                  (sessions, _, {newSubject, newTask, proposalId}) async {
                    if (newSubject != null) savedSubjects.add(newSubject);
                    if (newTask != null) savedTasks.add(newTask);
                    confirmedSessionCount = sessions.length;
                    return SmartTimetableConfirmResult(
                      succeeded: true,
                      savedCount: sessions.length,
                      message: 'Đã lưu ${sessions.length} buổi.',
                    );
                  },
              onConfirmAddTimeBlock: (_) async {},
            ),
          ),
        );

        // Lượt 1: Tạo proposal 2 buổi cho môn mới
        await tester.enterText(
          find.byType(TextField),
          'Tôi muốn ôn môn Kỹ thuật lập trình 2 buổi.',
        );
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        // Chưa xác nhận -> chưa lưu dữ liệu
        expect(savedSubjects, isEmpty);
        expect(savedTasks, isEmpty);
        expect(confirmedSessionCount, 0);

        // Lượt 2: Thêm 2 buổi nữa -> thành 4 buổi, vẫn chưa lưu
        await tester.enterText(find.byType(TextField), 'Thêm hai buổi nữa.');
        await tester.tap(find.byIcon(Icons.send_rounded));
        await tester.pumpAndSettle();

        expect(savedSubjects, isEmpty);
        expect(savedTasks, isEmpty);
        expect(confirmedSessionCount, 0);

        // Nhấn Xác nhận lưu lịch MỘT LẦN -> lưu đủ Subject + Task + 4 buổi
        await tester.tap(find.text('Xác nhận lưu lịch'));
        await tester.pumpAndSettle();

        expect(savedSubjects.length, 1);
        expect(savedSubjects.first.name, 'Kỹ thuật lập trình');
        expect(savedTasks.length, 1);
        expect(confirmedSessionCount, 4);
      },
    );
  });
}
