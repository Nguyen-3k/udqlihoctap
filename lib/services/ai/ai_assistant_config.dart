/// Centralized configuration for ExamPilot AI Assistant limits & context.
class AiAssistantConfig {
  const AiAssistantConfig._();

  static const int maxUserMessageChars = 800;
  static const int maxInputTokens = 5000;
  static const int maxOutputTokens = 1200;
  static const int maxRequestsPerMinuteDevice = 5;
  static const int maxRequestsPerDayDevice = 100;
  static const int maxInFlightDevice = 2;
  static const int maxRequestsPerDayGlobal = 500;
  static const int recentTurnsToKeep = 10;
  static const Duration requestTimeout = Duration(seconds: 100);

  static const List<String> quickSuggestions = [
    'Mình còn việc nào chưa xong và deadline gần nhất?',
    'Ngày mai mình có lịch học gì?',
    'Tuần này mình còn thiếu bao nhiêu giờ học?',
    'Lập kế hoạch ôn tập 7 ngày tới',
    'Chiều mai 14:00-16:30 mình bận họp nhóm',
  ];
}
