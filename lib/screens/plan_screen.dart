import 'package:flutter/material.dart';
import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/personal_time_block.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_availability_config.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../models/task_status.dart';
import '../services/personal_calendar_service.dart';
import '../services/scheduled_session_progress_service.dart';
import '../services/smart_timetable_save_coordinator.dart';
import '../theme/app_colors.dart';
import '../widgets/schedule_form_dialog.dart';
import '../widgets/smart_timetable_dialogs.dart';
import '../widgets/smart_timetable_section.dart';
import '../widgets/task_card.dart';
import '../widgets/timetable_import_dialog.dart';
import '../widgets/image_timetable_import_dialog.dart';
import '../widgets/image_exam_import_dialog.dart';
import '../widgets/ai_exam_plan_dialog.dart';
import '../services/ai/exam_pilot_ai_assistant_service.dart';
import '../services/ai/ollama_chat_provider.dart';
import '../services/ai/timetable_ai_service.dart';

/// Tab chế độ hiển thị trong màn hình Kế hoạch: Lịch cá nhân, Công việc hoặc Lịch học tuần
enum PlanTab {
  calendar('Lịch'),
  tasks('Công việc'),
  schedules('Lịch học tuần');

  final String label;
  const PlanTab(this.label);
}

/// Bí danh tương thích theo quyết định sản phẩm Phase 7A
typedef PersonalCalendarScreen = PlanScreen;

/// Chế độ xem trên Lịch cá nhân: Tuần (mặc định), Tháng, Ngày
enum CalendarViewMode {
  week('Tuần'),
  month('Tháng'),
  day('Ngày');

  final String label;
  const CalendarViewMode(this.label);
}

/// Các tùy chọn sắp xếp danh sách công việc trong Kế hoạch học tập (G8.2).
enum TaskSortOption {
  deadlineNearest('Hạn chót gần nhất', Icons.access_time_rounded),
  priorityHighToLow('Ưu tiên cao nhất', Icons.flag_rounded),
  status('Trạng thái công việc', Icons.task_alt_rounded),
  deadlineFurthest('Hạn chót xa nhất', Icons.history_toggle_off_rounded),
  priorityLowToHigh('Ưu tiên thấp nhất', Icons.flag_outlined);

  final String label;
  final IconData icon;
  const TaskSortOption(this.label, this.icon);
}

/// Màn hình Kế hoạch học tập (Quản lý danh sách công việc).
/// Tích hợp đầy đủ: Tìm kiếm theo thời gian thực, Lọc kết hợp (Trạng thái + Môn học),
/// Sắp xếp đa tiêu chí và Trạng thái rỗng trực quan.
class PlanScreen extends StatefulWidget {
  final List<StudyTask> tasks;
  final List<Subject>? subjects;
  final List<StudySession>? sessions;
  final ValueChanged<StudyTask> onToggleComplete;
  final ValueChanged<StudyTask> onTapTask;
  final ValueChanged<StudyTask> onEditTask;
  final ValueChanged<StudyTask> onDeleteTask;
  final VoidCallback onAddTask;
  final ValueChanged<StudyTask>? onStartStudy;
  final ValueChanged<StudyTask>? onReschedule;
  final List<ClassSchedule>? schedules;
  final List<ClassScheduleOccurrence>? occurrences;
  final PlanTab? initialTab;
  final ValueChanged<ClassSchedule>? onAddSchedule;
  final ValueChanged<ClassSchedule>? onEditSchedule;
  final ValueChanged<ClassSchedule>? onDeleteSchedule;
  final void Function(ClassSchedule schedule, bool isActive)?
  onToggleScheduleActive;
  final Future<void> Function({
    required List<ClassSchedule> schedules,
    required List<Subject> newSubjects,
  })?
  onImportSchedules;
  final Future<void> Function({
    required List<ClassScheduleOccurrence> occurrences,
    required List<Subject> newSubjects,
  })?
  onImportOccurrences;
  final Future<void> Function({
    required List<StudyTask> tasksToInsert,
    List<String>? taskIdsToDelete,
  })?
  onSaveExamPlanTasks;
  final TimetableAiService? aiService;
  final List<ScheduledStudySession>? scheduledSessions;
  final Future<SmartTimetableConfirmResult> Function(
    List<ProposedStudySession> sessions,
    bool replaceExistingSmartPlanned,
  )?
  onConfirmSmartTimetable;
  final ValueChanged<ScheduledStudySession>? onDeleteScheduledSession;
  final ValueChanged<ScheduledStudySession>? onStartStudyFromScheduled;
  final int dailyStudyLimitMinutes;
  final StudyAvailabilityConfig? studyAvailabilityConfig;
  final List<PersonalTimeBlock>? personalTimeBlocks;
  final VoidCallback? onOpenAiAssistant;
  final DateTime? Function()? nowProvider;
  final OllamaChatProvider? ollamaProvider;

  const PlanScreen({
    super.key,
    required this.tasks,
    this.subjects,
    this.sessions,
    required this.onToggleComplete,
    required this.onTapTask,
    required this.onEditTask,
    required this.onDeleteTask,
    required this.onAddTask,
    this.onStartStudy,
    this.onReschedule,
    this.schedules,
    this.occurrences,
    this.initialTab,
    this.onAddSchedule,
    this.onEditSchedule,
    this.onDeleteSchedule,
    this.onToggleScheduleActive,
    this.onImportSchedules,
    this.onImportOccurrences,
    this.onSaveExamPlanTasks,
    this.aiService,
    this.scheduledSessions,
    this.onConfirmSmartTimetable,
    this.onDeleteScheduledSession,
    this.onStartStudyFromScheduled,
    this.dailyStudyLimitMinutes = 240,
    this.studyAvailabilityConfig,
    this.personalTimeBlocks,
    this.onOpenAiAssistant,
    this.nowProvider,
    this.ollamaProvider,
  });

  @override
  State<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends State<PlanScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';

  // Tab chế độ xem: Lịch, Công việc hoặc Lịch học tuần
  late PlanTab _selectedTab;

  // Trạng thái Lịch cá nhân trung tâm (Phase 7A)
  CalendarViewMode _calendarViewMode = CalendarViewMode.week;
  DateTime _selectedDate = DateTime.now();
  bool _showClassSchedules = true;
  bool _showTasks = true;
  bool _showDeadlines = true;
  Set<String> _selectedSubjectIds = {};
  final Set<String> _expandedPastDays = {};
  final PersonalCalendarService _calendarService =
      const PersonalCalendarService();

  // Lọc theo ngày trong tuần của lịch học (null = Tất cả, 1 = T2.. 7 = CN)
  int? _selectedDayOfWeekFilter;

  // Lọc theo trạng thái: null = Tất cả, hoặc TaskStatus cụ thể
  TaskStatus? _filterStatus;

  bool _isOpeningSmartPlan = false;

  // Lọc theo môn học: null = Tất cả môn, hoặc subjectId cụ thể
  String? _filterSubjectId;

  // Sắp xếp: Mặc định là hạn chót gần nhất
  TaskSortOption _sortOption = TaskSortOption.deadlineNearest;

  @override
  void initState() {
    super.initState();
    _selectedTab =
        widget.initialTab ??
        (widget.schedules != null ? PlanTab.calendar : PlanTab.tasks);
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _openSmartTimetableFlow() async {
    if (_isOpeningSmartPlan) return;
    _isOpeningSmartPlan = true;
    try {
      final availability = widget.studyAvailabilityConfig;
      final setupResult = await showDialog<SmartTimetableSetupResult>(
        context: context,
        builder: (ctx) => SmartTimetableSetupDialog(
          candidateTasks: widget.tasks,
          initialMaxDailyMinutes:
              availability?.maxDailyStudyMinutes ??
              widget.dailyStudyLimitMinutes,
        ),
      );
      if (setupResult == null || !mounted) return;

      final effectiveConfig = availability == null
          ? setupResult.config
          : SmartSchedulingConfig(
              horizonDays: setupResult.config.horizonDays,
              maxDailyStudyMinutes: setupResult.config.maxDailyStudyMinutes,
              preferredSessionMinutes:
                  setupResult.config.preferredSessionMinutes,
              minSessionMinutes: setupResult.config.minSessionMinutes,
              maxSessionMinutes: setupResult.config.maxSessionMinutes,
              breakGapMinutes: availability.breakGapMinutes,
              studyWindows: availability.toActiveStudyWindows(),
              allowedWeekdays: availability.allowedWeekdays,
            );

      final plannerService = ExamPilotAiAssistantService(
        ollamaProvider: widget.ollamaProvider ?? OllamaChatProvider(),
      );
      final planned = await plannerService.generateProposalWithAdvice(
        tasks: setupResult.selectedTasks,
        studySessions: widget.sessions ?? const [],
        fixedSchedules: widget.schedules ?? const [],
        occurrences: widget.occurrences ?? const [],
        confirmedScheduledSessions: widget.scheduledSessions ?? const [],
        personalTimeBlocks: widget.personalTimeBlocks ?? const [],
        config: effectiveConfig,
        now: widget.nowProvider?.call(),
      );
      final proposal = planned.proposal;
      final qwenAdvice = planned.aiAdvice;
      if (!mounted) return;

      final confirmResult = await showDialog<SmartTimetableConfirmResult>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => SmartTimetablePreviewDialog(
          initialProposal: proposal,
          config: effectiveConfig,
          selectedTasks: setupResult.selectedTasks,
          fixedSchedules: widget.schedules ?? const [],
          occurrences: widget.occurrences ?? const [],
          allTasks: widget.tasks,
          confirmedSessions: widget.scheduledSessions ?? const [],
          studySessions: widget.sessions ?? const [],
          nowProvider: widget.nowProvider,
          aiAdvice: qwenAdvice,
          onConfirm: (sessions, replaceOld) async {
            if (widget.onConfirmSmartTimetable != null) {
              return await widget.onConfirmSmartTimetable!(
                sessions,
                replaceOld,
              );
            }
            return const SmartTimetableConfirmResult(
              succeeded: false,
              savedCount: 0,
              message: 'Chưa kết nối bộ lưu trữ Lịch thông minh.',
            );
          },
        ),
      );

      if (confirmResult != null && confirmResult.succeeded && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(confirmResult.message),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      _isOpeningSmartPlan = false;
    }
  }

  Future<void> _openMakeupFlow(ScheduledStudySession missedSession) async {
    final linkedTask = missedSession.taskId == null
        ? null
        : widget.tasks.where((t) => t.id == missedSession.taskId).firstOrNull;
    final subjectName =
        (widget.subjects ?? const [])
            .where((s) => s.id == missedSession.subjectId)
            .map((s) => s.name)
            .firstOrNull ??
        'Môn học';

    final config =
        widget.studyAvailabilityConfig?.toSchedulingConfig(horizonDays: 7) ??
        SmartSchedulingConfig(
          horizonDays: 7,
          maxDailyStudyMinutes: widget.dailyStudyLimitMinutes,
        );
    const progressService = ScheduledSessionProgressService();
    final proposal = progressService.generateMakeupProposal(
      missedOrPartialSession: missedSession,
      linkedTask: linkedTask,
      subjectName: subjectName,
      studySessions: widget.sessions ?? const [],
      fixedSchedules: widget.schedules ?? const [],
      occurrences: widget.occurrences ?? const [],
      allTasks: widget.tasks,
      confirmedScheduledSessions: widget.scheduledSessions ?? const [],
      config: config,
      now: widget.nowProvider?.call(),
    );

    if (!mounted) return;
    final confirmResult = await showDialog<SmartTimetableConfirmResult>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => SmartTimetablePreviewDialog(
        initialProposal: proposal,
        config: config,
        selectedTasks: linkedTask != null ? [linkedTask] : const [],
        fixedSchedules: widget.schedules ?? const [],
        occurrences: widget.occurrences ?? const [],
        allTasks: widget.tasks,
        confirmedSessions: widget.scheduledSessions ?? const [],
        studySessions: widget.sessions ?? const [],
        nowProvider: widget.nowProvider,
        onConfirm: (sessions, replaceOld) async {
          if (widget.onConfirmSmartTimetable != null) {
            return await widget.onConfirmSmartTimetable!(sessions, replaceOld);
          }
          return const SmartTimetableConfirmResult(
            succeeded: false,
            savedCount: 0,
            message: 'Chưa kết nối bộ lưu trữ Lịch thông minh.',
          );
        },
      ),
    );

    if (confirmResult != null && confirmResult.succeeded && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(confirmResult.message),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  void _goToPreviousPeriod() {
    setState(() {
      switch (_calendarViewMode) {
        case CalendarViewMode.day:
          _selectedDate = _selectedDate.subtract(const Duration(days: 1));
          break;
        case CalendarViewMode.week:
          _selectedDate = _selectedDate.subtract(const Duration(days: 7));
          break;
        case CalendarViewMode.month:
          _selectedDate = DateTime(
            _selectedDate.year,
            _selectedDate.month - 1,
            _selectedDate.day.clamp(1, 28),
          );
          break;
      }
    });
  }

  void _goToNextPeriod() {
    setState(() {
      switch (_calendarViewMode) {
        case CalendarViewMode.day:
          _selectedDate = _selectedDate.add(const Duration(days: 1));
          break;
        case CalendarViewMode.week:
          _selectedDate = _selectedDate.add(const Duration(days: 7));
          break;
        case CalendarViewMode.month:
          _selectedDate = DateTime(
            _selectedDate.year,
            _selectedDate.month + 1,
            _selectedDate.day.clamp(1, 28),
          );
          break;
      }
    });
  }

  String _getPeriodRangeText() {
    switch (_calendarViewMode) {
      case CalendarViewMode.day:
        final weekday = _selectedDate.weekday == 7
            ? 'Chủ Nhật'
            : 'Thứ ${_selectedDate.weekday + 1}';
        final dayStr = _selectedDate.day.toString().padLeft(2, '0');
        final monthStr = _selectedDate.month.toString().padLeft(2, '0');
        return '$weekday, $dayStr/$monthStr/${_selectedDate.year}';
      case CalendarViewMode.week:
        final monday = _selectedDate.subtract(
          Duration(days: _selectedDate.weekday - 1),
        );
        final sunday = monday.add(const Duration(days: 6));
        final mDay = monday.day.toString().padLeft(2, '0');
        final mMonth = monday.month.toString().padLeft(2, '0');
        final sDay = sunday.day.toString().padLeft(2, '0');
        final sMonth = sunday.month.toString().padLeft(2, '0');
        return 'Tuần $mDay/$mMonth - $sDay/$sMonth/${sunday.year}';
      case CalendarViewMode.month:
        return 'Tháng ${_selectedDate.month}/${_selectedDate.year}';
    }
  }

  Color _getSubjectColor(String subjectId, String subjectName) {
    if (widget.subjects != null) {
      for (final s in widget.subjects!) {
        if (s.id == subjectId || s.name == subjectName) {
          return s.color;
        }
      }
    }
    return AppColors.primary;
  }

  void _clearAllFilters() {
    setState(() {
      _searchController.clear();
      _searchQuery = '';
      _filterStatus = null;
      _filterSubjectId = null;
    });
  }

  void _openAddScheduleDialog() {
    showDialog(
      context: context,
      builder: (ctx) => ScheduleFormDialog(
        subjects: widget.subjects ?? const [],
        existingSchedules: widget.schedules ?? const [],
        onSave: (newSchedule) {
          widget.onAddSchedule?.call(newSchedule);
        },
      ),
    );
  }

  void _openImportScheduleDialog() {
    showDialog(
      context: context,
      builder: (ctx) => TimetableImportDialog(
        subjects: widget.subjects ?? const [],
        existingSchedules: widget.schedules ?? const [],
        onImport: ({required schedules, required newSubjects}) async {
          if (widget.onImportSchedules != null) {
            await widget.onImportSchedules!(
              schedules: schedules,
              newSubjects: newSubjects,
            );
          }
        },
      ),
    );
  }

  void _openImageImportScheduleDialog() {
    showDialog(
      context: context,
      builder: (ctx) => ImageTimetableImportDialog(
        subjects: widget.subjects ?? const [],
        existingSchedules: widget.schedules ?? const [],
        onImportOccurrences: widget.onImportOccurrences,
        onImport: ({required schedules, required newSubjects}) async {
          if (widget.onImportSchedules != null) {
            await widget.onImportSchedules!(
              schedules: schedules,
              newSubjects: newSubjects,
            );
          }
        },
      ),
    );
  }

  void _openImageImportExamDialog() {
    showDialog(
      context: context,
      builder: (ctx) => ImageExamImportDialog(
        subjects: widget.subjects ?? const [],
        onImportOccurrences:
            ({required occurrences, required newSubjects}) async {
              if (widget.onImportOccurrences != null) {
                await widget.onImportOccurrences!(
                  occurrences: occurrences,
                  newSubjects: newSubjects,
                );
              }
            },
      ),
    );
  }

  void _openAiExamPlanDialog({String? preselectedSubjectId}) {
    showDialog(
      context: context,
      builder: (ctx) => AiExamPlanDialog(
        occurrences: widget.occurrences ?? const [],
        schedules: widget.schedules ?? const [],
        tasks: widget.tasks,
        subjects: widget.subjects ?? const [],
        aiService: widget.aiService,
        initialSubjectId: preselectedSubjectId,
        onSaveTasks: ({required tasksToInsert, taskIdsToDelete}) async {
          if (widget.onSaveExamPlanTasks != null) {
            await widget.onSaveExamPlanTasks!(
              tasksToInsert: tasksToInsert,
              taskIdsToDelete: taskIdsToDelete,
            );
          }
        },
      ),
    );
  }

  void _openEditScheduleDialog(ClassSchedule schedule) {
    showDialog(
      context: context,
      builder: (ctx) => ScheduleFormDialog(
        initialSchedule: schedule,
        subjects: widget.subjects ?? const [],
        existingSchedules: widget.schedules ?? const [],
        onSave: (updatedSchedule) {
          widget.onEditSchedule?.call(updatedSchedule);
        },
      ),
    );
  }

  void _confirmDeleteSchedule(ClassSchedule schedule) {
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: ctx.surfaceColor,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Text(
          'Xác nhận xóa',
          style: TextStyle(
            fontSize: 18,
            fontWeight: FontWeight.bold,
            color: ctx.textPrimaryColor,
          ),
        ),
        content: Text(
          'Bạn có chắc chắn muốn xóa lịch học môn "${schedule.subjectName}" (${schedule.dayOfWeekText} ${schedule.timeRangeText}) không?',
          style: TextStyle(
            fontSize: 14,
            color: ctx.textSecondaryColor,
            height: 1.4,
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Hủy'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.error),
            onPressed: () {
              Navigator.of(ctx).pop();
              widget.onDeleteSchedule?.call(schedule);
            },
            child: const Text('Xóa'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final query = _searchQuery.trim().toLowerCase();

    // 1. Chuẩn hóa danh sách môn học phục vụ bộ lọc môn và tra cứu tên môn
    final availableSubjects = <_SubjectFilterItem>[];
    final subjectNameMap = <String, String>{};

    if (widget.subjects != null && widget.subjects!.isNotEmpty) {
      for (final s in widget.subjects!) {
        availableSubjects.add(
          _SubjectFilterItem(id: s.id, name: s.name, color: s.color),
        );
        subjectNameMap[s.id] = s.name;
      }
    } else {
      // Fallback từ các task hiện tại nếu không truyền danh sách subjects
      final seenIds = <String>{};
      for (final t in widget.tasks) {
        if (!seenIds.contains(t.subjectId)) {
          seenIds.add(t.subjectId);
          availableSubjects.add(
            _SubjectFilterItem(
              id: t.subjectId,
              name: t.subject,
              color: AppColors.primary,
            ),
          );
        }
        subjectNameMap[t.subjectId] = t.subject;
      }
    }

    // 2. Lọc danh sách công việc kết hợp tìm kiếm + trạng thái + môn học
    final filteredTasks = widget.tasks.where((task) {
      // Điều kiện tìm kiếm không phân biệt hoa thường theo: tên công việc, mô tả/ghi chú, tên môn học
      if (query.isNotEmpty) {
        final title = task.title.toLowerCase();
        final notes = task.notes.toLowerCase();
        final reviewNotes = (task.reviewNotes ?? '').toLowerCase();

        final subjectFromTask = task.subject.toLowerCase();
        final mappedSubjectName = (subjectNameMap[task.subjectId] ?? '')
            .toLowerCase();

        final titleMatch = title.contains(query);
        final notesMatch = notes.contains(query) || reviewNotes.contains(query);
        final subjectMatch =
            subjectFromTask.contains(query) ||
            mappedSubjectName.contains(query);

        if (!titleMatch && !notesMatch && !subjectMatch) return false;
      }

      // Ẩn công việc quá hạn đã chuyển vào Kho công việc quá hạn
      if (task.isArchivedOverdue) {
        return false;
      }

      // Ẩn task đã lưu trữ do quá hạn trên 7 ngày khỏi danh sách công việc đang hoạt động
      if (task.isArchivedOverdue) {
        return false;
      }

      // Điều kiện trạng thái
      if (_filterStatus != null && task.status != _filterStatus) {
        return false;
      }

      // Điều kiện môn học (hỗ trợ so khớp qua subjectId hoặc tên môn tương thích)
      if (_filterSubjectId != null) {
        if (task.subjectId != _filterSubjectId &&
            task.subject != _filterSubjectId) {
          return false;
        }
      }

      return true;
    }).toList();

    // Hàm phụ trợ so sánh hạn chót có xử lý null nhất quán (công việc không hạn chót xếp sau)
    int compareDeadlines(DateTime? a, DateTime? b, {bool ascending = true}) {
      if (a == null && b == null) return 0;
      if (a == null) return 1;
      if (b == null) return -1;
      return ascending ? a.compareTo(b) : b.compareTo(a);
    }

    // 3. Sắp xếp danh sách công việc sau khi lọc (Deterministic & Stable Sort)
    filteredTasks.sort((a, b) {
      int comparison = 0;
      switch (_sortOption) {
        case TaskSortOption.deadlineNearest:
          comparison = compareDeadlines(
            a.deadline,
            b.deadline,
            ascending: true,
          );
          break;
        case TaskSortOption.deadlineFurthest:
          comparison = compareDeadlines(
            a.deadline,
            b.deadline,
            ascending: false,
          );
          break;
        case TaskSortOption.priorityHighToLow:
          comparison = b.priority.index.compareTo(a.priority.index);
          if (comparison == 0) {
            comparison = compareDeadlines(
              a.deadline,
              b.deadline,
              ascending: true,
            );
          }
          break;
        case TaskSortOption.priorityLowToHigh:
          comparison = a.priority.index.compareTo(b.priority.index);
          if (comparison == 0) {
            comparison = compareDeadlines(
              a.deadline,
              b.deadline,
              ascending: true,
            );
          }
          break;
        case TaskSortOption.status:
          // Sắp xếp trạng thái: Chưa làm (todo) -> Đang làm (inProgress) -> Hoàn thành (completed)
          comparison = a.status.index.compareTo(b.status.index);
          if (comparison == 0) {
            // Khi cùng trạng thái, ưu tiên cao hơn lên trước
            comparison = b.priority.index.compareTo(a.priority.index);
            if (comparison == 0) {
              comparison = compareDeadlines(
                a.deadline,
                b.deadline,
                ascending: true,
              );
            }
          }
          break;
      }

      // Tie-breaker ổn định cuối cùng: so sánh theo tiêu đề rồi đến id
      if (comparison != 0) return comparison;
      final titleComp = a.title.compareTo(b.title);
      if (titleComp != 0) return titleComp;
      return a.id.compareTo(b.id);
    });

    final hasActiveFilter =
        query.isNotEmpty || _filterStatus != null || _filterSubjectId != null;

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: ListView(
        padding: const EdgeInsets.only(
          left: 16,
          top: 16,
          right: 16,
          bottom: 88,
        ),
        children: [
          // Thanh trạng thái & Menu thao tác phụ (Phase 7A.3 - Bỏ tiêu đề trùng với AppBar)
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Expanded(
                child: Text(
                  _selectedTab == PlanTab.calendar
                      ? _getPeriodRangeText()
                      : (_selectedTab == PlanTab.tasks
                            ? (hasActiveFilter
                                  ? 'Hiển thị ${filteredTasks.length}/${widget.tasks.length} công việc'
                                  : 'Quản lý ${widget.tasks.length} công việc & hạn nộp')
                            : 'Thời khóa biểu ${widget.schedules?.length ?? 0} lịch học theo tuần'),
                  style: TextStyle(
                    color: context.textSecondaryColor,
                    fontSize: 13,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
              const SizedBox(width: 8),

              // Actions menu cho Tab tương ứng
              if (_selectedTab == PlanTab.calendar)
                _buildCalendarHeaderActions(context)
              else if (_selectedTab == PlanTab.tasks)
                PopupMenuButton<TaskSortOption>(
                  tooltip: 'Sắp xếp danh sách',
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  initialValue: _sortOption,
                  onSelected: (option) {
                    setState(() => _sortOption = option);
                  },
                  itemBuilder: (context) => TaskSortOption.values.map((option) {
                    final isSelected = _sortOption == option;
                    return PopupMenuItem<TaskSortOption>(
                      value: option,
                      child: Row(
                        children: [
                          Icon(
                            option.icon,
                            size: 18,
                            color: isSelected
                                ? AppColors.primary
                                : context.textSecondaryColor,
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              option.label,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: isSelected
                                    ? FontWeight.bold
                                    : FontWeight.normal,
                                color: isSelected
                                    ? AppColors.primary
                                    : context.textPrimaryColor,
                              ),
                            ),
                          ),
                          if (isSelected)
                            const Icon(
                              Icons.check_rounded,
                              size: 16,
                              color: AppColors.primary,
                            ),
                        ],
                      ),
                    );
                  }).toList(),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 7,
                    ),
                    decoration: BoxDecoration(
                      color: context.surfaceColor,
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(color: context.borderColor),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _sortOption.icon,
                          size: 16,
                          color: AppColors.primary,
                        ),
                        const SizedBox(width: 6),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 130),
                          child: Text(
                            _sortOption.label,
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.primary,
                            ),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Icon(
                          Icons.keyboard_arrow_down_rounded,
                          size: 18,
                          color: context.textSecondaryColor,
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),

          const SizedBox(height: 14),

          // Bộ chuyển đổi giữa 2 Tab con: Lịch và Công việc (Phase 7A)
          SizedBox(
            width: double.infinity,
            child: SegmentedButton<PlanTab>(
              key: const ValueKey('plan_tab_segmented_button'),
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
              ),
              segments: [
                const ButtonSegment(
                  value: PlanTab.calendar,
                  label: Text('Lịch'),
                  icon: Icon(Icons.calendar_month_rounded, size: 16),
                ),
                ButtonSegment(
                  value: PlanTab.tasks,
                  label: Text('Công việc (${widget.tasks.length})'),
                  icon: const Icon(
                    Icons.check_circle_outline_rounded,
                    size: 16,
                  ),
                ),
              ],
              selected: {
                _selectedTab == PlanTab.schedules
                    ? PlanTab.calendar
                    : _selectedTab,
              },
              onSelectionChanged: (set) =>
                  setState(() => _selectedTab = set.first),
            ),
          ),
          const SizedBox(height: 14),

          if (_selectedTab == PlanTab.calendar)
            _buildCalendarView(context)
          else if (_selectedTab == PlanTab.schedules)
            _buildWeeklyScheduleView(context)
          else ...[
            // Thanh tìm kiếm theo thời gian thực (Real-time Search)
            TextField(
              controller: _searchController,
              onChanged: (val) {
                setState(() {
                  _searchQuery = val;
                });
              },
              style: TextStyle(fontSize: 14, color: context.textPrimaryColor),
              decoration: InputDecoration(
                hintText: 'Tìm theo tên việc, môn học, ghi chú...',
                hintStyle: const TextStyle(
                  color: AppColors.textMuted,
                  fontSize: 13,
                ),
                prefixIcon: Icon(
                  Icons.search_rounded,
                  color: context.textSecondaryColor,
                  size: 20,
                ),
                suffixIcon: _searchQuery.isNotEmpty
                    ? IconButton(
                        icon: Icon(
                          Icons.clear_rounded,
                          color: context.textSecondaryColor,
                          size: 18,
                        ),
                        onPressed: () {
                          _searchController.clear();
                          setState(() => _searchQuery = '');
                        },
                      )
                    : null,
                filled: true,
                fillColor: context.surfaceColor,
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: context.borderColor),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: context.borderColor),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(
                    color: AppColors.primary,
                    width: 1.5,
                  ),
                ),
              ),
            ),

            const SizedBox(height: 12),

            // Nhóm bộ lọc Trạng thái (Tất cả, Chưa làm, Đang làm, Hoàn thành)
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  _buildStatusChip('Tất cả', _filterStatus == null, () {
                    setState(() => _filterStatus = null);
                  }),
                  const SizedBox(width: 8),
                  _buildStatusChip(
                    'Chưa làm',
                    _filterStatus == TaskStatus.todo,
                    () => setState(() => _filterStatus = TaskStatus.todo),
                  ),
                  const SizedBox(width: 8),
                  _buildStatusChip(
                    'Đang làm',
                    _filterStatus == TaskStatus.inProgress,
                    () => setState(() => _filterStatus = TaskStatus.inProgress),
                  ),
                  const SizedBox(width: 8),
                  _buildStatusChip(
                    'Hoàn thành',
                    _filterStatus == TaskStatus.completed,
                    () => setState(() => _filterStatus = TaskStatus.completed),
                  ),
                ],
              ),
            ),

            // Nhóm bộ lọc Môn học (Nếu có môn học)
            if (availableSubjects.isNotEmpty) ...[
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    Text(
                      'Môn: ',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: context.textSecondaryColor,
                      ),
                    ),
                    _buildSubjectChip(
                      'Tất cả môn',
                      _filterSubjectId == null,
                      null,
                      () => setState(() => _filterSubjectId = null),
                    ),
                    const SizedBox(width: 6),
                    ...availableSubjects.map(
                      (subj) => Padding(
                        padding: const EdgeInsets.only(right: 6),
                        child: _buildSubjectChip(
                          subj.name,
                          _filterSubjectId == subj.id,
                          subj.color,
                          () => setState(() {
                            _filterSubjectId = (_filterSubjectId == subj.id)
                                ? null
                                : subj.id;
                          }),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],

            const SizedBox(height: 16),

            // Danh sách công việc hoặc Trạng thái rỗng
            if (filteredTasks.isEmpty)
              _buildEmptyState(
                hasActiveFilter: hasActiveFilter,
                isQueryEmpty: query.isEmpty,
              )
            else ...[
              ...filteredTasks.map(
                (task) => TaskCard(
                  task: task,
                  accumulatedStudySeconds: widget.sessions
                      ?.where(
                        (s) =>
                            s.taskId == task.id &&
                            s.status == StudySessionStatus.completed,
                      )
                      .fold<int>(0, (sum, s) => sum + s.verifiedStudySeconds),
                  onToggleComplete: (_) => widget.onToggleComplete(task),
                  onTap: () => widget.onTapTask(task),
                  onEdit: () => widget.onEditTask(task),
                  onDelete: () => widget.onDeleteTask(task),
                  onStartStudy: widget.onStartStudy != null
                      ? () => widget.onStartStudy!(task)
                      : null,
                  onReschedule: widget.onReschedule != null
                      ? () => widget.onReschedule!(task)
                      : null,
                ),
              ),
              const SizedBox(height: 20),
            ],
          ],
        ],
      ),
    );
  }

  Widget _buildWeeklyScheduleView(BuildContext context) {
    final allSchedules = widget.schedules ?? const <ClassSchedule>[];
    final filtered = _selectedDayOfWeekFilter == null
        ? allSchedules
        : allSchedules
              .where((s) => s.dayOfWeek == _selectedDayOfWeekFilter)
              .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Thanh công cụ: Tiêu đề danh sách & Nút thêm
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Lịch học cố định',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: context.textPrimaryColor,
                  ),
                ),
                Text(
                  'Lặp lại hàng tuần & kích hoạt chuông báo',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondaryColor,
                  ),
                ),
              ],
            ),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                OutlinedButton.icon(
                  key: const ValueKey('import_schedule_button'),
                  icon: const Icon(Icons.upload_file_rounded, size: 18),
                  label: const Text('Nhập file'),
                  onPressed: _openImportScheduleDialog,
                ),
                OutlinedButton.icon(
                  key: const ValueKey('import_image_schedule_button'),
                  icon: const Icon(Icons.document_scanner_rounded, size: 18),
                  label: const Text('Nhập từ ảnh'),
                  onPressed: _openImageImportScheduleDialog,
                ),
                FilledButton.icon(
                  key: const ValueKey('add_schedule_button'),
                  icon: const Icon(Icons.add, size: 18),
                  label: const Text('Thêm lịch'),
                  onPressed: _openAddScheduleDialog,
                ),
              ],
            ),
          ],
        ),
        const SizedBox(height: 14),

        // Bộ lọc ngày trong tuần: Tất cả, T2..CN
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _buildDayChip('Tất cả', null),
              const SizedBox(width: 6),
              _buildDayChip('T2', 1),
              const SizedBox(width: 6),
              _buildDayChip('T3', 2),
              const SizedBox(width: 6),
              _buildDayChip('T4', 3),
              const SizedBox(width: 6),
              _buildDayChip('T5', 4),
              const SizedBox(width: 6),
              _buildDayChip('T6', 5),
              const SizedBox(width: 6),
              _buildDayChip('T7', 6),
              const SizedBox(width: 6),
              _buildDayChip('CN', 7),
            ],
          ),
        ),
        const SizedBox(height: 16),

        if (filtered.isEmpty)
          _buildEmptyScheduleState()
        else
          ...filtered.map((schedule) => _buildScheduleCard(context, schedule)),
      ],
    );
  }

  Widget _buildDayChip(String label, int? dayValue) {
    final isSelected = _selectedDayOfWeekFilter == dayValue;
    return ChoiceChip(
      key: ValueKey('day_filter_${dayValue ?? 'all'}'),
      label: Text(label, style: const TextStyle(fontSize: 12)),
      selected: isSelected,
      onSelected: (_) {
        setState(() {
          _selectedDayOfWeekFilter = dayValue;
        });
      },
    );
  }

  Widget _buildScheduleCard(BuildContext context, ClassSchedule schedule) {
    Subject? subject;
    if (widget.subjects != null) {
      for (final s in widget.subjects!) {
        if (s.id == schedule.subjectId) {
          subject = s;
          break;
        }
      }
    }
    final subjectColor = subject?.color ?? AppColors.primary;

    return Container(
      key: ValueKey('schedule_card_${schedule.id}'),
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: schedule.isActive
              ? context.borderColor
              : context.borderColor.withValues(alpha: 0.5),
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              // Thanh màu nhận diện môn học bên trái
              Container(
                width: 5,
                color: schedule.isActive
                    ? subjectColor
                    : context.textSecondaryColor.withValues(alpha: 0.3),
              ),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: subjectColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              schedule.dayOfWeekText,
                              style: TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.bold,
                                color: subjectColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Text(
                              schedule.subjectName,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.bold,
                                color: schedule.isActive
                                    ? context.textPrimaryColor
                                    : context.textSecondaryColor,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          Switch(
                            key: ValueKey('schedule_switch_${schedule.id}'),
                            value: schedule.isActive,
                            onChanged: (val) {
                              widget.onToggleScheduleActive?.call(
                                schedule,
                                val,
                              );
                            },
                          ),
                          PopupMenuButton<String>(
                            key: ValueKey('schedule_menu_${schedule.id}'),
                            icon: Icon(
                              Icons.more_vert_rounded,
                              size: 20,
                              color: context.textSecondaryColor,
                            ),
                            onSelected: (action) {
                              if (action == 'edit') {
                                _openEditScheduleDialog(schedule);
                              } else if (action == 'delete') {
                                _confirmDeleteSchedule(schedule);
                              }
                            },
                            itemBuilder: (ctx) => [
                              const PopupMenuItem(
                                value: 'edit',
                                child: Row(
                                  children: [
                                    Icon(Icons.edit_rounded, size: 18),
                                    SizedBox(width: 8),
                                    Text('Chỉnh sửa'),
                                  ],
                                ),
                              ),
                              const PopupMenuItem(
                                value: 'delete',
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.delete_outline_rounded,
                                      size: 18,
                                      color: AppColors.error,
                                    ),
                                    SizedBox(width: 8),
                                    Text(
                                      'Xóa',
                                      style: TextStyle(color: AppColors.error),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        children: [
                          Icon(
                            Icons.access_time_rounded,
                            size: 15,
                            color: context.textSecondaryColor,
                          ),
                          const SizedBox(width: 5),
                          Text(
                            schedule.timeRangeText,
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: context.textPrimaryColor,
                            ),
                          ),
                          if (schedule.location.isNotEmpty) ...[
                            const SizedBox(width: 14),
                            Icon(
                              Icons.location_on_outlined,
                              size: 15,
                              color: context.textSecondaryColor,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                schedule.location,
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: context.textSecondaryColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ],
                      ),
                      if (schedule.teacher.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Row(
                          children: [
                            Icon(
                              Icons.person_outline_rounded,
                              size: 15,
                              color: context.textSecondaryColor,
                            ),
                            const SizedBox(width: 4),
                            Expanded(
                              child: Text(
                                'GV: ${schedule.teacher}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.textSecondaryColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ],
                        ),
                      ],
                      if (schedule.notes.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          schedule.notes,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondaryColor,
                            fontStyle: FontStyle.italic,
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildEmptyScheduleState() {
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: context.primaryContainerColor,
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.calendar_month_rounded,
              size: 40,
              color: AppColors.primary,
            ),
          ),
          const SizedBox(height: 16),
          Text(
            'Chưa có lịch học nào',
            style: TextStyle(
              fontSize: 16,
              fontWeight: FontWeight.bold,
              color: context.textPrimaryColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            'Thêm lịch học cố định theo tuần để nhận thông báo và chuông báo thức trước giờ học.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: context.textSecondaryColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 18),
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('empty_schedule_import_button'),
                onPressed: _openImportScheduleDialog,
                icon: const Icon(Icons.upload_file_rounded, size: 18),
                label: const Text('Nhập Excel/CSV'),
              ),
              OutlinedButton.icon(
                key: const ValueKey('empty_schedule_import_image_button'),
                onPressed: _openImageImportScheduleDialog,
                icon: const Icon(Icons.document_scanner_rounded, size: 18),
                label: const Text('Nhập từ ảnh'),
              ),
              FilledButton.icon(
                key: const ValueKey('empty_schedule_add_button'),
                onPressed: _openAddScheduleDialog,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Thêm lịch học tuần'),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState({
    required bool hasActiveFilter,
    required bool isQueryEmpty,
  }) {
    // Trường hợp 1: Không có công việc nào trong toàn bộ ứng dụng
    if (widget.tasks.isEmpty) {
      return Container(
        padding: const EdgeInsets.symmetric(vertical: 44, horizontal: 20),
        decoration: BoxDecoration(
          color: context.surfaceColor,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: context.borderColor),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: context.primaryContainerColor,
                shape: BoxShape.circle,
              ),
              child: const Icon(
                Icons.calendar_today_rounded,
                size: 40,
                color: AppColors.primary,
              ),
            ),
            const SizedBox(height: 16),
            Text(
              'Chưa có công việc học tập nào',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Lập kế hoạch các bài học, bài tập để theo dõi tiến độ và ôn tập hiệu quả.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                color: context.textSecondaryColor,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton.icon(
              onPressed: widget.onAddTask,
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Tạo công việc đầu tiên'),
            ),
          ],
        ),
      );
    }

    // Trường hợp 2: Có công việc nhưng bộ lọc / tìm kiếm không tìm thấy kết quả
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 40, horizontal: 20),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: context.surfaceMutedColor,
              shape: BoxShape.circle,
            ),
            child: Icon(
              isQueryEmpty
                  ? Icons.filter_alt_off_rounded
                  : Icons.search_off_rounded,
              size: 38,
              color: AppColors.textMuted,
            ),
          ),
          const SizedBox(height: 14),
          Text(
            isQueryEmpty
                ? 'Không có công việc thuộc bộ lọc đã chọn'
                : 'Không tìm thấy kết quả phù hợp',
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.bold,
              color: context.textPrimaryColor,
            ),
          ),
          const SizedBox(height: 6),
          Text(
            isQueryEmpty
                ? 'Thử thay đổi bộ lọc trạng thái hoặc môn học để xem các công việc khác.'
                : 'Thử kiểm tra lỗi chính tả hoặc xóa từ khóa tìm kiếm.',
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 13,
              color: context.textSecondaryColor,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: _clearAllFilters,
            icon: const Icon(Icons.restart_alt_rounded, size: 18),
            label: const Text('Xóa tất cả bộ lọc & tìm kiếm'),
          ),
        ],
      ),
    );
  }

  Widget _buildStatusChip(
    String label,
    bool isSelected,
    VoidCallback onSelected,
  ) {
    return FilterChip(
      label: Text(label),
      selected: isSelected,
      onSelected: (_) => onSelected(),
      selectedColor: context.primaryContainerColor,
      checkmarkColor: AppColors.primary,
      labelStyle: TextStyle(
        fontSize: 13,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
        color: isSelected
            ? (context.isDark ? AppColors.primaryLight : AppColors.primary)
            : context.textPrimaryColor,
      ),
      side: BorderSide(
        color: isSelected ? AppColors.primary : context.borderColor,
        width: 1,
      ),
    );
  }

  Widget _buildSubjectChip(
    String label,
    bool isSelected,
    Color? dotColor,
    VoidCallback onSelected,
  ) {
    return ActionChip(
      avatar: dotColor != null
          ? Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            )
          : (isSelected
                ? const Icon(
                    Icons.check_rounded,
                    size: 16,
                    color: AppColors.primary,
                  )
                : null),
      label: Text(label),
      onPressed: onSelected,
      backgroundColor: isSelected
          ? context.primaryContainerColor
          : context.surfaceColor,
      side: BorderSide(
        color: isSelected ? AppColors.primary : context.borderColor,
        width: 1,
      ),
      labelStyle: TextStyle(
        fontSize: 12,
        fontWeight: isSelected ? FontWeight.w600 : FontWeight.w500,
        color: isSelected
            ? (context.isDark ? AppColors.primaryLight : AppColors.primary)
            : context.textSecondaryColor,
      ),
    );
  }

  // --- CÁC PHƯƠNG THỨC XÂY DỰNG GIAO DIỆN LỊCH CÁ NHÂN (PHASE 7A & 7A.2) ---

  void _openSubjectFilterModal(BuildContext context) {
    final available = widget.subjects ?? const <Subject>[];
    if (available.isEmpty) return;

    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: context.surfaceColor,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (modalCtx, setModalState) {
            return SafeArea(
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 12,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        margin: const EdgeInsets.only(bottom: 12),
                        decoration: BoxDecoration(
                          color: context.borderSubtleColor,
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Text(
                          'Lọc theo môn học',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.bold,
                            color: context.textPrimaryColor,
                          ),
                        ),
                        IconButton(
                          icon: const Icon(Icons.close_rounded, size: 20),
                          onPressed: () => Navigator.pop(modalCtx),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            setModalState(() {
                              _selectedSubjectIds = available
                                  .map((s) => s.id)
                                  .toSet();
                            });
                          },
                          child: const Text('Chọn tất cả'),
                        ),
                        const SizedBox(width: 8),
                        TextButton(
                          onPressed: () {
                            setModalState(() {
                              _selectedSubjectIds.clear();
                            });
                          },
                          child: const Text('Bỏ chọn tất cả'),
                        ),
                      ],
                    ),
                    const Divider(height: 12),
                    ConstrainedBox(
                      constraints: BoxConstraints(
                        maxHeight: MediaQuery.of(context).size.height * 0.45,
                      ),
                      child: ListView.builder(
                        shrinkWrap: true,
                        itemCount: available.length,
                        itemBuilder: (c, idx) {
                          final subj = available[idx];
                          final isChecked = _selectedSubjectIds.contains(
                            subj.id,
                          );
                          return CheckboxListTile(
                            contentPadding: EdgeInsets.zero,
                            value: isChecked,
                            onChanged: (val) {
                              setModalState(() {
                                if (val == true) {
                                  _selectedSubjectIds.add(subj.id);
                                } else {
                                  _selectedSubjectIds.remove(subj.id);
                                }
                              });
                            },
                            title: Row(
                              children: [
                                Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: subj.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Text(
                                    subj.name,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: isChecked
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                      color: context.textPrimaryColor,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    const SizedBox(height: 12),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton(
                        onPressed: () {
                          Navigator.pop(modalCtx);
                          setState(() {});
                        },
                        child: Text(
                          _selectedSubjectIds.isEmpty
                              ? 'Hiển thị tất cả môn'
                              : 'Áp dụng (${_selectedSubjectIds.length} môn)',
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  String _getRemainingDaysText(DateTime deadline) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(deadline.year, deadline.month, deadline.day);
    final diff = target.difference(today).inDays;
    if (diff < 0) {
      return 'Đã quá hạn ${-diff} ngày';
    } else if (diff == 0) {
      return 'Đến hạn hôm nay';
    } else if (diff == 1) {
      return 'Còn 1 ngày đến hạn';
    } else {
      return 'Còn $diff ngày đến hạn';
    }
  }

  Widget _buildMonthTaskCard(BuildContext context, CalendarEvent event) {
    final task = event.originalItem as StudyTask?;
    final deadline = task?.deadline ?? event.date;
    final remainingText = _getRemainingDaysText(deadline);

    final isOverdue =
        DateTime(deadline.year, deadline.month, deadline.day).isBefore(
          DateTime(
            DateTime.now().year,
            DateTime.now().month,
            DateTime.now().day,
          ),
        ) &&
        !event.isCompleted;

    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isOverdue
              ? AppColors.error.withValues(alpha: 0.5)
              : context.borderColor,
        ),
      ),
      color: isOverdue
          ? AppColors.errorContainer.withValues(alpha: 0.15)
          : context.surfaceColor,
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Checkbox(
              value: event.isCompleted,
              onChanged: (val) {
                if (task != null) widget.onToggleComplete(task);
              },
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              visualDensity: VisualDensity.compact,
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Wrap(
                    spacing: 6,
                    runSpacing: 4,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: event.isCompleted
                              ? context.surfaceMutedColor
                              : (isOverdue
                                    ? AppColors.errorContainer
                                    : context.primaryContainerColor),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          event.isCompleted
                              ? 'Đã hoàn thành'
                              : (isOverdue ? 'Quá hạn' : 'Chưa hoàn thành'),
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.bold,
                            color: event.isCompleted
                                ? context.textSecondaryColor
                                : (isOverdue
                                      ? AppColors.error
                                      : AppColors.primary),
                          ),
                        ),
                      ),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.surfaceMutedColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          event.subjectName,
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textSecondaryColor,
                          ),
                        ),
                      ),
                      if (remainingText.isNotEmpty)
                        Text(
                          remainingText,
                          style: TextStyle(
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                            color: isOverdue
                                ? AppColors.error
                                : context.textSecondaryColor,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  InkWell(
                    onTap: () {
                      if (task != null) widget.onTapTask(task);
                    },
                    child: Text(
                      event.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.bold,
                        color: event.isCompleted
                            ? context.textSecondaryColor
                            : context.textPrimaryColor,
                        decoration: event.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            if (widget.onStartStudy != null &&
                task != null &&
                !event.isCompleted)
              IconButton(
                tooltip: 'Bắt đầu học',
                icon: const Icon(
                  Icons.play_circle_fill_rounded,
                  color: AppColors.primary,
                  size: 26,
                ),
                visualDensity: VisualDensity.compact,
                onPressed: () => widget.onStartStudy!(task),
              ),
          ],
        ),
      ),
    );
  }

  Widget _buildCalendarHeaderActions(BuildContext context) {
    return PopupMenuButton<String>(
      key: const ValueKey('calendar_add_menu_button'),
      tooltip: 'Thêm mục mới',
      icon: Container(
        padding: const EdgeInsets.all(7),
        decoration: BoxDecoration(
          color: AppColors.primary,
          borderRadius: BorderRadius.circular(10),
        ),
        child: const Icon(Icons.add, size: 20, color: Colors.white),
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      onSelected: (action) {
        switch (action) {
          case 'add_task':
            widget.onAddTask();
            break;
          case 'add_schedule':
            _openAddScheduleDialog();
            break;
          case 'import_image':
            _openImageImportScheduleDialog();
            break;
          case 'import_exam_image':
            _openImageImportExamDialog();
            break;
          case 'generate_exam_plan':
            _openAiExamPlanDialog();
            break;
          case 'import_file':
            _openImportScheduleDialog();
            break;
        }
      },
      itemBuilder: (ctx) => [
        const PopupMenuItem(
          value: 'add_task',
          child: Row(
            children: [
              Icon(Icons.add_task_rounded, size: 18, color: AppColors.primary),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Thêm công việc mới',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'add_schedule',
          child: Row(
            children: [
              Icon(
                Icons.calendar_today_rounded,
                size: 18,
                color: AppColors.primary,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Thêm lịch học tuần',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuDivider(),
        const PopupMenuItem(
          value: 'import_image',
          child: Row(
            children: [
              Icon(
                Icons.document_scanner_rounded,
                size: 18,
                color: AppColors.primaryHover,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Nhập TKB từ ảnh (Gemma AI)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'import_exam_image',
          child: Row(
            children: [
              Icon(
                Icons.assignment_turned_in_rounded,
                size: 18,
                color: Colors.amber,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Nhập lịch thi từ ảnh (Gemma AI)',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'generate_exam_plan',
          child: Row(
            children: [
              Icon(Icons.auto_awesome_rounded, size: 18, color: Colors.purple),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'AI lập kế hoạch ôn thi',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
        const PopupMenuItem(
          value: 'import_file',
          child: Row(
            children: [
              Icon(
                Icons.upload_file_rounded,
                size: 18,
                color: AppColors.primaryHover,
              ),
              SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Nhập TKB từ Excel/CSV',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildDateNavigationBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: context.borderColor),
      ),
      child: Row(
        children: [
          IconButton(
            tooltip: 'Khoảng thời gian trước',
            icon: const Icon(Icons.chevron_left_rounded),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: _goToPreviousPeriod,
          ),
          Expanded(
            child: InkWell(
              onTap: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _selectedDate,
                  firstDate: DateTime.now().subtract(const Duration(days: 365)),
                  lastDate: DateTime.now().add(const Duration(days: 365 * 2)),
                );
                if (picked != null) {
                  setState(() => _selectedDate = picked);
                }
              },
              borderRadius: BorderRadius.circular(8),
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
                child: Center(
                  child: Text(
                    _getPeriodRangeText(),
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.bold,
                      color: context.textPrimaryColor,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    textAlign: TextAlign.center,
                  ),
                ),
              ),
            ),
          ),
          IconButton(
            tooltip: 'Khoảng thời gian sau',
            icon: const Icon(Icons.chevron_right_rounded),
            visualDensity: VisualDensity.compact,
            constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
            padding: EdgeInsets.zero,
            onPressed: _goToNextPeriod,
          ),
          const SizedBox(width: 4),
          TextButton.icon(
            style: TextButton.styleFrom(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              visualDensity: VisualDensity.compact,
            ),
            onPressed: () {
              setState(() => _selectedDate = DateTime.now());
            },
            icon: const Icon(Icons.today_rounded, size: 15),
            label: const Text('Hôm nay', style: TextStyle(fontSize: 12)),
          ),
        ],
      ),
    );
  }

  Widget _buildCalendarView(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 1. Thanh điều hướng ngày & nút Hôm nay
        _buildDateNavigationBar(context),
        const SizedBox(height: 12),

        // 2. Chuyển đổi chế độ xem: Tuần, Tháng, Ngày
        SizedBox(
          width: double.infinity,
          child: SegmentedButton<CalendarViewMode>(
            showSelectedIcon: false,
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            segments: const [
              ButtonSegment(value: CalendarViewMode.week, label: Text('Tuần')),
              ButtonSegment(
                value: CalendarViewMode.month,
                label: Text('Tháng'),
              ),
              ButtonSegment(value: CalendarViewMode.day, label: Text('Ngày')),
            ],
            selected: {_calendarViewMode},
            onSelectionChanged: (set) =>
                setState(() => _calendarViewMode = set.first),
          ),
        ),
        const SizedBox(height: 12),

        // 3. Thanh bộ lọc sự kiện
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              FilterChip(
                avatar: const Icon(Icons.school_rounded, size: 16),
                label: const Text('Thời khóa biểu'),
                selected: _showClassSchedules,
                onSelected: (val) => setState(() => _showClassSchedules = val),
              ),
              const SizedBox(width: 8),
              FilterChip(
                avatar: const Icon(Icons.task_alt_rounded, size: 16),
                label: const Text('Công việc'),
                selected: _showTasks,
                onSelected: (val) => setState(() => _showTasks = val),
              ),
              const SizedBox(width: 8),
              FilterChip(
                avatar: const Icon(Icons.flag_rounded, size: 16),
                label: const Text('Hạn chót'),
                selected: _showDeadlines,
                onSelected: (val) => setState(() => _showDeadlines = val),
              ),
              if (widget.subjects != null && widget.subjects!.isNotEmpty) ...[
                const SizedBox(width: 8),
                FilterChip(
                  key: const ValueKey('calendar_subject_filter_chip'),
                  avatar: const Icon(Icons.tune_rounded, size: 16),
                  label: Text(
                    _selectedSubjectIds.isEmpty
                        ? 'Lọc môn học'
                        : 'Môn học (${_selectedSubjectIds.length})',
                  ),
                  selected: _selectedSubjectIds.isNotEmpty,
                  onSelected: (_) => _openSubjectFilterModal(context),
                  deleteIcon: _selectedSubjectIds.isNotEmpty
                      ? const Icon(Icons.close_rounded, size: 14)
                      : null,
                  onDeleted: _selectedSubjectIds.isNotEmpty
                      ? () => setState(() => _selectedSubjectIds.clear())
                      : null,
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),

        // 3b. Khu vực Lịch thông minh (G9.0.3 & G9.0.4)
        SmartTimetableSection(
          scheduledSessions: widget.scheduledSessions ?? const [],
          tasks: widget.tasks,
          subjects: widget.subjects ?? const [],
          studySessions: widget.sessions ?? const [],
          onCreateSmartPlan: _openSmartTimetableFlow,
          onDeleteScheduledSession: widget.onDeleteScheduledSession,
          onStartStudyFromScheduled: widget.onStartStudyFromScheduled,
          onMakeupScheduledSession: _openMakeupFlow,
          nowProvider: widget.nowProvider,
        ),

        // 4. Nội dung theo View mode
        if (_calendarViewMode == CalendarViewMode.week)
          _buildWeekView(context)
        else if (_calendarViewMode == CalendarViewMode.month)
          _buildMonthView(context)
        else
          _buildDayView(context),
      ],
    );
  }

  Widget _buildClassScheduleCard(BuildContext context, CalendarEvent event) {
    final isExam = event.type == CalendarEventType.examSchedule;
    final subColor = _getSubjectColor(event.subjectId, event.subjectName);
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(
          color: isExam
              ? Colors.amber.withValues(alpha: 0.8)
              : subColor.withValues(alpha: 0.5),
          width: isExam ? 1.8 : 1.5,
        ),
      ),
      color: isExam
          ? Colors.amber.withValues(alpha: 0.08)
          : subColor.withValues(alpha: 0.08),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Wrap(
              spacing: 6,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                if (isExam)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.amber.withValues(alpha: 0.2),
                      borderRadius: BorderRadius.circular(4),
                      border: Border.all(color: Colors.amber, width: 0.8),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.assignment_turned_in_rounded,
                          size: 11,
                          color: Colors.amber,
                        ),
                        SizedBox(width: 3),
                        Text(
                          'Lịch thi',
                          style: TextStyle(
                            fontSize: 10,
                            color: Colors.amber,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: isExam ? Colors.amber[800] : subColor,
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    event.startTime != null &&
                            event.endTime != null &&
                            event.endTime!.isNotEmpty
                        ? '${event.startTime} - ${event.endTime}'
                        : (event.startTime != null &&
                                  event.startTime!.isNotEmpty
                              ? 'Từ ${event.startTime}'
                              : (isExam ? 'Giờ thi' : 'Lịch học')),
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (event.startPeriod != null && event.endPeriod != null)
                  Text(
                    'Tiết ${event.startPeriod}-${event.endPeriod}',
                    style: TextStyle(
                      fontSize: 11.5,
                      color: context.textSecondaryColor,
                    ),
                  ),
                if (event.isOccurrence && !isExam)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.blue.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Theo ngày',
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.blue,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                if (event.isOverride)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.orange.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Đã đổi',
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.orange,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                if (event.isCancelled)
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.red.withValues(alpha: 0.15),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: const Text(
                      'Báo nghỉ',
                      style: TextStyle(
                        fontSize: 10,
                        color: Colors.red,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              event.title,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
                decoration: event.isCancelled
                    ? TextDecoration.lineThrough
                    : null,
              ),
            ),
            const SizedBox(height: 4),
            Wrap(
              spacing: 12,
              runSpacing: 4,
              children: [
                if (event.location.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.location_on_outlined,
                        size: 14,
                        color: context.textSecondaryColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          event.location,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondaryColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                if (event.teacher.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.person_outline_rounded,
                        size: 14,
                        color: context.textSecondaryColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          'GV: ${event.teacher}',
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondaryColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                if (event.notes.isNotEmpty)
                  Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.notes_rounded,
                        size: 14,
                        color: context.textSecondaryColor,
                      ),
                      const SizedBox(width: 4),
                      Flexible(
                        child: Text(
                          event.notes,
                          style: TextStyle(
                            fontSize: 12,
                            color: context.textSecondaryColor,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
              ],
            ),
            if (isExam && !event.isCancelled) ...[
              const SizedBox(height: 8),
              Align(
                alignment: Alignment.centerRight,
                child: OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 4,
                    ),
                    foregroundColor: Colors.purple,
                    side: const BorderSide(color: Colors.purple, width: 1),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8),
                    ),
                  ),
                  icon: const Icon(Icons.auto_awesome_rounded, size: 14),
                  label: const Text(
                    'Lập kế hoạch ôn',
                    style: TextStyle(
                      fontSize: 11.5,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  onPressed: () => _openAiExamPlanDialog(
                    preselectedSubjectId: event.subjectId,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildStudyTaskCard(BuildContext context, CalendarEvent event) {
    final task = event.originalItem is StudyTask
        ? event.originalItem as StudyTask
        : null;
    final scheduledSession = event.originalItem is ScheduledStudySession
        ? event.originalItem as ScheduledStudySession
        : null;
    return Card(
      elevation: 0,
      margin: const EdgeInsets.only(bottom: 8),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: BorderSide(color: context.borderColor),
      ),
      color: context.surfaceColor,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () {
          if (task != null) {
            widget.onTapTask(task);
          } else if (scheduledSession != null) {
            widget.onStartStudyFromScheduled?.call(scheduledSession);
          }
        },
        child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (scheduledSession != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2, right: 6),
                  child: Icon(
                    event.isCompleted
                        ? Icons.check_circle_rounded
                        : Icons.auto_awesome_rounded,
                    color: event.isCompleted
                        ? AppColors.success
                        : AppColors.primary,
                    size: 20,
                  ),
                )
              else
                Checkbox(
                  value: event.isCompleted,
                  onChanged: (val) {
                    if (task != null) widget.onToggleComplete(task);
                  },
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
              const SizedBox(width: 6),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (event.startTime != null && event.endTime != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.primaryContainer,
                              borderRadius: BorderRadius.circular(4),
                            ),
                            child: Text(
                              '${event.startTime} - ${event.endTime}',
                              style: const TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: AppColors.primary,
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: context.surfaceMutedColor,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Text(
                            event.subjectName,
                            style: TextStyle(
                              fontSize: 11,
                              color: context.textSecondaryColor,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Text(
                      event.title,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                        color: event.isCompleted
                            ? context.textSecondaryColor
                            : context.textPrimaryColor,
                        decoration: event.isCompleted
                            ? TextDecoration.lineThrough
                            : null,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.onStartStudy != null &&
                  task != null &&
                  !event.isCompleted)
                IconButton(
                  tooltip: 'Bắt đầu học',
                  icon: const Icon(
                    Icons.play_circle_fill_rounded,
                    color: AppColors.primary,
                    size: 28,
                  ),
                  onPressed: () => widget.onStartStudy!(task),
                ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildDeadlineBanner(
    BuildContext context,
    List<CalendarEvent> deadlineEvents,
  ) {
    if (deadlineEvents.isEmpty) return const SizedBox.shrink();
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.errorContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.4)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.warning_amber_rounded,
                size: 18,
                color: AppColors.error,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  'Hạn chót hôm nay (${deadlineEvents.length})',
                  style: const TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.bold,
                    color: AppColors.error,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...deadlineEvents.map((ev) {
            final task = ev.originalItem as StudyTask?;
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(
                children: [
                  Checkbox(
                    value: ev.isCompleted,
                    onChanged: (val) {
                      if (task != null) widget.onToggleComplete(task);
                    },
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    visualDensity: VisualDensity.compact,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: InkWell(
                      onTap: () {
                        if (task != null) widget.onTapTask(task);
                      },
                      child: Text(
                        '${ev.subjectName}: ${ev.title}',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: ev.isCompleted
                              ? context.textSecondaryColor
                              : context.textPrimaryColor,
                          decoration: ev.isCompleted
                              ? TextDecoration.lineThrough
                              : null,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                  ),
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildWeekView(BuildContext context) {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final todayKey = PersonalCalendarService.formatDateKey(now);
    final monday = _selectedDate.subtract(
      Duration(days: _selectedDate.weekday - 1),
    );

    return Column(
      children: List.generate(7, (index) {
        final dayDate = monday.add(Duration(days: index));
        final dayKey = PersonalCalendarService.formatDateKey(dayDate);
        final dateOnly = DateTime(dayDate.year, dayDate.month, dayDate.day);
        final isToday = dayKey == todayKey;
        final isPastDay = dateOnly.isBefore(today);
        final isExpanded = _expandedPastDays.contains(dayKey);

        final dayEvents = _calendarService.getEventsForDate(
          date: dayDate,
          fixedSchedules: widget.schedules ?? const [],
          occurrences: widget.occurrences ?? const [],
          tasks: widget.tasks,
          scheduledSessions: widget.scheduledSessions ?? const [],
          subjects: widget.subjects ?? const [],
          showClassSchedules: _showClassSchedules,
          showTasks: _showTasks,
          showDeadlines: _showDeadlines,
          filterSubjectIds: _selectedSubjectIds.isEmpty
              ? null
              : _selectedSubjectIds,
        );

        final deadlines = dayEvents
            .where((e) => e.type == CalendarEventType.taskDeadline)
            .toList();
        final scheduledItems = dayEvents
            .where((e) => e.type != CalendarEventType.taskDeadline)
            .toList();

        final dayWeekdayText = dayDate.weekday == 7
            ? 'Chủ Nhật'
            : 'Thứ ${dayDate.weekday + 1}';
        final dayDateText =
            '${dayDate.day.toString().padLeft(2, '0')}/${dayDate.month.toString().padLeft(2, '0')}';

        // 1. Quá khứ và chưa mở rộng -> Thu gọn thành dòng ngắn gọn
        if (isPastDay && !isExpanded) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: context.surfaceMutedColor.withValues(alpha: 0.6),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: context.borderSubtleColor),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                setState(() => _expandedPastDays.add(dayKey));
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '$dayWeekdayText, $dayDateText',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.textSecondaryColor,
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Flexible(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: context.surfaceColor,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: Text(
                          '${dayEvents.length} mục (Đã qua)',
                          style: TextStyle(
                            fontSize: 11,
                            color: context.textSecondaryColor,
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Xem lại',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondaryColor,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Icon(
                      Icons.expand_more_rounded,
                      size: 16,
                      color: context.textSecondaryColor,
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // 2. Ngày không có lịch (hôm nay hoặc tương lai) -> Dòng gọn nhẹ, không card lớn
        if (!isPastDay && dayEvents.isEmpty) {
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            decoration: BoxDecoration(
              color: isToday
                  ? context.primaryContainerColor.withValues(alpha: 0.35)
                  : context.surfaceColor,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(
                color: isToday ? AppColors.primary : context.borderColor,
                width: isToday ? 1.5 : 1.0,
              ),
            ),
            child: InkWell(
              borderRadius: BorderRadius.circular(10),
              onTap: () {
                setState(() {
                  _selectedDate = dayDate;
                  _calendarViewMode = CalendarViewMode.day;
                });
              },
              child: Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 10,
                ),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        '$dayWeekdayText, $dayDateText',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: isToday
                              ? FontWeight.bold
                              : FontWeight.w600,
                          color: isToday
                              ? AppColors.primary
                              : context.textPrimaryColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (isToday) ...[
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 5,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: AppColors.primary,
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: const Text(
                          'Hôm nay',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 9.5,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 8),
                    Text(
                      'Không có lịch',
                      style: TextStyle(
                        fontSize: 12,
                        color: context.textSecondaryColor,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        }

        // 3. Ngày có sự kiện hoặc ngày quá khứ đã được mở rộng -> Card chi tiết
        return Container(
          margin: const EdgeInsets.only(bottom: 12),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isToday ? AppColors.primary : context.borderColor,
              width: isToday ? 1.5 : 1.0,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header ngày
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: isToday
                      ? context.primaryContainerColor
                      : context.surfaceMutedColor,
                  borderRadius: const BorderRadius.vertical(
                    top: Radius.circular(13),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: InkWell(
                        onTap: () {
                          setState(() {
                            _selectedDate = dayDate;
                            _calendarViewMode = CalendarViewMode.day;
                          });
                        },
                        child: Row(
                          children: [
                            Flexible(
                              child: Text(
                                '$dayWeekdayText, $dayDateText',
                                style: TextStyle(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: isToday
                                      ? AppColors.primary
                                      : context.textPrimaryColor,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (isToday) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: AppColors.primary,
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'Hôm nay',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ),
                            ],
                            const SizedBox(width: 6),
                            Text(
                              '${dayEvents.length} mục',
                              style: TextStyle(
                                fontSize: 11.5,
                                color: context.textSecondaryColor,
                              ),
                            ),
                            const SizedBox(width: 2),
                            Icon(
                              Icons.chevron_right_rounded,
                              size: 16,
                              color: context.textSecondaryColor,
                            ),
                          ],
                        ),
                      ),
                    ),
                    if (isPastDay && isExpanded)
                      IconButton(
                        icon: const Icon(Icons.expand_less_rounded, size: 18),
                        tooltip: 'Thu gọn ngày đã qua',
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        constraints: const BoxConstraints(
                          minWidth: 28,
                          minHeight: 28,
                        ),
                        onPressed: () {
                          setState(() => _expandedPastDays.remove(dayKey));
                        },
                      ),
                  ],
                ),
              ),

              Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (deadlines.isNotEmpty)
                      _buildDeadlineBanner(context, deadlines),
                    if (scheduledItems.isEmpty && deadlines.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Center(
                          child: Text(
                            'Không có lịch học hoặc công việc',
                            style: TextStyle(
                              fontSize: 12,
                              color: context.textSecondaryColor,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ),
                      )
                    else
                      ...scheduledItems.map((event) {
                        if (event.type == CalendarEventType.classSchedule ||
                            event.type == CalendarEventType.examSchedule) {
                          return _buildClassScheduleCard(context, event);
                        } else {
                          return _buildStudyTaskCard(context, event);
                        }
                      }),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }

  Widget _buildDayView(BuildContext context) {
    final now = DateTime.now();
    final isToday =
        PersonalCalendarService.formatDateKey(_selectedDate) ==
        PersonalCalendarService.formatDateKey(now);

    final events = _calendarService.getEventsForDate(
      date: _selectedDate,
      fixedSchedules: widget.schedules ?? const [],
      occurrences: widget.occurrences ?? const [],
      tasks: widget.tasks,
      scheduledSessions: widget.scheduledSessions ?? const [],
      subjects: widget.subjects ?? const [],
      showClassSchedules: _showClassSchedules,
      showTasks: _showTasks,
      showDeadlines: _showDeadlines,
      filterSubjectIds: _selectedSubjectIds.isEmpty
          ? null
          : _selectedSubjectIds,
    );

    final deadlines = events
        .where((e) => e.type == CalendarEventType.taskDeadline)
        .toList();
    final scheduled = events
        .where((e) => e.type != CalendarEventType.taskDeadline)
        .toList();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Banner Deadlines / Cả ngày (nếu có)
        if (deadlines.isNotEmpty) _buildDeadlineBanner(context, deadlines),

        // Timeline theo từng giờ từ 06:00 đến 22:00
        Container(
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderColor),
          ),
          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 10),
          child: Column(
            children: List.generate(17, (idx) {
              final hour = idx + 6; // 6:00 to 22:00
              final hourStr = '${hour.toString().padLeft(2, '0')}:00';
              final hourEvents = scheduled.where((ev) {
                if (ev.startTime == null) return false;
                final sMin = ev.startMinutes;
                return sMin >= hour * 60 && sMin < (hour + 1) * 60;
              }).toList();

              final isCurrentHour = isToday && now.hour == hour;

              return Column(
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Cột giờ bên trái
                      SizedBox(
                        width: 48,
                        child: Text(
                          hourStr,
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            color: isCurrentHour
                                ? AppColors.primary
                                : context.textSecondaryColor,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Nội dung sự kiện trong khung giờ
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            if (isCurrentHour) ...[
                              Row(
                                children: [
                                  Container(
                                    width: 8,
                                    height: 8,
                                    decoration: const BoxDecoration(
                                      color: Colors.red,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  const Expanded(
                                    child: Divider(
                                      color: Colors.red,
                                      thickness: 1.5,
                                      height: 8,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  Text(
                                    '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}',
                                    style: const TextStyle(
                                      color: Colors.red,
                                      fontSize: 10,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                            ],
                            if (hourEvents.isNotEmpty)
                              ...hourEvents.map((ev) {
                                if (ev.type ==
                                        CalendarEventType.classSchedule ||
                                    ev.type == CalendarEventType.examSchedule) {
                                  return _buildClassScheduleCard(context, ev);
                                } else {
                                  return _buildStudyTaskCard(context, ev);
                                }
                              })
                            else
                              const SizedBox(height: 28),
                          ],
                        ),
                      ),
                    ],
                  ),
                  Divider(height: 12, color: context.borderSubtleColor),
                ],
              );
            }),
          ),
        ),
      ],
    );
  }

  Widget _buildMonthView(BuildContext context) {
    final year = _selectedDate.year;
    final month = _selectedDate.month;
    final firstDayOfMonth = DateTime(year, month, 1);
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leadingBlanks = (firstDayOfMonth.weekday - 1); // 1=Mon -> 0 blanks

    final indicators = _calendarService.getDateIndicatorsForMonth(
      year: year,
      month: month,
      fixedSchedules: widget.schedules ?? const [],
      occurrences: widget.occurrences ?? const [],
      tasks: widget.tasks,
      scheduledSessions: widget.scheduledSessions ?? const [],
      subjects: widget.subjects ?? const [],
      showClassSchedules: _showClassSchedules,
      showTasks: _showTasks,
      showDeadlines: _showDeadlines,
      filterSubjectIds: _selectedSubjectIds.isEmpty
          ? null
          : _selectedSubjectIds,
    );

    final selectedKey = PersonalCalendarService.formatDateKey(_selectedDate);
    final todayKey = PersonalCalendarService.formatDateKey(DateTime.now());

    final selectedDayEvents = _calendarService.getEventsForDate(
      date: _selectedDate,
      fixedSchedules: widget.schedules ?? const [],
      occurrences: widget.occurrences ?? const [],
      tasks: widget.tasks,
      scheduledSessions: widget.scheduledSessions ?? const [],
      subjects: widget.subjects ?? const [],
      showClassSchedules: _showClassSchedules,
      showTasks: _showTasks,
      showDeadlines: _showDeadlines,
      filterSubjectIds: _selectedSubjectIds.isEmpty
          ? null
          : _selectedSubjectIds,
    );

    return Column(
      children: [
        // Bảng lịch tháng
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            children: [
              // Header thứ T2 - CN
              Row(
                children: const ['T2', 'T3', 'T4', 'T5', 'T6', 'T7', 'CN'].map((
                  d,
                ) {
                  return Expanded(
                    child: Center(
                      child: Text(
                        d,
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.textMuted,
                        ),
                      ),
                    ),
                  );
                }).toList(),
              ),
              const SizedBox(height: 8),
              const Divider(height: 1),
              const SizedBox(height: 8),

              // Grid các ngày
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: leadingBlanks + daysInMonth,
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 7,
                  mainAxisSpacing: 6,
                  crossAxisSpacing: 6,
                  childAspectRatio: 1.0,
                ),
                itemBuilder: (context, index) {
                  if (index < leadingBlanks) {
                    return const SizedBox.shrink();
                  }
                  final dayNumber = index - leadingBlanks + 1;
                  final dayDate = DateTime(year, month, dayNumber);
                  final dayKey = PersonalCalendarService.formatDateKey(dayDate);
                  final isSelected = dayKey == selectedKey;
                  final isToday = dayKey == todayKey;
                  final ind =
                      indicators[dayKey] ?? const CalendarDayIndicator();

                  Color? cellBg;
                  Border cellBorder;
                  TextStyle numStyle;

                  if (isSelected && isToday) {
                    cellBg = context.primaryContainerColor;
                    cellBorder = Border.all(
                      color: AppColors.primary,
                      width: 2.2,
                    );
                    numStyle = const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    );
                  } else if (isSelected) {
                    cellBg = context.surfaceColor;
                    cellBorder = Border.all(
                      color: AppColors.primary,
                      width: 2.0,
                    );
                    numStyle = const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    );
                  } else if (isToday) {
                    cellBg = context.primaryContainerColor.withValues(
                      alpha: 0.5,
                    );
                    cellBorder = Border.all(
                      color: AppColors.primary.withValues(alpha: 0.5),
                      width: 1.0,
                    );
                    numStyle = const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.bold,
                      color: AppColors.primary,
                    );
                  } else {
                    cellBg = null;
                    cellBorder = Border.all(
                      color: Colors.transparent,
                      width: 1.0,
                    );
                    numStyle = TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                      color: context.textPrimaryColor,
                    );
                  }

                  return InkWell(
                    onTap: () {
                      setState(() => _selectedDate = dayDate);
                    },
                    borderRadius: BorderRadius.circular(8),
                    child: Container(
                      decoration: BoxDecoration(
                        color: cellBg,
                        borderRadius: BorderRadius.circular(8),
                        border: cellBorder,
                      ),
                      child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text('$dayNumber', style: numStyle),
                          const SizedBox(height: 3),
                          // Chấm chỉ báo
                          Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (ind.hasExam)
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Colors.deepOrange,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              if (ind.hasSchedule)
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: AppColors.primary,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              if (ind.hasTask)
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: Colors.amber,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                              if (ind.hasDeadline)
                                Container(
                                  width: 4,
                                  height: 4,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 1,
                                  ),
                                  decoration: const BoxDecoration(
                                    color: AppColors.error,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),

        const SizedBox(height: 14),

        // Chi tiết sự kiện của ngày được chọn
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: context.surfaceColor,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: context.borderColor),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  Expanded(
                    child: Text(
                      'Sự kiện ngày ${_selectedDate.day.toString().padLeft(2, '0')}/${_selectedDate.month.toString().padLeft(2, '0')}',
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.bold,
                        color: context.textPrimaryColor,
                      ),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  TextButton.icon(
                    style: TextButton.styleFrom(
                      visualDensity: VisualDensity.compact,
                    ),
                    onPressed: () {
                      setState(() => _calendarViewMode = CalendarViewMode.day);
                    },
                    icon: const Icon(Icons.view_day_rounded, size: 16),
                    label: const Text(
                      'Xem ngày',
                      style: TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              if (selectedDayEvents.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Center(
                    child: Text(
                      'Không có sự kiện nào trong ngày này',
                      style: TextStyle(
                        fontSize: 13,
                        color: context.textSecondaryColor,
                        fontStyle: FontStyle.italic,
                      ),
                    ),
                  ),
                )
              else
                ...selectedDayEvents.map((event) {
                  if (event.type == CalendarEventType.classSchedule ||
                      event.type == CalendarEventType.examSchedule) {
                    return _buildClassScheduleCard(context, event);
                  } else if (event.type == CalendarEventType.studyTask) {
                    return _buildStudyTaskCard(context, event);
                  } else {
                    return _buildMonthTaskCard(context, event);
                  }
                }),
            ],
          ),
        ),
      ],
    );
  }
}

class _SubjectFilterItem {
  final String id;
  final String name;
  final Color color;

  const _SubjectFilterItem({
    required this.id,
    required this.name,
    required this.color,
  });
}
