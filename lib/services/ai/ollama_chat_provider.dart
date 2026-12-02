import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;

import 'ollama_config.dart';

enum OllamaConnectionStatus {
  connected,
  pcUnavailable,
  ollamaUnavailable,
  modelUnavailable,
  timedOut,
}

class OllamaConnectionCheckResult {
  final OllamaConnectionStatus status;
  final String message;
  final List<String> availableModels;

  const OllamaConnectionCheckResult({
    required this.status,
    required this.message,
    this.availableModels = const [],
  });

  bool get isConnected => status == OllamaConnectionStatus.connected;
}

class OllamaChatResult {
  final bool ok;
  final String? content;
  final String? errorMessage;
  final OllamaConnectionStatus? connectionStatus;

  const OllamaChatResult.success(this.content)
      : ok = true,
        errorMessage = null,
        connectionStatus = OllamaConnectionStatus.connected;

  const OllamaChatResult.failure({
    required this.errorMessage,
    this.connectionStatus,
  }) : ok = false,
       content = null;
}

/// Provider kết nối trực tiếp tới Ollama trên Windows PC qua mạng Wi-Fi nội bộ.
class OllamaChatProvider {
  final http.Client _httpClient;

  OllamaChatProvider({http.Client? httpClient})
      : _httpClient = httpClient ?? http.Client();

  /// Kiểm tra kết nối tới Ollama (`GET /api/tags`) và xác nhận model `qwen3:1.7b` đã sẵn sàng.
  Future<OllamaConnectionCheckResult> checkConnection() async {
    try {
      final response = await _httpClient
          .get(OllamaConfig.tagsUri)
          .timeout(OllamaConfig.connectionTimeout);

      if (response.statusCode != 200) {
        return OllamaConnectionCheckResult(
          status: OllamaConnectionStatus.ollamaUnavailable,
          message:
              'Ollama phản hồi lỗi (HTTP ${response.statusCode}). Hãy kiểm tra lại ứng dụng Ollama trên máy tính Windows.',
        );
      }

      final decoded = jsonDecode(utf8.decode(response.bodyBytes));
      final modelsRaw = decoded is Map ? (decoded['models'] as List? ?? []) : [];
      final names = modelsRaw
          .whereType<Map>()
          .map((m) => (m['name'] ?? m['model'] ?? '').toString().trim())
          .where((n) => n.isNotEmpty)
          .toList();

      final targetModel = OllamaConfig.model.trim().toLowerCase();
      final hasTarget = names.any((n) {
        final lower = n.toLowerCase();
        return lower == targetModel || lower.startsWith('$targetModel:');
      });

      if (!hasTarget) {
        return OllamaConnectionCheckResult(
          status: OllamaConnectionStatus.modelUnavailable,
          message:
              'Đã kết nối Ollama tại ${OllamaConfig.baseUrl} nhưng chưa thấy model ${OllamaConfig.model}. Hãy chạy: ollama pull ${OllamaConfig.model}',
          availableModels: names,
        );
      }

      return OllamaConnectionCheckResult(
        status: OllamaConnectionStatus.connected,
        message: 'Đã kết nối Ollama (${OllamaConfig.model}).',
        availableModels: names,
      );
    } on TimeoutException {
      return OllamaConnectionCheckResult(
        status: OllamaConnectionStatus.timedOut,
        message:
            'Hết thời gian kết nối tới ${OllamaConfig.baseUrl}. Hãy kiểm tra điện thoại và máy tính Windows có đang dùng chung Wi-Fi không hoặc IP máy tính có đổi không.',
      );
    } on SocketException catch (e) {
      return _classifySocketError(e);
    } on http.ClientException catch (e) {
      return _classifyClientError(e);
    } catch (_) {
      return const OllamaConnectionCheckResult(
        status: OllamaConnectionStatus.ollamaUnavailable,
        message:
            'Không thể kiểm tra kết nối Ollama cục bộ. Hãy đảm bảo máy tính Windows và Ollama đang chạy trên cùng Wi-Fi.',
      );
    }
  }

  /// Gửi yêu cầu hội thoại tới Ollama `/api/chat` với `qwen3:1.7b` (`stream: false`, `think: false`).
  Future<OllamaChatResult> sendChat({
    required String systemPrompt,
    required List<Map<String, String>> messages,
  }) async {
    final payloadMessages = <Map<String, String>>[
      {'role': 'system', 'content': systemPrompt},
      ...messages,
    ];

    final body = jsonEncode({
      'model': OllamaConfig.model,
      'messages': payloadMessages,
      'stream': false,
      'think': false,
      'keep_alive': OllamaConfig.keepAlive,
      'options': {
        'temperature': OllamaConfig.temperature,
        'num_ctx': OllamaConfig.numCtx,
        'num_predict': OllamaConfig.numPredict,
      },
    });

    try {
      final response = await _httpClient
          .post(
            OllamaConfig.chatUri,
            headers: const {'Content-Type': 'application/json'},
            body: body,
          )
          .timeout(OllamaConfig.requestTimeout);

      final bodyUtf8 = utf8.decode(response.bodyBytes);
      if (response.statusCode == 404) {
        return OllamaChatResult.failure(
          connectionStatus: OllamaConnectionStatus.modelUnavailable,
          errorMessage:
              'Không tìm thấy model ${OllamaConfig.model} trên Ollama (HTTP 404). Hãy chạy `ollama pull ${OllamaConfig.model}` trên máy tính Windows.',
        );
      }

      if (response.statusCode != 200) {
        String serverErr = '';
        try {
          final errJson = jsonDecode(bodyUtf8);
          if (errJson is Map && errJson['error'] != null) {
            serverErr = errJson['error'].toString().trim();
          }
        } catch (_) {}
        if (serverErr.toLowerCase().contains('model') &&
            serverErr.toLowerCase().contains('not found')) {
          return OllamaChatResult.failure(
            connectionStatus: OllamaConnectionStatus.modelUnavailable,
            errorMessage:
                'Model ${OllamaConfig.model} chưa được cài trên Ollama. Hãy chạy `ollama pull ${OllamaConfig.model}` trên máy tính Windows.',
          );
        }
        return OllamaChatResult.failure(
          connectionStatus: OllamaConnectionStatus.ollamaUnavailable,
          errorMessage:
              'Ollama trả về lỗi (HTTP ${response.statusCode}). Hãy kiểm tra cửa sổ Ollama trên máy tính Windows và thử lại.',
        );
      }

      final dynamic decoded = jsonDecode(bodyUtf8);
      if (decoded is! Map) {
        return const OllamaChatResult.failure(
          errorMessage: 'Phản hồi từ Ollama không đúng định dạng JSON.',
        );
      }

      final messageObj = decoded['message'];
      final content = messageObj is Map
          ? (messageObj['content']?.toString().trim() ?? '')
          : (decoded['response']?.toString().trim() ?? '');

      if (content.isEmpty) {
        return const OllamaChatResult.failure(
          errorMessage:
              'Ollama đang tải model hoặc trả về phản hồi trống. Vui lòng thử lại sau vài giây.',
        );
      }

      return OllamaChatResult.success(content);
    } on TimeoutException {
      return OllamaChatResult.failure(
        connectionStatus: OllamaConnectionStatus.timedOut,
        errorMessage:
            'Qwen (${OllamaConfig.model}) phản hồi quá thời gian chờ (${OllamaConfig.requestTimeout.inSeconds}s). Có thể máy tính đang tải model lần đầu — bạn hãy thử lại nhé.',
      );
    } on SocketException catch (e) {
      final check = _classifySocketError(e);
      return OllamaChatResult.failure(
        connectionStatus: check.status,
        errorMessage: check.message,
      );
    } on http.ClientException catch (e) {
      final check = _classifyClientError(e);
      return OllamaChatResult.failure(
        connectionStatus: check.status,
        errorMessage: check.message,
      );
    } on FormatException {
      return const OllamaChatResult.failure(
        errorMessage: 'Phản hồi từ Ollama không hợp lệ (lỗi giải mã JSON).',
      );
    } catch (_) {
      return const OllamaChatResult.failure(
        errorMessage:
            'Không thể kết nối tới AI Assistant cục bộ. Hãy đảm bảo máy tính Windows và Ollama đang chạy trên cùng mạng Wi-Fi.',
      );
    }
  }

  OllamaConnectionCheckResult _classifySocketError(SocketException e) {
    final msg = e.message.toLowerCase();
    if (msg.contains('refused') || msg.contains('connection refused')) {
      return OllamaConnectionCheckResult(
        status: OllamaConnectionStatus.ollamaUnavailable,
        message:
            'Máy tính (${OllamaConfig.baseUrl}) chưa bật Ollama hoặc cổng 11434 đang đóng. Hãy mở Ollama trên máy tính Windows.',
      );
    }
    return OllamaConnectionCheckResult(
      status: OllamaConnectionStatus.pcUnavailable,
      message:
          'Không kết nối được tới máy tính Windows (${OllamaConfig.baseUrl}). Hãy kiểm tra Wi-Fi trên điện thoại/máy tính và xác nhận IP LAN hiện tại.',
    );
  }

  OllamaConnectionCheckResult _classifyClientError(http.ClientException e) {
    final msg = e.message.toLowerCase();
    if (msg.contains('refused')) {
      return OllamaConnectionCheckResult(
        status: OllamaConnectionStatus.ollamaUnavailable,
        message:
            'Không kết nối được tới Ollama tại ${OllamaConfig.baseUrl}. Hãy kiểm tra Ollama đang chạy trên máy tính Windows.',
      );
    }
    return OllamaConnectionCheckResult(
      status: OllamaConnectionStatus.pcUnavailable,
      message:
          'Lỗi kết nối mạng nội bộ tới ${OllamaConfig.baseUrl}. Hãy kiểm tra điện thoại và máy tính Windows có đang dùng chung Wi-Fi không.',
    );
  }
}
