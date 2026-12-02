import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/scheduled_study_session.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import 'class_schedule_resolver.dart';

/// Phân loại sự kiện hiển thị trên Lịch cá nhân trung tâm
enum CalendarEventType {
  /// Buổi học từ Thời khóa biểu (cố định hoặc theo ngày)
  classSchedule('Thời khóa biểu'),

  /// Lịch thi kết thúc học phần / kiểm tra (Phase 7B.1)
  examSchedule('Lịch thi'),

  /// Công việc học tập đã được lên lịch cụ thể (ngày + giờ bắt đầu & kết thúc)
  studyTask('Công việc học tập'),

  /// Hạn chót công việc học tập (Deadline - hiển thị tại khu vực Cả ngày / Banner)
  taskDeadline('Hạn chót');

  final String label;
  const CalendarEventType(this.label);
}

/// Mô hình một sự kiện hợp nhất trên Lịch cá nhân
class CalendarEvent {
  final String id;
  final CalendarEventType type;
  final String title;
  final String subjectId;
  final String subjectName;
  final DateTime date;
  final String? startTime;
  final String? endTime;
  final bool isAllDay;
  final bool isCompleted;
  final bool isOverdue;
  final String location;
  final String teacher;
  final String notes;
  final int? startPeriod;
  final int? endPeriod;
  final bool isCancelled;
  final bool isOccurrence;
  final bool isOverride;
  final dynamic originalItem;

  const CalendarEvent({
    required this.id,
    required this.type,
    required this.title,
    required this.subjectId,
    required this.subjectName,
    required this.date,
    this.startTime,
    this.endTime,
    this.isAllDay = false,
    this.isCompleted = false,
    this.isOverdue = false,
    this.location = '',
    this.teacher = '',
    this.notes = '',
    this.startPeriod,
    this.endPeriod,
    this.isCancelled = false,
    this.isOccurrence = false,
    this.isOverride = false,
    this.originalItem,
  });

  /// Chuỗi hiển thị khung giờ học hoặc báo Cả ngày
  String get timeRangeDisplay {
    if (isAllDay) return 'Cả ngày';
    if (startTime != null && endTime != null) {
      final period =
          (startPeriod != null && endPeriod != null && startPeriod! > 0)
          ? ' (Tiết $startPeriod-$endPeriod)'
          : '';
      return '$startTime - $endTime$period';
    }
    if (startTime != null) return 'Từ $startTime';
    return '';
  }

  /// Trả về số phút của startTime tính từ 00:00 phục vụ sắp xếp và vẽ timeline
  int get startMinutes {
    if (isAllDay || startTime == null) return -1;
    final parts = startTime!.split(':');
    if (parts.length >= 2) {
      final h = int.tryParse(parts[0]) ?? 0;
      final m = int.tryParse(parts[1]) ?? 0;
      return h * 60 + m;
    }
    return 0;
  }
}

/// Thông tin chấm chỉ báo cho các ngày trong Month View
class CalendarDayIndicator {
  final bool hasSchedule;
  final bool hasExam;
  final bool hasTask;
  final bool hasDeadline;
  final int eventCount;

  const CalendarDayIndicator({
    this.hasSchedule = false,
    this.hasExam = false,
    this.hasTask = false,
    this.hasDeadline = false,
    this.eventCount = 0,
  });

  bool get hasAny => hasSchedule || hasExam || hasTask || hasDeadline;
}

/// Dịch vụ tổng hợp sự kiện lịch cá nhân trung tâm (Personal Calendar Service).
///
/// Hợp nhất động từ ClassScheduleResolver, TaskRepository và SubjectRepository.
/// TUYỆT ĐỐI không tạo thêm bảng SQLite trung gian; ClassScheduleResolver vẫn là
/// single source of truth cho thời khóa biểu và các buổi học cụ thể.
class PersonalCalendarService {
  final ClassScheduleResolver scheduleResolver;

  const PersonalCalendarService({
    this.scheduleResolver = const ClassScheduleResolver(),
  });

  static String formatDateKey(DateTime dt) {
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  /// Lấy toàn bộ sự kiện cho một ngày cụ thể [date] có áp dụng bộ lọc
  List<CalendarEvent> getEventsForDate({
    required DateTime date,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> tasks,
    List<ScheduledStudySession> scheduledSessions = const [],
    List<Subject> subjects = const [],
    bool showClassSchedules = true,
    bool showTasks = true,
    bool showDeadlines = true,
    String? filterSubjectId,
    Set<String>? filterSubjectIds,
  }) {
    final events = <CalendarEvent>[];
    final normalizedDate = DateTime(date.year, date.month, date.day);
    final dateKey = formatDateKey(normalizedDate);

    // Xác định tập hợp môn lọc hợp nhất
    final effectiveSubjectIds = <String>{};
    if (filterSubjectIds != null && filterSubjectIds.isNotEmpty) {
      effectiveSubjectIds.addAll(filterSubjectIds);
    } else if (filterSubjectId != null && filterSubjectId.isNotEmpty) {
      effectiveSubjectIds.add(filterSubjectId);
    }

    bool matchesSubject(String subId) {
      if (effectiveSubjectIds.isEmpty) return true;
      return effectiveSubjectIds.contains(subId);
    }

    // 1. Tổng hợp Lịch học từ ClassScheduleResolver
    if (showClassSchedules) {
      final resolvedClasses = scheduleResolver.resolveForDate(
        date: normalizedDate,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        includeCancelled: true,
      );

      for (final cls in resolvedClasses) {
        if (!matchesSubject(cls.subjectId)) {
          continue;
        }

        final isExam = cls.source == 'exam';

        events.add(
          CalendarEvent(
            id: cls.id,
            type: isExam
                ? CalendarEventType.examSchedule
                : CalendarEventType.classSchedule,
            title: cls.subjectName,
            subjectId: cls.subjectId,
            subjectName: cls.subjectName,
            date: normalizedDate,
            startTime: cls.startTime,
            endTime: cls.endTime,
            isAllDay: false,
            location: cls.location,
            teacher: cls.teacher,
            notes: cls.notes,
            startPeriod: cls.startPeriod,
            endPeriod: cls.endPeriod,
            isCancelled: cls.isCancelled,
            isOccurrence: cls.isOccurrence,
            isOverride: cls.isOverride,
            originalItem: cls,
          ),
        );
      }
    }

    // 2. Tổng hợp Công việc học tập
    for (final task in tasks) {
      if (!matchesSubject(task.subjectId)) {
        continue;
      }

      // 2a. Task có khung giờ học cụ thể trùng với ngày này
      if (showTasks && task.hasScheduledTime && task.scheduledDate == dateKey) {
        events.add(
          CalendarEvent(
            id: task.id,
            type: CalendarEventType.studyTask,
            title: task.title,
            subjectId: task.subjectId,
            subjectName: task.subject,
            date: normalizedDate,
            startTime: task.startTime,
            endTime: task.endTime,
            isAllDay: false,
            isCompleted: task.isCompleted,
            isOverdue: task.isOverdue,
            notes: task.notes,
            originalItem: task,
          ),
        );
      }

      // 2b. Task có deadline trong ngày này (hiển thị khu vực Hạn chót / Cả ngày)
      if (showDeadlines && task.deadline != null) {
        final dlDate = DateTime(
          task.deadline!.year,
          task.deadline!.month,
          task.deadline!.day,
        );
        if (dlDate.isAtSameMomentAs(normalizedDate)) {
          // Tránh lặp nếu task đã hiển thị ở phần scheduled cùng giờ deadline
          events.add(
            CalendarEvent(
              id: 'deadline_${task.id}',
              type: CalendarEventType.taskDeadline,
              title: task.title,
              subjectId: task.subjectId,
              subjectName: task.subject,
              date: normalizedDate,
              startTime: null,
              endTime: null,
              isAllDay: true,
              isCompleted: task.isCompleted,
              isOverdue: task.isOverdue,
              notes: task.notes,
              originalItem: task,
            ),
          );
        }
      }
    }

    // 2c. Buổi học thông minh đã xác nhận (`scheduled_sessions`)
    if (showTasks && scheduledSessions.isNotEmpty) {
      final taskById = {for (final t in tasks) t.id: t};
      final subjectById = {for (final s in subjects) s.id: s};
      final seenSessionIds = <String>{};
      for (final ss in scheduledSessions) {
        if (!seenSessionIds.add(ss.id) ||
            ss.status == ScheduledStudySessionStatus.cancelled ||
            ss.scheduledDate != dateKey ||
            !matchesSubject(ss.subjectId)) {
          continue;
        }
        final linkedTask = ss.taskId != null ? taskById[ss.taskId!] : null;
        final linkedSubject = subjectById[ss.subjectId];
        final subjName = linkedSubject?.name ?? linkedTask?.subject ?? 'Tự học';
        final title = linkedTask?.title ?? 'Ôn tập $subjName';
        events.add(
          CalendarEvent(
            id: ss.id,
            type: CalendarEventType.studyTask,
            title: title,
            subjectId: ss.subjectId,
            subjectName: subjName,
            date: normalizedDate,
            startTime: ss.startTime,
            endTime: ss.endTime,
            isAllDay: false,
            isCompleted: ss.status == ScheduledStudySessionStatus.completed,
            isOverdue: ss.status == ScheduledStudySessionStatus.missed,
            notes: 'Lịch học thông minh (${ss.durationMinutes} phút)',
            originalItem: ss,
          ),
        );
      }
    }

    // Sắp xếp: Cả ngày (Deadlines) lên đầu, sau đó theo startMinutes
    events.sort((a, b) {
      if (a.isAllDay && !b.isAllDay) return -1;
      if (!a.isAllDay && b.isAllDay) return 1;
      return a.startMinutes.compareTo(b.startMinutes);
    });

    return events;
  }

  /// Lấy toàn bộ sự kiện cho một khoảng ngày [startDate] đến [endDate]
  List<CalendarEvent> getEventsForRange({
    required DateTime startDate,
    required DateTime endDate,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> tasks,
    List<ScheduledStudySession> scheduledSessions = const [],
    List<Subject> subjects = const [],
    bool showClassSchedules = true,
    bool showTasks = true,
    bool showDeadlines = true,
    String? filterSubjectId,
  }) {
    final allEvents = <CalendarEvent>[];
    var current = DateTime(startDate.year, startDate.month, startDate.day);
    final end = DateTime(endDate.year, endDate.month, endDate.day);

    while (!current.isAfter(end)) {
      final dailyEvents = getEventsForDate(
        date: current,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        tasks: tasks,
        scheduledSessions: scheduledSessions,
        subjects: subjects,
        showClassSchedules: showClassSchedules,
        showTasks: showTasks,
        showDeadlines: showDeadlines,
        filterSubjectId: filterSubjectId,
      );
      allEvents.addAll(dailyEvents);
      current = current.add(const Duration(days: 1));
    }

    return allEvents;
  }

  /// Tính toán các chỉ báo chấm tròn cho toàn bộ các ngày trong tháng [year]-[month]
  Map<String, CalendarDayIndicator> getDateIndicatorsForMonth({
    required int year,
    required int month,
    required List<ClassSchedule> fixedSchedules,
    required List<ClassScheduleOccurrence> occurrences,
    required List<StudyTask> tasks,
    List<ScheduledStudySession> scheduledSessions = const [],
    List<Subject> subjects = const [],
    bool showClassSchedules = true,
    bool showTasks = true,
    bool showDeadlines = true,
    String? filterSubjectId,
    Set<String>? filterSubjectIds,
  }) {
    final result = <String, CalendarDayIndicator>{};
    final firstDay = DateTime(year, month, 1);
    final nextMonthFirst = (month == 12)
        ? DateTime(year + 1, 1, 1)
        : DateTime(year, month + 1, 1);
    final lastDay = nextMonthFirst.subtract(const Duration(days: 1));

    var current = firstDay;
    while (!current.isAfter(lastDay)) {
      final dateKey = formatDateKey(current);
      final events = getEventsForDate(
        date: current,
        fixedSchedules: fixedSchedules,
        occurrences: occurrences,
        tasks: tasks,
        scheduledSessions: scheduledSessions,
        subjects: subjects,
        showClassSchedules: showClassSchedules,
        showTasks: showTasks,
        showDeadlines: showDeadlines,
        filterSubjectId: filterSubjectId,
        filterSubjectIds: filterSubjectIds,
      );

      bool hasSched = false;
      bool hasExam = false;
      bool hasTsk = false;
      bool hasDl = false;

      for (final ev in events) {
        if (ev.type == CalendarEventType.examSchedule) hasExam = true;
        if (ev.type == CalendarEventType.classSchedule) hasSched = true;
        if (ev.type == CalendarEventType.studyTask) hasTsk = true;
        if (ev.type == CalendarEventType.taskDeadline) hasDl = true;
      }

      result[dateKey] = CalendarDayIndicator(
        hasSchedule: hasSched,
        hasExam: hasExam,
        hasTask: hasTsk,
        hasDeadline: hasDl,
        eventCount: events.length,
      );

      current = current.add(const Duration(days: 1));
    }

    return result;
  }
}
