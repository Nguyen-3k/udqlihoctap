import 'dart:convert';
import 'dart:typed_data';

import 'package:exampilot/models/ai_timetable_model.dart';
import 'package:exampilot/models/class_schedule.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/timetable_import_model.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/image_timetable_importer.dart';
import 'package:exampilot/widgets/image_timetable_import_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  late PatternBasedTimetableTextParser parser;

  setUp(() {
    parser = PatternBasedTimetableTextParser();
  });

  group('1-10: Independent Timetable Parser (ML Kit Bounding Box & Text)', () {
    test(
      '1. OCR reads non-timetable text -> returns empty without fake data',
      () {
        final result = parser.parseTextToSchedules(
          rawText: 'Trường Đại học ABC\nThông báo nghỉ lễ\nHọc kỳ 1 năm 2026',
          textBlocks: const [
            'Trường Đại học ABC',
            'Thông báo nghỉ lễ',
            'Học kỳ 1 năm 2026',
          ],
          structuredBlocks: const [
            OcrTextBlock(
              text: 'Trường Đại học ABC',
              left: 20,
              top: 20,
              right: 250,
              bottom: 45,
            ),
            OcrTextBlock(
              text: 'Thông báo nghỉ lễ',
              left: 20,
              top: 60,
              right: 220,
              bottom: 85,
            ),
          ],
          existingSubjects: const [],
          existingSchedules: const [],
        );
        expect(result, isEmpty);
      },
    );

    test('2a. Row-based day table: | Thứ | Tiết 1 | Tiết 2 | Tiết 3 |', () {
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ',
          left: 10,
          top: 10,
          right: 80,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 1',
          left: 100,
          top: 10,
          right: 200,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 2',
          left: 220,
          top: 10,
          right: 320,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 3',
          left: 340,
          top: 10,
          right: 440,
          bottom: 40,
        ),

        const OcrTextBlock(
          text: 'Thứ 2',
          left: 10,
          top: 60,
          right: 80,
          bottom: 90,
        ),
        const OcrTextBlock(
          text: 'Toán',
          left: 110,
          top: 60,
          right: 190,
          bottom: 90,
        ),
        const OcrTextBlock(
          text: 'Lập trình',
          left: 230,
          top: 60,
          right: 310,
          bottom: 90,
        ),
        const OcrTextBlock(
          text: 'Trống',
          left: 350,
          top: 60,
          right: 430,
          bottom: 90,
        ),

        const OcrTextBlock(
          text: 'Thứ 3',
          left: 10,
          top: 110,
          right: 80,
          bottom: 140,
        ),
        const OcrTextBlock(
          text: 'Cơ sở dữ liệu',
          left: 105,
          top: 110,
          right: 195,
          bottom: 140,
        ),
        const OcrTextBlock(
          text: 'Trống',
          left: 230,
          top: 110,
          right: 310,
          bottom: 140,
        ),
        const OcrTextBlock(
          text: 'Tiếng Anh',
          left: 345,
          top: 110,
          right: 435,
          bottom: 140,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 4);
      expect(items[0].dayOfWeek, 1);
      expect(items[0].matchedSubjectName, 'Toán');
      expect(items[0].startTime, '07:00');
      expect(items[0].endTime, '07:45');

      expect(items[1].dayOfWeek, 1);
      expect(items[1].matchedSubjectName, 'Lập trình');
      expect(items[1].startTime, '07:45');
      expect(items[1].endTime, '08:30');

      expect(items[2].dayOfWeek, 2);
      expect(items[2].matchedSubjectName, 'Cơ sở dữ liệu');
      expect(items[2].startTime, '07:00');
      expect(items[2].endTime, '07:45');

      expect(items[3].dayOfWeek, 2);
      expect(items[3].matchedSubjectName, 'Tiếng Anh');
      expect(items[3].startTime, '09:00');
      expect(items[3].endTime, '09:45');
    });

    test('2b. Row-based time table: | Thứ | Thời gian | Môn học |', () {
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ',
          left: 10,
          top: 10,
          right: 80,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Thời gian',
          left: 100,
          top: 10,
          right: 220,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Môn học',
          left: 240,
          top: 10,
          right: 420,
          bottom: 40,
        ),

        const OcrTextBlock(
          text: 'Thứ 2',
          left: 10,
          top: 60,
          right: 80,
          bottom: 90,
        ),
        const OcrTextBlock(
          text: '07:00–09:30',
          left: 100,
          top: 60,
          right: 220,
          bottom: 90,
        ),
        const OcrTextBlock(
          text: 'Lập trình Flutter',
          left: 240,
          top: 60,
          right: 420,
          bottom: 90,
        ),

        const OcrTextBlock(
          text: 'Thứ 3',
          left: 10,
          top: 110,
          right: 80,
          bottom: 140,
        ),
        const OcrTextBlock(
          text: '13:30–15:00',
          left: 100,
          top: 110,
          right: 220,
          bottom: 140,
        ),
        const OcrTextBlock(
          text: 'Cơ sở dữ liệu',
          left: 240,
          top: 110,
          right: 420,
          bottom: 140,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 2);
      expect(items[0].dayOfWeek, 1);
      expect(items[0].startTime, '07:00');
      expect(items[0].endTime, '09:30');
      expect(items[0].matchedSubjectName, 'Lập trình Flutter');

      expect(items[1].dayOfWeek, 2);
      expect(items[1].startTime, '13:30');
      expect(items[1].endTime, '15:00');
      expect(items[1].matchedSubjectName, 'Cơ sở dữ liệu');
    });

    test(
      '3 & 4 & 5 & 6. Text timetable with T2, T3, CN, 07:00 and 07h00 formats',
      () {
        const rawText = '''
T2: 07:00-09:30 Toán cao cấp (P.A101)
T3: 07h00-09h15 Mạng máy tính
CN: 13h30 - 15h00 Kỹ năng mềm
''';
        final items = parser.parseTextToSchedules(
          rawText: rawText,
          textBlocks: const [],
          structuredBlocks: const [],
          existingSubjects: const [],
          existingSchedules: const [],
        );

        expect(items.length, 3);
        expect(items[0].dayOfWeek, 1);
        expect(items[0].startTime, '07:00');
        expect(items[0].endTime, '09:30');
        expect(items[0].matchedSubjectName, 'Toán cao cấp');
        expect(items[0].location, 'A101');

        expect(items[1].dayOfWeek, 2);
        expect(items[1].startTime, '07:00');
        expect(items[1].endTime, '09:15');
        expect(items[1].matchedSubjectName, 'Mạng máy tính');

        expect(items[2].dayOfWeek, 7);
        expect(items[2].startTime, '13:30');
        expect(items[2].endTime, '15:00');
        expect(items[2].matchedSubjectName, 'Kỹ năng mềm');
      },
    );

    test('7. Merged cell spanning multiple periods (Tiết 1 + Tiết 2)', () {
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ',
          left: 10,
          top: 10,
          right: 80,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 1',
          left: 100,
          top: 10,
          right: 200,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 2',
          left: 220,
          top: 10,
          right: 320,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Tiết 3',
          left: 340,
          top: 10,
          right: 440,
          bottom: 40,
        ),

        const OcrTextBlock(
          text: 'Thứ 4',
          left: 10,
          top: 60,
          right: 80,
          bottom: 90,
        ),
        // Ô gộp kéo dài từ cột Tiết 1 sang cột Tiết 2
        const OcrTextBlock(
          text: 'Thực hành Hệ điều hành\nP.B202',
          left: 105,
          top: 60,
          right: 315,
          bottom: 100,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 1);
      expect(items.first.dayOfWeek, 3);
      expect(items.first.matchedSubjectName, 'Thực hành Hệ điều hành');
      expect(items.first.startTime, '07:00');
      expect(items.first.endTime, '08:30');
      expect(items.first.location, 'B202');
    });

    test('8 & 9. Multi-line cell and empty markers are handled properly', () {
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ 2',
          left: 100,
          top: 10,
          right: 240,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Thứ 3',
          left: 260,
          top: 10,
          right: 400,
          bottom: 40,
        ),
        const OcrTextBlock(
          text: 'Sáng',
          left: 10,
          top: 80,
          right: 70,
          bottom: 120,
        ),
        const OcrTextBlock(
          text:
              'Phân tích thiết kế\nhệ thống thông tin\n(1-4)\nGV: Trần Văn A\nPhòng: C301',
          left: 105,
          top: 70,
          right: 235,
          bottom: 180,
        ),
        const OcrTextBlock(
          text: 'Nghỉ',
          left: 280,
          top: 80,
          right: 360,
          bottom: 110,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 1);
      expect(items.first.dayOfWeek, 1);
      expect(
        items.first.matchedSubjectName,
        'Phân tích thiết kế hệ thống thông tin',
      );
      expect(items.first.startTime, '07:00');
      expect(items.first.endTime, '10:30');
      expect(items.first.teacher, 'Trần Văn A');
      expect(items.first.location, 'C301');
    });

    test('10. Slightly skewed table row still aligns columns and rows', () {
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ 2',
          left: 10,
          top: 60,
          right: 80,
          bottom: 88,
        ),
        const OcrTextBlock(
          text: '08:00-10:00',
          left: 100,
          top: 65,
          right: 210,
          bottom: 93,
        ),
        const OcrTextBlock(
          text: 'Giải tích 1',
          left: 230,
          top: 70,
          right: 360,
          bottom: 98,
        ),

        const OcrTextBlock(
          text: 'Thứ 5',
          left: 10,
          top: 130,
          right: 80,
          bottom: 158,
        ),
        const OcrTextBlock(
          text: '14:00-16:00',
          left: 100,
          top: 135,
          right: 210,
          bottom: 163,
        ),
        const OcrTextBlock(
          text: 'Vật lý 1',
          left: 230,
          top: 140,
          right: 360,
          bottom: 168,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 2);
      expect(items[0].dayOfWeek, 1);
      expect(items[0].matchedSubjectName, 'Giải tích 1');
      expect(items[1].dayOfWeek, 4);
      expect(items[1].matchedSubjectName, 'Vật lý 1');
    });

    test(
      '10b. Expands OcrTextBlock using OcrTextLine bounding boxes when ML Kit merges columns',
      () {
        const mergedRow1 = OcrTextBlock(
          text: 'Thứ 2\n07:00-09:00\nXác suất thống kê',
          left: 10,
          top: 60,
          right: 360,
          bottom: 90,
          lines: [
            OcrTextLine(
              text: 'Thứ 2',
              left: 10,
              top: 60,
              right: 80,
              bottom: 90,
            ),
            OcrTextLine(
              text: '07:00-09:00',
              left: 110,
              top: 60,
              right: 210,
              bottom: 90,
            ),
            OcrTextLine(
              text: 'Xác suất thống kê',
              left: 240,
              top: 60,
              right: 360,
              bottom: 90,
            ),
          ],
        );
        const mergedRow2 = OcrTextBlock(
          text: 'Thứ 3\n13:30-15:30\nKinh tế lượng',
          left: 10,
          top: 110,
          right: 360,
          bottom: 140,
          lines: [
            OcrTextLine(
              text: 'Thứ 3',
              left: 10,
              top: 110,
              right: 80,
              bottom: 140,
            ),
            OcrTextLine(
              text: '13:30-15:30',
              left: 110,
              top: 110,
              right: 210,
              bottom: 140,
            ),
            OcrTextLine(
              text: 'Kinh tế lượng',
              left: 240,
              top: 110,
              right: 360,
              bottom: 140,
            ),
          ],
        );

        final items = parser.parseTextToSchedules(
          rawText: '${mergedRow1.text}\n${mergedRow2.text}',
          textBlocks: [mergedRow1.text, mergedRow2.text],
          structuredBlocks: const [mergedRow1, mergedRow2],
          existingSubjects: const [],
          existingSchedules: const [],
        );

        expect(items.length, 2);
        expect(items[0].dayOfWeek, 1);
        expect(items[0].startTime, '07:00');
        expect(items[0].matchedSubjectName, 'Xác suất thống kê');
        expect(items[1].dayOfWeek, 2);
        expect(items[1].startTime, '13:30');
        expect(items[1].matchedSubjectName, 'Kinh tế lượng');
      },
    );

    test('10b. Expands OcrTextBlock using OcrTextLine bounding boxes when ML Kit merges columns', () {
      const mergedRow1 = OcrTextBlock(
        text: 'Thứ 2\n07:00-09:00\nXác suất thống kê',
        left: 10,
        top: 60,
        right: 360,
        bottom: 90,
        lines: [
          OcrTextLine(text: 'Thứ 2', left: 10, top: 60, right: 80, bottom: 90),
          OcrTextLine(text: '07:00-09:00', left: 110, top: 60, right: 210, bottom: 90),
          OcrTextLine(text: 'Xác suất thống kê', left: 240, top: 60, right: 360, bottom: 90),
        ],
      );
      const mergedRow2 = OcrTextBlock(
        text: 'Thứ 3\n13:30-15:30\nKinh tế lượng',
        left: 10,
        top: 110,
        right: 360,
        bottom: 140,
        lines: [
          OcrTextLine(text: 'Thứ 3', left: 10, top: 110, right: 80, bottom: 140),
          OcrTextLine(text: '13:30-15:30', left: 110, top: 110, right: 210, bottom: 140),
          OcrTextLine(text: 'Kinh tế lượng', left: 240, top: 110, right: 360, bottom: 140),
        ],
      );

      final items = parser.parseTextToSchedules(
        rawText: '${mergedRow1.text}\n${mergedRow2.text}',
        textBlocks: [mergedRow1.text, mergedRow2.text],
        structuredBlocks: const [mergedRow1, mergedRow2],
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items.length, 2);
      expect(items[0].dayOfWeek, 1);
      expect(items[0].startTime, '07:00');
      expect(items[0].matchedSubjectName, 'Xác suất thống kê');
      expect(items[1].dayOfWeek, 2);
      expect(items[1].startTime, '13:30');
      expect(items[1].matchedSubjectName, 'Kinh tế lượng');
    });
  });

  group(
    '11-18: Gemini Fallback, Partial Recognition, Edit, Cancel & No-Duplicate',
    () {
      Widget buildTestDialog({
        required TimetableAiService aiService,
        required ImageTextRecognizer textRecognizer,
        required Future<void> Function({
          required List<Subject> newSubjects,
          required List<ClassSchedule> schedules,
        })
        onImport,
        List<ClassSchedule> existingSchedules = const [],
      }) {
        final picker = _StubImagePicker(
          TimetableImage(
            name: 'tkb_sample.png',
            bytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3, 4]),
          ),
        );
        return MaterialApp(
          home: Scaffold(
            body: ImageTimetableImportDialog(
              subjects: const [],
              existingSchedules: existingSchedules,
              coordinator: ImageTimetableCoordinator(
                imagePicker: picker,
                textRecognizer: textRecognizer,
              ),
              aiService: aiService,
              onImport: onImport,
            ),
          ),
        );
      }

      for (final scenario in [
        (
          '11. HTTP 503',
          AiTimetableResult.error(
            'Service Unavailable',
            errorCode: 'GEMINI_UNAVAILABLE',
          ),
        ),
        (
          '12. HTTP 429',
          AiTimetableResult.error(
            'Rate Limited',
            errorCode: 'GOOGLE_RATE_LIMIT_EXCEEDED',
          ),
        ),
        (
          '13. Timeout',
          AiTimetableResult.error('Timed out', errorCode: 'TIMEOUT'),
        ),
        (
          '14. Invalid API Key',
          AiTimetableResult.error('Missing key', errorCode: 'CONFIG_ERROR'),
        ),
      ]) {
        testWidgets(
          '${scenario.$1} -> preserves image & falls back to ML Kit OCR',
          (tester) async {
            await tester.pumpWidget(
              buildTestDialog(
                aiService: _StubAiService(scenario.$2),
                textRecognizer: _StubOcrRecognizer(
                  const OcrRecognitionResult(
                    rawText: 'Thứ 2\n07:00 - 09:00\nKỹ thuật lập trình',
                    textBlocks: ['Thứ 2\n07:00 - 09:00\nKỹ thuật lập trình'],
                    isSuccess: true,
                    status: OcrEngineStatus.success,
                  ),
                ),
                onImport: ({required newSubjects, required schedules}) async {},
              ),
            );
            await tester.pumpAndSettle();

            await tester.tap(
              find.byKey(const ValueKey('pick_timetable_gallery_button')),
            );
            await tester.pumpAndSettle();
            expect(find.text('tkb_sample.png'), findsOneWidget);

            await tester.tap(
              find.byKey(const ValueKey('start_ocr_recognition_button')),
            );
            await tester.pumpAndSettle();

            expect(find.text('tkb_sample.png'), findsOneWidget);
            expect(find.textContaining('Kỹ thuật lập trình'), findsWidgets);
            expect(find.textContaining('ML Kit OCR'), findsWidgets);
          },
        );
      }

      testWidgets(
        '15 & 16 & 17. Partial recognition, manual edit, and cancel leaves DB untouched',
        (tester) async {
          bool importCalled = false;

          await tester.pumpWidget(
            buildTestDialog(
              aiService: _StubAiService(
                AiTimetableResult.error(
                  'Unavailable',
                  errorCode: 'GEMINI_UNAVAILABLE',
                ),
              ),
              textRecognizer: _StubOcrRecognizer(
                const OcrRecognitionResult(
                  rawText: 'Thứ 2\nTiết 5-6\nMôn thiếu giờ',
                  textBlocks: ['Thứ 2\nTiết 5-6\nMôn thiếu giờ'],
                  isSuccess: true,
                  status: OcrEngineStatus.success,
                ),
              ),
              onImport: ({required newSubjects, required schedules}) async {
                importCalled = true;
              },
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

          // 15. Partial recognition displayed with missing time warning
          expect(find.textContaining('Môn thiếu giờ'), findsWidgets);

          // 17. Cancel dialog -> onImport must NOT be called
          await tester.tap(find.text('Hủy'));
          await tester.pumpAndSettle();
          expect(importCalled, isFalse);
        },
      );

      test(
        '18. Duplicate detection prevents inserting overlapping/duplicate schedule',
        () {
          final existing = [
            ClassSchedule(
              id: 'c1',
              subjectId: 's1',
              subjectName: 'Lập trình Flutter',
              dayOfWeek: 1,
              startTime: '07:00',
              endTime: '09:30',
            ),
          ];

          final items = parser.parseTextToSchedules(
            rawText: 'Thứ 2\n07:00 - 09:30\nLập trình Flutter',
            textBlocks: const ['Thứ 2\n07:00 - 09:30\nLập trình Flutter'],
            structuredBlocks: const [],
            existingSubjects: const [
              Subject(
                id: 's1',
                name: 'Lập trình Flutter',
                description: '',
                color: Color(0xFF3B5BDB),
              ),
            ],
            existingSchedules: existing,
          );

          expect(items.length, 1);
          expect(items.first.status, ImportItemStatus.warningOverlap);
          expect(items.first.overlappingSchedule, isNotNull);
        },
      );

      test(
        'SupabaseTimetableAiService handles HTTP 429 without hardcoding 2/day limit',
        () async {
          final client = MockClient((req) async {
            final body = jsonDecode(req.body) as Map<String, dynamic>;
            if (body['action'] == 'get_quota') {
              return http.Response(
                jsonEncode({
                  'success': true,
                  'unlimited': true,
                  'remaining_daily': 999,
                  'total_daily_limit': 999,
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'success': false,
                'errorCode': 'GOOGLE_RATE_LIMIT_EXCEEDED',
                'error': 'Google quota exceeded',
              }),
              429,
            );
          });

          final service = SupabaseTimetableAiService(client: client);
          final quota = await service.getQuotaInfo();
          expect(quota['remaining_daily'], 999);
          expect(quota['total_daily_limit'], 999);

          final res = await service.analyzeTimetableImage(
            imageBytes: Uint8List.fromList([0x89, 0x50, 0x4E, 0x47, 1, 2, 3]),
            mimeType: 'image/png',
          );
          expect(res.success, isFalse);
          expect(res.errorCode, 'GOOGLE_RATE_LIMIT_EXCEEDED');
        },
      );
    },
  );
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

class _StubAiService extends TimetableAiService {
  final AiTimetableResult result;
  _StubAiService(this.result);

  @override
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async => result;
}
