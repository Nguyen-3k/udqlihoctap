import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final fixedNow = DateTime(2026, 12, 2, 10, 0); // Wednesday

  AiAssistantDataSnapshot makeSnapshot({DateTime? deadline}) {
    final math = Subject(id: 'subj_1', name: 'Toán cao cấp', description: '');
    final task = StudyTask(
      id: 'task_math',
      title: 'Ôn tập Toán cao cấp',
      subjectId: 'subj_1',
      subject: 'Toán cao cấp',
      deadline: deadline ?? fixedNow.add(const Duration(days: 7)),
      estimatedMinutes: 180,
      priority: TaskPriority.high,
      status: TaskStatus.todo,
    );
    return AiAssistantDataSnapshot(
      tasks: [task],
      subjects: [math],
      schedules: const [],
      occurrences: const [],
      confirmedSessions: const [],
      studySessions: const [],
      activities: const [],
      userProfile: const UserProfile(weeklyTargetHours: 10),
      studyStreak: const StudyStreak(
        currentStreak: 1,
        longestStreak: 1,
        activeDates: {},
      ),
      studyAvailability: const StudyAvailabilityConfig(),
      personalTimeBlocks: const [],
    );
  }

  group('Deep Audit: Intent, Time Preference & Smart Scheduling', () {
    test('Part 2: All 6 time-preference phrases are recognized accurately', () async {
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot();

      // 1. "Tôi muốn học tối." -> NEVER schedules morning/afternoon!
      final r1 = await svc.sendMessage(
        userText: 'Tôi muốn học tối.',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(r1.proposal, isNotNull);
      expect(r1.proposal!.proposedSessions, isNotEmpty);
      for (final s in r1.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // 2. "Tôi chỉ rảnh vào buổi tối."
      final r2 = await svc.sendMessage(
        userText: 'Tôi chỉ rảnh vào buổi tối.',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 2)),
      );
      expect(r2.proposal, isNotNull);
      for (final s in r2.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // 3. "Từ giờ hãy xếp lịch cho tôi vào buổi tối."
      final r3 = await svc.sendMessage(
        userText: 'Từ giờ hãy xếp lịch cho tôi vào buổi tối.',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 4)),
      );
      expect(r3.proposal, isNotNull);
      for (final s in r3.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // 4. "Tôi không học được buổi sáng." -> no morning sessions (< 12:00)
      final r4 = await svc.sendMessage(
        userText: 'Tôi không học được buổi sáng.',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 6)),
      );
      expect(r4.proposal, isNotNull);
      for (final s in r4.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(12 * 60),
        );
      }

      // 5. "Chuyển các buổi này sang tối." -> adjusts existing pending proposal
      final rBase = await svc.sendMessage(
        userText: 'Lập kế hoạch ôn môn Toán cao cấp 2 buổi.',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 8)),
      );
      expect(rBase.proposal, isNotNull);
      final r5 = await svc.sendMessage(
        userText: 'Chuyển các buổi này sang tối.',
        history: [rBase],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 10)),
      );
      expect(r5.intent, AiAssistantIntent.adjustStudyPlan);
      expect(r5.proposal, isNotNull);
      expect(r5.proposal!.proposedSessions, isNotEmpty);
      for (final s in r5.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }

      // 6. "Tuần sau tôi rảnh buổi tối." -> next week + evening
      final r6 = await svc.sendMessage(
        userText: 'Tuần sau tôi rảnh buổi tối.',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(minutes: 12)),
      );
      expect(r6.proposal, isNotNull);
      final minNextWeek = fixedNow.add(Duration(days: 8 - fixedNow.weekday));
      final minKey =
          '${minNextWeek.year}-${minNextWeek.month.toString().padLeft(2, '0')}-${minNextWeek.day.toString().padLeft(2, '0')}';
      for (final s in r6.proposal!.proposedSessions) {
        expect(s.scheduledDate.compareTo(minKey) >= 0, isTrue);
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }
    });

    test('Part 3: Evening preference + deadline 02/12 14:28 reports conflict clearly without mutating deadline', () async {
      final deadline1428 = DateTime(2026, 12, 2, 14, 28);
      final snap = makeSnapshot(deadline: deadline1428);
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);

      final res = await svc.sendMessage(
        userText: 'tôi chỉ rảnh vào buổi tối',
        history: const [],
        data: snap,
        now: fixedNow,
      );

      expect(res.proposal, isNotNull);
      expect(res.proposal!.proposedSessions, isEmpty);
      expect(snap.tasks.first.deadline, deadline1428); // deadline untouched
      expect(res.content, contains('14:28'));
      expect(res.content, contains('không tự ý thay đổi deadline'));

      // Remote schedulePlanRequest must also respect memory.preferredPeriod = 'evening'
      final mockClient = MockClient((_) async {
        return http.Response(
          '{"success":true,"reply":"Đề xuất từ AI.","intent":"create_study_plan","outOfScope":false,"needsClarification":false,"schedulePlanRequest":{"horizonDays":5,"preferredSessionMinutes":60,"focusSubjectNames":["Toán cao cấp"]}}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final remoteSvc = ExamPilotAiAssistantService(
        httpClient: mockClient,
        allowRemoteAi: true,
      );
      final snapLater = makeSnapshot(deadline: fixedNow.add(const Duration(days: 7)));
      final rRemote = await remoteSvc.sendMessage(
        userText: 'Giúp mình sắp xếp lại lịch tối ưu hơn nhé?',
        history: const [],
        data: snapLater,
        memory: const AiConversationMemory(preferredPeriod: 'evening'),
        now: fixedNow,
      );
      expect(rRemote.proposal, isNotNull);
      expect(rRemote.proposal!.proposedSessions, isNotEmpty);
      for (final s in rRemote.proposal!.proposedSessions) {
        expect(
          ScheduledStudySession.parseTimeToMinutes(s.startTime)!,
          greaterThanOrEqualTo(18 * 60 + 30),
        );
      }
    });

    test('Part 4: Multi-turn Toán cao cấp + evening + add 2 sessions + deadline check', () async {
      final svc = ExamPilotAiAssistantService(allowRemoteAi: false);
      final snap = makeSnapshot(deadline: DateTime(2026, 12, 2, 14, 28));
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

      final r1 = await send('Tôi muốn dành thêm thời gian cho môn Toán cao cấp.');
      expect(memory.activeSubjectId, 'subj_1');
      expect(r1.proposal, isNotNull);

      final r2 = await send('Tôi chỉ rảnh vào buổi tối.');
      expect(memory.preferredPeriod, 'evening');
      expect(r2.proposal!.proposedSessions, isEmpty);

      final r3 = await send('Hãy xếp thêm hai buổi cho môn đó.');
      expect(memory.activeSubjectId, 'subj_1');
      expect(r3.content, isNotEmpty);

      final r4 = await send('Nếu không kịp deadline thì báo tôi.');
      expect(r4.isError, isFalse);
      expect(r4.content, contains('không kịp deadline'));
      expect(r4.content, contains('14:28'));
    });
  });
}
