import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:exampilot/models/ai_exam_model.dart';
import 'package:exampilot/models/ai_subject_model.dart';
import 'package:exampilot/models/ai_timetable_model.dart';
import 'package:exampilot/models/class_schedule_occurrence.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/screens/plan_screen.dart';
import 'package:exampilot/screens/subjects_screen.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/device_identity_service.dart';
import 'package:exampilot/services/image_timetable_importer.dart';
import 'package:exampilot/services/personal_calendar_service.dart';
import 'package:exampilot/widgets/image_exam_import_dialog.dart';
import 'package:exampilot/widgets/image_subject_import_dialog.dart';

// --- MOCK SERVICE DÀNH CHO WIDGET TEST ---
class MockExamAiService extends TimetableAiService {
  final AiExamResult examResultToReturn;
  final AiSubjectResult subjectResultToReturn;

  MockExamAiService({
    this.examResultToReturn = const AiExamResult(success: true),
    this.subjectResultToReturn = const AiSubjectResult(success: true),
  });

  @override
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    return const AiTimetableResult(success: true, message: 'OK', weeks: []);
  }

  @override
  Future<AiExamResult> analyzeExamScheduleImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    return examResultToReturn;
  }

  @override
  Future<AiSubjectResult> analyzeSubjectListImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    return subjectResultToReturn;
  }

  @override
  Future<Map<String, dynamic>> getQuotaInfo() async {
    return {
      'success': true,
      'remaining_daily': examResultToReturn.remainingDaily ?? 2,
      'total_daily_limit': examResultToReturn.totalDailyLimit ?? 2,
      'reset_at': examResultToReturn.resetAt,
    };
  }
}

class MockTestImagePicker implements TimetableImagePicker {
  final TimetableImage? imageToReturn;

  MockTestImagePicker({this.imageToReturn});

  @override
  Future<TimetableImage?> pickImage({
    TimetableImageSource source = TimetableImageSource.gallery,
  }) async {
    return imageToReturn;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('PHASE 7B.1 – AI EXAM & SUBJECT MODELS', () {
    test(
      'AiExamScheduleItem deserialization, serialization, and validation',
      () {
        final json = {
          'subjectName': 'Toán rời rạc',
          'examDate': '2026-12-15',
          'startTime': '07:30',
          'endTime': '09:30',
          'location': 'A2-301',
          'format': 'Tự luận',
          'notes': 'Được mang 1 tờ A4',
          'needsReview': false,
          'reviewReasons': <String>[],
          'isSelected': true,
        };

        final item = AiExamScheduleItem.fromJson(json);
        expect(item.subjectName, 'Toán rời rạc');
        expect(item.examDate, '2026-12-15');
        expect(item.startTime, '07:30');
        expect(item.endTime, '09:30');
        expect(item.location, 'A2-301');
        expect(item.format, 'Tự luận');
        expect(item.isValid, isTrue);
        expect(item.needsReview, isFalse);
        expect(item.timeRangeDisplay, '07:30 - 09:30');

        final serialized = item.toJson();
        expect(serialized['subjectName'], 'Toán rời rạc');
        expect(serialized['examDate'], '2026-12-15');
        expect(serialized['startTime'], '07:30');
      },
    );

    test('AiExamScheduleItem handles missing fields and flags needsReview', () {
      final json = {
        'subjectName': 'Giải tích 1',
        'examDate': '',
        'startTime': '07:30',
      };

      final item = AiExamScheduleItem.fromJson(json);
      expect(item.isValid, isFalse);
      expect(item.needsReview, isTrue);
      expect(item.endTime, isNull);
      expect(item.timeRangeDisplay, 'Từ 07:30');
    });

    test('AiExamResult parses list of exams and quota metadata', () {
      final json = {
        'success': true,
        'title': 'Lịch thi học kỳ 1',
        'exams': [
          {
            'subjectName': 'Môn 1',
            'examDate': '2026-12-10',
            'startTime': '07:30',
          },
          {
            'subjectName': 'Môn 2',
            'examDate': '2026-12-12',
            'startTime': '13:30',
          },
        ],
        'remainingDaily': 1,
        'totalDailyLimit': 2,
        'resetAt': '2026-11-17T00:00:00Z',
      };

      final result = AiExamResult.fromJson(json);
      expect(result.success, isTrue);
      expect(result.exams.length, 2);
      expect(result.remainingDaily, 1);
      expect(result.totalDailyLimit, 2);
      expect(result.resetAt, '2026-11-17T00:00:00Z');
    });

    test('AiSubjectItem deserialization and duplicate tagging', () {
      final item = AiSubjectItem.fromJson({
        'name': 'Lập trình Flutter',
        'isDuplicate': true,
        'isSelected': false,
      });

      expect(item.name, 'Lập trình Flutter');
      expect(item.isDuplicate, isTrue);
      expect(item.isSelected, isFalse);
      expect(item.isValid, isTrue);
    });

    test('AiSubjectResult parses subjects list and string fallback', () {
      final json = {
        'success': true,
        'subjects': [
          {'name': 'Môn A'},
          'Môn B',
        ],
      };

      final result = AiSubjectResult.fromJson(json);
      expect(result.success, isTrue);
      expect(result.subjects.length, 2);
      expect(result.subjects[0].name, 'Môn A');
      expect(result.subjects[1].name, 'Môn B');
    });
  });

  group('PHASE 7B.1 – PERSONAL CALENDAR EXAM INTEGRATION', () {
    test(
      'PersonalCalendarService maps source: "exam" to CalendarEventType.examSchedule',
      () {
        const service = PersonalCalendarService();
        final date = DateTime(2026, 12, 15);

        final examOcc = ClassScheduleOccurrence(
          id: 'exam_1',
          subjectId: 'sub_math',
          subjectName: 'Toán cao cấp',
          classDate: '2026-12-15',
          startTime: '08:00',
          endTime: '10:00',
          location: 'Phòng A101',
          source: 'exam',
          notes: '[Hình thức: Tự luận]',
          createdAt: '2026-11-16T00:00:00Z',
          updatedAt: '2026-11-16T00:00:00Z',
        );

        final normalOcc = ClassScheduleOccurrence(
          id: 'class_1',
          subjectId: 'sub_phys',
          subjectName: 'Vật lý',
          classDate: '2026-12-15',
          startTime: '13:00',
          endTime: '15:00',
          source: 'image_import',
          createdAt: '2026-11-16T00:00:00Z',
          updatedAt: '2026-11-16T00:00:00Z',
        );

        final events = service.getEventsForDate(
          date: date,
          fixedSchedules: const [],
          occurrences: [examOcc, normalOcc],
          tasks: const [],
        );

        expect(events.length, 2);
        final examEvent = events.firstWhere((e) => e.title == 'Toán cao cấp');
        final normalEvent = events.firstWhere((e) => e.title == 'Vật lý');

        expect(examEvent.type, CalendarEventType.examSchedule);
        expect(normalEvent.type, CalendarEventType.classSchedule);
        expect(examEvent.location, 'Phòng A101');
        expect(examEvent.notes, contains('[Hình thức: Tự luận]'));
      },
    );

    test(
      'PersonalCalendarService.getDateIndicatorsForMonth flags hasExam: true',
      () {
        const service = PersonalCalendarService();
        final examOcc = ClassScheduleOccurrence(
          id: 'exam_2',
          subjectId: 'sub_1',
          subjectName: 'Môn thi',
          classDate: '2026-12-20',
          startTime: '07:30',
          endTime: '09:30',
          source: 'exam',
          createdAt: '2026-11-16T00:00:00Z',
          updatedAt: '2026-11-16T00:00:00Z',
        );

        final indicators = service.getDateIndicatorsForMonth(
          year: 2026,
          month: 12,
          fixedSchedules: const [],
          occurrences: [examOcc],
          tasks: const [],
        );

        expect(indicators['2026-12-20']?.hasExam, isTrue);
        expect(indicators['2026-12-20']?.hasAny, isTrue);
        expect(indicators['2026-12-21']?.hasExam, isFalse);
      },
    );
  });

  group('PHASE 7B.1 – SUBJECT REPOSITORY BATCH INSERT', () {
    test('insertSubjectsBatch adds multiple subjects to repository', () async {
      final repo = SubjectRepository(useWebPreview: true);
      await repo.clearAllSubjects();

      final subjectsToAdd = [
        const Subject(
          id: 'sub_test_1',
          name: 'Cấu trúc dữ liệu',
          description: 'Học phần CNTT',
          color: Colors.blue,
        ),
        const Subject(
          id: 'sub_test_2',
          name: 'Hệ điều hành',
          description: 'Học phần CNTT',
          color: Colors.green,
        ),
      ];

      await repo.insertSubjectsBatch(subjectsToAdd);
      final all = await repo.getAllSubjects();

      expect(all.length, 2);
      expect(all.any((s) => s.name == 'Cấu trúc dữ liệu'), isTrue);
      expect(all.any((s) => s.name == 'Hệ điều hành'), isTrue);
    });
  });

  group('PHASE 7B.1 – TIMETABLE AI SERVICE HTTP HANDLING', () {
    test(
      'analyzeExamScheduleImage sends request with feature: exam_schedule and parses 200',
      () async {
        final mockClient = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['feature'], 'exam_schedule');
          expect(body['installation_id'], isNotEmpty);

          final responseJson = {
            'success': true,
            'exams': [
              {
                'subjectName': 'Nhập môn AI',
                'examDate': '2026-12-25',
                'startTime': '09:00',
                'endTime': '11:00',
                'location': 'B1-204',
                'format': 'Trắc nghiệm',
              },
            ],
            'remainingDaily': 1,
            'totalDailyLimit': 2,
          };
          return http.Response(
            jsonEncode(responseJson),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = SupabaseTimetableAiService(
          client: mockClient,
          deviceIdentityService: DeviceIdentityService.withStorage(
            useWebPreview: true,
          ),
        );

        final sampleBytes = Uint8List.fromList([
          0xFF,
          0xD8,
          0xFF,
          0xE0,
          0x00,
          0x10,
        ]);
        final result = await service.analyzeExamScheduleImage(
          imageBytes: sampleBytes,
          mimeType: 'image/jpeg',
        );

        expect(result.success, isTrue);
        expect(result.exams.length, 1);
        expect(result.exams.first.subjectName, 'Nhập môn AI');
        expect(result.exams.first.location, 'B1-204');
        expect(result.remainingDaily, 1);
      },
    );

    test(
      'analyzeSubjectListImage sends request with feature: subject_list and parses 200',
      () async {
        final mockClient = MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect(body['feature'], 'subject_list');

          final responseJson = {
            'success': true,
            'subjects': [
              {'name': 'Đại số tuyến tính'},
              {'name': 'Xác suất thống kê'},
            ],
            'remainingDaily': 1,
          };
          return http.Response(
            jsonEncode(responseJson),
            200,
            headers: {'content-type': 'application/json'},
          );
        });

        final service = SupabaseTimetableAiService(
          client: mockClient,
          deviceIdentityService: DeviceIdentityService.withStorage(
            useWebPreview: true,
          ),
        );

        final sampleBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0]);
        final result = await service.analyzeSubjectListImage(
          imageBytes: sampleBytes,
          mimeType: 'image/jpeg',
        );

        expect(result.success, isTrue);
        expect(result.subjects.length, 2);
        expect(result.subjects[0].name, 'Đại số tuyến tính');
        expect(result.subjects[1].name, 'Xác suất thống kê');
      },
    );

    test('analyzeExamScheduleImage returns RATE_LIMITED on HTTP 429', () async {
      final mockClient = MockClient((request) async {
        final responseJson = {
          'success': false,
          'errorCode': 'RATE_LIMITED',
          'error': 'Bạn đã dùng hết hạn mức 2 lượt hôm nay.',
          'remainingDaily': 0,
          'totalDailyLimit': 2,
        };
        return http.Response(
          jsonEncode(responseJson),
          429,
          headers: {'content-type': 'application/json'},
        );
      });

      final service = SupabaseTimetableAiService(
        client: mockClient,
        deviceIdentityService: DeviceIdentityService.withStorage(
          useWebPreview: true,
        ),
      );

      final sampleBytes = Uint8List.fromList([0xFF, 0xD8, 0xFF]);
      final result = await service.analyzeExamScheduleImage(
        imageBytes: sampleBytes,
        mimeType: 'image/jpeg',
      );

      expect(result.success, isFalse);
      expect(result.errorCode, 'RATE_LIMITED');
      expect(result.remainingDaily, 0);
    });
  });

  group('PHASE 7B.1 – WIDGET TESTS FOR EXAM IMPORT DIALOG', () {
    testWidgets(
      'ImageExamImportDialog displays header, quota chip, and loads preview from AI',
      (tester) async {
        final mockImage = TimetableImage(
          name: 'lich_thi_ky1.jpg',
          bytes: Uint8List.fromList([1, 2, 3, 4]),
        );

        final mockService = MockExamAiService(
          examResultToReturn: const AiExamResult(
            success: true,
            exams: [
              AiExamScheduleItem(
                subjectName: 'An toàn mạng',
                examDate: '2026-12-18',
                startTime: '07:30',
                endTime: '09:30',
                location: 'Phòng B202',
                format: 'Tự luận',
                isSelected: true,
              ),
            ],
            remainingDaily: 2,
            totalDailyLimit: 2,
          ),
        );

        List<ClassScheduleOccurrence>? savedOccurrences;
        List<Subject>? savedNewSubjects;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageExamImportDialog(
                subjects: const [],
                imagePicker: MockTestImagePicker(imageToReturn: mockImage),
                aiService: mockService,
                onImportOccurrences:
                    ({required occurrences, required newSubjects}) async {
                      savedOccurrences = occurrences;
                      savedNewSubjects = newSubjects;
                    },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Nhập lịch thi từ ảnh'), findsOneWidget);
        expect(find.text('AI: 2/2 lượt'), findsNothing);

        // Nhấn nút Chọn từ Thư viện
        final galleryBtn = find.byKey(
          const ValueKey('pick_gallery_exam_button'),
        );
        expect(galleryBtn, findsOneWidget);
        await tester.tap(galleryBtn);
        await tester.pumpAndSettle();

        // Kiểm tra kết quả AI xuất hiện
        expect(find.text('An toàn mạng'), findsOneWidget);
        expect(find.text('Phòng B202'), findsOneWidget);
        expect(find.text('2026-12-18'), findsOneWidget);

        // Nhấn nút Lưu lịch thi
        final saveBtn = find.byKey(const ValueKey('save_exam_import_button'));
        expect(saveBtn, findsOneWidget);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(savedOccurrences, isNotNull);
        expect(savedOccurrences!.length, 1);
        expect(savedOccurrences!.first.source, 'exam');
        expect(savedOccurrences!.first.classDate, '2026-12-18');
        expect(savedOccurrences!.first.notes, contains('Tự luận'));
        expect(savedNewSubjects, isNotNull);
        expect(savedNewSubjects!.length, 1);
        expect(savedNewSubjects!.first.name, 'An toàn mạng');
      },
    );
  });

  group('PHASE 7B.1 – WIDGET TESTS FOR SUBJECT IMPORT DIALOG', () {
    testWidgets(
      'ImageSubjectImportDialog flags duplicate and saves selected subjects',
      (tester) async {
        final mockImage = TimetableImage(
          name: 'danh_sach_mon.jpg',
          bytes: Uint8List.fromList([1, 2, 3]),
        );

        final existing = [
          const Subject(
            id: 'sub_exist',
            name: 'Đại số tuyến tính',
            description: '',
            color: Colors.blue,
          ),
        ];

        final mockService = MockExamAiService(
          subjectResultToReturn: const AiSubjectResult(
            success: true,
            subjects: [
              AiSubjectItem(name: 'Đại số tuyến tính'), // Trùng lặp!
              AiSubjectItem(name: 'Mạng máy tính'), // Môn mới!
            ],
            remainingDaily: 2,
          ),
        );

        List<Subject>? importedSubjects;

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: ImageSubjectImportDialog(
                existingSubjects: existing,
                imagePicker: MockTestImagePicker(imageToReturn: mockImage),
                aiService: mockService,
                onImportSubjects: (newSubjects) async {
                  importedSubjects = newSubjects;
                },
              ),
            ),
          ),
        );

        await tester.pump();
        await tester.pump(const Duration(milliseconds: 300));

        expect(find.text('Nhập môn học từ ảnh'), findsOneWidget);

        // Nhấn nút Chọn từ Thư viện
        final galleryBtn = find.byKey(
          const ValueKey('pick_gallery_subject_button'),
        );
        await tester.tap(galleryBtn);
        await tester.pumpAndSettle();

        // Kiểm tra nhãn 'Đã có' cho môn trùng
        expect(find.text('Đã có'), findsOneWidget);
        expect(find.text('Mạng máy tính'), findsOneWidget);

        // Lưu danh sách môn
        final saveBtn = find.byKey(
          const ValueKey('save_subject_import_button'),
        );
        expect(saveBtn, findsOneWidget);
        await tester.tap(saveBtn);
        await tester.pumpAndSettle();

        expect(importedSubjects, isNotNull);
        // Chỉ lưu 1 môn mới vì môn trùng đã bị bỏ chọn tự động
        expect(importedSubjects!.length, 1);
        expect(importedSubjects!.first.name, 'Mạng máy tính');
      },
    );
  });

  group('PHASE 7B.1 – SCREEN INTEGRATION TESTS', () {
    testWidgets('PlanScreen menu includes "Nhập lịch thi từ ảnh (Gemma AI)"', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PlanScreen(
              tasks: const [],
              subjects: const [],
              schedules: const [],
              occurrences: const [],
              onToggleComplete: (_) {},
              onTapTask: (_) {},
              onEditTask: (_) {},
              onDeleteTask: (_) {},
              onAddTask: () {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Mở menu thêm
      final addMenuBtn = find.byKey(const ValueKey('calendar_add_menu_button'));
      expect(addMenuBtn, findsOneWidget);
      await tester.tap(addMenuBtn);
      await tester.pumpAndSettle();

      expect(find.text('Nhập lịch thi từ ảnh (Gemma AI)'), findsOneWidget);
    });

    testWidgets('SubjectsScreen has "Nhập từ ảnh" button in header', (
      tester,
    ) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SubjectsScreen(
              subjects: const [],
              tasks: const [],
              onAddSubject: (_) {},
              onUpdateSubject: (_) {},
              onDeleteSubject: (_, {migrateToSubjectId}) {},
              onToggleCompleteTask: (_) {},
              onTapTask: (_) {},
              onEditTask: (_) {},
              onDeleteTask: (_) {},
              onAddTaskForSubject: (_) {},
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Kiểm tra nút nhập từ ảnh
      expect(
        find.byKey(const ValueKey('import_image_subjects_button')),
        findsOneWidget,
      );
      expect(
        find.byKey(const ValueKey('empty_import_subjects_from_image_button')),
        findsOneWidget,
      );
    });
  });
}
