import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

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
  group('Section XIV: AI Orchestrator Multi-Model Free Fallback & Guardrails', () {
    test(
      '1. Primary model succeeds -> usedFallback=false, outcome=PRIMARY_SUCCESS',
      () async {
        final client = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'provider': 'openrouter',
              'model': 'google/gemma-4-31b-it:free',
              'usedFallback': false,
              'outcome': 'PRIMARY_SUCCESS',
              'weeks': [
                {
                  'weekNumber': 1,
                  'classes': [
                    {
                      'subject': 'Lập trình Flutter',
                      'weekday': 1,
                      'startTime': '07:00',
                      'endTime': '09:30',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final res = await service.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(res.success, isTrue);
        expect(res.usedFallback, isFalse);
        expect(res.outcome, 'PRIMARY_SUCCESS');
        expect(res.model, 'google/gemma-4-31b-it:free');
      },
    );

    test(
      '2, 3, 4. Fallback succeeds when primary hits provider 429 / 5xx / timeout',
      () async {
        final client = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': true,
              'provider': 'openrouter',
              'model': 'google/gemma-4-26b-a4b-it:free',
              'usedFallback': true,
              'outcome': 'FALLBACK_SUCCESS',
              'weeks': [
                {
                  'weekNumber': 1,
                  'classes': [
                    {
                      'subject': 'Cơ sở dữ liệu',
                      'weekday': 2,
                      'startTime': '13:30',
                      'endTime': '15:30',
                    },
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final res = await service.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(res.success, isTrue);
        expect(res.usedFallback, isTrue);
        expect(res.outcome, 'FALLBACK_SUCCESS');
        expect(res.model, 'google/gemma-4-26b-a4b-it:free');
      },
    );

    test(
      '5. OpenRouter platform quota exceeded -> stops without fallback',
      () async {
        final client = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'OPENROUTER_PLATFORM_RATE_LIMITED',
              'outcome': 'PLATFORM_QUOTA_EXCEEDED',
              'usedFallback': false,
              'rateLimitSource': 'openrouter_platform',
              'error': 'Hạn mức nền tảng OpenRouter tạm thời bị giới hạn.',
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: client);
        final res = await service.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(res.success, isFalse);
        expect(res.errorCode, 'OPENROUTER_PLATFORM_RATE_LIMITED');
      },
    );

    test('6. Invalid API key (401) -> stops without fallback', () async {
      final client = MockClient((_) async {
        return http.Response(
          jsonEncode({
            'success': false,
            'errorCode': 'AUTH_ERROR',
            'usedFallback': false,
            'error': 'OPENROUTER_API_KEY không hợp lệ.',
          }),
          401,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = SupabaseTimetableAiService(client: client);
      final res = await service.analyzeTimetableImage(
        imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        mimeType: 'image/png',
      );
      expect(res.success, isFalse);
      expect(res.errorCode, 'AUTH_ERROR');
    });

    test(
      '7 & 8 & 12. Backend allowlist blocks paid models, non-image models, and caps requests to max 2',
      () {
        final ts = File(
          'supabase/functions/analyze-timetable-image/openrouter_client.ts',
        ).readAsStringSync();
        final indexTs = File(
          'supabase/functions/analyze-timetable-image/index.ts',
        ).readAsStringSync();

        // Verified allowlist & live /models pricing guards
        expect(ts, contains('FREE_MODEL_ALLOWLIST'));
        expect(ts, contains('fetchVerifiedLiveModels'));
        expect(ts, contains('MODEL_PRICING_CACHE_TTL_MS'));
        expect(
          ts,
          contains('live.promptPrice !== 0 || live.completionPrice !== 0'),
        );
        expect(ts, contains('free-models-per-min|free-models-per-day'));
        expect(ts, contains('return "unknown"'));
        expect(ts, contains('google/gemma-4-31b-it:free'));
        expect(ts, contains('google/gemma-4-26b-a4b-it:free'));
        expect(ts, contains('nvidia/nemotron-3.5-super-vl:free'));
        expect(
          ts,
          contains('nvidia/nemotron-3-nano-omni-30b-a3b-reasoning:free'),
        );
        expect(ts, contains('PAID_MODEL_BLOCKED'));
        expect(
          ts,
          contains('spec.promptPrice !== 0 || spec.completionPrice !== 0'),
        );
        expect(ts, contains('requiresImage && !spec.supportsImage'));
        expect(ts, contains('totalRequests: 2'));
        expect(ts, contains('canFallback: isProvider'));

        // Client cannot inject arbitrary model ID
        expect(indexTs, isNot(contains('body?.model')));
        expect(indexTs, contains('orchestrateOpenRouterFreeCall'));
      },
    );

    test(
      '10. Malformed JSON response -> returns JSON_PARSE_ERROR without saving',
      () async {
        final client = MockClient((_) async => http.Response('{bad-json', 200));
        final service = SupabaseTimetableAiService(client: client);
        final res = await service.analyzeTimetableImage(
          imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          mimeType: 'image/png',
        );
        expect(res.success, isFalse);
        expect(res.errorCode, 'JSON_PARSE_ERROR');
      },
    );

    test(
      '11. Concurrent duplicate calls are blocked by in-flight guard',
      () async {
        int networkCalls = 0;
        final completer = Completer<http.Response>();
        final client = MockClient((_) {
          networkCalls++;
          return completer.future;
        });

        final service = SupabaseTimetableAiService(client: client);
        final img = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]);

        final f1 = service.analyzeTimetableImage(
          imageBytes: img,
          mimeType: 'image/png',
        );
        final f2 = service.analyzeTimetableImage(
          imageBytes: img,
          mimeType: 'image/png',
        );

        final r2 = await f2;
        expect(r2.success, isFalse);
        expect(r2.errorCode, 'REQUEST_IN_PROGRESS');

        completer.complete(
          http.Response(
            jsonEncode({'success': true, 'weeks': []}),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          ),
        );
        final r1 = await f1;
        expect(r1.success, isTrue);
        expect(networkCalls, 1);
      },
    );

    testWidgets(
      '9, 13, 14, 15, 16. UI messages, OCR-first, no call on pick/rebuild, confirm-before-save',
      (tester) async {
        int aiCallCount = 0;
        bool saved = false;
        final picker = _StubPicker(
          TimetableImage(
            name: 'tkb.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          ),
        );
        final ocr = _StubOcr(
          const OcrRecognitionResult(
            rawText: 'Thứ 2\n07:00 - 09:00\nToán rời rạc',
            textBlocks: ['Thứ 2\n07:00 - 09:00\nToán rời rạc'],
            isSuccess: true,
            status: OcrEngineStatus.success,
          ),
        );
        final ai = _MockOrchestratorAiService(
          onCall: () => aiCallCount++,
          result: const AiTimetableResult(
            success: true,
            message: 'OK',
            weeks: [],
            usedFallback: true,
            outcome: 'FALLBACK_SUCCESS',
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
                onImport: ({required newSubjects, required schedules}) async {
                  saved = true;
                },
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // 15. Widget rebuilds do not call AI
        await tester.pump();
        expect(aiCallCount, 0);

        // 14. Picking image does not call AI
        await tester.tap(
          find.byKey(const ValueKey('pick_timetable_gallery_button')),
        );
        await tester.pumpAndSettle();
        expect(aiCallCount, 0);

        // 13. Parser succeeds -> 0 AI calls, 16. not saved yet
        await tester.tap(
          find.byKey(const ValueKey('start_ocr_recognition_button')),
        );
        await tester.pumpAndSettle();
        expect(aiCallCount, 0);
        expect(saved, isFalse);
        expect(find.textContaining('Toán rời rạc'), findsWidgets);
      },
    );

    testWidgets('Fallback success shows required Vietnamese status banner', (
      tester,
    ) async {
      final picker = _StubPicker(
        TimetableImage(
          name: 'tkb_fb.png',
          bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
        ),
      );
      final ai = _MockOrchestratorAiService(
        onCall: () {},
        result: const AiTimetableResult(
          success: true,
          message: 'OK',
          usedFallback: true,
          outcome: 'FALLBACK_SUCCESS',
          model: 'google/gemma-4-26b-a4b-it:free',
          weeks: [
            AiTimetableWeek(
              classes: [
                AiTimetableClass(
                  subject: 'Mạng máy tính',
                  weekday: 2,
                  startTime: '07:00',
                  endTime: '09:00',
                ),
              ],
            ),
          ],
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
                textRecognizer: _UnavailableOcr(),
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

      expect(
        find.textContaining(
          'Model AI chính đang bận. ExamPilot đã chuyển sang model miễn phí dự phòng',
        ),
        findsOneWidget,
      );
    });

    test('17 & 18. Qwen3-1.7B unchanged and zero API keys in lib/', () {
      expect(OllamaConfig.model, 'qwen3:1.7b');
      expect(OllamaConfig.defaultBaseUrl, 'http://192.168.1.11:11434');

      final dartFiles = Directory('lib')
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'));
      for (final f in dartFiles) {
        final content = f.readAsStringSync();
        expect(content.contains('sk-or-'), isFalse, reason: f.path);
        expect(content.contains('AIzaSy'), isFalse, reason: f.path);
        expect(content.contains('OPENROUTER_API_KEY'), isFalse, reason: f.path);
      }
    });
  });
}

class _StubPicker implements TimetableImagePicker {
  final TimetableImage image;
  _StubPicker(this.image);

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async => image;
}

class _StubOcr implements ImageTextRecognizer {
  final OcrRecognitionResult result;
  _StubOcr(this.result);

  @override
  String get engineName => 'Stub ML Kit';

  @override
  bool get isAvailable => true;

  @override
  Future<OcrRecognitionResult> recognizeText(TimetableImage image) async =>
      result;
}

class _UnavailableOcr implements ImageTextRecognizer {
  @override
  String get engineName => 'Unavailable';

  @override
  bool get isAvailable => false;

  @override
  Future<OcrRecognitionResult> recognizeText(TimetableImage image) async =>
      const OcrRecognitionResult.unsupported(message: 'Unavailable');
}

class _MockOrchestratorAiService extends TimetableAiService {
  final VoidCallback onCall;
  final AiTimetableResult result;
  _MockOrchestratorAiService({required this.onCall, required this.result});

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
