import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/task_status.dart';
import '../repositories/task_repository.dart';

class _ReminderRecord {
  final String deadlineKey;
  final DateTime remindedAt;

  const _ReminderRecord({
    required this.deadlineKey,
    required this.remindedAt,
  });
}

/// Quản lý kiểm tra quá hạn 12 tiếng, tự động lưu trữ quá hạn trên 7 ngày
/// và khôi phục/tính toán thời lượng cho Overdue Task Center.
class OverdueTaskService {
  static const Duration reminderThreshold = Duration(hours: 12);
  static const Duration archiveThreshold = Duration(days: 7);
  static const Duration reminderCooldown = Duration(hours: 24);

  static const String default12hReminderMessage =
      'Bạn đã quá hạn công việc này 12 tiếng. Hãy hoàn thành ngay hoặc sắp xếp lại lịch học.';

  final Map<String, _ReminderRecord> _remindedHistory = {};

  /// Tự động chuyển các task chưa hoàn thành quá deadline trên 7 ngày sang [TaskStatus.archivedOverdue].
  /// Không xóa task, không chạm tới task đã [TaskStatus.completed] hoặc đã lưu trữ.
  Future<List<StudyTask>> archiveExpiredOverdueTasks(
    List<StudyTask> tasks,
    TaskRepository taskRepository, {
    DateTime? now,
  }) async {
    final current = now ?? DateTime.now();
    final newlyArchived = <StudyTask>[];

    for (final task in tasks) {
      if (!task.isOverdueOver7DaysAt(current)) continue;
      final archived = task.copyWith(status: TaskStatus.archivedOverdue);
      await taskRepository.updateTask(archived);
      newlyArchived.add(archived);
    }

    return newlyArchived;
  }

  /// Trả về các task chưa hoàn thành, chưa archive, quá hạn >= 12 tiếng (và <= 7 ngày)
  /// mà chưa được nhắc trong khoảng [reminderCooldown] cho cùng một deadline.
  List<StudyTask> findTasksNeeding12hReminder(
    List<StudyTask> tasks, {
    DateTime? now,
  }) {
    final current = now ?? DateTime.now();
    final result = <StudyTask>[];

    for (final task in tasks) {
      if (!task.isOverdue12hAt(current)) continue;
      final deadlineKey = task.deadline?.toIso8601String() ?? '';
      final prev = _remindedHistory[task.id];
      if (prev != null &&
          prev.deadlineKey == deadlineKey &&
          current.difference(prev.remindedAt) < reminderCooldown) {
        continue;
      }
      result.add(task);
    }

    result.sort((a, b) => a.deadline!.compareTo(b.deadline!));
    return result;
  }

  /// Đánh dấu task đã được nhắc cho deadline hiện tại để tránh lặp thông báo liên tục.
  void markReminded(StudyTask task, {DateTime? now}) {
    final current = now ?? DateTime.now();
    _remindedHistory[task.id] = _ReminderRecord(
      deadlineKey: task.deadline?.toIso8601String() ?? '',
      remindedAt: current,
    );
  }

  /// Xóa dấu đã nhắc khi người dùng đổi deadline hoặc xử lý task.
  void clearReminderRecord(String taskId) {
    _remindedHistory.remove(taskId);
  }

  /// Khôi phục task từ kho quá hạn về trạng thái hoạt động, giữ nguyên toàn bộ ID & lịch sử.
  StudyTask buildRestoredTask(
    StudyTask archived, {
    List<StudySession> sessions = const [],
    DateTime? newDeadline,
  }) {
    final verifiedMinutes = computeVerifiedMinutesForTask(
      archived.id,
      sessions,
    );
    final restoredStatus = verifiedMinutes > 0
        ? TaskStatus.inProgress
        : TaskStatus.todo;
    return archived.copyWith(
      status: restoredStatus,
      deadline: newDeadline ?? archived.deadline,
    );
  }

  static int computeVerifiedMinutesForTask(
    String taskId,
    List<StudySession> sessions,
  ) {
    var totalSeconds = 0;
    for (final s in sessions) {
      if (s.taskId == taskId && s.status == StudySessionStatus.completed) {
        totalSeconds += s.verifiedStudySeconds;
      }
    }
    return totalSeconds ~/ 60;
  }

  static int computeRemainingMinutes(
    StudyTask task,
    List<StudySession> sessions,
  ) {
    final verified = computeVerifiedMinutesForTask(task.id, sessions);
    final rem = task.estimatedMinutes - verified;
    return rem > 0 ? rem : 0;
  }

  static int computeOverdueDays(StudyTask task, {DateTime? now}) {
    if (task.deadline == null) return 0;
    final current = now ?? DateTime.now();
    final diff = current.difference(task.deadline!.toLocal());
    if (diff.isNegative) return 0;
    return diff.inDays;
  }
}
