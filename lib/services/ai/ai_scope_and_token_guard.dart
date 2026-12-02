import '../../models/ai_assistant_models.dart';
import 'ai_assistant_config.dart';

class AiValidationResult {
  final bool isValid;
  final String? errorMessage;

  const AiValidationResult.ok() : isValid = true, errorMessage = null;
  const AiValidationResult.invalid(this.errorMessage) : isValid = false;
}

class AiRateLimitResult {
  final bool allowed;
  final String? errorMessage;

  const AiRateLimitResult.allowed() : allowed = true, errorMessage = null;
  const AiRateLimitResult.blocked(this.errorMessage) : allowed = false;
}

/// App-layer guard for ExamPilot AI Assistant:
/// 1. Input validation & token estimation
/// 2. Scope enforcement (reject non-study requests politely without calling Gemini)
/// 3. Conversation history trimming & summarization
/// 4. Local in-flight, per-minute, and per-day rate limiting
class AiScopeAndTokenGuard {
  final List<DateTime> _requestTimestamps = [];
  int _activeInFlightCount = 0;

  bool get isInFlight => _activeInFlightCount > 0;
  int get activeInFlightCount => _activeInFlightCount;

  static int estimateTokens(String text) {
    if (text.isEmpty) return 0;
    return (text.length / 3.2).ceil();
  }

  static AiValidationResult validateUserMessage(String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const AiValidationResult.invalid('Vui lòng nhập nội dung câu hỏi.');
    }
    if (trimmed.length > AiAssistantConfig.maxUserMessageChars) {
      return const AiValidationResult.invalid(
        'Tin nhắn quá dài (tối đa ${AiAssistantConfig.maxUserMessageChars} ký tự). Vui lòng rút gọn để tiết kiệm ngữ cảnh.',
      );
    }
    return const AiValidationResult.ok();
  }

  static final List<RegExp> _studyWhitelistPatterns = [
    RegExp(
      r'(học|ôn|môn|bài|deadline|hạn|lịch|thời khóa biểu|tkb|kiểm tra|thi|kế hoạch|smart timetable|streak|mục tiêu|giờ học|buổi|phút|bận|rảnh|đi chơi|nghỉ|sáng|chiều|tối|thứ|chủ nhật|hôm nay|ngày mai|ngày mốt|tuần sau|tuần tới|tuần này học|mục tiêu tuần|lịch tuần|exampilot|timer|pomodoro|tiến độ|tổng quan|thống kê|công việc|nhiệm vụ|phiên|dời|chuyển|thêm|đổi|tạo|xếp|thay thế|đề xuất|sql|toán|lý|hóa|anh|văn)',
      caseSensitive: false,
    ),
  ];

  static final List<RegExp> _outOfScopePatterns = [
    RegExp(
      r'(viết code|lập trình hộ|debug code|fix bug)',
      caseSensitive: false,
    ),
    RegExp(
      r'(chứng khoán|crypto|bitcoin|cổ phiếu|forex|giá vàng|xổ số|cá độ|tỷ số bóng đá)',
      caseSensitive: false,
    ),
    RegExp(
      r'(chính trị|bầu cử|chiến tranh|tin tức thế giới|showbiz|scandal)',
      caseSensitive: false,
    ),
    RegExp(
      r'(công thức nấu|du lịch|đặt vé|kể.*chuyện.*kinh dị|câu chuyện kinh dị|viết truyện|bói toán|tử vi|chơi game|review.*phim|phim.*rạp)',
      caseSensitive: false,
    ),
    RegExp(
      r'(gian lận|quay cóp|làm bài thi hộ|giải đề thi hộ)',
      caseSensitive: false,
    ),
  ];

  /// Returns true only if the message clearly asks for off-topic/disallowed content
  /// (e.g. gambling, politics, horror stories, cheating, writing code for the user).
  /// Natural study conversations, unaccented Vietnamese, and general learning advice are allowed.
  static bool isOutOfScope(String raw) {
    final text = raw.trim();
    if (text.isEmpty) return false;
    if (_studyWhitelistPatterns.any((p) => p.hasMatch(text)) &&
        !_outOfScopePatterns.any((p) => p.hasMatch(text))) {
      return false;
    }
    return _outOfScopePatterns.any((p) => p.hasMatch(text));
  }

  static String buildPoliteOutOfScopeReply() {
    return 'Mình là ExamPilot AI – trợ lý học tập cá nhân của bạn. Nội dung này nằm ngoài phạm vi hỗ trợ học tập rồi, nhưng mình rất sẵn lòng giúp bạn lập kế hoạch ôn tập, tư vấn phương pháp học, giải thích kiến thức môn học hoặc kiểm tra lịch và deadline nhé!';
  }

  /// Trims older messages and produces a compact summary when conversation grows.
  static List<Map<String, String>> trimAndSummarizeHistory(
    List<AiChatMessage> messages, {
    int maxHistoryTokens = 1800,
    String? conversationSummary,
    String? memorySummary,
  }) {
    final nonEmpty = messages
        .where((m) => m.role != AiChatRole.system && m.content.trim().isNotEmpty)
        .toList();
    if (nonEmpty.isEmpty &&
        (conversationSummary == null || conversationSummary.trim().isEmpty) &&
        (memorySummary == null || memorySummary.trim().isEmpty)) {
      return const [];
    }

    final keepCount = AiAssistantConfig.recentTurnsToKeep;
    final splitIndex = nonEmpty.length > keepCount
        ? nonEmpty.length - keepCount
        : 0;

    final result = <Map<String, String>>[];
    final summaryChunks = <String>[];
    if (memorySummary != null && memorySummary.trim().isNotEmpty) {
      summaryChunks.add('Ngữ cảnh hiện tại: ${memorySummary.trim()}');
    }
    if (splitIndex > 0) {
      final older = nonEmpty.sublist(0, splitIndex);
      final summaryParts = older.map((m) {
        final who = m.role == AiChatRole.user ? 'U' : 'A';
        final compact = m.content.replaceAll(RegExp(r'\s+'), ' ').trim();
        final clipped = compact.length > 80
            ? '${compact.substring(0, 80)}...'
            : compact;
        return '$who: $clipped';
      }).toList();
      summaryChunks.add('Tóm tắt hội thoại trước: ${summaryParts.join(' | ')}');
    } else if (conversationSummary != null &&
        conversationSummary.trim().isNotEmpty) {
      summaryChunks.add(conversationSummary.trim());
    }

    if (summaryChunks.isNotEmpty) {
      var summary = summaryChunks.join('\n');
      if (summary.length > 650) {
        summary = '${summary.substring(0, 647)}...';
      }
      result.add({'role': 'assistant', 'content': summary});
    }

    final recent = nonEmpty.sublist(splitIndex);
    var usedTokens = result.fold<int>(
      0,
      (sum, m) => sum + estimateTokens(m['content'] ?? ''),
    );

    final keptRecent = <Map<String, String>>[];
    for (var i = recent.length - 1; i >= 0; i--) {
      final m = recent[i];
      final content = m.content.length > 400
          ? '${m.content.substring(0, 397)}...'
          : m.content;
      final tokens = estimateTokens(content);
      if (usedTokens + tokens > maxHistoryTokens && keptRecent.isNotEmpty) {
        break;
      }
      usedTokens += tokens;
      keptRecent.insert(0, {
        'role': m.role == AiChatRole.user ? 'user' : 'assistant',
        'content': content,
      });
    }

    result.addAll(keptRecent);
    return result;
  }

  AiRateLimitResult tryAcquireLocalRateLimit({DateTime? now}) {
    if (_activeInFlightCount >= AiAssistantConfig.maxInFlightDevice) {
      return const AiRateLimitResult.blocked(
        'Bạn đang có yêu cầu AI đang xử lý. Vui lòng đợi hoàn tất một yêu cầu trước khi gửi tiếp.',
      );
    }
    final current = now ?? DateTime.now();
    final oneMinuteAgo = current.subtract(const Duration(minutes: 1));
    final startOfDay = DateTime(current.year, current.month, current.day);

    _requestTimestamps.removeWhere((t) => t.isBefore(startOfDay));

    final lastMinuteCount =
        _requestTimestamps.where((t) => !t.isBefore(oneMinuteAgo)).length;
    if (lastMinuteCount >= AiAssistantConfig.maxRequestsPerMinuteDevice) {
      return const AiRateLimitResult.blocked(
        'Bạn đang gửi hơi nhanh (tối đa ${AiAssistantConfig.maxRequestsPerMinuteDevice} yêu cầu/phút). Vui lòng đợi một lát nhé.',
      );
    }

    if (_requestTimestamps.length >= AiAssistantConfig.maxRequestsPerDayDevice) {
      return const AiRateLimitResult.blocked(
        'Bạn đã đạt giới hạn ${AiAssistantConfig.maxRequestsPerDayDevice} lượt AI hôm nay. Các tính năng hỏi đáp dữ liệu cục bộ và Smart Timetable offline vẫn hoạt động bình thường.',
      );
    }

    _activeInFlightCount++;
    _requestTimestamps.add(current);
    return const AiRateLimitResult.allowed();
  }

  void releaseInFlight() {
    if (_activeInFlightCount > 0) {
      _activeInFlightCount--;
    }
  }

  /// Hoàn lại timestamp gần nhất nếu request thất bại trước khi nhận phản hồi hợp lệ
  /// (ví dụ: lỗi mạng, timeout, hoặc bị chặn quota từ server).
  void refundTimestamp(DateTime timestamp) {
    _requestTimestamps.remove(timestamp);
  }
}
