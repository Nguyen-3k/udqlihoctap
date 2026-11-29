import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:exampilot/config/supabase_config.dart';
import 'package:exampilot/models/ai_timetable_model.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/device_identity_service.dart';
import 'package:exampilot/services/image_optimizer.dart';
import 'package:exampilot/services/image_timetable_importer.dart';
import 'package:exampilot/widgets/image_timetable_import_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SupabaseConfig.override(
      url: 'https://test-project.supabase.co',
      anonKey: 'test-anon-key',
    );
  });

  tearDown(() {
    SupabaseConfig.reset();
  });

  // =========================================================================
  // NHÓM 1: DEVICE IDENTITY SERVICE (ĐỊNH DANH THIẾT BỊ & UUIDV4)
  // =========================================================================
  group('Nhóm 1: DeviceIdentityService & UUIDv4 generation', () {
    test('1.1. Sinh UUIDv4 đúng chuẩn RFC 4122 (Version 4, Variant 1)', () {
      final uuid = DeviceIdentityService.generateUuidV4();
      expect(uuid.length, 36);

      // Regex chuẩn UUIDv4: xxxxxxxx-xxxx-4xxx-[89ab]xxx-xxxxxxxxxxxx
      final uuidRegex = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
      );
      expect(uuidRegex.hasMatch(uuid), isTrue);

      final uuid2 = DeviceIdentityService.generateUuidV4();
      expect(uuid, isNot(equals(uuid2)));
    });

    test(
      '1.2. getInstallationId lưu kiên định và trả về cùng một ID giữa các lần gọi',
      () async {
        final identityService = DeviceIdentityService();
        await identityService.resetForTesting();

        final id1 = await identityService.getInstallationId();
        expect(id1.isNotEmpty, isTrue);

        final id2 = await identityService.getInstallationId();
        expect(id2, equals(id1));
        expect(identityService.cachedInstallationId, equals(id1));
      },
    );

    test(
      '1.3. setInstallationId cho phép thiết lập ID cụ thể (phục vụ testing)',
      () async {
        final identityService = DeviceIdentityService();
        const customId = 'custom-device-id-12345';
        await identityService.setInstallationId(customId);

        final readId = await identityService.getInstallationId();
        expect(readId, equals(customId));
      },
    );
  });

  // =========================================================================
  // NHÓM 2: IMAGE OPTIMIZER & VALIDATION (GIỚI HẠN DUNG LƯỢNG VÀ KÍCH THƯỚC)
  // =========================================================================
  group('Nhóm 2: ImageOptimizer & Image Validation (Phase 7B.0)', () {
    test('2.1. Nhận diện định dạng magic bytes JPEG, PNG, WEBP', () {
      final jpegBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0x00]);
      final pngBytes = Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A]);
      final invalidBytes = Uint8List.fromList([0x00, 0x01, 0x02, 0x03]);

      expect(ImageOptimizer.isValidImageFormat(jpegBytes), isTrue);
      expect(ImageOptimizer.isValidImageFormat(pngBytes), isTrue);
      expect(ImageOptimizer.isValidImageFormat(invalidBytes), isFalse);
    });

    test('2.2. Từ chối ảnh rỗng', () async {
      expect(
        () => ImageOptimizer.validateAndOptimizeImage(bytes: Uint8List(0)),
        throwsA(
          isA<ImageValidationException>().having(
            (e) => e.errorCode,
            'errorCode',
            'EMPTY_IMAGE',
          ),
        ),
      );
    });

    test('2.3. Từ chối ảnh vượt quá 8 MB', () async {
      // 8 MB + 1 byte
      final oversizedBytes = Uint8List(8 * 1024 * 1024 + 1);
      expect(
        () => ImageOptimizer.validateAndOptimizeImage(bytes: oversizedBytes),
        throwsA(
          isA<ImageValidationException>().having(
            (e) => e.errorCode,
            'errorCode',
            'IMAGE_TOO_LARGE',
          ),
        ),
      );
    });

    test('2.4. Chấp nhận ảnh hợp lệ dưới 8 MB', () async {
      final validBytes = Uint8List(1024); // 1 KB
      final result = await ImageOptimizer.validateAndOptimizeImage(
        bytes: validBytes,
      );
      expect(result.length, 1024);
    });
  });

  // =========================================================================
  // NHÓM 3: TIMETABLE AI SERVICE & STRUCTURED ERROR CODES
  // =========================================================================
  group('Nhóm 3: TimetableAiService - Quota, Rate Limit & Structured Errors', () {
    test(
      '3.1. Lượt đầu tiên trong ngày: Gửi request_id, installation_id và nhận metadata thành công',
      () async {
        late Map<String, dynamic> capturedBody;
        final mockClient = MockClient((request) async {
          capturedBody = jsonDecode(request.body);
          return http.Response(
            jsonEncode({
              'success': true,
              'remainingDaily': 1,
              'totalDailyLimit': 2,
              'resetAt': '2026-11-17T00:00:00Z',
              'tokenUsage': {
                'promptTokens': 450,
                'outputTokens': 380,
                'totalTokens': 830,
              },
              'weeks': [
                {
                  'weekNumber': 1,
                  'classes': [
                    {
                      'subject': 'Toán rời rạc',
                      'dayOfWeek': 2,
                      'startPeriod': 1,
                      'endPeriod': 3,
                    },
                  ],
                },
              ],
              'summary': {
                'totalDetected': 1,
                'validCount': 1,
                'needsReviewCount': 0,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final dummyBytes = Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x01,
          0x02,
        ]);

        final result = await service.analyzeTimetable(
          imageBytes: dummyBytes,
          mimeType: 'image/jpeg',
        );

        expect(result.success, isTrue);
        expect(result.remainingDaily, equals(1));
        expect(result.totalDailyLimit, equals(2));
        expect(result.promptTokens, equals(450));
        expect(result.outputTokens, equals(380));
        expect(result.totalTokens, equals(830));
        expect(result.classes.length, equals(1));
        expect(result.classes.first.subjectName, equals('Toán rời rạc'));

        // Kiểm tra client payload đã đính kèm installation_id và request_id
        expect(capturedBody['installation_id'], isNotNull);
        expect(capturedBody['request_id'], isNotNull);
      },
    );

    test(
      '3.2. Đạt giới hạn ngày (DAILY_LIMIT_REACHED): Trả mã lỗi 429 và thông điệp rõ ràng',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'DAILY_LIMIT_REACHED',
              'error':
                  'Bạn đã sử dụng hết hạn mức phân tích AI trong ngày (tối đa 2 lượt/ngày).',
              'remainingDaily': 0,
              'totalDailyLimit': 2,
              'resetAt': '2026-11-17T00:00:00Z',
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('DAILY_LIMIT_REACHED'));
        expect(result.remainingDaily, equals(0));
        expect(result.totalDailyLimit, equals(2));
        expect(result.resetAt, equals('2026-11-17T00:00:00Z'));
        expect(result.errorMessage, contains('hết hạn mức phân tích AI'));
      },
    );

    test(
      '3.3. Gọi quá 2 lần/phút (RATE_LIMITED): Trả lỗi 429 và retryAfterSeconds',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'RATE_LIMITED',
              'error':
                  'Bạn đã gửi yêu cầu quá nhanh. Vui lòng đợi 1 phút trước khi thử lại.',
              'retryAfterSeconds': 60,
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('RATE_LIMITED'));
        expect(result.retryAfterSeconds, equals(60));
        expect(result.errorMessage, contains('quá nhanh'));
      },
    );

    test(
      '3.4. Hai request đồng thời / in-flight (REQUEST_IN_PROGRESS): Trả lỗi 409',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'REQUEST_IN_PROGRESS',
              'error':
                  'Thiết bị đang có yêu cầu phân tích AI đang xử lý. Vui lòng đợi trong giây lát.',
            }),
            409,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('REQUEST_IN_PROGRESS'));
        expect(result.errorMessage, contains('đang xử lý'));
      },
    );

    test(
      '3.5. Gửi request_id trùng (DUPLICATE_REQUEST): Trả lỗi 409',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'DUPLICATE_REQUEST',
              'error': 'Yêu cầu này đã được tiếp nhận hoặc đang xử lý.',
            }),
            409,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/png',
          requestId: 'duplicate-req-uuid-1234',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('DUPLICATE_REQUEST'));
      },
    );

    test(
      '3.6. Ảnh vượt quá 8 MB: Bị từ chối ngay từ client-side mà không gọi Edge Function',
      () async {
        var edgeFunctionCalled = false;
        final mockClient = MockClient((request) async {
          edgeFunctionCalled = true;
          return http.Response('ok', 200);
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final oversizedBytes = Uint8List(8 * 1024 * 1024 + 100);

        final result = await service.analyzeTimetable(
          imageBytes: oversizedBytes,
          mimeType: 'image/jpeg',
        );

        expect(edgeFunctionCalled, isFalse);
        expect(result.success, isFalse);
        expect(result.errorCode, equals('IMAGE_TOO_LARGE'));
        expect(result.errorMessage, contains('vượt quá giới hạn tối đa 8 MB'));
      },
    );

    test(
      '3.7. Gemini trả 429 (GOOGLE_RATE_LIMIT_EXCEEDED): Xử lý thành thông báo thân thiện',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'GOOGLE_RATE_LIMIT_EXCEEDED',
              'error':
                  'Hạn mức gọi Google Gemini AI tạm thời bị giới hạn. Vui lòng thử lại sau 1-2 phút.',
              'remainingDaily': 2,
              'totalDailyLimit': 2,
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/jpeg',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('GOOGLE_RATE_LIMIT_EXCEEDED'));
        expect(
          result.errorMessage,
          contains('Google Gemini AI tạm thời bị giới hạn'),
        );
      },
    );

    test(
      '3.8. Gemini trả 503 (GEMINI_UNAVAILABLE): Xử lý không làm crash app',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'GEMINI_UNAVAILABLE',
              'error':
                  'Dịch vụ Google Gemini AI đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
            }),
            503,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/jpeg',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('GEMINI_UNAVAILABLE'));
        expect(result.errorMessage, contains('503'));
      },
    );

    test(
      '3.9. Vượt giới hạn Token 2048 (TOKEN_LIMIT_EXCEEDED): Cảnh báo không lưu lịch cắt xén',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'TOKEN_LIMIT_EXCEEDED',
              'error':
                  'Thời khóa biểu quá dài khiến phản hồi AI bị ngắt quãng do vượt giới hạn token (2048 output tokens).',
              'remainingDaily': 2,
              'totalDailyLimit': 2,
              'tokenUsage': {
                'promptTokens': 1500,
                'outputTokens': 2048,
                'totalTokens': 3548,
              },
            }),
            200,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/jpeg',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('TOKEN_LIMIT_EXCEEDED'));
        expect(result.outputTokens, equals(2048));
        expect(result.errorMessage, contains('vượt giới hạn token'));
      },
    );

    test(
      '3.10. Global daily limit reached (GLOBAL_LIMIT_REACHED): Báo lỗi toàn hệ thống',
      () async {
        final mockClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'success': false,
              'errorCode': 'GLOBAL_LIMIT_REACHED',
              'error':
                  'Hệ thống đã đạt giới hạn yêu cầu AI trong ngày. Vui lòng thử lại vào ngày mai.',
              'remainingDaily': 0,
              'totalDailyLimit': 2,
            }),
            429,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        });

        final service = SupabaseTimetableAiService(client: mockClient);
        final result = await service.analyzeTimetable(
          imageBytes: Uint8List.fromList([1, 2, 3]),
          mimeType: 'image/jpeg',
        );

        expect(result.success, isFalse);
        expect(result.errorCode, equals('GLOBAL_LIMIT_REACHED'));
        expect(result.errorMessage, contains('Hệ thống đã đạt giới hạn'));
      },
    );

    test('3.11. getQuotaInfo đọc hạn mức AI từ Edge Function', () async {
      final mockClient = MockClient((request) async {
        final body = jsonDecode(request.body);
        expect(body['action'], equals('get_quota'));
        return http.Response(
          jsonEncode({
            'success': true,
            'remaining_daily': 2,
            'total_daily_limit': 2,
            'reset_at': '2026-11-17T00:00:00Z',
          }),
          200,
        );
      });

      final service = SupabaseTimetableAiService(client: mockClient);
      final quota = await service.getQuotaInfo();

      expect(quota['success'], isTrue);
      expect(quota['remaining_daily'], equals(2));
      expect(quota['total_daily_limit'], equals(2));
    });
  });

  // =========================================================================
  // NHÓM 4: BẢO MẬT & SOURCE CODE AUDIT (KHÔNG LỘ API KEY)
  // =========================================================================
  group(
    'Nhóm 4: Security Audit - Không chứa Gemini API Key trong Flutter Code',
    () {
      test(
        '4.1. Không có chuỗi AIzaSy hoặc khóa Gemini API cứng trong thư mục lib/',
        () {
          final libDir = Directory('lib');
          final dartFiles = libDir
              .listSync(recursive: true)
              .whereType<File>()
              .where((f) => f.path.endsWith('.dart'));

          for (final file in dartFiles) {
            final content = file.readAsStringSync();
            expect(
              content.contains(RegExp(r'AIzaSy[0-9A-Za-z_-]{33}')),
              isFalse,
              reason: 'Tệp ${file.path} chứa pattern Google API Key!',
            );
            expect(
              content.contains('GEMINI_API_KEY ='),
              isFalse,
              reason: 'Tệp ${file.path} chứa gán GEMINI_API_KEY!',
            );
          }
        },
      );

      test('4.2. SupabaseConfig chỉ chứa endpoint và Anon Key công khai', () {
        expect(SupabaseConfig.url, contains('supabase.co'));
        expect(
          SupabaseConfig.analyzeTimetableFunctionUrl,
          contains('functions/v1/analyze-timetable-image'),
        );
      });
    },
  );

  // =========================================================================
  // NHÓM 5: WIDGET TESTS - GIAO DIỆN HỘP THOẠI & QUOTA INDICATOR
  // =========================================================================
  group('Nhóm 5: UI Quota Badge & Debouncing in ImageTimetableImportDialog', () {
    testWidgets(
      '5.1. Hiển thị badge hạn mức AI "AI: 2/2" trên tiêu đề dialog',
      (tester) async {
        final mockAiService = MockTimetableAiService(
          resultToReturn: const AiTimetableResult(
            success: true,
            message: 'OK',
            weeks: [],
            remainingDaily: 2,
            totalDailyLimit: 2,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageTimetableImportDialog(
                subjects: const [],
                existingSchedules: const [],
                aiService: mockAiService,
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            ),
          ),
        );

        await tester.pumpAndSettle();

        // Kiểm tra có badge AI
        expect(
          find.byKey(const ValueKey('gemini_quota_badge')),
          findsOneWidget,
        );
        expect(find.text('AI: 2/2'), findsOneWidget);
      },
    );

    testWidgets(
      '5.2. Khi hết lượt AI (0/2): Badge chuyển sang màu đỏ và giữ nguyên ảnh đã chọn',
      (tester) async {
        final mockPicker = MockImagePicker(
          imageToReturn: TimetableImage(
            name: 'test_timetable.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          ),
        );
        final coordinator = ImageTimetableCoordinator(imagePicker: mockPicker);

        final mockAiService = MockTimetableAiService(
          resultToReturn: AiTimetableResult.error(
            'Bạn đã sử dụng hết hạn mức phân tích AI trong ngày.',
            errorCode: 'DAILY_LIMIT_REACHED',
            remainingDaily: 0,
            totalDailyLimit: 2,
            resetAt: '2026-11-17T00:00:00Z',
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageTimetableImportDialog(
                subjects: const [],
                existingSchedules: const [],
                coordinator: coordinator,
                aiService: mockAiService,
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Chọn ảnh từ gallery
        await tester.tap(
          find.byKey(const ValueKey('pick_timetable_gallery_button')),
        );
        await tester.pumpAndSettle();

        // Ảnh đã chọn xuất hiện
        expect(find.text('test_timetable.png'), findsOneWidget);

        // Nhấn quét AI
        await tester.tap(
          find.byKey(const ValueKey('start_ocr_recognition_button')),
        );
        await tester.pumpAndSettle();

        // Badge cập nhật thành AI: 0/2
        expect(find.text('AI: 0/2'), findsOneWidget);

        // Ảnh vẫn được giữ nguyên
        expect(find.text('test_timetable.png'), findsOneWidget);

        // Hiển thị nút fallback ML Kit trên thiết bị
        expect(
          find.byKey(const ValueKey('try_mlkit_fallback_button')),
          findsOneWidget,
        );
        expect(
          find.text('Thử nhận diện bằng ML Kit trên thiết bị'),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      '5.3. Nút Thử nhận diện bằng ML Kit hoạt động bình thường khi hết quota AI',
      (tester) async {
        final mockPicker = MockImagePicker(
          imageToReturn: TimetableImage(
            name: 'test_mlkit.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
          ),
        );
        final coordinator = ImageTimetableCoordinator(
          imagePicker: mockPicker,
          textRecognizer: MockImageTextRecognizer(),
        );

        final mockAiService = MockTimetableAiService(
          resultToReturn: AiTimetableResult.error(
            'Đã hết quota AI',
            errorCode: 'DAILY_LIMIT_REACHED',
            remainingDaily: 0,
            totalDailyLimit: 2,
          ),
        );

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageTimetableImportDialog(
                subjects: const [
                  Subject(
                    id: 's1',
                    name: 'Vật lý đại cương',
                    description: 'Đại cương',
                    color: Color(0xFF3B5BDB),
                  ),
                ],
                existingSchedules: const [],
                coordinator: coordinator,
                aiService: mockAiService,
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        // Chọn ảnh
        await tester.tap(
          find.byKey(const ValueKey('pick_timetable_gallery_button')),
        );
        await tester.pumpAndSettle();

        // Nhấn quét AI -> gặp lỗi hết quota
        await tester.tap(
          find.byKey(const ValueKey('start_ocr_recognition_button')),
        );
        await tester.pumpAndSettle();

        expect(
          find.byKey(const ValueKey('try_mlkit_fallback_button')),
          findsOneWidget,
        );

        // Nhấn thử ML Kit fallback -> chạy thành công bằng mock recognizer
        await tester.tap(
          find.byKey(const ValueKey('try_mlkit_fallback_button')),
        );
        await tester.pumpAndSettle();

        // Người dùng vẫn có thể bấm Thêm buổi học thủ công
        expect(
          find.byKey(const ValueKey('add_manual_schedule_from_image_button')),
          findsOneWidget,
        );
      },
    );
  });
}

// =========================================================================
// MOCK IMPLEMENTATIONS FOR TESTS
// =========================================================================

class MockTimetableAiService extends TimetableAiService {
  final AiTimetableResult resultToReturn;

  MockTimetableAiService({required this.resultToReturn});

  @override
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    return resultToReturn;
  }

  @override
  Future<AiTimetableResult> analyzeTimetable({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    return resultToReturn;
  }

  @override
  Future<Map<String, dynamic>> getQuotaInfo() async {
    return {
      'success': true,
      'remaining_daily': resultToReturn.remainingDaily ?? 2,
      'total_daily_limit': resultToReturn.totalDailyLimit ?? 2,
      'reset_at': resultToReturn.resetAt,
    };
  }
}

class MockImagePicker implements TimetableImagePicker {
  final TimetableImage? imageToReturn;

  MockImagePicker({this.imageToReturn});

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async {
    return imageToReturn;
  }
}

class MockImageTextRecognizer implements ImageTextRecognizer {
  @override
  String get engineName => 'Mock ML Kit';

  @override
  bool get isAvailable => true;

  @override
  Future<OcrRecognitionResult> recognizeText(TimetableImage image) async {
    return const OcrRecognitionResult(
      rawText: 'Toán cao cấp\nThứ 2: 07:00 - 08:30',
      status: OcrEngineStatus.success,
      isSuccess: true,
      textBlocks: ['Toán cao cấp', 'Thứ 2: 07:00 - 08:30'],
      structuredBlocks: [],
    );
  }
}
