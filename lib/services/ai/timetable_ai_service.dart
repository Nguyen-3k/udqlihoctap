import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

import '../../config/supabase_config.dart';
import '../../models/ai_exam_model.dart';
import '../../models/ai_study_plan_model.dart';
import '../../models/ai_subject_model.dart';
import '../../models/ai_timetable_model.dart';
import '../device_identity_service.dart';
import '../image_optimizer.dart';

/// Giao diện dịch vụ phân tích ảnh học tập bằng AI (Phase 6D, 7B.0, 7B.1)
abstract class TimetableAiService {
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  });

  Future<AiTimetableResult> analyzeTimetable({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) => analyzeTimetableImage(
    imageBytes: imageBytes,
    mimeType: mimeType,
    requestId: requestId,
  );

  /// Phân tích nhận diện lịch thi từ hình ảnh (Phase 7B.1)
  Future<AiExamResult> analyzeExamScheduleImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async => const AiExamResult(
    success: false,
    message: 'Chức năng nhận diện lịch thi chưa được hỗ trợ trên dịch vụ này.',
  );

  /// Phân tích nhận diện danh sách môn học từ hình ảnh (Phase 7B.1)
  Future<AiSubjectResult> analyzeSubjectListImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async => const AiSubjectResult(
    success: false,
    message: 'Chức năng nhận diện môn học chưa được hỗ trợ trên dịch vụ này.',
  );

  /// Đề xuất kế hoạch ôn thi dựa trên lịch thi và khung giờ trống (Phase 7C)
  Future<AiStudyPlanResult> generateStudyPlan({
    required List<ExamSubjectInput> subjects,
    required List<CandidateTimeSlot> availableSlots,
    String? userNotes,
    Uint8List? syllabusImageBytes,
    String? syllabusImageMimeType,
    String? requestId,
  }) async => const AiStudyPlanResult(
    success: false,
    message: 'Chức năng lập kế hoạch ôn thi chưa được hỗ trợ trên dịch vụ này.',
  );

  /// Đọc hạn mức quota AI trong ngày của thiết bị
  Future<Map<String, dynamic>> getQuotaInfo() async => {
    'success': true,
    'remaining_daily': 2,
    'total_daily_limit': 2,
  };
}

/// Dịch vụ kết nối tới Supabase Edge Function `analyze-timetable-image`
/// để gọi Google Gemini Vision (Phase 6D, 7B.0 & Phase 7B.1).
class SupabaseTimetableAiService implements TimetableAiService {
  final http.Client _client;
  final DeviceIdentityService _deviceIdentityService;

  SupabaseTimetableAiService({
    http.Client? client,
    DeviceIdentityService? deviceIdentityService,
  }) : _client = client ?? http.Client(),
       _deviceIdentityService =
           deviceIdentityService ?? DeviceIdentityService();

  @override
  Future<AiTimetableResult> analyzeTimetable({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) => analyzeTimetableImage(
    imageBytes: imageBytes,
    mimeType: mimeType,
    requestId: requestId,
  );

  @override
  Future<Map<String, dynamic>> getQuotaInfo() async {
    if (!SupabaseConfig.isConfigured) {
      return {'success': false, 'remaining_daily': 2, 'total_daily_limit': 2};
    }

    try {
      final installationId = await _deviceIdentityService.getInstallationId();
      final endpoint = Uri.parse(SupabaseConfig.analyzeTimetableFunctionUrl);
      final payload = jsonEncode({
        'action': 'get_quota',
        'installation_id': installationId,
      });

      final headers = <String, String>{'Content-Type': 'application/json'};
      if (SupabaseConfig.hasAnonKey) {
        final key = SupabaseConfig.anonKey.trim();
        headers['apikey'] = key;
        headers['Authorization'] = 'Bearer $key';
      }

      final response = await _client
          .post(endpoint, headers: headers, body: payload)
          .timeout(const Duration(seconds: 10));

      if (response.statusCode == 200) {
        final decoded = jsonDecode(utf8.decode(response.bodyBytes));
        if (decoded is Map<String, dynamic>) {
          return decoded;
        }
      }
    } catch (_) {
      // Graceful fallback
    }

    return {'success': true, 'remaining_daily': 2, 'total_daily_limit': 2};
  }

  /// Chuẩn bị payload và gửi request tới Supabase Edge Function
  Future<http.Response> _sendAiRequest({
    required Uint8List processedBytes,
    required String mimeType,
    required String feature,
    String? requestId,
  }) async {
    final installationId = await _deviceIdentityService.getInstallationId();
    final effectiveRequestId =
        requestId ?? DeviceIdentityService.generateUuidV4();

    final base64Image = base64Encode(processedBytes);

    var cleanMime = mimeType.toLowerCase().trim();
    if (cleanMime == 'jpg') cleanMime = 'image/jpeg';
    if (!cleanMime.startsWith('image/')) cleanMime = 'image/$cleanMime';

    final endpoint = Uri.parse(SupabaseConfig.analyzeTimetableFunctionUrl);

    final payload = jsonEncode({
      'image': base64Image,
      'mimeType': cleanMime,
      'installation_id': installationId,
      'request_id': effectiveRequestId,
      'feature': feature,
    });

    final headers = <String, String>{'Content-Type': 'application/json'};
    if (SupabaseConfig.hasAnonKey) {
      final key = SupabaseConfig.anonKey.trim();
      headers['apikey'] = key;
      headers['Authorization'] = 'Bearer $key';
    }

    return _client
        .post(endpoint, headers: headers, body: payload)
        .timeout(const Duration(seconds: 50));
  }

  /// Tiền xử lý và tối ưu hóa ảnh trước khi gửi
  Future<Uint8List> _prepareImageBytes(Uint8List imageBytes) async {
    if (imageBytes.isEmpty) {
      throw ImageValidationException(
        'Tệp ảnh rỗng, không có dữ liệu để phân tích.',
        errorCode: 'EMPTY_IMAGE',
      );
    }

    if (imageBytes.lengthInBytes > ImageOptimizer.maxFileSizeBytes) {
      throw ImageValidationException(
        'Dung lượng ảnh (${(imageBytes.lengthInBytes / (1024 * 1024)).toStringAsFixed(1)} MB) '
        'vượt quá giới hạn tối đa 8 MB. Vui lòng chọn ảnh có độ phân giải vừa phải.',
        errorCode: 'IMAGE_TOO_LARGE',
      );
    }

    try {
      return await ImageOptimizer.validateAndOptimizeImage(bytes: imageBytes);
    } on ImageValidationException {
      rethrow;
    } catch (_) {
      return imageBytes;
    }
  }

  @override
  Future<AiTimetableResult> analyzeTimetableImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    Uint8List processedBytes;
    try {
      processedBytes = await _prepareImageBytes(imageBytes);
    } on ImageValidationException catch (e) {
      return AiTimetableResult.error(e.message, errorCode: e.errorCode);
    }

    if (!SupabaseConfig.isConfigured) {
      return AiTimetableResult.error(
        'Chưa cấu hình Supabase Edge Function URL hợp lệ. '
        'Vui lòng kiểm tra lại cấu hình SUPABASE_URL trước khi sử dụng tính năng AI.',
        errorCode: 'CONFIG_ERROR',
      );
    }

    try {
      final response = await _sendAiRequest(
        processedBytes: processedBytes,
        mimeType: mimeType,
        feature: 'timetable_analysis',
        requestId: requestId,
      );

      final statusCode = response.statusCode;
      final bodyUtf8 = utf8.decode(response.bodyBytes);

      if (statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(bodyUtf8);
        return AiTimetableResult.fromJson(decoded);
      } else if (statusCode == 429) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ??
              'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).';
          final code = decoded['errorCode']?.toString() ?? 'RATE_LIMITED';
          final remaining = (decoded['remainingDaily'] as num?)?.toInt() ?? 0;
          final totalLimit = (decoded['totalDailyLimit'] as num?)?.toInt() ?? 2;
          final resetAt = decoded['resetAt']?.toString();
          final retryAfter = (decoded['retryAfterSeconds'] as num?)?.toInt();
          return AiTimetableResult.error(
            err,
            errorCode: code,
            remainingDaily: remaining,
            totalDailyLimit: totalLimit,
            resetAt: resetAt,
            retryAfterSeconds: retryAfter,
          );
        } catch (_) {
          return AiTimetableResult.error(
            'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded). '
            'Vui lòng đợi 1-2 phút trước khi thử lại.',
            errorCode: 'RATE_LIMITED',
            remainingDaily: 0,
          );
        }
      } else if (statusCode == 409) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ??
              'Yêu cầu phân tích AI trước đó đang được xử lý.';
          final code =
              decoded['errorCode']?.toString() ?? 'REQUEST_IN_PROGRESS';
          return AiTimetableResult.error(err, errorCode: code);
        } catch (_) {
          return AiTimetableResult.error(
            'Thiết bị đang có yêu cầu AI đang xử lý hoặc bị trùng lặp.',
            errorCode: 'REQUEST_IN_PROGRESS',
          );
        }
      } else if (statusCode == 413) {
        return AiTimetableResult.error(
          'Kích thước ảnh vượt quá giới hạn của máy chủ Edge Function (Tối đa 8 MB).',
          errorCode: 'IMAGE_TOO_LARGE',
        );
      } else if (statusCode == 401 || statusCode == 403) {
        return AiTimetableResult.error(
          'Khóa Anon Key hoặc quyền truy cập Edge Function không hợp lệ (HTTP $statusCode). '
          'Vui lòng kiểm tra lại cấu hình SUPABASE_ANON_KEY.',
          errorCode: 'AUTH_ERROR',
        );
      } else if (statusCode == 400) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ?? decoded['message']?.toString();
          final code = decoded['errorCode']?.toString() ?? 'BAD_REQUEST';
          return AiTimetableResult.error(
            err ?? 'Yêu cầu không hợp lệ.',
            errorCode: code,
          );
        } catch (_) {
          return AiTimetableResult.error(
            'Yêu cầu không hợp lệ với máy chủ AI (HTTP 400).',
            errorCode: 'BAD_REQUEST',
          );
        }
      } else if (statusCode == 503) {
        return AiTimetableResult.error(
          'Dịch vụ Google Gemini AI đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
          errorCode: 'GEMINI_UNAVAILABLE',
        );
      } else if (statusCode >= 500) {
        final serverErr = _extractServerError(
          bodyUtf8,
          'Dịch vụ Supabase Edge Function hoặc Gemini AI tạm thời gặp sự cố ($statusCode). '
          'Vui lòng thử lại sau.',
        );
        return AiTimetableResult.error(
          serverErr.message,
          errorCode: serverErr.errorCode,
        );
      }

      return AiTimetableResult.error(
        'Máy chủ phản hồi với mã lỗi không xác định: $statusCode.',
        errorCode: 'UNKNOWN_ERROR',
      );
    } on TimeoutException {
      return AiTimetableResult.error(
        'Quá trình phân tích ảnh bằng AI bị quá hạn (Timeout 50s). '
        'Vui lòng kiểm tra kết nối mạng và thử lại với ảnh nhỏ hơn.',
        errorCode: 'TIMEOUT',
      );
    } catch (e) {
      return AiTimetableResult.error(
        'Không thể kết nối đến máy chủ Supabase Edge Functions: $e. '
        'Vui lòng kiểm tra kết nối Internet của thiết bị.',
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  @override
  Future<AiExamResult> analyzeExamScheduleImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    Uint8List processedBytes;
    try {
      processedBytes = await _prepareImageBytes(imageBytes);
    } on ImageValidationException catch (e) {
      return AiExamResult.error(e.message, errorCode: e.errorCode);
    }

    if (!SupabaseConfig.isConfigured) {
      return AiExamResult.error(
        'Chưa cấu hình Supabase Edge Function URL hợp lệ. '
        'Vui lòng kiểm tra lại cấu hình SUPABASE_URL trước khi sử dụng tính năng AI.',
        errorCode: 'CONFIG_ERROR',
      );
    }

    try {
      final response = await _sendAiRequest(
        processedBytes: processedBytes,
        mimeType: mimeType,
        feature: 'exam_schedule',
        requestId: requestId,
      );

      final statusCode = response.statusCode;
      final bodyUtf8 = utf8.decode(response.bodyBytes);

      if (statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(bodyUtf8);
        return AiExamResult.fromJson(decoded);
      } else if (statusCode == 429) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ??
              'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).';
          final code = decoded['errorCode']?.toString() ?? 'RATE_LIMITED';
          final remaining = (decoded['remainingDaily'] as num?)?.toInt() ?? 0;
          final totalLimit = (decoded['totalDailyLimit'] as num?)?.toInt() ?? 2;
          final resetAt = decoded['resetAt']?.toString();
          final retryAfter = (decoded['retryAfterSeconds'] as num?)?.toInt();
          return AiExamResult.error(
            err,
            errorCode: code,
            remainingDaily: remaining,
            totalDailyLimit: totalLimit,
            resetAt: resetAt,
            retryAfterSeconds: retryAfter,
          );
        } catch (_) {
          return AiExamResult.error(
            'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).',
            errorCode: 'RATE_LIMITED',
            remainingDaily: 0,
          );
        }
      } else if (statusCode == 409) {
        return AiExamResult.error(
          'Thiết bị đang có yêu cầu AI đang xử lý hoặc bị trùng lặp.',
          errorCode: 'REQUEST_IN_PROGRESS',
        );
      } else if (statusCode == 413) {
        return AiExamResult.error(
          'Kích thước ảnh vượt quá giới hạn của máy chủ Edge Function (Tối đa 8 MB).',
          errorCode: 'IMAGE_TOO_LARGE',
        );
      } else if (statusCode == 401 || statusCode == 403) {
        return AiExamResult.error(
          'Khóa Anon Key hoặc quyền truy cập Edge Function không hợp lệ (HTTP $statusCode).',
          errorCode: 'AUTH_ERROR',
        );
      } else if (statusCode == 400) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ?? decoded['message']?.toString();
          return AiExamResult.error(
            err ?? 'Yêu cầu không hợp lệ.',
            errorCode: 'BAD_REQUEST',
          );
        } catch (_) {
          return AiExamResult.error(
            'Yêu cầu không hợp lệ với máy chủ AI (HTTP 400).',
            errorCode: 'BAD_REQUEST',
          );
        }
      } else if (statusCode == 503) {
        return AiExamResult.error(
          'Dịch vụ Google Gemini AI đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
          errorCode: 'GEMINI_UNAVAILABLE',
        );
      } else if (statusCode >= 500) {
        final serverErr = _extractServerError(
          bodyUtf8,
          'Dịch vụ Supabase Edge Function hoặc Gemini AI tạm thời gặp sự cố ($statusCode).',
        );
        return AiExamResult.error(
          serverErr.message,
          errorCode: serverErr.errorCode,
        );
      }

      return AiExamResult.error(
        'Máy chủ phản hồi với mã lỗi không xác định: $statusCode.',
        errorCode: 'UNKNOWN_ERROR',
      );
    } on TimeoutException {
      return AiExamResult.error(
        'Quá trình phân tích ảnh lịch thi bị quá hạn (Timeout 50s). Vui lòng thử lại.',
        errorCode: 'TIMEOUT',
      );
    } catch (e) {
      return AiExamResult.error(
        'Không thể kết nối đến máy chủ: $e.',
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  @override
  Future<AiSubjectResult> analyzeSubjectListImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    Uint8List processedBytes;
    try {
      processedBytes = await _prepareImageBytes(imageBytes);
    } on ImageValidationException catch (e) {
      return AiSubjectResult.error(e.message, errorCode: e.errorCode);
    }

    if (!SupabaseConfig.isConfigured) {
      return AiSubjectResult.error(
        'Chưa cấu hình Supabase Edge Function URL hợp lệ. '
        'Vui lòng kiểm tra lại cấu hình SUPABASE_URL trước khi sử dụng tính năng AI.',
        errorCode: 'CONFIG_ERROR',
      );
    }

    try {
      final response = await _sendAiRequest(
        processedBytes: processedBytes,
        mimeType: mimeType,
        feature: 'subject_list',
        requestId: requestId,
      );

      final statusCode = response.statusCode;
      final bodyUtf8 = utf8.decode(response.bodyBytes);

      if (statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(bodyUtf8);
        return AiSubjectResult.fromJson(decoded);
      } else if (statusCode == 429) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ??
              'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).';
          final code = decoded['errorCode']?.toString() ?? 'RATE_LIMITED';
          final remaining = (decoded['remainingDaily'] as num?)?.toInt() ?? 0;
          final totalLimit = (decoded['totalDailyLimit'] as num?)?.toInt() ?? 2;
          final resetAt = decoded['resetAt']?.toString();
          final retryAfter = (decoded['retryAfterSeconds'] as num?)?.toInt();
          return AiSubjectResult.error(
            err,
            errorCode: code,
            remainingDaily: remaining,
            totalDailyLimit: totalLimit,
            resetAt: resetAt,
            retryAfterSeconds: retryAfter,
          );
        } catch (_) {
          return AiSubjectResult.error(
            'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).',
            errorCode: 'RATE_LIMITED',
            remainingDaily: 0,
          );
        }
      } else if (statusCode == 409) {
        return AiSubjectResult.error(
          'Thiết bị đang có yêu cầu AI đang xử lý hoặc bị trùng lặp.',
          errorCode: 'REQUEST_IN_PROGRESS',
        );
      } else if (statusCode == 413) {
        return AiSubjectResult.error(
          'Kích thước ảnh vượt quá giới hạn của máy chủ Edge Function (Tối đa 8 MB).',
          errorCode: 'IMAGE_TOO_LARGE',
        );
      } else if (statusCode == 401 || statusCode == 403) {
        return AiSubjectResult.error(
          'Khóa Anon Key hoặc quyền truy cập Edge Function không hợp lệ (HTTP $statusCode).',
          errorCode: 'AUTH_ERROR',
        );
      } else if (statusCode == 400) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ?? decoded['message']?.toString();
          return AiSubjectResult.error(
            err ?? 'Yêu cầu không hợp lệ.',
            errorCode: 'BAD_REQUEST',
          );
        } catch (_) {
          return AiSubjectResult.error(
            'Yêu cầu không hợp lệ với máy chủ AI (HTTP 400).',
            errorCode: 'BAD_REQUEST',
          );
        }
      } else if (statusCode == 503) {
        return AiSubjectResult.error(
          'Dịch vụ Google Gemini AI đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
          errorCode: 'GEMINI_UNAVAILABLE',
        );
      } else if (statusCode >= 500) {
        final serverErr = _extractServerError(
          bodyUtf8,
          'Dịch vụ Supabase Edge Function hoặc Gemini AI tạm thời gặp sự cố ($statusCode).',
        );
        return AiSubjectResult.error(
          serverErr.message,
          errorCode: serverErr.errorCode,
        );
      }

      return AiSubjectResult.error(
        'Máy chủ phản hồi với mã lỗi không xác định: $statusCode.',
        errorCode: 'UNKNOWN_ERROR',
      );
    } on TimeoutException {
      return AiSubjectResult.error(
        'Quá trình phân tích ảnh danh sách môn học bị quá hạn (Timeout 50s). Vui lòng thử lại.',
        errorCode: 'TIMEOUT',
      );
    } catch (e) {
      return AiSubjectResult.error(
        'Không thể kết nối đến máy chủ: $e.',
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  @override
  Future<AiStudyPlanResult> generateStudyPlan({
    required List<ExamSubjectInput> subjects,
    required List<CandidateTimeSlot> availableSlots,
    String? userNotes,
    Uint8List? syllabusImageBytes,
    String? syllabusImageMimeType,
    String? requestId,
  }) async {
    if (!SupabaseConfig.isConfigured) {
      return AiStudyPlanResult.error(
        'Chưa cấu hình Supabase Edge Function URL hợp lệ.',
        errorCode: 'CONFIG_ERROR',
      );
    }

    try {
      final installationId = await _deviceIdentityService.getInstallationId();
      final effectiveRequestId =
          requestId ?? DeviceIdentityService.generateUuidV4();
      final endpoint = Uri.parse(SupabaseConfig.analyzeTimetableFunctionUrl);

      final payloadMap = <String, dynamic>{
        'feature': 'study_plan',
        'installation_id': installationId,
        'request_id': effectiveRequestId,
        'subjects': subjects.map((s) => s.toMap()).toList(),
        'available_slots': availableSlots.map((s) => s.toMap()).toList(),
      };

      if (userNotes != null && userNotes.trim().isNotEmpty) {
        payloadMap['notes'] = userNotes.trim();
      }

      if (syllabusImageBytes != null && syllabusImageBytes.isNotEmpty) {
        try {
          final prepared = await _prepareImageBytes(syllabusImageBytes);
          payloadMap['image'] = base64Encode(prepared);
          var cleanMime = (syllabusImageMimeType ?? 'image/jpeg')
              .toLowerCase()
              .trim();
          if (cleanMime == 'jpg') cleanMime = 'image/jpeg';
          if (!cleanMime.startsWith('image/')) cleanMime = 'image/$cleanMime';
          payloadMap['mimeType'] = cleanMime;
        } on ImageValidationException catch (e) {
          return AiStudyPlanResult.error(e.message, errorCode: e.errorCode);
        }
      }

      final headers = <String, String>{'Content-Type': 'application/json'};
      if (SupabaseConfig.hasAnonKey) {
        final key = SupabaseConfig.anonKey.trim();
        headers['apikey'] = key;
        headers['Authorization'] = 'Bearer $key';
      }

      final response = await _client
          .post(endpoint, headers: headers, body: jsonEncode(payloadMap))
          .timeout(const Duration(seconds: 50));

      final statusCode = response.statusCode;
      final bodyUtf8 = utf8.decode(response.bodyBytes);

      if (statusCode == 200) {
        final Map<String, dynamic> decoded = jsonDecode(bodyUtf8);
        return AiStudyPlanResult.fromJson(decoded);
      } else if (statusCode == 429) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ??
              'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).';
          final code = decoded['errorCode']?.toString() ?? 'RATE_LIMITED';
          final remaining = (decoded['remainingDaily'] as num?)?.toInt() ?? 0;
          final totalLimit = (decoded['totalDailyLimit'] as num?)?.toInt() ?? 2;
          final resetAt = decoded['resetAt']?.toString();
          final retryAfter = (decoded['retryAfterSeconds'] as num?)?.toInt();
          return AiStudyPlanResult.error(
            err,
            errorCode: code,
            remainingDaily: remaining,
            totalDailyLimit: totalLimit,
            resetAt: resetAt,
            retryAfterSeconds: retryAfter,
          );
        } catch (_) {
          return AiStudyPlanResult.error(
            'Hạn mức gọi Gemini AI miễn phí tạm thời bị giới hạn (Quota / Rate Limit Exceeded).',
            errorCode: 'RATE_LIMITED',
            remainingDaily: 0,
          );
        }
      } else if (statusCode == 409) {
        return AiStudyPlanResult.error(
          'Thiết bị đang có yêu cầu AI đang xử lý hoặc bị trùng lặp.',
          errorCode: 'REQUEST_IN_PROGRESS',
        );
      } else if (statusCode == 413) {
        return AiStudyPlanResult.error(
          'Dung lượng tệp đính kèm vượt quá giới hạn cho phép (Tối đa 8 MB).',
          errorCode: 'IMAGE_TOO_LARGE',
        );
      } else if (statusCode == 401 || statusCode == 403) {
        return AiStudyPlanResult.error(
          'Khóa Anon Key hoặc quyền truy cập Edge Function không hợp lệ (HTTP $statusCode).',
          errorCode: 'AUTH_ERROR',
        );
      } else if (statusCode == 400) {
        try {
          final decoded = jsonDecode(bodyUtf8);
          final err =
              decoded['error']?.toString() ?? decoded['message']?.toString();
          return AiStudyPlanResult.error(
            err ?? 'Dữ liệu yêu cầu lập kế hoạch không hợp lệ.',
            errorCode: 'BAD_REQUEST',
          );
        } catch (_) {
          return AiStudyPlanResult.error(
            'Yêu cầu không hợp lệ với máy chủ AI (HTTP 400).',
            errorCode: 'BAD_REQUEST',
          );
        }
      } else if (statusCode == 503) {
        return AiStudyPlanResult.error(
          'Dịch vụ Google Gemini AI đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
          errorCode: 'GEMINI_UNAVAILABLE',
        );
      } else if (statusCode >= 500) {
        return AiStudyPlanResult.error(
          'Dịch vụ Supabase Edge Function hoặc Gemini AI tạm thời gặp sự cố ($statusCode).',
          errorCode: 'SERVER_ERROR',
        );
      }

      return AiStudyPlanResult.error(
        'Máy chủ phản hồi với mã lỗi không xác định: $statusCode.',
        errorCode: 'UNKNOWN_ERROR',
      );
    } on TimeoutException {
      return AiStudyPlanResult.error(
        'Quá trình AI lập kế hoạch ôn thi bị quá hạn (Timeout 50s). Vui lòng thử lại.',
        errorCode: 'TIMEOUT',
      );
    } catch (e) {
      return AiStudyPlanResult.error(
        'Không thể kết nối đến máy chủ: $e.',
        errorCode: 'NETWORK_ERROR',
      );
    }
  }

  ({String message, String errorCode}) _extractServerError(
    String bodyUtf8,
    String fallbackMessage,
  ) {
    try {
      final decoded = jsonDecode(bodyUtf8);
      if (decoded is Map<String, dynamic>) {
        final err =
            decoded['error']?.toString() ?? decoded['message']?.toString();
        final code = decoded['errorCode']?.toString() ?? 'SERVER_ERROR';
        if (err != null && err.trim().isNotEmpty) {
          return (message: err.trim(), errorCode: code);
        }
      }
    } catch (_) {}
    return (message: fallbackMessage, errorCode: 'SERVER_ERROR');
  }
}
