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
    'unlimited': true,
    'remaining_daily': 999,
    'total_daily_limit': 999,
  };
}

/// Dịch vụ kết nối tới Supabase Edge Function `analyze-timetable-image`
/// để gọi Gemma 4 31B (`google/gemma-4-31b-it:free`) qua OpenRouter.
class SupabaseTimetableAiService implements TimetableAiService {
  final http.Client _client;
  final DeviceIdentityService _deviceIdentityService;
  final Set<String> _inFlightFeatures = {};
  DateTime? _rateLimitCooldownUntil;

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
      return {
        'success': false,
        'unlimited': true,
        'remaining_daily': 999,
        'total_daily_limit': 999,
      };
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

    return {
      'success': true,
      'unlimited': true,
      'remaining_daily': 999,
      'total_daily_limit': 999,
    };
  }

  /// Chuẩn bị payload và gửi request tới Supabase Edge Function
  /// (có cooldown sau HTTP 429).
  Future<http.Response> _sendAiRequest({
    required Uint8List processedBytes,
    required String mimeType,
    required String feature,
    String? requestId,
  }) async {
    final cooldownUntil = _rateLimitCooldownUntil;
    if (cooldownUntil != null && DateTime.now().isBefore(cooldownUntil)) {
      final remainingSec =
          cooldownUntil.difference(DateTime.now()).inSeconds + 1;
      throw _ClientGuardException(
        errorCode: 'RATE_LIMITED',
        message:
            'OpenRouter đang tạm thời giới hạn tốc độ. Vui lòng đợi ${remainingSec}s trước khi thử lại.',
        retryAfterSeconds: remainingSec,
      );
    }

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

    return await _client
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
    const feature = 'timetable_analysis';
    if (_inFlightFeatures.contains(feature)) {
      return AiTimetableResult.error(
        'Yêu cầu phân tích AI trước đó đang được xử lý. Vui lòng đợi.',
        errorCode: 'REQUEST_IN_PROGRESS',
      );
    }
    _inFlightFeatures.add(feature);
    try {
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
          feature: feature,
          requestId: requestId,
        );

        final statusCode = response.statusCode;
        final bodyUtf8 = utf8.decode(response.bodyBytes);

        if (statusCode == 200) {
          final decoded = jsonDecode(bodyUtf8);
          if (decoded is! Map<String, dynamic>) {
            return AiTimetableResult.error(
              'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
              errorCode: 'JSON_PARSE_ERROR',
            );
          }
          return AiTimetableResult.fromJson(decoded);
        }

        final err = _parseHttpError(statusCode, bodyUtf8);
        return AiTimetableResult.error(
          err.message,
          errorCode: err.errorCode,
          remainingDaily: err.remainingDaily,
          totalDailyLimit: err.totalDailyLimit,
          resetAt: err.resetAt,
          retryAfterSeconds: err.retryAfterSeconds,
        );
      } on _ClientGuardException catch (e) {
        return AiTimetableResult.error(
          e.message,
          errorCode: e.errorCode,
          retryAfterSeconds: e.retryAfterSeconds,
        );
      } on FormatException {
        return AiTimetableResult.error(
          'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
          errorCode: 'JSON_PARSE_ERROR',
        );
      } on TimeoutException {
        return AiTimetableResult.error(
          'Quá trình phân tích ảnh bằng Gemma AI bị quá hạn (Timeout 50s). '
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
    } finally {
      _inFlightFeatures.remove(feature);
    }
  }

  @override
  Future<AiExamResult> analyzeExamScheduleImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    const feature = 'exam_schedule';
    if (_inFlightFeatures.contains(feature)) {
      return AiExamResult.error(
        'Yêu cầu phân tích AI trước đó đang được xử lý. Vui lòng đợi.',
        errorCode: 'REQUEST_IN_PROGRESS',
      );
    }
    _inFlightFeatures.add(feature);
    try {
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
          feature: feature,
          requestId: requestId,
        );

        final statusCode = response.statusCode;
        final bodyUtf8 = utf8.decode(response.bodyBytes);

        if (statusCode == 200) {
          final decoded = jsonDecode(bodyUtf8);
          if (decoded is! Map<String, dynamic>) {
            return AiExamResult.error(
              'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
              errorCode: 'JSON_PARSE_ERROR',
            );
          }
          return AiExamResult.fromJson(decoded);
        }

        final err = _parseHttpError(statusCode, bodyUtf8);
        return AiExamResult.error(
          err.message,
          errorCode: err.errorCode,
          remainingDaily: err.remainingDaily,
          totalDailyLimit: err.totalDailyLimit,
          resetAt: err.resetAt,
          retryAfterSeconds: err.retryAfterSeconds,
        );
      } on _ClientGuardException catch (e) {
        return AiExamResult.error(
          e.message,
          errorCode: e.errorCode,
          retryAfterSeconds: e.retryAfterSeconds,
        );
      } on FormatException {
        return AiExamResult.error(
          'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
          errorCode: 'JSON_PARSE_ERROR',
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
    } finally {
      _inFlightFeatures.remove(feature);
    }
  }

  @override
  Future<AiSubjectResult> analyzeSubjectListImage({
    required Uint8List imageBytes,
    required String mimeType,
    String? requestId,
  }) async {
    const feature = 'subject_list';
    if (_inFlightFeatures.contains(feature)) {
      return AiSubjectResult.error(
        'Yêu cầu phân tích AI trước đó đang được xử lý. Vui lòng đợi.',
        errorCode: 'REQUEST_IN_PROGRESS',
      );
    }
    _inFlightFeatures.add(feature);
    try {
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
          feature: feature,
          requestId: requestId,
        );

        final statusCode = response.statusCode;
        final bodyUtf8 = utf8.decode(response.bodyBytes);

        if (statusCode == 200) {
          final decoded = jsonDecode(bodyUtf8);
          if (decoded is! Map<String, dynamic>) {
            return AiSubjectResult.error(
              'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
              errorCode: 'JSON_PARSE_ERROR',
            );
          }
          return AiSubjectResult.fromJson(decoded);
        }

        final err = _parseHttpError(statusCode, bodyUtf8);
        return AiSubjectResult.error(
          err.message,
          errorCode: err.errorCode,
          remainingDaily: err.remainingDaily,
          totalDailyLimit: err.totalDailyLimit,
          resetAt: err.resetAt,
          retryAfterSeconds: err.retryAfterSeconds,
        );
      } on _ClientGuardException catch (e) {
        return AiSubjectResult.error(
          e.message,
          errorCode: e.errorCode,
          retryAfterSeconds: e.retryAfterSeconds,
        );
      } on FormatException {
        return AiSubjectResult.error(
          'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
          errorCode: 'JSON_PARSE_ERROR',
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
    } finally {
      _inFlightFeatures.remove(feature);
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
        final decoded = jsonDecode(bodyUtf8);
        if (decoded is! Map<String, dynamic>) {
          return AiStudyPlanResult.error(
            'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
            errorCode: 'JSON_PARSE_ERROR',
          );
        }
        return AiStudyPlanResult.fromJson(decoded);
      }

      final err = _parseHttpError(statusCode, bodyUtf8);
      return AiStudyPlanResult.error(
        err.message,
        errorCode: err.errorCode,
        remainingDaily: err.remainingDaily,
        totalDailyLimit: err.totalDailyLimit,
        resetAt: err.resetAt,
        retryAfterSeconds: err.retryAfterSeconds,
      );
    } on FormatException {
      return AiStudyPlanResult.error(
        'Dữ liệu trả về từ Gemma AI không đúng định dạng JSON.',
        errorCode: 'JSON_PARSE_ERROR',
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

  _ParsedHttpError _parseHttpError(int statusCode, String bodyUtf8) {
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(bodyUtf8);
      if (raw is Map<String, dynamic>) decoded = raw;
    } catch (_) {}

    final bodyMsg =
        decoded?['error']?.toString() ?? decoded?['message']?.toString();
    final bodyCode = decoded?['errorCode']?.toString();
    final remaining = (decoded?['remainingDaily'] as num?)?.toInt();
    final totalLimit = (decoded?['totalDailyLimit'] as num?)?.toInt();
    final resetAt = decoded?['resetAt']?.toString();
    final retryAfter = (decoded?['retryAfterSeconds'] as num?)?.toInt();

    if (statusCode == 429) {
      final cooldownSec = (retryAfter ?? 15).clamp(5, 120);
      _rateLimitCooldownUntil = DateTime.now().add(
        Duration(seconds: cooldownSec),
      );
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Hạn mức gọi Gemma AI miễn phí (OpenRouter) tạm thời bị giới hạn. Vui lòng đợi ít phút trước khi thử lại.',
        errorCode: bodyCode ?? 'RATE_LIMITED',
        remainingDaily: remaining ?? 0,
        totalDailyLimit: totalLimit ?? 999,
        resetAt: resetAt,
        retryAfterSeconds: retryAfter,
      );
    }
    if (statusCode == 402) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Tài khoản OpenRouter chưa đủ điều kiện hoặc bị giới hạn credit cho model miễn phí.',
        errorCode: bodyCode ?? 'PAYMENT_OR_CREDIT_ERROR',
      );
    }
    if (statusCode == 404) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Model google/gemma-4-31b-it:free hoặc endpoint OpenRouter không khả dụng (HTTP 404).',
        errorCode: bodyCode ?? 'INVALID_MODEL',
      );
    }
    if (statusCode == 409) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Thiết bị đang có yêu cầu AI đang xử lý hoặc bị trùng lặp.',
        errorCode: bodyCode ?? 'REQUEST_IN_PROGRESS',
      );
    }
    if (statusCode == 413) {
      return const _ParsedHttpError(
        message:
            'Kích thước ảnh vượt quá giới hạn của máy chủ Edge Function (Tối đa 8 MB).',
        errorCode: 'IMAGE_TOO_LARGE',
      );
    }
    if (statusCode == 401 || statusCode == 403) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'API Key hoặc quyền truy cập OpenRouter / Edge Function không hợp lệ (HTTP $statusCode).',
        errorCode: bodyCode ?? 'AUTH_ERROR',
      );
    }
    if (statusCode == 400) {
      return _ParsedHttpError(
        message: bodyMsg ?? 'Yêu cầu không hợp lệ với máy chủ AI (HTTP 400).',
        errorCode: bodyCode ?? 'BAD_REQUEST',
      );
    }
    if (statusCode == 503) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Dịch vụ Gemma 4 31B (OpenRouter) đang quá tải (HTTP 503). Vui lòng thử lại sau ít phút.',
        errorCode: bodyCode ?? 'UPSTREAM_UNAVAILABLE',
      );
    }
    if (statusCode >= 500) {
      return _ParsedHttpError(
        message:
            bodyMsg ??
            'Dịch vụ Supabase Edge Function hoặc OpenRouter tạm thời gặp sự cố ($statusCode).',
        errorCode: bodyCode ?? 'SERVER_ERROR',
      );
    }
    return _ParsedHttpError(
      message:
          bodyMsg ?? 'Máy chủ phản hồi với mã lỗi không xác định: $statusCode.',
      errorCode: bodyCode ?? 'UNKNOWN_ERROR',
    );
  }
}

class _ParsedHttpError {
  final String message;
  final String errorCode;
  final int? remainingDaily;
  final int? totalDailyLimit;
  final String? resetAt;
  final int? retryAfterSeconds;

  const _ParsedHttpError({
    required this.message,
    required this.errorCode,
    this.remainingDaily,
    this.totalDailyLimit,
    this.resetAt,
    this.retryAfterSeconds,
  });
}

class _ClientGuardException implements Exception {
  final String errorCode;
  final String message;
  final int? retryAfterSeconds;

  const _ClientGuardException({
    required this.errorCode,
    required this.message,
    this.retryAfterSeconds,
  });
}
