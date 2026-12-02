import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/repositories/ai_chat_repository.dart';
import 'package:exampilot/screens/ai_assistant_screen.dart';
import 'package:exampilot/services/ai/ai_scope_and_token_guard.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:exampilot/services/web_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

class _ThrowingAiService extends ExamPilotAiAssistantService {
  _ThrowingAiService() : super(allowRemoteAi: false);

  @override
  Future<AiChatMessage> sendMessage({
    required String userText,
    required List<AiChatMessage> history,
    required AiAssistantDataSnapshot data,
    AiConversationMemory? memory,
    String? conversationSummary,
    DateTime? now,
  }) async {
    throw StateError('Simulated unexpected service crash');
  }
}

void main() {
  final fixedNow = DateTime(2026, 12, 2, 10, 0);

  AiAssistantDataSnapshot makeSnapshot() {
    final csdl = Subject(id: 'subj_3', name: 'Cơ sở dữ liệu', description: '');
    final task = StudyTask(
      id: 'task_sql',
      title: 'Ôn SQL',
      subjectId: 'subj_3',
      subject: 'Cơ sở dữ liệu',
      deadline: fixedNow.add(const Duration(days: 5)),
      estimatedMinutes: 120,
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
        currentStreak: 1,
        longestStreak: 1,
        activeDates: {},
      ),
      studyAvailability: const StudyAvailabilityConfig(),
      personalTimeBlocks: const [],
    );
  }

  setUp(() {
    WebAiChatStorage.clear();
  });

  group('AI Quota Blocking & Stuck Loading Fix', () {
    test('1. Local Q&A & failed remote calls do not burn local quota; errors map distinctly', () async {
      final guard = AiScopeAndTokenGuard();
      var mode = 'rate_limited';
      final mockClient = MockClient((_) async {
        if (mode == 'rate_limited') {
          return http.Response('{"error":"Ollama busy"}', 503);
        }
        if (mode == 'daily_limit') {
          return http.Response('{"error":"model qwen3:1.7b not found"}', 404);
        }
        if (mode == 'global_limit') {
          return http.Response('{"error":"Internal server error"}', 500);
        }
        return http.Response(
          '{"model":"qwen3:1.7b","message":{"role":"assistant","content":"Phương pháp Pomodoro 25/5 rất phù hợp cho bạn."},"done":true}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final svc = ExamPilotAiAssistantService(
        httpClient: mockClient,
        guard: guard,
        allowRemoteAi: true,
      );
      final snap = makeSnapshot();

      // 6 local Q&A calls in the same minute must NOT trigger 5 req/min remote limit
      for (var i = 0; i < 6; i++) {
        final r = await svc.sendMessage(
          userText: 'Mình còn việc nào chưa xong?',
          history: const [],
          data: snap,
          now: fixedNow,
        );
        expect(r.isError, isFalse);
      }

      // Ollama 503 -> error & releases inFlight
      final rRate = await svc.sendMessage(
        userText: 'Giải thích phương pháp Active Recall giúp mình nhé?',
        history: const [],
        data: snap,
        now: fixedNow,
      );
      expect(rRate.isError, isTrue);
      expect(rRate.content, contains('503'));
      expect(guard.isInFlight, isFalse);

      // Ollama 404 model missing -> distinct message
      mode = 'daily_limit';
      final rDaily = await svc.sendMessage(
        userText: 'Giải thích phương pháp Spaced Repetition giúp mình?',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(seconds: 5)),
      );
      expect(rDaily.isError, isTrue);
      expect(rDaily.content, contains('404'));
      expect(guard.isInFlight, isFalse);

      // Ollama 500 -> error & releases inFlight
      mode = 'global_limit';
      final rGlobal = await svc.sendMessage(
        userText: 'Cho mình lời khuyên giữ tập trung khi học?',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(seconds: 10)),
      );
      expect(rGlobal.isError, isTrue);
      expect(rGlobal.content, contains('500'));
      expect(guard.isInFlight, isFalse);

      // Recovery once Ollama responds
      mode = 'ok';
      final rOk = await svc.sendMessage(
        userText: 'Mình nên học Pomodoro thế nào?',
        history: const [],
        data: snap,
        now: fixedNow.add(const Duration(seconds: 15)),
      );
      expect(rOk.isError, isFalse);
      expect(rOk.content, contains('Pomodoro'));
      expect(guard.isInFlight, isFalse);
    });

    testWidgets('2, 3, 4. AiAssistantScreen never gets stuck loading after Ollama error, crash, or Retry', (tester) async {
      var failWithQuota = true;
      final mockClient = MockClient((_) async {
        if (failWithQuota) {
          return http.Response('{"error":"Ollama server error"}', 500);
        }
        return http.Response(
          '{"model":"qwen3:1.7b","message":{"role":"assistant","content":"Đã khôi phục phản hồi AI thành công."},"done":true}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final repo = AiChatRepository(useWebPreview: true);
      final svc = ExamPilotAiAssistantService(
        httpClient: mockClient,
        allowRemoteAi: true,
      );
      final snap = makeSnapshot();

      await tester.pumpWidget(
        MaterialApp(
          home: AiAssistantScreen(
            dataSnapshot: snap,
            aiService: svc,
            chatRepository: repo,
            onConfirmSmartTimetable: (_, _) async =>
                const SmartTimetableConfirmResult(
              succeeded: true,
              savedCount: 0,
              message: 'OK',
            ),
            onConfirmAddTimeBlock: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Send remote query -> gets quota error, loading indicator MUST disappear
      await tester.enterText(
        find.byType(TextField),
        'Tư vấn phương pháp học hiệu quả cho mình nhé?',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(
        find.text('Đang phân tích yêu cầu và sắp xếp lịch học...'),
        findsNothing,
      );
      expect(find.text('Thử lại'), findsOneWidget);

      // 2. Local Q&A still works immediately without getting stuck
      await tester.enterText(
        find.byType(TextField),
        'Mình còn việc nào chưa xong?',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(
        find.text('Đang phân tích yêu cầu và sắp xếp lịch học...'),
        findsNothing,
      );
      expect(find.textContaining('Ôn SQL'), findsWidgets);

      // 3. Quota recovers -> Retry button works & clears loading
      failWithQuota = false;
      await tester.tap(find.text('Thử lại'));
      await tester.pumpAndSettle();
      expect(
        find.text('Đang phân tích yêu cầu và sắp xếp lịch học...'),
        findsNothing,
      );
      expect(find.text('Đã khôi phục phản hồi AI thành công.'), findsOneWidget);

      // Error history persisted cleanly
      final saved = await repo.loadOrCreateLatestConversation();
      expect(saved.messages.any((m) => m.isError), isTrue);
    });

    testWidgets('Unexpected exception in sendMessage does not leave _isSending stuck', (tester) async {
      final repo = AiChatRepository(useWebPreview: true);
      await tester.pumpWidget(
        MaterialApp(
          home: AiAssistantScreen(
            dataSnapshot: makeSnapshot(),
            aiService: _ThrowingAiService(),
            chatRepository: repo,
            onConfirmSmartTimetable: (_, _) async =>
                const SmartTimetableConfirmResult(
              succeeded: true,
              savedCount: 0,
              message: 'OK',
            ),
            onConfirmAddTimeBlock: (_) async {},
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.enterText(find.byType(TextField), 'Xin chào AI');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();

      expect(
        find.text('Đang phân tích yêu cầu và sắp xếp lịch học...'),
        findsNothing,
      );
      expect(find.text('Thử lại'), findsOneWidget);
    });
  });
}
