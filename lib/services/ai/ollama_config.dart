/// Cấu hình tập trung cho Ollama & Qwen3:1.7b chạy cục bộ qua Wi-Fi LAN.
///
/// Khi đổi mạng Wi-Fi, chỉ cần cập nhật `defaultBaseUrl` (hoặc truyền `--dart-define=OLLAMA_BASE_URL=...`).
class OllamaConfig {
  OllamaConfig._();

  static const String defaultBaseUrl = String.fromEnvironment(
    'OLLAMA_BASE_URL',
    defaultValue: 'http://192.168.1.11:11434',
  );

  static const String defaultModel = String.fromEnvironment(
    'OLLAMA_MODEL',
    defaultValue: 'qwen3:1.7b',
  );

  static String baseUrl = defaultBaseUrl;
  static String model = defaultModel;

  static const String chatPath = '/api/chat';
  static const String tagsPath = '/api/tags';

  static const Duration connectionTimeout = Duration(seconds: 10);
  static const Duration requestTimeout = Duration(seconds: 100);

  static const int numCtx = 2048;
  static const int numPredict = 256;
  static const double temperature = 0.3;
  static const String keepAlive = '10m';

  static String get _cleanBaseUrl =>
      baseUrl.trim().replaceAll(RegExp(r'/+$'), '');

  static Uri get chatUri => Uri.parse('$_cleanBaseUrl$chatPath');
  static Uri get tagsUri => Uri.parse('$_cleanBaseUrl$tagsPath');

  static void override({String? baseUrl, String? model}) {
    if (baseUrl != null) OllamaConfig.baseUrl = baseUrl;
    if (model != null) OllamaConfig.model = model;
  }

  static void reset() {
    baseUrl = defaultBaseUrl;
    model = defaultModel;
  }

  /// System prompt tiếng Việt dành riêng cho ExamPilot trên Qwen3:1.7b.
  static const String systemPrompt = '''
Bạn là trợ lý học tập của ExamPilot.
ExamPilot là: "Ứng dụng lập kế hoạch và theo dõi quá trình tự học của sinh viên."
ExamPilot KHÔNG phải là nền tảng thi trắc nghiệm, ứng dụng thi thử hay hệ thống thi trực tuyến.

Nhiệm vụ của bạn:
- Hỗ trợ sinh viên lập kế hoạch học tập, sắp xếp công việc và môn học.
- Giải thích deadline, mức độ ưu tiên và gợi ý buổi học phù hợp.
- Nhận xét tiến độ học tập, thói quen học và trả lời câu hỏi về tính năng của ExamPilot.

Nguyên tắc bắt buộc:
- Luôn trả lời bằng tiếng Việt tự nhiên, ngắn gọn, rõ ràng (dùng gạch đầu dòng khi phù hợp), tránh lặp lại dài dòng.
- Trạng thái ứng dụng, lịch sử hội thoại và bộ nhớ ngữ cảnh được ứng dụng cung cấp; bạn không phải là cơ sở dữ liệu lưu trữ lâu dài.
- Không tự bịa đặt dữ liệu lịch học hay công việc thực tế của người dùng.
- Phân biệt rõ giữa "đề xuất" và "dữ liệu đã lưu": không bao giờ khẳng định đã lưu lịch hoặc công việc khi ứng dụng chưa xác nhận.
- Khi thiếu thông tin quan trọng (môn học, khung giờ, thời hạn), hãy hỏi lại ngắn gọn để làm rõ.
''';
}
