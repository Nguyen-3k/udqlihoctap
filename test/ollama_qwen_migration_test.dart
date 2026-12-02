import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exampilot/config/supabase_config.dart';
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
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/ai/ollama_chat_provider.dart';
import 'package:exampilot/services/ai/ollama_config.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/device_identity_service.dart';
import 'package:exampilot/services/schedule_conflict_service.dart';
import 'package:exampilot/services/smart_timetable_save_coordinator.dart';
import 'package:exampilot/services/web_storage.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  final fixedNow = DateTime(2026, 12, 2, 12, 0);

  AiAssistantDataSnapshot makeSnapshot() {
    final csdl = Subject(id: 'subj_3', name: 'Cơ sở dữ liệu', description: '');
    final task = StudyTask(
      id: 'task_sql',
      title: 'Ôn tập Cơ sở dữ liệu',
      subjectId: 'subj_3',
      subject: 'Cơ sở dữ liệu',
      deadline: fixedNow.add(const Duration(days: 7)),
      estimatedMinutes: 180,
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
    OllamaConfig.reset();
    WebAiChatStorage.clear();
  });

  group('Ollama Qwen3:1.7b Provider & Migration', () {
    test('1. Config uses LAN IP 192.168.1.11 (not localhost) and qwen3:1.7b', () {
      expect(OllamaConfig.baseUrl, 'http://192.168.1.11:11434');
      expect(OllamaConfig.chatUri.toString(), 'http://192.168.1.11:11434/api/chat');
      expect(OllamaConfig.tagsUri.toString(), 'http://192.168.1.11:11434/api/tags');
      expect(OllamaConfig.model, 'qwen3:1.7b');
      expect(OllamaConfig.systemPrompt, contains('Ứng dụng lập kế hoạch và theo dõi quá trình tự học của sinh viên.'));
    });

    test('2. OllamaChatProvider sends exact /api/chat payload and parses Vietnamese reply', () async {
      late http.Request capturedReq;
      late Map<String, dynamic> capturedJson;
      final mockClient = MockClient((req) async {
        capturedReq = req;
        capturedJson = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'model': 'qwen3:1.7b',
            'message': {
              'role': 'assistant',
              'content': 'Bạn nên chia phiên học 25 phút tập trung và 5 phút nghỉ để ôn hiệu quả hơn.',
            },
            'done': true,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final provider = OllamaChatProvider(httpClient: mockClient);
      final res = await provider.sendChat(
        systemPrompt: OllamaConfig.systemPrompt,
        messages: const [
          {'role': 'user', 'content': 'Mình nên ôn thi thế nào cho hiệu quả?'},
        ],
      );

      expect(res.ok, isTrue);
      expect(res.content, contains('25 phút'));
      expect(capturedReq.url.toString(), 'http://192.168.1.11:11434/api/chat');
      expect(capturedJson['model'], 'qwen3:1.7b');
      expect(capturedJson['stream'], isFalse);
      expect(capturedJson['think'], isFalse);
      expect(capturedJson['keep_alive'], '10m');
      expect(capturedJson['options']['temperature'], 0.3);
      expect(capturedJson['options']['num_ctx'], 2048);
      expect(capturedJson['options']['num_predict'], 256);
      expect((capturedJson['messages'] as List).first['role'], 'system');
    });

    test('3. OllamaChatProvider checkConnection & error handling distinguish all failure modes', () async {
      var mode = 'connected';
      final mockClient = MockClient((req) async {
        if (mode == 'connected') {
          return http.Response(
            jsonEncode({
              'models': [
                {'name': 'qwen3:1.7b'},
              ],
            }),
            200,
          );
        }
        if (mode == 'missing_model') {
          return http.Response(
            jsonEncode({
              'models': [
                {'name': 'llama3:8b'},
              ],
            }),
            200,
          );
        }
        if (mode == 'timeout') {
          throw TimeoutException('Timed out');
        }
        if (mode == 'refused') {
          throw const SocketException('Connection refused');
        }
        if (mode == 'unreachable') {
          throw const SocketException('Network is unreachable');
        }
        if (mode == '404') {
          return http.Response('{"error":"model qwen3:1.7b not found"}', 404);
        }
        return http.Response('not-json', 200);
      });

      final provider = OllamaChatProvider(httpClient: mockClient);

      expect((await provider.checkConnection()).status, OllamaConnectionStatus.connected);
      mode = 'missing_model';
      expect((await provider.checkConnection()).status, OllamaConnectionStatus.modelUnavailable);
      mode = 'timeout';
      expect((await provider.checkConnection()).status, OllamaConnectionStatus.timedOut);
      mode = 'refused';
      expect((await provider.checkConnection()).status, OllamaConnectionStatus.ollamaUnavailable);
      mode = 'unreachable';
      expect((await provider.checkConnection()).status, OllamaConnectionStatus.pcUnavailable);

      mode = '404';
      final r404 = await provider.sendChat(systemPrompt: 'sys', messages: const [{'role': 'user', 'content': 'hi'}]);
      expect(r404.ok, isFalse);
      expect(r404.connectionStatus, OllamaConnectionStatus.modelUnavailable);

      mode = 'invalid_json';
      final rJson = await provider.sendChat(systemPrompt: 'sys', messages: const [{'role': 'user', 'content': 'hi'}]);
      expect(rJson.ok, isFalse);
      expect(rJson.errorMessage, contains('JSON'));
    });

    test('4. Gemini OCR remains independent via Supabase Edge Function (no Ollama/OpenAI)', () async {
      late Uri capturedUri;
      late Map<String, dynamic> capturedBody;
      final mockClient = MockClient((req) async {
        capturedUri = req.url;
        capturedBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'success': true,
            'classes': [],
            'warnings': [],
          }),
          200,
        );
      });

      final ocrService = SupabaseTimetableAiService(
        client: mockClient,
        deviceIdentityService: DeviceIdentityService.withStorage(useWebPreview: true),
      );
      final res = await ocrService.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xD9]),
        mimeType: 'image/jpeg',
      );

      expect(res.success, isTrue);
      expect(capturedUri.toString(), SupabaseConfig.analyzeTimetableFunctionUrl);
      expect(capturedBody['feature'], 'timetable_analysis');
    });

    test('5. AndroidManifest and network_security_config allow LAN HTTP 192.168.1.11 only', () {
      final manifest = File('android/app/src/main/AndroidManifest.xml').readAsStringSync();
      final netSec = File('android/app/src/main/res/xml/network_security_config.xml').readAsStringSync();

      expect(manifest, contains('android.permission.INTERNET'));
      expect(manifest, contains('android:networkSecurityConfig="@xml/network_security_config"'));
      expect(netSec, contains('192.168.1.11'));
      expect(netSec, isNot(contains('localhost')));
      expect(netSec, isNot(contains('127.0.0.1')));
    });

    testWidgets('6. AiAssistantScreen uses Qwen/Ollama, keeps history & pending proposal, saves only on confirm', (tester) async {
      var ollamaOnline = true;
      final mockClient = MockClient((req) async {
        if (!ollamaOnline) {
          throw const SocketException('Connection refused');
        }
        return http.Response(
          jsonEncode({
            'model': 'qwen3:1.7b',
            'message': {
              'role': 'assistant',
              'content': 'Bạn hãy áp dụng Active Recall kết hợp làm đề cũ nhé.',
            },
            'done': true,
          }),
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

      await tester.pumpWidget(buildApp());
      await tester.pumpAndSettle();

      // General Vietnamese Q&A -> Qwen/Ollama
      await tester.enterText(find.byType(TextField), 'Làm sao để học tốt môn này?');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(find.textContaining('Active Recall'), findsOneWidget);

      // Scheduling proposal -> local NLU + SmartSchedulingEngine (not saved yet)
      await tester.enterText(
        find.byType(TextField),
        'Lập kế hoạch ôn môn Cơ sở dữ liệu 2 buổi vào buổi tối',
      );
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      // Turn Ollama off -> error shown gracefully, pending proposal & history intact
      ollamaOnline = false;
      await tester.enterText(find.byType(TextField), 'Cho mình thêm lời khuyên ôn thi');
      await tester.tap(find.byIcon(Icons.send_rounded));
      await tester.pumpAndSettle();
      expect(find.text('Thử lại'), findsOneWidget);

      // Scroll up to confirm pending proposal is still preserved & unconfirmed
      await tester.ensureVisible(find.text('Xác nhận lưu lịch'));
      await tester.pumpAndSettle();
      expect(find.text('Xác nhận lưu lịch'), findsOneWidget);
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      // Explicit confirmation saves to repository
      await tester.tap(find.text('Xác nhận lưu lịch'));
      await tester.pumpAndSettle();
      expect((await scheduledRepo.getAllSessions()).length, 2);
    });

    testWidgets('7. Smart Study Planning ("Tạo kế hoạch thông minh") calls Qwen/Ollama + SmartSchedulingEngine + SaveCoordinator', (tester) async {
      var ollamaCalled = false;
      final mockClient = MockClient((req) async {
        ollamaCalled = true;
        return http.Response(
          jsonEncode({
            'model': 'qwen3:1.7b',
            'message': {
              'role': 'assistant',
              'content': 'Qwen3 gợi ý: Lịch học được xếp vào các khung giờ trống trước deadline.',
            },
            'done': true,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final snap = makeSnapshot();
      final scheduledRepo = ScheduledSessionRepository(useWebPreview: true);
      for (final s in await scheduledRepo.getAllSessions()) {
        await scheduledRepo.deleteSession(s.id);
      }
      final subjectRepo = SubjectRepository(useWebPreview: true);
      final taskRepo = TaskRepository(useWebPreview: true);
      await subjectRepo.insertSubject(snap.subjects.first);
      await taskRepo.insertTask(snap.tasks.first);

      final coordinator = SmartTimetableSaveCoordinator(
        repository: scheduledRepo,
        subjectRepository: subjectRepo,
        taskRepository: taskRepo,
        conflictService: const ScheduleConflictService(),
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlanScreen(
              initialTab: PlanTab.calendar,
              tasks: snap.tasks,
              subjects: snap.subjects,
              sessions: const [],
              scheduledSessions: const [],
              studyAvailabilityConfig: snap.studyAvailability,
              ollamaProvider: OllamaChatProvider(httpClient: mockClient),
              nowProvider: () => fixedNow,
              onToggleComplete: (_) {},
              onTapTask: (_) {},
              onEditTask: (_) {},
              onDeleteTask: (_) {},
              onAddTask: () {},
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
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.tap(find.byKey(const ValueKey('smart_timetable_create_button')));
      await tester.pumpAndSettle();

      await tester.tap(find.byKey(const ValueKey('setup_generate_button')));
      await tester.pumpAndSettle();

      expect(ollamaCalled, isTrue);
      expect(find.textContaining('Qwen3 gợi ý:'), findsOneWidget);
      // Not saved before explicit confirmation
      expect((await scheduledRepo.getAllSessions()), isEmpty);

      await tester.tap(find.byKey(const ValueKey('preview_confirm_button')));
      await tester.pumpAndSettle();
      expect((await scheduledRepo.getAllSessions()), isNotEmpty);
    });
  });
}
