import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/study_activity.dart';
import '../models/user_profile.dart';

/// Triển khai lưu trữ dự phòng khi không chạy trên Web (Android, iOS, Desktop, Unit Test).
class WebStreakStorage {
  static Set<String> _inMemoryStorage = {};
  static List<StudyActivity> _inMemoryActivities = [];
  static UserProfile? _inMemoryProfile;

  /// Đọc danh sách ngày học đã lưu.
  static Set<String> loadActiveDates() {
    return Set<String>.from(_inMemoryStorage);
  }

  /// Lưu danh sách ngày học.
  static void saveActiveDates(Set<String> dates) {
    _inMemoryStorage = Set<String>.from(dates);
  }

  /// Đọc danh sách hoạt động học tập đã lưu.
  static List<StudyActivity> loadActivities() {
    return List<StudyActivity>.from(_inMemoryActivities);
  }

  /// Lưu danh sách hoạt động học tập.
  static void saveActivities(List<StudyActivity> activities) {
    _inMemoryActivities = List<StudyActivity>.from(activities);
  }

  /// Đọc thông tin hồ sơ cá nhân và cài đặt đã lưu.
  static UserProfile? loadProfile() {
    return _inMemoryProfile;
  }

  /// Lưu thông tin hồ sơ cá nhân và cài đặt.
  static void saveProfile(UserProfile profile) {
    _inMemoryProfile = profile;
  }

  /// Xóa thông tin hồ sơ cá nhân đã lưu.
  static void clearProfile() {
    _inMemoryProfile = null;
  }

  /// Xóa danh sách ngày học và hoạt động học tập (giữ nguyên hồ sơ cá nhân).
  static void clearStudyActivitiesAndDates() {
    _inMemoryStorage.clear();
    _inMemoryActivities.clear();
  }

  /// Xóa dữ liệu ngày học và hoạt động (phục vụ kiểm thử).
  static void clearActiveDates() {
    _inMemoryStorage.clear();
    _inMemoryActivities.clear();
  }
}

/// Triển khai lưu trữ lịch học dự phòng khi không chạy trên Web.
class WebScheduleStorage {
  static List<ClassSchedule> _inMemorySchedules = [];

  static List<ClassSchedule> loadSchedules() {
    return List<ClassSchedule>.from(_inMemorySchedules);
  }

  static void saveSchedules(List<ClassSchedule> schedules) {
    _inMemorySchedules = List<ClassSchedule>.from(schedules);
  }

  static void clearSchedules() {
    _inMemorySchedules.clear();
  }
}

/// Triển khai lưu trữ buổi học theo ngày (occurrences) dự phòng khi không chạy trên Web.
class WebOccurrenceStorage {
  static List<ClassScheduleOccurrence> _inMemoryOccurrences = [];

  static List<ClassScheduleOccurrence> loadOccurrences() {
    return List<ClassScheduleOccurrence>.from(_inMemoryOccurrences);
  }

  static void saveOccurrences(List<ClassScheduleOccurrence> occurrences) {
    _inMemoryOccurrences = List<ClassScheduleOccurrence>.from(occurrences);
  }

  static void clearOccurrences() {
    _inMemoryOccurrences.clear();
  }
}

/// Triển khai lưu trữ mã PIN và bảo mật dự phòng khi không chạy trên Web (Unit Test / Mock).
///
/// LƯU Ý VÀ GIỚI HẠN BẢO MẬT:
/// - Đây CHỈ LÀ CƠ CHẾ DỰ PHÒNG (FALLBACK) trong bộ nhớ phục vụ Unit Test và Mock môi trường.
/// - Không cung cấp bảo mật phần cứng từ Android Keystore.
class WebPinStorage {
  static final Map<String, String> _inMemorySecurity = {};

  static String? getValue(String key) => _inMemorySecurity[key];

  static void setValue(String key, String value) {
    _inMemorySecurity[key] = value;
  }

  static void removeValue(String key) {
    _inMemorySecurity.remove(key);
  }

  static void clear() {
    _inMemorySecurity.clear();
  }
}

/// Triển khai lưu trữ hội thoại AI Assistant dự phòng khi không chạy trên Web (Unit Test / Mock).
class WebAiChatStorage {
  static List<Map<String, dynamic>> _inMemoryConversations = [];

  static List<Map<String, dynamic>> loadConversations() {
    return _inMemoryConversations
        .map((c) => Map<String, dynamic>.from(c))
        .toList();
  }

  static void saveConversations(List<Map<String, dynamic>> conversations) {
    _inMemoryConversations = conversations
        .map((c) => Map<String, dynamic>.from(c))
        .toList();
  }

  static void clear() {
    _inMemoryConversations.clear();
  }
}
