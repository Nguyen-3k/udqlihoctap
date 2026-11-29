import 'package:flutter/material.dart';

import '../models/ai_study_plan_model.dart';
import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../models/task_priority.dart';
import '../models/task_status.dart';
import '../services/ai/timetable_ai_service.dart';
import '../services/exam_study_plan_service.dart';
import '../theme/app_colors.dart';

/// Hộp thoại AI hỗ trợ lập kế hoạch ôn thi (Phase 7C).
///
/// Các bước hoạt động:
/// 1. Lựa chọn môn thi, số buổi ôn mong muốn và ghi chú trọng tâm.
/// 2. Ứng dụng tự động quét khung giờ trống và gọi Gemini AI phân bổ lịch ôn.
/// 3. Xem trước, tinh chỉnh từng buổi (sửa ngày, giờ, xóa buổi, phát hiện xung đột).
/// 4. Xác nhận và lưu các buổi học dưới dạng StudyTask vào cơ sở dữ liệu.
class AiExamPlanDialog extends StatefulWidget {
  final List<ClassScheduleOccurrence> occurrences;
  final List<ClassSchedule> schedules;
  final List<StudyTask> tasks;
  final List<Subject> subjects;
  final TimetableAiService? aiService;
  final ExamStudyPlanService? planService;
  final String? initialSubjectId;
  final Future<void> Function({
    required List<StudyTask> tasksToInsert,
    List<String>? taskIdsToDelete,
  })
  onSaveTasks;

  const AiExamPlanDialog({
    super.key,
    required this.occurrences,
    required this.schedules,
    required this.tasks,
    required this.subjects,
    this.aiService,
    this.planService,
    this.initialSubjectId,
    required this.onSaveTasks,
  });

  @override
  State<AiExamPlanDialog> createState() => _AiExamPlanDialogState();
}

class _AiExamPlanDialogState extends State<AiExamPlanDialog> {
  late final TimetableAiService _aiService;
  late final ExamStudyPlanService _planService;

  // Bước hiện tại: 1 = Thiết lập, 2 = Xem trước & Tinh chỉnh
  int _currentStep = 1;

  // Trạng thái AI Quota
  int? _remainingDailyQuota;
  int _totalDailyLimit = 2;
  bool _isLoadingQuota = false;

  // Danh sách các buổi thi sắp tới
  List<ClassScheduleOccurrence> _upcomingExams = [];

  // Môn thi được người dùng chọn: subjectId -> Thông tin cấu hình
  final Map<String, _SubjectPlanConfig> _selectedConfigs = {};

  // Trạng thái gọi AI
  bool _isGenerating = false;
  String? _errorMessage;
  String? _errorCode;

  // Kết quả sau khi AI đề xuất
  AiStudyPlanResult? _planResult;
  List<ProposedStudySession> _proposedSessions = [];

  // Khóa chống bấm lưu nhiều lần (Anti-duplicate double click lock)
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _aiService = widget.aiService ?? SupabaseTimetableAiService();
    _planService = widget.planService ?? const ExamStudyPlanService();

    _loadUpcomingExams();
    _fetchQuota();
  }

  void _loadUpcomingExams() {
    _upcomingExams = _planService.filterUpcomingExams(widget.occurrences);

    // Mặc định chọn môn được truyền vào (nếu có) hoặc chọn buổi thi đầu tiên
    if (_upcomingExams.isNotEmpty) {
      if (widget.initialSubjectId != null &&
          widget.initialSubjectId!.isNotEmpty) {
        final match = _upcomingExams.firstWhere(
          (e) => e.subjectId == widget.initialSubjectId,
          orElse: () => _upcomingExams.first,
        );
        _selectedConfigs[match.subjectId] = _SubjectPlanConfig(
          exam: match,
          requestedSessions: 3,
        );
      } else {
        final first = _upcomingExams.first;
        _selectedConfigs[first.subjectId] = _SubjectPlanConfig(
          exam: first,
          requestedSessions: 3,
        );
      }
    }
  }

  Future<void> _fetchQuota() async {
    setState(() => _isLoadingQuota = true);
    try {
      final info = await _aiService.getQuotaInfo();
      if (mounted) {
        setState(() {
          _remainingDailyQuota =
              (info['remaining_daily'] as num?)?.toInt() ?? 2;
          _totalDailyLimit = (info['total_daily_limit'] as num?)?.toInt() ?? 2;
          _isLoadingQuota = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _isLoadingQuota = false);
    }
  }

  Subject? _getSubjectById(String id) {
    for (final s in widget.subjects) {
      if (s.id == id) return s;
    }
    return null;
  }

  Color _getSubjectColor(String subjectId) {
    final sub = _getSubjectById(subjectId);
    return sub?.color ?? AppColors.primary;
  }

  int _calculateDaysRemaining(String examDateStr) {
    final examDate = DateTime.tryParse(examDateStr);
    if (examDate == null) return 0;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(examDate.year, examDate.month, examDate.day);
    return target.difference(today).inDays;
  }

  /// Kích hoạt tạo kế hoạch qua AI
  Future<void> _generatePlan({bool forceOffline = false}) async {
    if (_selectedConfigs.isEmpty) {
      setState(() {
        _errorMessage = 'Vui lòng chọn ít nhất một môn thi để lên kế hoạch.';
      });
      return;
    }

    setState(() {
      _isGenerating = true;
      _errorMessage = null;
      _errorCode = null;
    });

    // 1. Xác định ngày bắt đầu và kết thúc để tìm khung giờ trống
    final now = DateTime.now();
    // Bắt đầu từ ngày mai (đảm bảo sinh viên có thời gian chuẩn bị và không dồn sát)
    final startDate = DateTime(
      now.year,
      now.month,
      now.day,
    ).add(const Duration(days: 1));

    // Ngày kết thúc là ngày thi muộn nhất trong các môn được chọn
    DateTime latestExamDate = startDate;
    for (final cfg in _selectedConfigs.values) {
      final d = DateTime.tryParse(cfg.exam.classDate);
      if (d != null && d.isAfter(latestExamDate)) {
        latestExamDate = d;
      }
    }

    // 2. Ứng dụng là nguồn chân lý: Tìm toàn bộ khung giờ trống
    final availableSlots = _planService.findAvailableSlots(
      startDate: startDate,
      endDate: latestExamDate,
      fixedSchedules: widget.schedules,
      occurrences: widget.occurrences,
      existingTasks: widget.tasks,
      slotDurationMinutes: 90,
    );

    if (availableSlots.isEmpty) {
      setState(() {
        _isGenerating = false;
        _errorMessage =
            'Không tìm thấy khung giờ trống nào từ nay đến trước ngày thi. '
            'Vui lòng dọn bớt lịch hoặc điều chỉnh thời khóa biểu để có thời gian ôn thi.';
        _errorCode = 'NO_AVAILABLE_SLOTS';
      });
      return;
    }

    // Chuẩn bị dữ liệu đầu vào cho AI
    final subjectInputs = _selectedConfigs.values.map((cfg) {
      return ExamSubjectInput(
        subjectId: cfg.exam.subjectId,
        subjectName: cfg.exam.subjectName,
        examDate: cfg.exam.classDate,
        examTime: cfg.exam.startTime,
        requestedSessions: cfg.requestedSessions,
        notes: cfg.notes.trim().isNotEmpty ? cfg.notes.trim() : null,
      );
    }).toList();

    AiStudyPlanResult result;

    if (forceOffline) {
      // Chế độ dự phòng ngoại tuyến
      result = _planService.generateFallbackStudyPlan(
        subjects: subjectInputs,
        availableSlots: availableSlots,
        fixedSchedules: widget.schedules,
        occurrences: widget.occurrences,
        existingTasks: widget.tasks,
      );
    } else {
      try {
        result = await _aiService.generateStudyPlan(
          subjects: subjectInputs,
          availableSlots: availableSlots,
          userNotes: _selectedConfigs.values
              .map((c) => c.notes.trim())
              .where((n) => n.isNotEmpty)
              .join('\n'),
        );

        // Cập nhật lại quota sau khi gọi
        _fetchQuota();
      } catch (e) {
        result = AiStudyPlanResult.error(
          'Không thể kết nối đến máy chủ AI: $e',
          errorCode: 'NETWORK_ERROR',
        );
      }
    }

    if (!mounted) return;

    if (!result.success) {
      setState(() {
        _isGenerating = false;
        _errorMessage = result.message ?? 'Không thể tạo kế hoạch ôn thi.';
        _errorCode = result.errorCode;
      });
      return;
    }

    // 3. Sau khi nhận kết quả từ AI, ứng dụng kiểm tra xung đột lại
    final examDates = {
      for (final cfg in _selectedConfigs.values)
        cfg.exam.subjectId: cfg.exam.classDate,
    };

    final validatedSessions = _planService.validateSessions(
      sessions: result.sessions,
      fixedSchedules: widget.schedules,
      occurrences: widget.occurrences,
      existingTasks: widget.tasks,
      subjectExamDates: examDates,
    );

    setState(() {
      _isGenerating = false;
      _planResult = result;
      _proposedSessions = validatedSessions;
      _currentStep = 2; // Chuyển sang bước xem trước
    });
  }

  /// Chỉnh sửa thông tin buổi học đề xuất
  void _editSession(int index, ProposedStudySession session) {
    final titleController = TextEditingController(text: session.title);
    final contentController = TextEditingController(text: session.content);
    String selectedDate = session.date;
    String selectedStartTime = session.startTime;
    String selectedEndTime = session.endTime;

    showDialog<void>(
      context: context,
      builder: (dlgCtx) {
        return StatefulBuilder(
          builder: (ctx, setDlgState) {
            return AlertDialog(
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
              ),
              title: Row(
                children: [
                  Icon(
                    Icons.edit_calendar_rounded,
                    color: _getSubjectColor(session.subjectId),
                    size: 22,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Chỉnh sửa Buổi ${session.sessionNumber}',
                      style: const TextStyle(fontSize: 16),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    TextField(
                      controller: titleController,
                      decoration: const InputDecoration(
                        labelText: 'Tên buổi học *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      controller: contentController,
                      maxLines: 2,
                      decoration: const InputDecoration(
                        labelText: 'Nội dung ôn tập *',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.event, size: 16),
                            label: Text(
                              selectedDate,
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              final d =
                                  DateTime.tryParse(selectedDate) ??
                                  DateTime.now();
                              final picked = await showDatePicker(
                                context: context,
                                initialDate: d,
                                firstDate: DateTime.now(),
                                lastDate: DateTime.now().add(
                                  const Duration(days: 365),
                                ),
                              );
                              if (picked != null) {
                                setDlgState(() {
                                  selectedDate =
                                      ExamStudyPlanService.formatDateKey(
                                        picked,
                                      );
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.access_time, size: 16),
                            label: Text(
                              'Từ $selectedStartTime',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              final parts = selectedStartTime.split(':');
                              final initial = TimeOfDay(
                                hour: int.tryParse(parts[0]) ?? 8,
                                minute: int.tryParse(parts[1]) ?? 0,
                              );
                              final picked = await showTimePicker(
                                context: context,
                                initialTime: initial,
                              );
                              if (picked != null) {
                                setDlgState(() {
                                  selectedStartTime =
                                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                });
                              }
                            },
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: OutlinedButton.icon(
                            icon: const Icon(Icons.access_time, size: 16),
                            label: Text(
                              'Đến $selectedEndTime',
                              style: const TextStyle(fontSize: 12),
                            ),
                            onPressed: () async {
                              final parts = selectedEndTime.split(':');
                              final initial = TimeOfDay(
                                hour: int.tryParse(parts[0]) ?? 10,
                                minute: int.tryParse(parts[1]) ?? 0,
                              );
                              final picked = await showTimePicker(
                                context: context,
                                initialTime: initial,
                              );
                              if (picked != null) {
                                setDlgState(() {
                                  selectedEndTime =
                                      '${picked.hour.toString().padLeft(2, '0')}:${picked.minute.toString().padLeft(2, '0')}';
                                });
                              }
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(dlgCtx),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  onPressed: () {
                    final updated = session.copyWith(
                      title: titleController.text.trim().isNotEmpty
                          ? titleController.text.trim()
                          : session.title,
                      content: contentController.text.trim().isNotEmpty
                          ? contentController.text.trim()
                          : session.content,
                      date: selectedDate,
                      startTime: selectedStartTime,
                      endTime: selectedEndTime,
                    );
                    Navigator.pop(dlgCtx);
                    _updateSessionAndRevalidate(index, updated);
                  },
                  child: const Text('Cập nhật'),
                ),
              ],
            );
          },
        );
      },
    );
  }

  void _updateSessionAndRevalidate(int index, ProposedStudySession updated) {
    setState(() {
      _proposedSessions[index] = updated;

      // Tái kiểm tra xung đột sau khi chỉnh sửa
      final examDates = {
        for (final cfg in _selectedConfigs.values)
          cfg.exam.subjectId: cfg.exam.classDate,
      };

      _proposedSessions = _planService.validateSessions(
        sessions: _proposedSessions,
        fixedSchedules: widget.schedules,
        occurrences: widget.occurrences,
        existingTasks: widget.tasks,
        subjectExamDates: examDates,
      );
    });
  }

  void _deleteSession(int index) {
    setState(() {
      _proposedSessions.removeAt(index);

      // Đánh số lại sessionNumber cho cùng môn
      final countMap = <String, int>{};
      for (int i = 0; i < _proposedSessions.length; i++) {
        final s = _proposedSessions[i];
        final currentCount = (countMap[s.subjectId] ?? 0) + 1;
        countMap[s.subjectId] = currentCount;
        _proposedSessions[i] = s.copyWith(sessionNumber: currentCount);
      }

      // Tái kiểm tra xung đột
      final examDates = {
        for (final cfg in _selectedConfigs.values)
          cfg.exam.subjectId: cfg.exam.classDate,
      };

      _proposedSessions = _planService.validateSessions(
        sessions: _proposedSessions,
        fixedSchedules: widget.schedules,
        occurrences: widget.occurrences,
        existingTasks: widget.tasks,
        subjectExamDates: examDates,
      );
    });
  }

  /// Xác nhận và lưu các buổi học vào cơ sở dữ liệu
  Future<void> _confirmAndSave() async {
    if (_isSaving) return; // Chống bấm nhiều lần (Anti-duplicate lock)

    if (_proposedSessions.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Không có buổi ôn tập nào để lưu.')),
      );
      return;
    }

    // Kiểm tra nếu còn buổi học nào bị xung đột
    final conflicting = _proposedSessions.where((s) => s.hasConflict).toList();
    if (conflicting.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          backgroundColor: AppColors.error,
          content: Text(
            'Có ${conflicting.length} buổi ôn tập đang bị xung đột thời gian. '
            'Vui lòng chỉnh sửa giờ hoặc xóa buổi bị trùng trước khi lưu.',
          ),
        ),
      );
      return;
    }

    // Kiểm tra xem các môn trong kế hoạch đã có buổi ôn thi cũ chưa
    final plannedSubjectIds = _proposedSessions.map((s) => s.subjectId).toSet();
    final existingExamTasks = widget.tasks.where((t) {
      return plannedSubjectIds.contains(t.subjectId) &&
          (t.title.startsWith('[Ôn thi]') ||
              t.notes.contains('[Kế hoạch ôn thi]'));
    }).toList();

    List<String>? taskIdsToDelete;

    if (existingExamTasks.isNotEmpty) {
      // Hỏi người dùng muốn Thay thế hay Bổ sung
      final action = await showDialog<String>(
        context: context,
        barrierDismissible: false,
        builder: (actCtx) {
          return AlertDialog(
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: const Row(
              children: [
                Icon(Icons.help_outline_rounded, color: AppColors.primary),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Đã có kế hoạch ôn thi trước đó',
                    style: TextStyle(fontSize: 16),
                  ),
                ),
              ],
            ),
            content: Text(
              'Đã tìm thấy ${existingExamTasks.length} buổi ôn thi trước đó của các môn học này. '
              'Bạn muốn thay thế kế hoạch cũ hay lưu bổ sung thêm?',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(actCtx, 'cancel'),
                child: const Text('Hủy'),
              ),
              OutlinedButton(
                onPressed: () => Navigator.pop(actCtx, 'append'),
                child: const Text('Bổ sung thêm'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(actCtx, 'replace'),
                child: const Text('Thay thế kế hoạch cũ'),
              ),
            ],
          );
        },
      );

      if (action == null || action == 'cancel') {
        return;
      }

      if (action == 'replace') {
        taskIdsToDelete = existingExamTasks.map((t) => t.id).toList();
      }
    }

    setState(() => _isSaving = true);

    try {
      final nowTime = DateTime.now().microsecondsSinceEpoch;
      final newTasks = <StudyTask>[];

      for (int i = 0; i < _proposedSessions.length; i++) {
        final s = _proposedSessions[i];
        final taskId = 'task_exam_plan_${nowTime}_$i';

        // Tìm ngày thi để gắn deadline
        DateTime? examDeadline;
        final cfg = _selectedConfigs[s.subjectId];
        if (cfg != null) {
          examDeadline = DateTime.tryParse(cfg.exam.classDate);
        }

        final task = StudyTask(
          id: taskId,
          title: s.title.startsWith('[Ôn thi]')
              ? s.title
              : '[Ôn thi] ${s.title}',
          subjectId: s.subjectId,
          subject: s.subjectName,
          deadline: examDeadline,
          estimatedMinutes: s.estimatedMinutes,
          actualMinutes: null, // Không cộng vào thời gian học thực tế
          priority: TaskPriority.high,
          status: TaskStatus.todo,
          notes:
              '[Kế hoạch ôn thi] ${s.content}${s.notes.isNotEmpty ? '\n${s.notes}' : ''}',
          scheduledDate: s.date,
          startTime: s.startTime,
          endTime: s.endTime,
          reminderEnabled: true,
          reminderMinutes: 15,
        );

        newTasks.add(task);
      }

      await widget.onSaveTasks(
        tasksToInsert: newTasks,
        taskIdsToDelete: taskIdsToDelete,
      );

      if (mounted) {
        Navigator.pop(context, true);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.success,
            content: Text(
              'Đã lưu thành công ${newTasks.length} buổi ôn thi vào Lịch cá nhân!',
            ),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: AppColors.error,
            content: Text('Lỗi khi lưu kế hoạch: $e'),
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      backgroundColor: context.surfaceColor,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 620, maxHeight: 720),
        child: Column(
          children: [
            _buildDialogHeader(context),
            const Divider(height: 1),
            Expanded(
              child: _currentStep == 1
                  ? _buildStep1Configuration(context)
                  : _buildStep2Preview(context),
            ),
            const Divider(height: 1),
            _buildDialogFooter(context),
          ],
        ),
      ),
    );
  }

  Widget _buildDialogHeader(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: Colors.purple.withValues(alpha: 0.12),
              shape: BoxShape.circle,
            ),
            child: const Icon(
              Icons.auto_awesome_rounded,
              color: Colors.purple,
              size: 20,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _currentStep == 1
                      ? 'AI lập kế hoạch ôn thi'
                      : 'Xem trước kế hoạch ôn tập',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.bold,
                    color: context.textPrimaryColor,
                  ),
                  overflow: TextOverflow.ellipsis,
                ),
                Text(
                  _currentStep == 1
                      ? 'Bước 1/2: Lựa chọn môn thi & số buổi'
                      : 'Bước 2/2: Xem trước và tinh chỉnh trước khi lưu',
                  style: TextStyle(
                    fontSize: 12,
                    color: context.textSecondaryColor,
                  ),
                ),
              ],
            ),
          ),
          // Quota Chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: context.primaryContainerColor,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: context.borderColor),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Icon(
                  Icons.bolt_rounded,
                  size: 14,
                  color: AppColors.primary,
                ),
                const SizedBox(width: 4),
                Text(
                  _isLoadingQuota
                      ? '...'
                      : 'Còn ${_remainingDailyQuota ?? 2}/$_totalDailyLimit lượt',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.bold,
                    color: AppColors.primary,
                  ),
                ),
              ],
            ),
          ),
          IconButton(
            icon: Icon(Icons.close_rounded, color: context.textSecondaryColor),
            visualDensity: VisualDensity.compact,
            onPressed: () => Navigator.pop(context),
          ),
        ],
      ),
    );
  }

  Widget _buildStep1Configuration(BuildContext context) {
    if (_upcomingExams.isEmpty) {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                Icons.event_busy_rounded,
                size: 48,
                color: context.textSecondaryColor.withValues(alpha: 0.5),
              ),
              const SizedBox(height: 12),
              Text(
                'Chưa có lịch thi sắp tới nào',
                style: TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.bold,
                  color: context.textPrimaryColor,
                ),
              ),
              const SizedBox(height: 6),
              Text(
                'Vui lòng nhập lịch thi từ ảnh (Gemini AI) hoặc thêm lịch thi trước khi lập kế hoạch ôn tập.',
                textAlign: TextAlign.center,
                style: TextStyle(
                  fontSize: 13,
                  color: context.textSecondaryColor,
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_isGenerating) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(color: Colors.purple),
            const SizedBox(height: 18),
            Text(
              'AI đang phân tích thời khóa biểu & tìm khung giờ tối ưu...',
              style: TextStyle(
                fontSize: 14,
                fontWeight: FontWeight.bold,
                color: context.textPrimaryColor,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              'Tự động tránh lịch học, deadline và phân bổ các buổi học hợp lý.',
              style: TextStyle(fontSize: 12, color: context.textSecondaryColor),
            ),
          ],
        ),
      );
    }

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Banner giới thiệu
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: Colors.purple.withValues(alpha: 0.08),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: Colors.purple.withValues(alpha: 0.2)),
            ),
            child: Row(
              children: [
                const Icon(
                  Icons.lightbulb_outline_rounded,
                  color: Colors.purple,
                  size: 20,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Chọn các môn bạn muốn ôn tập. AI sẽ tự động phân bổ vào các khoảng trống trong tuần và đề xuất mục tiêu cụ thể cho từng buổi.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textPrimaryColor,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // Lỗi nếu có
          if (_errorMessage != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.errorContainer.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: AppColors.error.withValues(alpha: 0.5),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.error_outline_rounded,
                        color: AppColors.error,
                        size: 18,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _errorMessage!,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: AppColors.error,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (_errorCode != 'NO_AVAILABLE_SLOTS') ...[
                    const SizedBox(height: 8),
                    Align(
                      alignment: Alignment.centerRight,
                      child: TextButton.icon(
                        style: TextButton.styleFrom(
                          visualDensity: VisualDensity.compact,
                        ),
                        icon: const Icon(Icons.offline_bolt_rounded, size: 16),
                        label: const Text(
                          'Tạo kế hoạch ngoại tuyến (Không cần AI)',
                          style: TextStyle(fontSize: 12),
                        ),
                        onPressed: () => _generatePlan(forceOffline: true),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
          ],

          Text(
            'Danh sách môn thi (${_upcomingExams.length} môn):',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: context.textPrimaryColor,
            ),
          ),
          const SizedBox(height: 8),

          ..._upcomingExams.map((exam) {
            final isSelected = _selectedConfigs.containsKey(exam.subjectId);
            final config = _selectedConfigs[exam.subjectId];
            final daysLeft = _calculateDaysRemaining(exam.classDate);
            final subjectColor = _getSubjectColor(exam.subjectId);

            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              decoration: BoxDecoration(
                color: isSelected
                    ? context.surfaceColor
                    : context.surfaceMutedColor.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: isSelected ? AppColors.primary : context.borderColor,
                  width: isSelected ? 1.5 : 1.0,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Checkbox(
                          value: isSelected,
                          onChanged: (val) {
                            setState(() {
                              if (val == true) {
                                _selectedConfigs[exam.subjectId] =
                                    _SubjectPlanConfig(
                                      exam: exam,
                                      requestedSessions: 3,
                                    );
                              } else {
                                _selectedConfigs.remove(exam.subjectId);
                              }
                            });
                          },
                          visualDensity: VisualDensity.compact,
                          materialTapTargetSize:
                              MaterialTapTargetSize.shrinkWrap,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Container(
                                    width: 10,
                                    height: 10,
                                    decoration: BoxDecoration(
                                      color: subjectColor,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                  const SizedBox(width: 6),
                                  Expanded(
                                    child: Text(
                                      exam.subjectName,
                                      style: TextStyle(
                                        fontSize: 14.5,
                                        fontWeight: FontWeight.bold,
                                        color: context.textPrimaryColor,
                                      ),
                                      overflow: TextOverflow.ellipsis,
                                    ),
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: daysLeft <= 3
                                          ? AppColors.errorContainer
                                          : context.primaryContainerColor,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      daysLeft <= 0
                                          ? 'Hôm nay'
                                          : 'Còn $daysLeft ngày',
                                      style: TextStyle(
                                        fontSize: 11,
                                        fontWeight: FontWeight.bold,
                                        color: daysLeft <= 3
                                            ? AppColors.error
                                            : AppColors.primary,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'Ngày thi: ${exam.classDate} (${exam.startTime} - ${exam.endTime})'
                                '${exam.location.isNotEmpty ? ' • Phòng: ${exam.location}' : ''}',
                                style: TextStyle(
                                  fontSize: 12,
                                  color: context.textSecondaryColor,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),

                  // Cấu hình số buổi và ghi chú nếu môn được chọn
                  if (isSelected && config != null) ...[
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            mainAxisAlignment: MainAxisAlignment.spaceBetween,
                            children: [
                              Text(
                                'Số buổi ôn tập mong muốn:',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimaryColor,
                                ),
                              ),
                              Row(
                                children: [
                                  IconButton(
                                    icon: const Icon(
                                      Icons.remove_circle_outline_rounded,
                                      size: 20,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: config.requestedSessions > 1
                                        ? () {
                                            setState(() {
                                              config.requestedSessions--;
                                            });
                                          }
                                        : null,
                                  ),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 4,
                                    ),
                                    decoration: BoxDecoration(
                                      color: context.surfaceMutedColor,
                                      borderRadius: BorderRadius.circular(6),
                                    ),
                                    child: Text(
                                      '${config.requestedSessions} buổi',
                                      style: const TextStyle(
                                        fontSize: 13,
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  IconButton(
                                    icon: const Icon(
                                      Icons.add_circle_outline_rounded,
                                      size: 20,
                                    ),
                                    visualDensity: VisualDensity.compact,
                                    onPressed: config.requestedSessions < 10
                                        ? () {
                                            setState(() {
                                              config.requestedSessions++;
                                            });
                                          }
                                        : null,
                                  ),
                                ],
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          TextFormField(
                            initialValue: config.notes,
                            onChanged: (val) => config.notes = val,
                            style: const TextStyle(fontSize: 12.5),
                            decoration: InputDecoration(
                              hintText:
                                  'Đề cương / Trọng tâm ôn tập (ví dụ: Chương 1-4, tập trung bài tập SQL)',
                              hintStyle: const TextStyle(fontSize: 12),
                              isDense: true,
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(8),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            );
          }),
        ],
      ),
    );
  }

  Widget _buildStep2Preview(BuildContext context) {
    final unfulfilled = _planResult?.unfulfilledRequests ?? const [];
    final hasConflict = _proposedSessions.any((s) => s.hasConflict);

    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // Header tóm tắt kế hoạch
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: context.surfaceMutedColor,
              borderRadius: BorderRadius.circular(12),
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
                        _planResult?.planName ?? 'Kế hoạch ôn thi',
                        style: TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.bold,
                          color: context.textPrimaryColor,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        '${_proposedSessions.length} buổi học',
                        style: const TextStyle(
                          fontSize: 11.5,
                          fontWeight: FontWeight.bold,
                          color: AppColors.primary,
                        ),
                      ),
                    ),
                  ],
                ),
                if (_planResult?.overview.isNotEmpty == true) ...[
                  const SizedBox(height: 4),
                  Text(
                    _planResult!.overview,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textSecondaryColor,
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Cảnh báo nếu có yêu cầu chưa đáp ứng đủ
          if (unfulfilled.isNotEmpty) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.amber.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.amber.withValues(alpha: 0.5)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Row(
                    children: [
                      Icon(
                        Icons.info_outline_rounded,
                        color: Colors.amber,
                        size: 18,
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Lưu ý về số lượng buổi ôn tập:',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: Colors.amber,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  ...unfulfilled.map(
                    (un) => Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        '• ${un.subjectName}: Xếp được ${un.scheduledSessions}/${un.requestedSessions} buổi (${un.reason})',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textPrimaryColor,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          // Cảnh báo nếu có xung đột
          if (hasConflict) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: AppColors.errorContainer.withValues(alpha: 0.25),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.error),
              ),
              child: const Row(
                children: [
                  Icon(Icons.warning_amber_rounded, color: AppColors.error),
                  SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      'Có buổi học đang bị xung đột thời gian với lịch học hoặc công việc khác. '
                      'Vui lòng chỉnh sửa giờ hoặc xóa buổi bị trùng trước khi lưu.',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: AppColors.error,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
          ],

          Text(
            'Chi tiết các buổi ôn tập đề xuất:',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.bold,
              color: context.textPrimaryColor,
            ),
          ),
          const SizedBox(height: 8),

          if (_proposedSessions.isEmpty)
            Center(
              child: Padding(
                padding: const EdgeInsets.all(24),
                child: Text(
                  'Không còn buổi ôn nào trong danh sách.',
                  style: TextStyle(
                    fontSize: 13,
                    color: context.textSecondaryColor,
                  ),
                ),
              ),
            )
          else
            ...List.generate(_proposedSessions.length, (index) {
              final session = _proposedSessions[index];
              final subjectColor = _getSubjectColor(session.subjectId);

              return Container(
                margin: const EdgeInsets.only(bottom: 10),
                decoration: BoxDecoration(
                  color: session.hasConflict
                      ? AppColors.errorContainer.withValues(alpha: 0.12)
                      : context.surfaceColor,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: session.hasConflict
                        ? AppColors.error
                        : context.borderColor,
                    width: session.hasConflict ? 1.5 : 1.0,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: subjectColor.withValues(alpha: 0.15),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              session.subjectName,
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.bold,
                                color: subjectColor,
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: context.surfaceMutedColor,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              'Buổi ${session.sessionNumber}',
                              style: TextStyle(
                                fontSize: 11,
                                fontWeight: FontWeight.w600,
                                color: context.textSecondaryColor,
                              ),
                            ),
                          ),
                          const Spacer(),
                          IconButton(
                            icon: const Icon(Icons.edit_outlined, size: 18),
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Chỉnh sửa buổi học',
                            onPressed: () => _editSession(index, session),
                          ),
                          IconButton(
                            icon: const Icon(
                              Icons.delete_outline_rounded,
                              size: 18,
                              color: AppColors.error,
                            ),
                            visualDensity: VisualDensity.compact,
                            tooltip: 'Xóa buổi học này',
                            onPressed: () => _deleteSession(index),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),
                      Text(
                        session.title,
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                          color: context.textPrimaryColor,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        session.content,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: context.textSecondaryColor,
                          height: 1.35,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 12,
                        runSpacing: 4,
                        children: [
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.calendar_today_rounded,
                                size: 14,
                                color: context.textSecondaryColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                session.date,
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimaryColor,
                                ),
                              ),
                            ],
                          ),
                          Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.access_time_rounded,
                                size: 14,
                                color: context.textSecondaryColor,
                              ),
                              const SizedBox(width: 4),
                              Text(
                                '${session.startTime} - ${session.endTime} (${session.estimatedMinutes}p)',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: context.textPrimaryColor,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      // Hiển thị chi tiết xung đột
                      if (session.hasConflict &&
                          session.conflictMessage != null) ...[
                        const SizedBox(height: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: AppColors.errorContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.error_outline_rounded,
                                size: 14,
                                color: AppColors.error,
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: Text(
                                  session.conflictMessage!,
                                  style: const TextStyle(
                                    fontSize: 11.5,
                                    color: AppColors.error,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              );
            }),
        ],
      ),
    );
  }

  Widget _buildDialogFooter(BuildContext context) {
    final hasConflict = _proposedSessions.any((s) => s.hasConflict);

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          if (_currentStep == 1) ...[
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Đóng'),
            ),
            FilledButton.icon(
              icon: const Icon(Icons.auto_awesome_rounded, size: 18),
              label: const Text('Tạo kế hoạch'),
              onPressed: _isGenerating || _selectedConfigs.isEmpty
                  ? null
                  : () => _generatePlan(),
            ),
          ] else ...[
            OutlinedButton.icon(
              icon: const Icon(Icons.refresh_rounded, size: 16),
              label: const Text('Tạo lại'),
              onPressed: _isSaving
                  ? null
                  : () {
                      setState(() => _currentStep = 1);
                    },
            ),
            Row(
              children: [
                TextButton(
                  onPressed: _isSaving ? null : () => Navigator.pop(context),
                  child: const Text('Hủy'),
                ),
                const SizedBox(width: 8),
                FilledButton.icon(
                  icon: _isSaving
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.check_rounded, size: 18),
                  label: Text(_isSaving ? 'Đang lưu...' : 'Xác nhận và lưu'),
                  onPressed:
                      _isSaving || _proposedSessions.isEmpty || hasConflict
                      ? null
                      : _confirmAndSave,
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _SubjectPlanConfig {
  final ClassScheduleOccurrence exam;
  int requestedSessions;
  String notes;

  _SubjectPlanConfig({required this.exam, this.requestedSessions = 3})
    : notes = '';
}
