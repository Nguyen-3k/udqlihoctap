import 'scheduled_study_session.dart';

/// Khoảng thời gian bận cá nhân khiến người dùng không thể học (không dùng sai `ClassScheduleOccurrence`).
class PersonalTimeBlock {
  final String id;
  final String title;

  /// Ngày bận định dạng `YYYY-MM-DD`.
  final String date;

  /// Giờ bắt đầu bận định dạng `HH:mm`.
  final String startTime;

  /// Giờ kết thúc bận định dạng `HH:mm`.
  final String endTime;

  final String? note;
  final DateTime createdAt;
  final DateTime updatedAt;

  PersonalTimeBlock({
    required this.id,
    required this.title,
    required this.date,
    required this.startTime,
    required this.endTime,
    this.note,
    required DateTime createdAt,
    required DateTime updatedAt,
  }) : createdAt = createdAt.toUtc(),
       updatedAt = updatedAt.toUtc();

  int get durationMinutes {
    final s = ScheduledStudySession.parseTimeToMinutes(startTime) ?? 0;
    final e = ScheduledStudySession.parseTimeToMinutes(endTime) ?? 0;
    return e > s ? e - s : 0;
  }

  void validate() {
    if (id.trim().isEmpty) {
      throw ArgumentError('ID khoảng thời gian bận không được rỗng.');
    }
    if (title.trim().isEmpty) {
      throw ArgumentError('Tiêu đề khoảng thời gian bận không được rỗng.');
    }
    if (!ScheduledStudySession.isValidDateKey(date)) {
      throw ArgumentError('Ngày bận không hợp lệ: "$date".');
    }
    final s = ScheduledStudySession.parseTimeToMinutes(startTime);
    final e = ScheduledStudySession.parseTimeToMinutes(endTime);
    if (s == null || e == null || e <= s) {
      throw ArgumentError(
        'Khung giờ bận không hợp lệ: "$startTime" - "$endTime".',
      );
    }
  }

  PersonalTimeBlock copyWith({
    String? id,
    String? title,
    String? date,
    String? startTime,
    String? endTime,
    String? note,
    DateTime? createdAt,
    DateTime? updatedAt,
  }) {
    return PersonalTimeBlock(
      id: id ?? this.id,
      title: title ?? this.title,
      date: date ?? this.date,
      startTime: startTime ?? this.startTime,
      endTime: endTime ?? this.endTime,
      note: note ?? this.note,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'id': id,
      'title': title,
      'block_date': date,
      'start_time': startTime,
      'end_time': endTime,
      'note': note ?? '',
      'created_at': createdAt.toUtc().toIso8601String(),
      'updated_at': updatedAt.toUtc().toIso8601String(),
    };
  }

  factory PersonalTimeBlock.fromMap(Map<String, dynamic> map) {
    final rawDate = (map['block_date'] ?? map['date'])?.toString() ?? '';
    final rawNote = map['note']?.toString().trim();
    final block = PersonalTimeBlock(
      id: map['id']?.toString() ?? '',
      title: map['title']?.toString() ?? '',
      date: rawDate,
      startTime: map['start_time']?.toString() ?? '',
      endTime: map['end_time']?.toString() ?? '',
      note: (rawNote != null && rawNote.isEmpty) ? null : rawNote,
      createdAt:
          DateTime.tryParse(map['created_at']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
      updatedAt:
          DateTime.tryParse(map['updated_at']?.toString() ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
    block.validate();
    return block;
  }

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PersonalTimeBlock &&
          id == other.id &&
          title == other.title &&
          date == other.date &&
          startTime == other.startTime &&
          endTime == other.endTime &&
          note == other.note &&
          createdAt == other.createdAt &&
          updatedAt == other.updatedAt;

  @override
  int get hashCode => Object.hash(
    id,
    title,
    date,
    startTime,
    endTime,
    note,
    createdAt,
    updatedAt,
  );
}
