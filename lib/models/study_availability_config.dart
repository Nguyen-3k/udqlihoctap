import 'dart:convert';

import 'scheduled_study_session.dart';
import 'smart_timetable_proposal.dart';

/// Khung giờ học theo buổi trong ngày (Sáng / Chiều / Tối).
class StudyPeriodSlot {
  final String id;
  final String label;
  final bool enabled;
  final String startTime; // HH:mm
  final String endTime; // HH:mm

  const StudyPeriodSlot({
    required this.id,
    required this.label,
    required this.enabled,
    required this.startTime,
    required this.endTime,
  });

  int get startMinutes =>
      ScheduledStudySession.parseTimeToMinutes(startTime) ?? 0;
  int get endMinutes => ScheduledStudySession.parseTimeToMinutes(endTime) ?? 0;

  bool get isValid => endMinutes > startMinutes;

  StudyPeriodSlot copyWith({
    bool? enabled,
    String? startTime,
    String? endTime,
  }) {
    return StudyPeriodSlot(
      id: id,
      label: label,
      enabled: enabled ?? this.enabled,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'label': label,
      'enabled': enabled,
      'start_time': startTime,
      'end_time': endTime,
    };
  }

  factory StudyPeriodSlot.fromMap(Map<String, dynamic> map) {
    return StudyPeriodSlot(
      id: map['id']?.toString() ?? 'custom',
      label: map['label']?.toString() ?? 'Khung giờ',
      enabled: map['enabled'] == true || map['enabled'] == 1,
      startTime: map['start_time']?.toString() ?? '06:00',
      endTime: map['end_time']?.toString() ?? '11:30',
    );
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is StudyPeriodSlot &&
          id == other.id &&
          label == other.label &&
          enabled == other.enabled &&
          startTime == other.startTime &&
          endTime == other.endTime;

  @override
  int get hashCode => Object.hash(id, label, enabled, startTime, endTime);
}

/// Cấu hình thời gian học linh hoạt của người dùng (Sáng, Chiều, Tối, ngày trong tuần, nghỉ, giới hạn ngày).
class StudyAvailabilityConfig {
  final StudyPeriodSlot morning;
  final StudyPeriodSlot afternoon;
  final StudyPeriodSlot evening;

  /// Các thứ trong tuần cho phép học (`1` = Thứ 2 .. `7` = Chủ Nhật).
  final Set<int> allowedWeekdays;

  /// Thời lượng học tối đa mỗi ngày (phút).
  final int maxDailyStudyMinutes;

  /// Khoảng nghỉ tối thiểu giữa các buổi học liên tiếp (phút).
  final int breakGapMinutes;

  /// Giờ kết thúc học muộn nhất trong ngày (`HH:mm`).
  final String latestEndTime;

  const StudyAvailabilityConfig({
    this.morning = defaultMorning,
    this.afternoon = defaultAfternoon,
    this.evening = defaultEvening,
    this.allowedWeekdays = const {1, 2, 3, 4, 5, 6, 7},
    this.maxDailyStudyMinutes = 240,
    this.breakGapMinutes = 15,
    this.latestEndTime = '22:30',
  });

  static const StudyPeriodSlot defaultMorning = StudyPeriodSlot(
    id: 'morning',
    label: 'Sáng',
    enabled: true,
    startTime: '06:00',
    endTime: '11:30',
  );

  static const StudyPeriodSlot defaultAfternoon = StudyPeriodSlot(
    id: 'afternoon',
    label: 'Chiều',
    enabled: true,
    startTime: '13:00',
    endTime: '17:30',
  );

  static const StudyPeriodSlot defaultEvening = StudyPeriodSlot(
    id: 'evening',
    label: 'Tối',
    enabled: true,
    startTime: '18:30',
    endTime: '22:30',
  );

  List<StudyPeriodSlot> get allPeriods => [morning, afternoon, evening];

  /// Chuyển đổi các khung giờ đang bật thành `List<StudyTimeWindow>` (cắt theo `latestEndTime`).
  List<StudyTimeWindow> toActiveStudyWindows() {
    final latestMin =
        ScheduledStudySession.parseTimeToMinutes(latestEndTime) ?? 1440;
    final windows = <StudyTimeWindow>[];
    for (final p in allPeriods) {
      if (!p.enabled) continue;
      final s = p.startMinutes;
      final e = p.endMinutes < latestMin ? p.endMinutes : latestMin;
      if (e > s) {
        windows.add(StudyTimeWindow(startMinutes: s, endMinutes: e));
      }
    }
    return windows;
  }

  /// Chuyển sang `SmartSchedulingConfig` sử dụng hoàn toàn cấu hình linh hoạt của người dùng.
  SmartSchedulingConfig toSchedulingConfig({
    int horizonDays = 7,
    int preferredSessionMinutes = 60,
    int minSessionMinutes = 30,
    int maxSessionMinutes = 90,
    int? requestedSessionCount,
    int startOffsetDays = 0,
  }) {
    return SmartSchedulingConfig(
      horizonDays: horizonDays,
      minSessionMinutes: minSessionMinutes,
      preferredSessionMinutes: preferredSessionMinutes,
      maxSessionMinutes: maxSessionMinutes,
      breakGapMinutes: breakGapMinutes,
      maxDailyStudyMinutes: maxDailyStudyMinutes,
      studyWindows: toActiveStudyWindows(),
      allowedWeekdays: allowedWeekdays,
      requestedSessionCount: requestedSessionCount,
      startOffsetDays: startOffsetDays,
    );
  }

  StudyAvailabilityConfig copyWith({
    StudyPeriodSlot? morning,
    StudyPeriodSlot? afternoon,
    StudyPeriodSlot? evening,
    Set<int>? allowedWeekdays,
    int? maxDailyStudyMinutes,
    int? breakGapMinutes,
    String? latestEndTime,
  }) {
    return StudyAvailabilityConfig(
      morning: morning ?? this.morning,
      afternoon: afternoon ?? this.afternoon,
      evening: evening ?? this.evening,
      allowedWeekdays: allowedWeekdays ?? this.allowedWeekdays,
      maxDailyStudyMinutes: maxDailyStudyMinutes ?? this.maxDailyStudyMinutes,
      breakGapMinutes: breakGapMinutes ?? this.breakGapMinutes,
      latestEndTime: latestEndTime ?? this.latestEndTime,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'morning': morning.toMap(),
      'afternoon': afternoon.toMap(),
      'evening': evening.toMap(),
      'allowed_weekdays': allowedWeekdays.toList()..sort(),
      'max_daily_study_minutes': maxDailyStudyMinutes,
      'break_gap_minutes': breakGapMinutes,
      'latest_end_time': latestEndTime,
    };
  }

  factory StudyAvailabilityConfig.fromMap(Map<String, dynamic> map) {
    final weekdaysRaw = map['allowed_weekdays'];
    final weekdays = <int>{};
    if (weekdaysRaw is List) {
      for (final item in weekdaysRaw) {
        final d = int.tryParse(item.toString());
        if (d != null && d >= 1 && d <= 7) weekdays.add(d);
      }
    }
    return StudyAvailabilityConfig(
      morning: map['morning'] is Map
          ? StudyPeriodSlot.fromMap(
              Map<String, dynamic>.from(map['morning'] as Map),
            )
          : defaultMorning,
      afternoon: map['afternoon'] is Map
          ? StudyPeriodSlot.fromMap(
              Map<String, dynamic>.from(map['afternoon'] as Map),
            )
          : defaultAfternoon,
      evening: map['evening'] is Map
          ? StudyPeriodSlot.fromMap(
              Map<String, dynamic>.from(map['evening'] as Map),
            )
          : defaultEvening,
      allowedWeekdays: weekdays.isEmpty ? const {1, 2, 3, 4, 5, 6, 7} : weekdays,
      maxDailyStudyMinutes:
          (map['max_daily_study_minutes'] as num?)?.toInt() ?? 240,
      breakGapMinutes: (map['break_gap_minutes'] as num?)?.toInt() ?? 15,
      latestEndTime: map['latest_end_time']?.toString() ?? '22:30',
    );
  }

  String toJsonString() => jsonEncode(toMap());

  factory StudyAvailabilityConfig.fromJsonString(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return const StudyAvailabilityConfig();
    }
    try {
      final decoded = jsonDecode(raw);
      if (decoded is Map) {
        return StudyAvailabilityConfig.fromMap(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (_) {}
    return const StudyAvailabilityConfig();
  }
}
