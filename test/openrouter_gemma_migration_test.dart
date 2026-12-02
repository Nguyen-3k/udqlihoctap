import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:exampilot/models/ai_study_plan_model.dart';
import 'package:exampilot/models/ai_timetable_model.dart';
import 'package:exampilot/services/ai/ollama_config.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/image_timetable_importer.dart';
import 'package:exampilot/widgets/image_timetable_import_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('OpenRouter / Gemma 4 31B Migration & Error Handling', () {
    test(
      '1 & 3. Text request (generateStudyPlan) succeeds with valid JSON',
      () async {
        final client = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['feature'], 'study_plan');
          return http.Response(
            jsonEncode({
              'success': true,
              'provider': 'openrouter',
              'model': 'google/gemma-4-31b-it:free',
              'summary': 'Kế hoạch 2 buổi ôn tập',
              'sessions': [
                {
                  'subjectId': 's1',
                  'subjectName': 'Cơ sở dữ liệu',
                  'scheduledDate': '2026-12-10',
                  'startTime': '19:00',
                  'endTime': '21:00',
                  'title': 'Ôn SQL & Chuẩn hóa',
                },
              ],
              'warnings': [],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final result = await service.generateStudyPlan(
          subjects: const [
            ExamSubjectInput(
              subjectId: 's1',
              subjectName: 'Cơ sở dữ liệu',
              examDate: '2026-12-15',
              requestedSessions: 1,
            ),
          ],
          availableSlots: const [
            CandidateTimeSlot(
              slotId: 'slot_1',
              date: '2026-12-10',
              startTime: '19:00',
              endTime: '21:00',
              durationMinutes: 120,
            ),
          ],
        );

        expect(result.success, isTrue);
        expect(result.sessions.length, 1);
        expect(result.sessions.first.subjectName, 'Cơ sở dữ liệu');
      },
    );

    test(
      '2. Image requests (timetable, exam, subject) succeed via Edge Function',
      () async {
        final client = MockClient((req) async {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final feature = body['feature'];
          if (feature == 'timetable_analysis') {
            return http.Response(
              jsonEncode({
                'success': true,
                'weeks': [
                  {
                    'weekNumber': 1,
                    'classes': [
                      {
                        'subject': 'Lập trình Flutter',
                        'weekday': 1,
                        'startTime': '07:00',
                        'endTime': '09:30',
                        'location': 'A101',
                      },
                    ],
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          if (feature == 'exam_schedule') {
            return http.Response(
              jsonEncode({
                'success': true,
                'exams': [
                  {
                    'subjectName': 'Lập trình Flutter',
                    'examDate': '2026-12-20',
                    'startTime': '08:00',
                    'endTime': '09:30',
                    'room': 'B202',
                  },
                ],
              }),
              200,
              headers: {'content-type': 'application/json; charset=utf-8'},
            );
          }
          return http.Response(
            jsonEncode({
              'success': true,
              'subjects': [
                {'name': 'Lập trình Flutter'},
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);

        final tt = await service.analyzeTimetableImage(
          imageBytes: pngBytes,
          mimeType: 'image/png',
        );
        expect(tt.success, isTrue);
        expect(tt.classes.first.subjectName, 'Lập trình Flutter');

        final ex = await service.analyzeExamScheduleImage(
          imageBytes: pngBytes,
          mimeType: 'image/png',
        );
        expect(ex.success, isTrue);
        expect(ex.exams.first.subjectName, 'Lập trình Flutter');

        final sub = await service.analyzeSubjectListImage(
          imageBytes: pngBytes,
          mimeType: 'image/png',
        );
        expect(sub.success, isTrue);
        expect(sub.subjects.first.name, 'Lập trình Flutter');
      },
    );

    test(
      '4. Malformed JSON on HTTP 200 -> returns JSON_PARSE_ERROR safely',
      () async {
        final client = MockClient((_) async => http.Response('not-json{', 200));
        final service = SupabaseTimetableAiService(client: client);
        final res = await service.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(res.success, isFalse);
        expect(res.errorCode, 'JSON_PARSE_ERROR');
      },
    );

    test('5. Invalid API Key (401/403) -> returns AUTH_ERROR', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'errorCode': 'AUTH_ERROR',
            'error': 'Invalid OpenRouter key',
          }),
          401,
        ),
      );
      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'AUTH_ERROR');
    });

    test('6. Model not found (404) -> returns INVALID_MODEL', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'errorCode': 'INVALID_MODEL',
            'error': 'Model not found',
          }),
          404,
        ),
      );
      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeExamScheduleImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'INVALID_MODEL');
    });

    test('7. HTTP 429 -> returns RATE_LIMITED and retryAfterSeconds', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'errorCode': 'RATE_LIMITED',
            'error': 'OpenRouter free rate limit reached',
            'retryAfterSeconds': 30,
          }),
          429,
        ),
      );
      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'RATE_LIMITED');
      expect(res.retryAfterSeconds, 30);
    });

    test('8. HTTP 503 -> returns UPSTREAM_UNAVAILABLE', () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({
            'errorCode': 'UPSTREAM_UNAVAILABLE',
            'error': 'Overloaded',
          }),
          503,
        ),
      );
      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'UPSTREAM_UNAVAILABLE');
    });

    test('9. Timeout -> returns TIMEOUT cleanly', () async {
      final client = MockClient((_) async => throw TimeoutException('timeout'));
      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'TIMEOUT');
    });

    test(
      '10 & 11. Empty response & HTTP 402 payment/credit error handled safely',
      () async {
        final emptyClient = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'EMPTY_AI_RESPONSE',
              'error': 'Empty response',
            }),
            200,
          ),
        );
        final serviceEmpty = SupabaseTimetableAiService(client: emptyClient);
        final resEmpty = await serviceEmpty.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(resEmpty.success, isFalse);
        expect(resEmpty.errorCode, 'EMPTY_AI_RESPONSE');

        final payClient = MockClient(
          (_) async => http.Response(
            jsonEncode({
              'errorCode': 'PAYMENT_OR_CREDIT_ERROR',
              'error': 'Insufficient',
            }),
            402,
          ),
        );
        final servicePay = SupabaseTimetableAiService(client: payClient);
        final resPay = await servicePay.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(resPay.success, isFalse);
        expect(resPay.errorCode, 'PAYMENT_OR_CREDIT_ERROR');
      },
    );

    test(
      '12. Edge Function pins google/gemma-4-31b-it:free and has zero Gemini API calls',
      () {
        final indexTs = File(
          'supabase/functions/analyze-timetable-image/index.ts',
        ).readAsStringSync();
        final openRouterTs = File(
          'supabase/functions/analyze-timetable-image/openrouter_client.ts',
        ).readAsStringSync();

        expect(
          openRouterTs,
          contains('https://openrouter.ai/api/v1/chat/completions'),
        );
        expect(openRouterTs, contains('google/gemma-4-31b-it:free'));
        expect(indexTs, contains('OPENROUTER_API_KEY'));
        expect(indexTs, isNot(contains('generativelanguage.googleapis.com')));
        expect(indexTs, isNot(contains('GEMINI_API_KEY')));
        expect(
          openRouterTs,
          isNot(contains('generativelanguage.googleapis.com')),
        );
        expect(openRouterTs, isNot(contains('GEMINI_API_KEY')));

        // Qwen3-1.7B via Ollama remains unchanged for AI Assistant
        expect(OllamaConfig.model, 'qwen3:1.7b');
      },
    );
  });

  group('OCR-First -> Gemma Fallback Priority in ImageTimetableImportDialog', () {
    testWidgets(
      'When ML Kit + internal parser succeeds cleanly, Gemma API is NOT called',
      (tester) async {
        int aiCallCount = 0;
        final picker = _StubImagePicker(
          TimetableImage(
            name: 'clean_ocr.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          ),
        );
        final ocr = _StubOcrRecognizer(
          const OcrRecognitionResult(
            rawText: 'Thứ 2\n07:00 - 09:30\nCơ sở dữ liệu',
            textBlocks: ['Thứ 2\n07:00 - 09:30\nCơ sở dữ liệu'],
            isSuccess: true,
            status: OcrEngineStatus.success,
          ),
        );
        final ai = _CountingAiService(
          onCall: () => aiCallCount++,
          result: AiTimetableResult.error(
            'Should not be called',
            errorCode: 'UPSTREAM_UNAVAILABLE',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageTimetableImportDialog(
                subjects: const [],
                existingSchedules: const [],
                coordinator: ImageTimetableCoordinator(
                  imagePicker: picker,
                  textRecognizer: ocr,
                ),
                aiService: ai,
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(
          find.byKey(const ValueKey('pick_timetable_gallery_button')),
        );
        await tester.pumpAndSettle();
        await tester.tap(
          find.byKey(const ValueKey('start_ocr_recognition_button')),
        );
        await tester.pumpAndSettle();

        expect(aiCallCount, 0);
        expect(find.textContaining('Cơ sở dữ liệu'), findsWidgets);
      },
    );

    testWidgets(
      'Picking image & partial ML Kit result make 0 Gemma API calls',
      (tester) async {
        int aiCallCount = 0;
        final picker = _StubImagePicker(
          TimetableImage(
            name: 'partial_ocr.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          ),
        );
        final ocr = _StubOcrRecognizer(
          const OcrRecognitionResult(
            rawText: 'Thứ 2\nTiết 5-6\nMôn cần kiểm tra',
            textBlocks: ['Thứ 2\nTiết 5-6\nMôn cần kiểm tra'],
            isSuccess: true,
            status: OcrEngineStatus.success,
          ),
        );
        final ai = _CountingAiService(
          onCall: () => aiCallCount++,
          result: AiTimetableResult.error(
            'Should not be called',
            errorCode: 'RATE_LIMITED',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageTimetableImportDialog(
                subjects: const [],
                existingSchedules: const [],
                coordinator: ImageTimetableCoordinator(
                  imagePicker: picker,
                  textRecognizer: ocr,
                ),
                aiService: ai,
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Pick image -> 0 AI calls
        await tester.tap(
          find.byKey(const ValueKey('pick_timetable_gallery_button')),
        );
        await tester.pumpAndSettle();
        expect(aiCallCount, 0);

        // Scan -> partial OCR result shown with 0 AI calls
        await tester.tap(
          find.byKey(const ValueKey('start_ocr_recognition_button')),
        );
        await tester.pumpAndSettle();
        expect(aiCallCount, 0);
        expect(find.textContaining('Môn cần kiểm tra'), findsWidgets);
      },
    );

    test(
      'SupabaseTimetableAiService enforces client-side cooldown after HTTP 429',
      () async {
        int networkCalls = 0;
        final client = MockClient((_) async {
          networkCalls++;
          return http.Response(
            jsonEncode({
              'errorCode': 'RATE_LIMITED',
              'error': 'Rate limit exceeded',
              'retryAfterSeconds': 30,
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final img = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);

        final first = await service.analyzeTimetableImage(
          imageBytes: img,
          mimeType: 'image/png',
        );
        expect(first.success, isFalse);
        expect(first.errorCode, 'RATE_LIMITED');
        expect(networkCalls, 1);

        // Immediate second call is blocked locally without hitting network
        final second = await service.analyzeTimetableImage(
          imageBytes: img,
          mimeType: 'image/png',
        );
        expect(second.success, isFalse);
        expect(second.errorCode, 'RATE_LIMITED');
        expect(networkCalls, 1);
      },
    );
  });
}

class _StubImagePicker implements TimetableImagePicker {
  final TimetableImage image;
  _StubImagePicker(this.image);

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async => image;
}

class _StubOcrRecognizer implements ImageTextRecognizer {
  final OcrRecognitionResult result;
  _StubOcrRecognizer(this.result);

  @override
  String get engineName => 'Stub ML Kit';

  @override
  bool get isAvailable => true;

  @override
  Future<OcrRecognitionResult> recognizeText(TimetableImage image) async =>
      result;
}

class _CountingAiService extends TimetableAiService {
  final VoidCallback onCall;
  final AiTimetableResult result;

  _CountingAiService({required this.onCall, required this.result});

  @override
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    onCall();
    return result;
  }
}
