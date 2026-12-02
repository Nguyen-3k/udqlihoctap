import 'dart:convert';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:exampilot/models/ai_assistant_models.dart';
import 'package:exampilot/models/study_availability_config.dart';
import 'package:exampilot/models/study_streak.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/models/task_priority.dart';
import 'package:exampilot/models/task_status.dart';
import 'package:exampilot/models/timetable_import_model.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/services/ai/exam_pilot_ai_assistant_service.dart';
import 'package:exampilot/services/ai/ollama_chat_provider.dart';
import 'package:exampilot/services/ai/ollama_config.dart';
import 'package:exampilot/services/ai/timetable_ai_service.dart';
import 'package:exampilot/services/device_identity_service.dart';
import 'package:exampilot/services/image_timetable_importer.dart';
import 'package:exampilot/services/timetable_import_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Uint8List _buildMinimalXlsxWithoutSharedStringsOrStyles() {
  final archive = Archive();

  void addXml(String name, String content) {
    final bytes = utf8.encode(content);
    archive.addFile(ArchiveFile(name, bytes.length, bytes));
  }

  addXml(
    '[Content_Types].xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">'
    '<Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>'
    '<Default Extension="xml" ContentType="application/xml"/>'
    '<Override PartName="/xl/workbook.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.sheet.main+xml"/>'
    '<Override PartName="/xl/worksheets/sheet1.xml" ContentType="application/vnd.openxmlformats-officedocument.spreadsheetml.worksheet+xml"/>'
    '</Types>',
  );
  addXml(
    '_rels/.rels',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/officeDocument" Target="xl/workbook.xml"/>'
    '</Relationships>',
  );
  addXml(
    'xl/workbook.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<workbook xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main" '
    'xmlns:r="http://schemas.openxmlformats.org/officeDocument/2006/relationships">'
    '<sheets><sheet name="TKB" sheetId="1" r:id="rId1"/></sheets>'
    '</workbook>',
  );
  addXml(
    'xl/_rels/workbook.xml.rels',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships">'
    '<Relationship Id="rId1" Type="http://schemas.openxmlformats.org/officeDocument/2006/relationships/worksheet" Target="/xl/worksheets/sheet1.xml"/>'
    '</Relationships>',
  );
  addXml(
    'xl/worksheets/sheet1.xml',
    '<?xml version="1.0" encoding="UTF-8"?>'
    '<worksheet xmlns="http://schemas.openxmlformats.org/spreadsheetml/2006/main">'
    '<sheetData>'
    '<row r="1">'
    '<c r="A1" t="inlineStr"><is><t>Môn học</t></is></c>'
    '<c r="B1" t="inlineStr"><is><t>Thứ</t></is></c>'
    '<c r="C1" t="inlineStr"><is><t>Giờ bắt đầu</t></is></c>'
    '<c r="D1" t="inlineStr"><is><t>Giờ kết thúc</t></is></c>'
    '<c r="E1" t="inlineStr"><is><t>Phòng học</t></is></c>'
    '</row>'
    '<row r="2">'
    '<c r="A2" t="inlineStr"><is><t>Cơ sở dữ liệu</t></is></c>'
    '<c r="B2" t="inlineStr"><is><t>Thứ Hai</t></is></c>'
    '<c r="C2" t="inlineStr"><is><t>07:30</t></is></c>'
    '<c r="D2" t="inlineStr"><is><t>09:30</t></is></c>'
    '<c r="E2" t="inlineStr"><is><t>A1-204</t></is></c>'
    '</row>'
    '</sheetData>'
    '</worksheet>',
  );

  return Uint8List.fromList(ZipEncoder().encode(archive)!);
}

void main() {
  group('Priority 1: Excel/CSV Import null-check fix', () {
    test('Minimal .xlsx without sharedStrings/styles parses via OOXML fallback', () {
      final bytes = _buildMinimalXlsxWithoutSharedStringsOrStyles();
      final result = TimetableImportService.parseFileBytes(
        bytes: bytes,
        fileName: 'tkb_truong.xlsx',
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(result.fatalError, isNull);
      expect(result.items.length, 1);
      final item = result.items.first;
      expect(item.hasError, isFalse);
      expect(item.rawSubjectName, 'Cơ sở dữ liệu');
      expect(item.dayOfWeek, 1);
      expect(item.startTime, '07:30');
      expect(item.endTime, '09:30');
      expect(item.location, 'A1-204');
    });

    test('CSV with UTF-8 BOM and semicolon delimiter parses cleanly', () {
      const csvText =
          '\uFEFFMôn học;Thứ;Giờ bắt đầu;Giờ kết thúc\n'
          'Toán cao cấp;Thứ Ba;08:00;10:00\n'
          ';Thứ Tư;08:00;10:00\n';
      final result = TimetableImportService.parseFileBytes(
        bytes: Uint8List.fromList(utf8.encode(csvText)),
        fileName: 'schedule.csv',
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(result.fatalError, isNull);
      expect(result.items.length, 2);
      expect(result.items[0].hasError, isFalse);
      expect(result.items[1].status, ImportItemStatus.errorMissingField);
    });

    test('Empty bytes returns fatalError without throwing', () {
      final result = TimetableImportService.parseFileBytes(
        bytes: Uint8List(0),
        fileName: 'empty.xlsx',
        existingSubjects: const [],
        existingSchedules: const [],
      );
      expect(result.fatalError, isNotNull);
      expect(result.items, isEmpty);
    });
  });

  group('Priority 2: SmartSchedulingEngine & AI Assistant 0-session fix', () {
    final subjectDb = Subject(
      id: 'sub_csdl',
      name: 'Cơ sở dữ liệu',
      description: '',
      color: Colors.blue,
      icon: Icons.storage,
    );

    test(
      'Plans >0 sessions for "Lập kế hoạch ôn Cơ sở dữ liệu trong 3 ngày, mỗi ngày 2 tiếng" even when existing task has legacy schedule',
      () async {
        final service = ExamPilotAiAssistantService(
          ollamaProvider: OllamaChatProvider(
            httpClient: MockClient((_) async => http.Response('{}', 200)),
          ),
        );

        final legacyTask = StudyTask(
          id: 'task_legacy',
          title: 'Lịch cũ Cơ sở dữ liệu',
          subjectId: subjectDb.id,
          subject: subjectDb.name,
          scheduledDate: '2026-12-01',
          startTime: '08:00',
          endTime: '09:00',
          estimatedMinutes: 60,
          priority: TaskPriority.medium,
          status: TaskStatus.todo,
        );

        final snapshot = AiAssistantDataSnapshot(
          subjects: [subjectDb],
          tasks: [legacyTask],
          schedules: const [],
          occurrences: const [],
          studySessions: const [],
          confirmedSessions: const [],
          activities: const [],
          userProfile: const UserProfile(weeklyTargetHours: 10),
          studyStreak: const StudyStreak(
            currentStreak: 1,
            longestStreak: 1,
            activeDates: {},
          ),
          personalTimeBlocks: const [],
          studyAvailability: const StudyAvailabilityConfig(),
        );

        final reply = await service.sendMessage(
          userText: 'Lập kế hoạch ôn Cơ sở dữ liệu trong 3 ngày, mỗi ngày 2 tiếng',
          history: const [],
          data: snapshot,
          now: DateTime(2026, 12, 2, 8, 0),
        );

        expect(reply.intent, AiAssistantIntent.createStudyPlan);
        expect(reply.proposal, isNotNull);
        expect(reply.proposal!.proposedSessions, isNotEmpty);
        expect(reply.proposal!.totalAllocatedMinutes, 360);
      },
    );

    test('Respects "Chỉ rảnh vào buổi tối" and schedules only in evening', () async {
      final service = ExamPilotAiAssistantService(
        ollamaProvider: OllamaChatProvider(
          httpClient: MockClient((_) async => http.Response('{}', 200)),
        ),
      );
      final snapshot = AiAssistantDataSnapshot(
        subjects: [subjectDb],
        tasks: const [],
        schedules: const [],
        occurrences: const [],
        studySessions: const [],
        confirmedSessions: const [],
        activities: const [],
        userProfile: const UserProfile(weeklyTargetHours: 10),
        studyStreak: const StudyStreak(
          currentStreak: 1,
          longestStreak: 1,
          activeDates: {},
        ),
        personalTimeBlocks: const [],
        studyAvailability: const StudyAvailabilityConfig(),
      );

      final reply = await service.sendMessage(
        userText: 'Tôi chỉ rảnh vào buổi tối, lập kế hoạch ôn Cơ sở dữ liệu 3 buổi',
        history: const [],
        data: snapshot,
        now: DateTime(2026, 12, 2, 8, 0),
      );

      expect(reply.proposal, isNotNull);
      expect(reply.proposal!.proposedSessions.length, 3);
      for (final s in reply.proposal!.proposedSessions) {
        final hour = int.parse(s.startTime.split(':')[0]);
        expect(hour, greaterThanOrEqualTo(18));
      }
    });
  });

  group('Priority 3: Gemini HTTP 500/502 error parsing', () {
    test('analyzeExamScheduleImage & analyzeTimetableImage extract server errorCode and message on 502', () async {
      final mockClient = MockClient((request) async {
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'success': false,
              'errorCode': 'GEMINI_HTTP_500',
              'error': 'Dịch vụ Gemini AI tạm thời gặp sự cố (HTTP 500).',
            }),
          ),
          502,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });

      final service = SupabaseTimetableAiService(
        client: mockClient,
        deviceIdentityService: DeviceIdentityService.withStorage(
          useWebPreview: true,
        ),
      );
      final fakePng = Uint8List.fromList([
        0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x00, 0x00, 0x00, 0x0D, 0x49, 0x48, 0x44, 0x52,
      ]);

      final ttRes = await service.analyzeTimetableImage(
        imageBytes: fakePng,
        mimeType: 'image/png',
      );
      expect(ttRes.success, isFalse);
      expect(ttRes.errorCode, 'GEMINI_HTTP_500');
      expect(ttRes.message, contains('HTTP 500'));

      final examRes = await service.analyzeExamScheduleImage(
        imageBytes: fakePng,
        mimeType: 'image/png',
      );
      expect(examRes.success, isFalse);
      expect(examRes.errorCode, 'GEMINI_HTTP_500');
      expect(examRes.message, contains('HTTP 500'));
    });
  });

  group('Priority 4: ML Kit On-Device OCR parser improvements', () {
    test('Merges split horizontal OCR blocks by centerY and parses schedule', () {
      final parser = PatternBasedTimetableTextParser();
      final blocks = [
        const OcrTextBlock(
          text: 'Thứ2',
          left: 10,
          top: 100,
          right: 70,
          bottom: 124,
        ),
        const OcrTextBlock(
          text: 'Cơ sở dữ liệu',
          left: 90,
          top: 102,
          right: 260,
          bottom: 124,
        ),
        const OcrTextBlock(
          text: '07:30 - 09:30',
          left: 280,
          top: 101,
          right: 400,
          bottom: 123,
        ),
        const OcrTextBlock(
          text: 'Phòng A1-204',
          left: 420,
          top: 100,
          right: 520,
          bottom: 124,
        ),
      ];

      final items = parser.parseTextToSchedules(
        rawText: blocks.map((b) => b.text).join('\n'),
        textBlocks: blocks.map((b) => b.text).toList(),
        structuredBlocks: blocks,
        existingSubjects: const [],
        existingSchedules: const [],
      );

      expect(items, isNotEmpty);
      expect(items.first.dayOfWeek, 1);
      expect(items.first.startTime, '07:30');
      expect(items.first.endTime, '09:30');
      expect(items.first.matchedSubjectName, 'Cơ sở dữ liệu');
    });

    test('Returns empty list cleanly when OCR rawText is empty', () {
      final parser = PatternBasedTimetableTextParser();
      final items = parser.parseTextToSchedules(
        rawText: '   ',
        textBlocks: const [],
        structuredBlocks: const [],
        existingSubjects: const [],
        existingSchedules: const [],
      );
      expect(items, isEmpty);
    });
  });

  group('Priority 5: Ollama Qwen3:1.7B configuration continuity', () {
    test('OllamaConfig keeps LAN URL and qwen3:1.7b model', () {
      expect(OllamaConfig.defaultBaseUrl, 'http://192.168.1.11:11434');
      expect(OllamaConfig.model, 'qwen3:1.7b');
    });
  });
}
