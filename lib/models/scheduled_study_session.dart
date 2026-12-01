/// Trạng thái vòng đời của một buổi học dự kiến (`scheduled_sessions` - G9.0.1).
enum ScheduledStudySessionStatus {
  planned('planned'),
  inProgress('in_progress'),
  completed('completed'),
  missed('missed'),
  cancelled('cancelled');

  final String dbValue;
  const ScheduledStudySessionStatus(this.dbValue);

  bool get isActive =>
      this == ScheduledStudySessionStatus.planned ||
      this == ScheduledStudySessionStatus.inProgress;

  static ScheduledStudySessionStatus fromDbValue(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      throw ArgumentError('Trạng thái buổi học dự kiến không được rỗng.');
    }
    for (final status in ScheduledStudySessionStatus.values) {
      if (status.dbValue == raw) {
        return status;
      }
    }
    throw ArgumentError('Trạng thái buổi học dự kiến không hợp lệ: "$raw".');
  }
}

/// Nguồn tạo của một buổi học dự kiến (`scheduled_sessions` - G9.0.1).
enum ScheduledStudySessionSource {
  smartTimetable('smart_timetable'),
  manual('manual');

  final String dbValue;
  const ScheduledStudySessionSource(this.dbValue);

  static ScheduledStudySessionSource fromDbValue(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return ScheduledStudySessionSource.manual;
    }
    for (final source in ScheduledStudySessionSource.values) {
      if (source.dbValue == raw) {
        return source;
      }
    }
    throw ArgumentError('Nguồn tạo buổi học dự kiến không hợp lệ: "$raw".');
  }
}

/// Đại diện cho một buổi học dự kiến (`scheduled_sessions`) trong Smart Timetable (G9.0).
///
/// Tách biệt hoàn toàn khỏi:
/// - `StudySession` (`study_sessions`): lịch sử phiên học thực tế từ Study Timer.
/// - `StudyTask.scheduledDate`/`startTime`/`endTime`: dữ liệu lịch gắn trực tiếp trên task (giữ tương thích).
/// - `ClassSchedule` / `ClassScheduleOccurrence`: lịch học cố định, lịch cá nhân theo ngày và lịch thi.
///
/// Thời lượng dự kiến (`durationMinutes` / `estimatedMinutes`) được suy diễn an toàn từ
/// `startTime` và `endTime` thay vì lưu trùng lặp trong CSDL để tránh sai lệch dữ liệu.
class ScheduledStudySession {
  static final RegExp _dateKeyPattern = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _timePattern = RegExp(r'^\d{2}:\d{2}$');
  static final RegExp _timezoneSuffixPattern = RegExp(
    r'(?:Z|[+-]\d{2}:?\d{2})$',
    caseSensitive: false,
  );

  final String id;

  /// Khóa ngoại tùy chọn tới `study_tasks(id)` (`ON DELETE CASCADE`).
  /// Có thể null nếu người dùng tạo thủ công buổi học theo môn không gắn task cụ thể.
  final String? taskId;

  /// Khóa ngoại bắt buộc tới `subjects(id)` (`ON DELETE CASCADE`).
  final String subjectId;

  /// Ngày học dự kiến theo lịch địa phương định dạng `YYYY-MM-DD`.
  final String scheduledDate;

  /// Giờ bắt đầu dự kiến định dạng `HH:mm`.
  final String startTime;

  /// Giờ kết thúc dự kiến định dạng `HH:mm`.
  final String endTime;

  final ScheduledStudySessionStatus status;
  final ScheduledStudySessionSource source;

  /// Nếu `true`, thuật toán Smart Timetable (giai đoạn sau) không tự động xê dịch khung giờ này.
  final bool isLocked;

  /// Mốc thời gian tạo và cập nhật (luôn chuẩn hóa UTC).
  final DateTime createdAt;
  final DateTime updatedAt;

  ScheduledStudySession({
    required this.id,
    String? taskId,
    required this.subjectId,
    required this.scheduledDate,
    required this.startTime,
    required this.endTime,
    this.status = ScheduledStudySessionStatus.planned,
    this.source = ScheduledStudySessionSource.manual,
    this.isLocked = false,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) : taskId = _normalizeOptionalId(taskId),
       createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc();

  static String? _normalizeOptionalId(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }

  /// Chuyển chuỗi `HH:mm` thành tổng số phút tính từ `00:00`, hoặc `null` nếu sai định dạng.
  static int? parseTimeToMinutes(String raw) {
    final trimmed = raw.trim();
    if (!_timePattern.hasMatch(trimmed)) return null;
    final parts = trimmed.split(':');
    final h = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    if (h == null || m == null || h < 0 || h > 23 || m < 0 || m > 59) {
      return null;
    }
    return h * 60 + m;
  }

  /// Kiểm tra định dạng ngày `YYYY-MM-DD` có hợp lệ theo lịch thực tế hay không.
  static bool isValidDateKey(String raw) {
    final trimmed = raw.trim();
    if (!_dateKeyPattern.hasMatch(trimmed)) return false;
    final parts = trimmed.split('-');
    final y = int.tryParse(parts[0]);
    final m = int.tryParse(parts[1]);
    final d = int.tryParse(parts[2]);
    if (y == null || m == null || d == null) return false;
    final parsed = DateTime(y, m, d);
    return parsed.year == y && parsed.month == m && parsed.day == d;
  }

  /// Thời lượng dự kiến (phút) được tính trực tiếp từ `startTime` và `endTime`.
  int get durationMinutes {
    final startMin = parseTimeToMinutes(startTime);
    final endMin = parseTimeToMinutes(endTime);
    if (startMin == null || endMin == null || endMin <= startMin) {
      return 0;
    }
    return endMin - startMin;
  }

  /// Alias tương thích tên trường `estimatedMinutes` (suy diễn từ khung giờ thực tế).
  int get estimatedMinutes => durationMinutes;

  /// Thời điểm bắt đầu theo giờ địa phương (phục vụ so sánh / hiển thị).
  DateTime? get localStartDateTime {
    if (!isValidDateKey(scheduledDate)) return null;
    final startMin = parseTimeToMinutes(startTime);
    if (startMin == null) return null;
    final parts = scheduledDate.split('-').map(int.parse).toList();
    return DateTime(
      parts[0],
      parts[1],
      parts[2],
      startMin ~/ 60,
      startMin % 60,
    );
  }

  /// Thời điểm kết thúc theo giờ địa phương (phục vụ phát hiện `missed` an toàn).
  DateTime? get localEndDateTime {
    if (!isValidDateKey(scheduledDate)) return null;
    final endMin = parseTimeToMinutes(endTime);
    if (endMin == null) return null;
    final parts = scheduledDate.split('-').map(int.parse).toList();
    return DateTime(parts[0], parts[1], parts[2], endMin ~/ 60, endMin % 60);
  }

  /// Suy diễn an toàn trạng thái trễ/bỏ lỡ tại thời điểm [nowLocal] mà không cần ghi đè CSDL.
  bool isMissedAt(DateTime nowLocal) {
    if (status == ScheduledStudySessionStatus.missed) return true;
    if (status != ScheduledStudySessionStatus.planned) return false;
    final endDt = localEndDateTime;
    if (endDt == null) return false;
    return endDt.isBefore(nowLocal);
  }

  /// Trả về trạng thái hiệu lực tại thời điểm [nowLocal] (suy diễn `missed` nếu quá giờ kết thúc).
  ScheduledStudySessionStatus effectiveStatusAt(DateTime nowLocal) {
    if (isMissedAt(nowLocal)) {
      return ScheduledStudySessionStatus.missed;
    }
    return status;
  }

  /// Kiểm tra toàn bộ ràng buộc dữ liệu trước khi lưu vào SQLite hoặc WebStorage.
  void validate() {
    if (id.trim().isEmpty) {
      throw ArgumentError('ID buổi học dự kiến không được rỗng.');
    }
    if (subjectId.trim().isEmpty) {
      throw ArgumentError('subjectId của buổi học dự kiến không được rỗng.');
    }
    if (!isValidDateKey(scheduledDate)) {
      throw ArgumentError(
        'scheduledDate phải có định dạng YYYY-MM-DD hợp lệ: "$scheduledDate".',
      );
    }
    final startMin = parseTimeToMinutes(startTime);
    final endMin = parseTimeToMinutes(endTime);
    if (startMin == null) {
      throw ArgumentError(
        'startTime phải có định dạng HH:mm hợp lệ: "$startTime".',
      );
    }
    if (endMin == null) {
      throw ArgumentError(
        'endTime phải có định dạng HH:mm hợp lệ: "$endTime".',
      );
    }
    if (endMin <= startMin) {
      throw ArgumentError(
        'Giờ kết thúc ($endTime) phải lớn hơn giờ bắt đầu ($startTime).',
      );
    }
  }

  ScheduledStudySession copyWith({
    String? id,
    String? taskId,
    bool clearTaskId = false,
    String? subjectId,
    String? scheduledDate,
    String? startTime,
    String? endTime,
    ScheduledStudySessionStatus? status,
    ScheduledStudySessionSource? source,
    bool? isLocked,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return ScheduledStudySession(
      id: id ?? this.id,
      taskId: clearTaskId ? null : (taskId ?? this.taskId),
      subjectId: subjectId ?? this.subjectId,
      scheduledDate: scheduledDate ?? this.scheduledDate,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      status: status ?? this.status,
      source: source ?? this.source,
      isLocked: isLocked ?? this.isLocked,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'task_id': taskId,
      'subject_id': subjectId,
      'scheduled_date': scheduledDate,
      'start_time': startTime,
      'end_time': endTime,
      'status': status.dbValue,
      'source': source.dbValue,
      'is_locked': isLocked ? 1 : 0,
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  static DateTime _parseUtcDateTime(dynamic raw, String fieldName) {
    if (raw is DateTime) return raw.toUtc();
    final str = raw?.toString().trim() ?? '';
    if (str.isEmpty) {
      throw ArgumentError('Trường thời gian "$fieldName" không được rỗng.');
    }
    final normalized = _timezoneSuffixPattern.hasMatch(str) ? str : '${str}Z';
    return DateTime.parse(normalized).toUtc();
  }

  static bool _parseBool(dynamic raw) {
    if (raw is bool) return raw;
    if (raw is num) return raw != 0;
    final str = raw?.toString().trim().toLowerCase() ?? '';
    return str == '1' || str == 'true';
  }

  factory ScheduledStudySession.fromMap(Map<String, dynamic> map) {
    final id = map['id']?.toString() ?? '';
    final subjectId = map['subject_id']?.toString() ?? '';
    final scheduledDate = map['scheduled_date']?.toString() ?? '';
    final startTime = map['start_time']?.toString() ?? '';
    final endTime = map['end_time']?.toString() ?? '';
    final rawTaskId = map['task_id']?.toString().trim();

    final session = ScheduledStudySession(
      id: id,
      taskId: (rawTaskId != null && rawTaskId.isEmpty) ? null : rawTaskId,
      subjectId: subjectId,
      scheduledDate: scheduledDate,
      startTime: startTime,
      endTime: endTime,
      status: ScheduledStudySessionStatus.fromDbValue(
        map['status']?.toString(),
      ),
      source: ScheduledStudySessionSource.fromDbValue(
        map['source']?.toString(),
      ),
      isLocked: _parseBool(map['is_locked']),
      createdAt: _parseUtcDateTime(map['created_at'], 'created_at'),
      updatedAt: _parseUtcDateTime(map['updated_at'], 'updated_at'),
    );
    session.validate();
    return session;
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is ScheduledStudySession &&
        id == other.id &&
        taskId == other.taskId &&
        subjectId == other.subjectId &&
        scheduledDate == other.scheduledDate &&
        startTime == other.startTime &&
        endTime == other.endTime &&
        status == other.status &&
        source == other.source &&
        isLocked == other.isLocked &&
        createdAt == other.createdAt &&
        updatedAt == other.updatedAt;
  }

  @override
  int get hashCode => Object.hash(
    id,
    taskId,
    subjectId,
    scheduledDate,
    startTime,
    endTime,
    status,
    source,
    isLocked,
    createdAt,
    updatedAt,
  );
}
