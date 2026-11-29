import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/notification_type.dart';
import '../models/user_profile.dart';
import 'notification_service.dart';
import 'study_timer_engine.dart';

/// Đại diện cho một câu danh ngôn / thông điệp động viên học tập tiếng Việt.
class MotivationalQuote {
  final int id;
  final String title;
  final String message;

  const MotivationalQuote({
    required this.id,
    required this.title,
    required this.message,
  });
}

/// Giao diện lưu trữ trạng thái lịch thông báo động viên (độc lập, offline).
abstract class MotivationalStorage {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

/// Triển khai lưu trữ trên SQLite qua bảng `app_security` (hoạt động bền vững trên Android).
class SqliteMotivationalStorage implements MotivationalStorage {
  final DatabaseHelper _dbHelper;
  final Map<String, String> _memoryFallback = {};

  SqliteMotivationalStorage({DatabaseHelper? dbHelper})
    : _dbHelper = dbHelper ?? DatabaseHelper.instance;

  Future<Database?> _getDb() async {
    if (kIsWeb) return null;
    try {
      if (!_dbHelper.isOpen) return null;
      final db = await _dbHelper.database;
      if (!db.isOpen) return null;
      await DatabaseHelper.createSecurityTable(db);
      return db;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<String?> read(String key) async {
    final db = await _getDb();
    if (db == null) return _memoryFallback[key];
    try {
      final rows = await db.query(
        DatabaseHelper.tableSecurity,
        columns: [DatabaseHelper.columnSecurityValue],
        where: '${DatabaseHelper.columnSecurityKey} = ?',
        whereArgs: [key],
        limit: 1,
      );
      if (rows.isNotEmpty) {
        return rows.first[DatabaseHelper.columnSecurityValue]?.toString();
      }
    } catch (_) {}
    return _memoryFallback[key];
  }

  @override
  Future<void> write(String key, String value) async {
    _memoryFallback[key] = value;
    final db = await _getDb();
    if (db == null) return;
    try {
      await db.insert(DatabaseHelper.tableSecurity, {
        DatabaseHelper.columnSecurityKey: key,
        DatabaseHelper.columnSecurityValue: value,
      }, conflictAlgorithm: ConflictAlgorithm.replace);
    } catch (_) {}
  }

  @override
  Future<void> delete(String key) async {
    _memoryFallback.remove(key);
    final db = await _getDb();
    if (db == null) return;
    try {
      await db.delete(
        DatabaseHelper.tableSecurity,
        where: '${DatabaseHelper.columnSecurityKey} = ?',
        whereArgs: [key],
      );
    } catch (_) {}
  }
}

/// Triển khai in-memory / Web storage phục vụ Unit Tests và Web Preview.
class MemoryMotivationalStorage implements MotivationalStorage {
  final Map<String, String> _store = {};

  @override
  Future<String?> read(String key) async => _store[key];

  @override
  Future<void> write(String key, String value) async {
    _store[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    _store.remove(key);
  }
}

/// Kết quả đồng bộ thông báo động viên hằng ngày.
class MotivationalScheduleResult {
  final bool scheduled;
  final DateTime? scheduledTime;
  final MotivationalQuote? quote;
  final String? reason;

  const MotivationalScheduleResult({
    required this.scheduled,
    this.scheduledTime,
    this.quote,
    this.reason,
  });

  static const MotivationalScheduleResult skipped = MotivationalScheduleResult(
    scheduled: false,
    reason: 'Đã có lịch thông báo hợp lệ hoặc tùy chọn đang tắt.',
  );
}

/// Dịch vụ quản lý thông báo động viên học tập hằng ngày (Phase 7D).
///
/// Nguyên tắc & Hợp đồng:
/// - 100% Offline: Danh ngôn cục bộ, không gọi Supabase, Gemini hay Internet.
/// - Không bao giờ tạo số liệu thống kê hoặc chuỗi ngày học giả mạo.
/// - Tần suất: Tối đa 1 thông báo/ngày, ngẫu nhiên từ 07:00 đến 21:00 (giờ thiết bị).
/// - Nếu mở ứng dụng sau giờ hẹn hôm nay, TUYỆT ĐỐI KHÔNG gửi thông báo bù (retroactive);
///   tự động lên lịch cho ngày hôm sau.
/// - Không lặp lại danh ngôn của ngày liền trước (anti-repetition).
/// - Khi tắt công tắc, chỉ hủy riêng `NotificationIds.dailyMotivation`, tuyệt đối không
///   hủy chuông báo thức, lịch học hay deadline công việc.
class MotivationalNotificationService {
  static const String keyLastDate = 'daily_motivation_last_date';
  static const String keyLastQuoteIndex = 'daily_motivation_last_index';
  static const String keyScheduledEpoch = 'daily_motivation_scheduled_epoch';

  final NotificationService notificationService;
  final MotivationalStorage storage;
  final TimerClock clock;
  final Random random;
  final List<MotivationalQuote> quotes;

  MotivationalNotificationService({
    required this.notificationService,
    MotivationalStorage? storage,
    TimerClock? clock,
    Random? random,
    List<MotivationalQuote>? quotes,
  }) : storage =
           storage ??
           (kIsWeb ? MemoryMotivationalStorage() : SqliteMotivationalStorage()),
       clock = clock ?? SystemTimerClock(),
       random = random ?? Random(),
       quotes = quotes ?? defaultMotivationalQuotes;

  /// Danh sách 30 câu danh ngôn, lời khuyên và thông điệp động viên học tập tiếng Việt phong phú.
  static const List<MotivationalQuote> defaultMotivationalQuotes = [
    MotivationalQuote(
      id: 1,
      title: 'ExamPilot nhắc bạn',
      message:
          'Mỗi giờ học tập trung hôm nay là nền tảng vững chắc cho kết quả ngày mai. Cố gắng lên nhé!',
    ),
    MotivationalQuote(
      id: 2,
      title: 'Động lực hôm nay',
      message:
          'Đừng lo lắng về cả chặng đường dài, hãy tập trung hoàn thành trọn vẹn mục tiêu của ngày hôm nay.',
    ),
    MotivationalQuote(
      id: 3,
      title: 'Kiên trì từng bước',
      message:
          'Thành công không đến từ những điều phi thường, mà từ sự kiên trì làm những việc nhỏ mỗi ngày.',
    ),
    MotivationalQuote(
      id: 4,
      title: 'Học tập thông minh',
      message:
          'Học một cách thông minh: chia nhỏ kiến thức, ôn luyện đều đặn và nhớ nghỉ ngơi hợp lý nhé!',
    ),
    MotivationalQuote(
      id: 5,
      title: 'Chất lượng hơn số lượng',
      message:
          'Một buổi ôn tập 25 phút trọn vẹn giá trị hơn nhiều giờ ngồi trước bàn học trong xao nhãng.',
    ),
    MotivationalQuote(
      id: 6,
      title: 'Vững vàng kiến thức',
      message:
          'Kiến thức tích lũy mỗi ngày sẽ trở thành sự tự tin vững vàng khi bạn bước vào phòng thi.',
    ),
    MotivationalQuote(
      id: 7,
      title: 'Nghỉ ngơi để tiến xa',
      message:
          'Khi cảm thấy mệt mỏi, hãy cho phép mình nghỉ ngơi một chút rồi tiếp tục bước đi nhé!',
    ),
    MotivationalQuote(
      id: 8,
      title: 'Kỷ luật bản thân',
      message:
          'Kỷ luật là cầu nối giữa mục tiêu và thành tựu. Hãy bắt đầu một phiên học ngay hôm nay!',
    ),
    MotivationalQuote(
      id: 9,
      title: 'Ghi nhận tiến bộ',
      message:
          'Đừng để áp lực làm bạn quên rằng bạn đã tiến bộ rất nhiều so với những ngày đầu tiên.',
    ),
    MotivationalQuote(
      id: 10,
      title: 'Tiến gần ước mơ',
      message:
          'Mỗi trang sách bạn đọc, mỗi bài tập bạn giải đều đưa bạn đến gần ước mơ thêm một bước.',
    ),
    MotivationalQuote(
      id: 11,
      title: 'Khởi đầu ngay',
      message:
          'Bí quyết để dẫn đầu là bắt đầu ngay từ bây giờ. Dành 30 phút ôn bài cùng ExamPilot nhé!',
    ),
    MotivationalQuote(
      id: 12,
      title: 'Tự tin thi cử',
      message:
          'Hãy tin vào năng lực của bản thân. Bạn hoàn toàn có đủ khả năng để vượt qua kỳ thi sắp tới.',
    ),
    MotivationalQuote(
      id: 13,
      title: 'Vượt qua thử thách',
      message:
          'Khó khăn trong bài học hôm nay chính là kỹ năng và sức mạnh mới mà bạn sẽ sở hữu vào ngày mai.',
    ),
    MotivationalQuote(
      id: 14,
      title: 'Tập trung chính mình',
      message:
          'Tập trung vào sự tiến bộ của bản thân thay vì so sánh với người khác. Bạn đang làm rất tốt!',
    ),
    MotivationalQuote(
      id: 15,
      title: 'Giữ gìn năng lượng',
      message:
          'Nhớ uống đủ nước và vận động nhẹ giữa các phiên học để giữ tinh thần luôn sảng khoái nhé.',
    ),
    MotivationalQuote(
      id: 16,
      title: 'Kế hoạch và hành động',
      message:
          'Một kế hoạch rõ ràng trong tay và hành động kiên trì sẽ biến mọi thử thách thành cơ hội.',
    ),
    MotivationalQuote(
      id: 17,
      title: 'Đầu tư cho tương lai',
      message:
          'Học tập là khoản đầu tư cho tương lai mang lại lợi nhuận cao nhất. Cố gắng thêm một chút nhé!',
    ),
    MotivationalQuote(
      id: 18,
      title: 'Cảm hứng từ hành động',
      message:
          'Đừng đợi đến khi có cảm hứng mới học. Hãy bắt tay vào làm, cảm hứng sẽ đến theo từng trang vở.',
    ),
    MotivationalQuote(
      id: 19,
      title: 'Vững bước tương lai',
      message:
          'Mỗi bài kiểm tra là một bậc thang, và bạn đang từng bước vững vàng tiến về phía trước.',
    ),
    MotivationalQuote(
      id: 20,
      title: 'Bình tĩnh & Tự tin',
      message:
          'Giữ tâm trí bình tĩnh và tập trung. Bạn đã chuẩn bị rất chu đáo và sẵn sàng cho mục tiêu này.',
    ),
    MotivationalQuote(
      id: 21,
      title: 'Đánh giá tiến độ',
      message:
          'Dành một vài phút rà soát lại môn học trong ExamPilot để thấy rõ tiến trình ôn tập của mình nhé.',
    ),
    MotivationalQuote(
      id: 22,
      title: 'Kiên định về đích',
      message:
          'Không có con đường tắt dẫn đến thành công, nhưng sự kiên định bền bỉ sẽ luôn đưa bạn về đích.',
    ),
    MotivationalQuote(
      id: 23,
      title: 'Tập trung hôm nay',
      message:
          'Một ngày tuyệt vời bắt đầu từ sự tập trung. Hãy hoàn thành nhiệm vụ quan trọng nhất hôm nay!',
    ),
    MotivationalQuote(
      id: 24,
      title: 'Chia nhỏ vấn đề',
      message:
          'Nếu gặp một bài toán hay nội dung khó, hãy chia nó thành các phần nhỏ và giải quyết từng bước một.',
    ),
    MotivationalQuote(
      id: 25,
      title: 'Xóa tan âu lo',
      message:
          'Sự chuẩn bị kỹ lưỡng và ôn tập đúng giờ hôm nay sẽ xóa tan mọi nỗi lo âu trước giờ thi.',
    ),
    MotivationalQuote(
      id: 26,
      title: 'Tự hào về nỗ lực',
      message:
          'Hãy tự hào về những nỗ lực thầm lặng mỗi ngày của mình. Bạn hoàn toàn xứng đáng thành công!',
    ),
    MotivationalQuote(
      id: 27,
      title: 'Chăm sóc bản thân',
      message:
          'Nghỉ ngơi đúng lúc cũng là một phần không thể thiếu của việc học tập hiệu quả. Nhớ ngủ đủ giấc nhé!',
    ),
    MotivationalQuote(
      id: 28,
      title: 'Rèn luyện ý chí',
      message:
          'Mỗi thử thách trong học tập đều là cơ hội tuyệt vời để tôi luyện ý chí và bản lĩnh của bạn.',
    ),
    MotivationalQuote(
      id: 29,
      title: 'Nuôi dưỡng đam mê',
      message:
          'Hãy giữ ngọn lửa tò mò và tinh thần ham học hỏi luôn hiện diện trong từng buổi học.',
    ),
    MotivationalQuote(
      id: 30,
      title: 'Đồng hành cùng ExamPilot',
      message:
          'ExamPilot luôn đồng hành cùng bạn trên từng chặng đường ôn thi. Chúc bạn một ngày học tập thật hiệu quả!',
    ),
  ];

  /// Tính toán thời điểm lên lịch thông báo kế tiếp:
  /// - Ngẫu nhiên từ 07:00 đến 20:59:59 (giờ địa phương thiết bị).
  /// - Nếu thời điểm hôm nay còn trong tương lai (> nowLocal), chọn thời điểm hôm nay.
  /// - Nếu thời điểm hôm nay đã trôi qua (hoặc nowLocal >= 21:00), TUYỆT ĐỐI KHÔNG gửi bù;
  ///   lập lịch cho ngày mai ngẫu nhiên giữa 07:00 và 20:59:59.
  DateTime calculateNextScheduleTime({
    required DateTime nowLocal,
    Random? rng,
  }) {
    final r = rng ?? random;
    final targetHour = 7 + r.nextInt(14); // 7..20
    final targetMinute = r.nextInt(60);
    final targetSecond = r.nextInt(60);

    final todayTarget = DateTime(
      nowLocal.year,
      nowLocal.month,
      nowLocal.day,
      targetHour,
      targetMinute,
      targetSecond,
    );

    if (todayTarget.isAfter(nowLocal)) {
      return todayTarget;
    }

    // Hôm nay đã trôi qua mốc giờ ngẫu nhiên -> Chuyển sang ngày mai
    final tomorrow = nowLocal.add(const Duration(days: 1));
    final tomorrowHour = 7 + r.nextInt(14);
    final tomorrowMinute = r.nextInt(60);
    final tomorrowSecond = r.nextInt(60);

    return DateTime(
      tomorrow.year,
      tomorrow.month,
      tomorrow.day,
      tomorrowHour,
      tomorrowMinute,
      tomorrowSecond,
    );
  }

  /// Chọn ngẫu nhiên một thông điệp động viên, bảo đảm không lặp lại thông điệp của ngày hôm trước.
  int selectQuoteIndex({
    required int? lastQuoteIndex,
    required int quotesLength,
    Random? rng,
  }) {
    if (quotesLength <= 1) return 0;
    final r = rng ?? random;
    int candidate = r.nextInt(quotesLength);
    if (lastQuoteIndex != null && candidate == lastQuoteIndex) {
      candidate = (candidate + 1 + r.nextInt(quotesLength - 1)) % quotesLength;
    }
    return candidate;
  }

  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Đồng bộ lịch thông báo động viên hằng ngày:
  /// - Tự động kiểm tra cài đặt trong `UserProfile` và quyền hệ thống.
  /// - Nếu đang tắt hoặc chưa cấp quyền: Hủy thông báo cũ và dừng.
  /// - Nếu đang bật: Kiểm tra xem đã có lịch hợp lệ trong tương lai chưa; nếu chưa,
  ///   lập lịch đúng quy chuẩn (07:00 - 21:00, không lặp lại danh ngôn hôm qua, không gửi bù).
  Future<MotivationalScheduleResult> syncDailyMotivation({
    required UserProfile profile,
    required bool hasNotificationPermission,
    DateTime? customNowLocal,
  }) async {
    final isAllowed =
        profile.reminderEnabled &&
        profile.notifyDailyMotivation &&
        hasNotificationPermission;

    if (!isAllowed) {
      await cancelDailyMotivation();
      return const MotivationalScheduleResult(
        scheduled: false,
        reason: 'Tùy chọn động viên đang tắt hoặc chưa cấp quyền thông báo.',
      );
    }

    final nowLocal = customNowLocal ?? clock.nowUtc().toLocal();
    final todayKey = formatDateKey(nowLocal);

    // 1. Kiểm tra xem đã có thông báo đang chờ chạy trong tương lai hay chưa
    final storedEpochStr = await storage.read(keyScheduledEpoch);
    if (storedEpochStr != null) {
      final storedEpoch = int.tryParse(storedEpochStr);
      if (storedEpoch != null &&
          storedEpoch > nowLocal.millisecondsSinceEpoch) {
        return const MotivationalScheduleResult(
          scheduled: false,
          reason: 'Đã có thông báo động viên đang lên lịch trong tương lai.',
        );
      }
    }

    // 2. Kiểm tra xem hôm nay đã từng gửi hoặc đã đến mốc giờ hôm nay chưa
    final lastDate = await storage.read(keyLastDate);
    final lastIndexStr = await storage.read(keyLastQuoteIndex);
    final lastIndex = lastIndexStr != null ? int.tryParse(lastIndexStr) : null;

    final targetLocal = calculateNextScheduleTime(nowLocal: nowLocal);
    final targetDateKey = formatDateKey(targetLocal);

    // Nếu hôm nay đã gửi hoặc ngày mục tiêu trùng với ngày đã phát trước đó thì chuyển sang ngày mai
    if (lastDate == todayKey || lastDate == targetDateKey) {
      // Trường hợp hôm nay đã gửi rồi và targetLocal rơi vào ngày hôm nay -> chuyển sang ngày mai
      final tomorrow = nowLocal.add(const Duration(days: 1));
      final tomorrowHour = 7 + random.nextInt(14);
      final tomorrowMinute = random.nextInt(60);
      final tomorrowSecond = random.nextInt(60);
      final adjustedTarget = DateTime(
        tomorrow.year,
        tomorrow.month,
        tomorrow.day,
        tomorrowHour,
        tomorrowMinute,
        tomorrowSecond,
      );
      return _scheduleTarget(adjustedTarget, lastIndex, profile);
    }

    return _scheduleTarget(targetLocal, lastIndex, profile);
  }

  Future<MotivationalScheduleResult> _scheduleTarget(
    DateTime targetLocal,
    int? lastIndex,
    UserProfile profile,
  ) async {
    final quoteIndex = selectQuoteIndex(
      lastQuoteIndex: lastIndex,
      quotesLength: quotes.length,
    );
    final quote = quotes[quoteIndex];

    final res = await notificationService.scheduleAt(
      id: NotificationIds.dailyMotivation,
      scheduledAtUtc: targetLocal.toUtc(),
      type: AppNotificationType.dailyMotivation,
      profile: profile,
      title: quote.title,
      body: quote.message,
      payload: 'daily_motivation:$quoteIndex',
      allowExact: false, // Inexact schedule an toàn và tiết kiệm pin
    );

    if (res.succeeded) {
      final targetDateKey = formatDateKey(targetLocal);
      await storage.write(keyLastDate, targetDateKey);
      await storage.write(keyLastQuoteIndex, quoteIndex.toString());
      await storage.write(
        keyScheduledEpoch,
        targetLocal.millisecondsSinceEpoch.toString(),
      );

      return MotivationalScheduleResult(
        scheduled: true,
        scheduledTime: targetLocal,
        quote: quote,
      );
    } else {
      return MotivationalScheduleResult(
        scheduled: false,
        reason: res.failureReason ?? 'Không thể lập lịch qua NotificationService.',
      );
    }
  }

  /// Hủy riêng thông báo động viên hằng ngày.
  /// Tuyệt đối KHÔNG chạm vào báo thức, lịch học hay deadline công việc.
  Future<void> cancelDailyMotivation() async {
    await notificationService.cancel(NotificationIds.dailyMotivation);
    await storage.delete(keyScheduledEpoch);
  }
}
