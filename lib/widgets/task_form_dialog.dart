import 'package:flutter/material.dart';
import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/study_task.dart';
import '../models/subject.dart';
import '../models/task_priority.dart';
import '../models/task_status.dart';
import '../services/schedule_conflict_service.dart';
import '../theme/app_colors.dart';

/// Hộp thoại Thêm hoặc Chỉnh sửa một công việc học tập.
/// Liên kết môn học bằng `subjectId`, tự động chọn sẵn môn học khi mở từ chi tiết môn.
class TaskFormDialog extends StatefulWidget {
  final StudyTask? initialTask;
  final List<Subject>? subjects;
  final List<String>? availableSubjects;
  final String? preselectedSubjectId;
  final List<ClassSchedule>? existingSchedules;
  final List<ClassScheduleOccurrence>? existingOccurrences;
  final List<StudyTask>? existingTasks;
  final ValueChanged<StudyTask> onSave;

  const TaskFormDialog({
    super.key,
    this.initialTask,
    this.subjects,
    this.availableSubjects,
    this.preselectedSubjectId,
    this.existingSchedules,
    this.existingOccurrences,
    this.existingTasks,
    required this.onSave,
  });

  @override
  State<TaskFormDialog> createState() => _TaskFormDialogState();
}

class _TaskFormDialogState extends State<TaskFormDialog> {
  final _formKey = GlobalKey<FormState>();
  late TextEditingController _titleController;
  late TextEditingController _notesController;
  late TextEditingController _durationController;

  late String _selectedSubjectId;
  late String _selectedSubjectName;
  DateTime? _selectedDeadline;
  String? _deadlineError;
  late TaskPriority _selectedPriority;
  late TaskStatus _selectedStatus;
  late bool _reminderEnabled;
  late int _reminderMinutes;

  // Lên lịch học cụ thể trên Lịch cá nhân (Phase 7A & 7A.2)
  DateTime? _selectedScheduledDate;
  TimeOfDay? _scheduledStartTime;
  String? _scheduleConflictError;

  late final List<Subject> _effectiveSubjects;

  @override
  void initState() {
    super.initState();
    final task = widget.initialTask;

    // Chuẩn hóa danh sách môn học
    if (widget.subjects != null && widget.subjects!.isNotEmpty) {
      _effectiveSubjects = widget.subjects!;
    } else if (widget.availableSubjects != null &&
        widget.availableSubjects!.isNotEmpty) {
      _effectiveSubjects = widget.availableSubjects!
          .map(
            (name) => Subject(
              id: 'subj_${name.toLowerCase().replaceAll(RegExp(r'\s+'), '_')}',
              name: name,
              description: '',
            ),
          )
          .toList();
    } else {
      _effectiveSubjects = const [
        Subject(id: 'subj_1', name: 'Toán cao cấp', description: ''),
      ];
    }

    _titleController = TextEditingController(text: task?.title ?? '');
    _notesController = TextEditingController(text: task?.notes ?? '');
    _durationController = TextEditingController(
      text: (task?.estimatedMinutes ?? 45).toString(),
    );

    // Xác định subjectId ban đầu
    if (task != null && task.subjectId.isNotEmpty) {
      _selectedSubjectId = task.subjectId;
      _selectedSubjectName = task.subject;
    } else if (widget.preselectedSubjectId != null &&
        widget.preselectedSubjectId!.isNotEmpty) {
      _selectedSubjectId = widget.preselectedSubjectId!;
      final found = _effectiveSubjects.where((s) => s.id == _selectedSubjectId);
      _selectedSubjectName = found.isNotEmpty
          ? found.first.name
          : _effectiveSubjects.first.name;
    } else {
      _selectedSubjectId = _effectiveSubjects.first.id;
      _selectedSubjectName = _effectiveSubjects.first.name;
    }

    // Hạn hoàn thành: mặc định null cho task mới (bắt buộc chọn)
    _selectedDeadline = task?.deadline;
    _selectedPriority = task?.priority ?? TaskPriority.medium;
    _selectedStatus = task?.status ?? TaskStatus.todo;
    _reminderEnabled = task?.reminderEnabled ?? false;
    _reminderMinutes = task?.reminderMinutes ?? 10;

    // Lên lịch học cụ thể
    if (task?.scheduledDate != null && task!.scheduledDate!.isNotEmpty) {
      _selectedScheduledDate = DateTime.tryParse(task.scheduledDate!);
    } else {
      _selectedScheduledDate = null;
    }

    if (task?.startTime != null && task!.startTime!.isNotEmpty) {
      final parts = task.startTime!.split(':');
      _scheduledStartTime = TimeOfDay(
        hour: int.tryParse(parts[0]) ?? 8,
        minute: parts.length > 1 ? (int.tryParse(parts[1]) ?? 0) : 0,
      );
    } else {
      _scheduledStartTime = null;
    }
  }

  @override
  void dispose() {
    _titleController.dispose();
    _notesController.dispose();
    _durationController.dispose();
    super.dispose();
  }

  int get _currentDurationMinutes {
    return int.tryParse(_durationController.text.trim()) ?? 45;
  }

  TimeOfDay? _calculateEndTime(TimeOfDay? start, int durationMinutes) {
    if (start == null) return null;
    final startMinutes = start.hour * 60 + start.minute;
    final endTotal = startMinutes + durationMinutes;
    final endHour = (endTotal ~/ 60) % 24;
    final endMinute = endTotal % 60;
    return TimeOfDay(hour: endHour, minute: endMinute);
  }

  TimeOfDay? get _computedScheduledEndTime {
    return _calculateEndTime(_scheduledStartTime, _currentDurationMinutes);
  }

  Future<void> _pickDeadline() async {
    final now = DateTime.now();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _selectedDeadline ?? now.add(const Duration(days: 1)),
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Chọn ngày hạn hoàn thành',
    );

    if (pickedDate == null || !mounted) return;

    final pickedTime = await showTimePicker(
      context: context,
      initialTime: _selectedDeadline != null
          ? TimeOfDay.fromDateTime(_selectedDeadline!)
          : const TimeOfDay(hour: 23, minute: 59),
      helpText: 'Chọn giờ hạn hoàn thành',
    );

    if (pickedTime == null || !mounted) return;

    setState(() {
      _selectedDeadline = DateTime(
        pickedDate.year,
        pickedDate.month,
        pickedDate.day,
        pickedTime.hour,
        pickedTime.minute,
      );
      _deadlineError = null;
    });
  }

  Future<void> _pickScheduledDate() async {
    final now = DateTime.now();
    final pickedDate = await showDatePicker(
      context: context,
      initialDate: _selectedScheduledDate ?? now,
      firstDate: now.subtract(const Duration(days: 30)),
      lastDate: now.add(const Duration(days: 365)),
      helpText: 'Chọn ngày học cụ thể',
    );
    if (pickedDate != null && mounted) {
      setState(() {
        _selectedScheduledDate = pickedDate;
        _scheduledStartTime ??= const TimeOfDay(hour: 8, minute: 0);
        _scheduleConflictError = null;
      });
    }
  }

  Future<void> _pickScheduledStartTime() async {
    final picked = await showTimePicker(
      context: context,
      initialTime: _scheduledStartTime ?? const TimeOfDay(hour: 8, minute: 0),
      helpText: 'Chọn giờ bắt đầu học',
    );
    if (picked != null && mounted) {
      setState(() {
        _scheduledStartTime = picked;
        _selectedScheduledDate ??= DateTime.now();
        _scheduleConflictError = null;
      });
    }
  }

  String _formatDateTime(DateTime dt) {
    final day = dt.day.toString().padLeft(2, '0');
    final month = dt.month.toString().padLeft(2, '0');
    final year = dt.year;
    final hour = dt.hour.toString().padLeft(2, '0');
    final minute = dt.minute.toString().padLeft(2, '0');
    return '$day/$month/$year lúc $hour:$minute';
  }

  String _formatTimeOfDay(TimeOfDay? tod) {
    if (tod == null) return '--:--';
    final h = tod.hour.toString().padLeft(2, '0');
    final m = tod.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }

  void _submit() {
    if (!_formKey.currentState!.validate()) return;

    if (_selectedDeadline == null) {
      setState(() {
        _deadlineError = 'Vui lòng chọn hạn hoàn thành';
      });
      return;
    }

    final title = _titleController.text.trim();
    final notes = _notesController.text.trim();
    final duration = _currentDurationMinutes;

    String? scheduledDateStr;
    String? startStr;
    String? endStr;

    final hasScheduled =
        _selectedScheduledDate != null && _scheduledStartTime != null;

    if (hasScheduled) {
      scheduledDateStr = ScheduleConflictService.formatDateKey(
        _selectedScheduledDate!,
      );
      startStr = _formatTimeOfDay(_scheduledStartTime);
      final computedEnd = _computedScheduledEndTime;
      endStr = _formatTimeOfDay(computedEnd);

      final conflictResult = const ScheduleConflictService().checkTaskConflict(
        taskDate: _selectedScheduledDate!,
        startTime: startStr,
        endTime: endStr,
        fixedSchedules: widget.existingSchedules ?? const [],
        occurrences: widget.existingOccurrences ?? const [],
        existingTasks: widget.existingTasks ?? const [],
        ignoreTaskId: widget.initialTask?.id,
      );

      if (conflictResult.hasConflict) {
        setState(() {
          _scheduleConflictError = conflictResult.errorMessage;
        });
        return;
      }
    }

    final taskToSave = StudyTask(
      id:
          widget.initialTask?.id ??
          DateTime.now().millisecondsSinceEpoch.toString(),
      title: title,
      subjectId: _selectedSubjectId,
      subject: _selectedSubjectName,
      deadline: _selectedDeadline,
      estimatedMinutes: duration,
      priority: _selectedPriority,
      status: _selectedStatus,
      notes: notes,
      understandingLevel: widget.initialTask?.understandingLevel,
      reviewNotes: widget.initialTask?.reviewNotes,
      actualMinutes: widget.initialTask?.actualMinutes,
      reminderEnabled: _reminderEnabled,
      reminderMinutes: _reminderMinutes,
      scheduledDate: hasScheduled ? scheduledDateStr : null,
      startTime: hasScheduled ? startStr : null,
      endTime: hasScheduled ? endStr : null,
    );

    widget.onSave(taskToSave);
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final isEditing = widget.initialTask != null;
    final screenHeight = MediaQuery.of(context).size.height;

    return Dialog(
      backgroundColor: context.surfaceColor,
      insetPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: 520,
          maxHeight: screenHeight * 0.88,
        ),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Form(
            key: _formKey,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Tiêu đề Hộp thoại
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        color: context.primaryContainerColor,
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Icon(
                        isEditing
                            ? Icons.edit_note_rounded
                            : Icons.add_task_rounded,
                        color: AppColors.primary,
                        size: 22,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        isEditing
                            ? 'Chỉnh sửa công việc'
                            : 'Thêm công việc mới',
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.bold,
                          color: context.textPrimaryColor,
                        ),
                      ),
                    ),
                    IconButton(
                      icon: Icon(
                        Icons.close_rounded,
                        color: context.textSecondaryColor,
                      ),
                      onPressed: () => Navigator.of(context).pop(),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Divider(height: 1, color: context.borderColor),

                // Thông báo xung đột lịch học hiển thị trực tiếp trên Dialog (Phase 7A.3)
                if (_scheduleConflictError != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    key: const ValueKey('schedule_conflict_banner'),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFFE8F5E9),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: const Color(0xFF81C784),
                        width: 1,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: const Color(
                            0xFF1B5E20,
                          ).withValues(alpha: 0.08),
                          blurRadius: 6,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        const Icon(
                          Icons.warning_amber_rounded,
                          color: Color(0xFF1B5E20),
                          size: 22,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            _scheduleConflictError!,
                            style: const TextStyle(
                              color: Color(0xFF1B5E20),
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              height: 1.35,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        GestureDetector(
                          key: const ValueKey('close_conflict_banner_button'),
                          onTap: () {
                            setState(() {
                              _scheduleConflictError = null;
                            });
                          },
                          child: const Icon(
                            Icons.close_rounded,
                            size: 18,
                            color: Color(0xFF1B5E20),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 12),

                // Nội dung form cuộn mượt mà
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      // Khoảng đệm thoáng bên trên để floating label không bị cắt viền
                      const SizedBox(height: 4),

                      // 1. Tiêu đề công việc
                      TextFormField(
                        key: const ValueKey('task_title_field'),
                        controller: _titleController,
                        autofocus: true,
                        textInputAction: TextInputAction.done,
                        onEditingComplete: () =>
                            FocusScope.of(context).unfocus(),
                        onFieldSubmitted: (_) =>
                            FocusScope.of(context).unfocus(),
                        style: TextStyle(
                          fontSize: 15,
                          color: context.textPrimaryColor,
                        ),
                        decoration: InputDecoration(
                          labelText: 'Tiêu đề công việc *',
                          hintText: 'Ví dụ: Ôn tập chương 3 Đạo hàm',
                          prefixIcon: const Icon(Icons.title_rounded, size: 20),
                          floatingLabelBehavior: FloatingLabelBehavior.always,
                          floatingLabelAlignment: FloatingLabelAlignment.start,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 16,
                            vertical: 15,
                          ),
                          floatingLabelStyle: const TextStyle(
                            color: AppColors.primary,
                            fontWeight: FontWeight.w600,
                            fontSize: 13,
                          ),
                          labelStyle: TextStyle(
                            color: context.textSecondaryColor,
                            fontSize: 14,
                          ),
                        ),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Vui lòng nhập tiêu đề công việc';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // 2. Môn học (Dropdown chọn theo ID môn học)
                      DropdownButtonFormField<String>(
                        initialValue:
                            _effectiveSubjects.any(
                              (s) => s.id == _selectedSubjectId,
                            )
                            ? _selectedSubjectId
                            : _effectiveSubjects.first.id,
                        style: TextStyle(
                          fontSize: 15,
                          color: context.textPrimaryColor,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Môn học *',
                          prefixIcon: Icon(Icons.menu_book_rounded, size: 20),
                        ),
                        items: _effectiveSubjects.map((subject) {
                          return DropdownMenuItem<String>(
                            value: subject.id,
                            child: Row(
                              children: [
                                Container(
                                  width: 10,
                                  height: 10,
                                  margin: const EdgeInsets.only(right: 8),
                                  decoration: BoxDecoration(
                                    color: subject.color,
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                Text(subject.name),
                              ],
                            ),
                          );
                        }).toList(),
                        onChanged: (newSubjectId) {
                          if (newSubjectId != null) {
                            setState(() {
                              _selectedSubjectId = newSubjectId;
                              final sub = _effectiveSubjects.firstWhere(
                                (s) => s.id == newSubjectId,
                              );
                              _selectedSubjectName = sub.name;
                            });
                          }
                        },
                      ),
                      const SizedBox(height: 14),

                      // 3. Thời lượng dự kiến
                      TextFormField(
                        controller: _durationController,
                        keyboardType: TextInputType.number,
                        style: TextStyle(
                          fontSize: 15,
                          color: context.textPrimaryColor,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Thời lượng dự kiến (phút) *',
                          hintText: 'Ví dụ: 45',
                          prefixIcon: Icon(Icons.timelapse_rounded, size: 20),
                        ),
                        onChanged: (_) => setState(() {}),
                        validator: (value) {
                          if (value == null || value.trim().isEmpty) {
                            return 'Vui lòng nhập thời lượng';
                          }
                          final parsed = int.tryParse(value);
                          if (parsed == null || parsed <= 0) {
                            return 'Thời lượng phải là số nguyên dương';
                          }
                          return null;
                        },
                      ),
                      const SizedBox(height: 14),

                      // 4. Lên lịch học cụ thể (Inline, không dùng Switch toggle)
                      Container(
                        decoration: BoxDecoration(
                          color: context.surfaceMutedColor,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: _scheduleConflictError != null
                                ? AppColors.error
                                : context.borderColor,
                          ),
                        ),
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Row(
                                    children: [
                                      const Icon(
                                        Icons.calendar_month_rounded,
                                        size: 18,
                                        color: AppColors.primary,
                                      ),
                                      const SizedBox(width: 8),
                                      Flexible(
                                        child: Text(
                                          'Lên lịch học cụ thể',
                                          style: TextStyle(
                                            fontSize: 14,
                                            fontWeight: FontWeight.w600,
                                            color: context.textPrimaryColor,
                                          ),
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (_selectedScheduledDate != null &&
                                    _scheduledStartTime != null)
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        _selectedScheduledDate = null;
                                        _scheduledStartTime = null;
                                        _scheduleConflictError = null;
                                      });
                                    },
                                    icon: const Icon(
                                      Icons.clear_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Xóa lịch',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  )
                                else
                                  TextButton.icon(
                                    style: TextButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                    ),
                                    onPressed: () {
                                      setState(() {
                                        _selectedScheduledDate =
                                            _selectedDeadline ?? DateTime.now();
                                        _scheduledStartTime = const TimeOfDay(
                                          hour: 8,
                                          minute: 0,
                                        );
                                        _scheduleConflictError = null;
                                      });
                                    },
                                    icon: const Icon(
                                      Icons.add_rounded,
                                      size: 16,
                                    ),
                                    label: const Text(
                                      'Gán giờ học',
                                      style: TextStyle(fontSize: 12),
                                    ),
                                  ),
                              ],
                            ),
                            if (_selectedScheduledDate != null &&
                                _scheduledStartTime != null) ...[
                              const SizedBox(height: 10),
                              Row(
                                children: [
                                  Expanded(
                                    child: InkWell(
                                      onTap: _pickScheduledDate,
                                      borderRadius: BorderRadius.circular(8),
                                      child: InputDecorator(
                                        decoration: const InputDecoration(
                                          labelText: 'Ngày học',
                                          prefixIcon: Icon(
                                            Icons.event_rounded,
                                            size: 18,
                                          ),
                                          isDense: true,
                                        ),
                                        child: Text(
                                          '${_selectedScheduledDate!.day.toString().padLeft(2, '0')}/${_selectedScheduledDate!.month.toString().padLeft(2, '0')}/${_selectedScheduledDate!.year}',
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color: context.textPrimaryColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: InkWell(
                                      onTap: _pickScheduledStartTime,
                                      borderRadius: BorderRadius.circular(8),
                                      child: InputDecorator(
                                        decoration: const InputDecoration(
                                          labelText: 'Giờ bắt đầu',
                                          prefixIcon: Icon(
                                            Icons.schedule_rounded,
                                            size: 18,
                                          ),
                                          isDense: true,
                                        ),
                                        child: Text(
                                          _formatTimeOfDay(_scheduledStartTime),
                                          style: TextStyle(
                                            fontSize: 13.5,
                                            color: context.textPrimaryColor,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: context.primaryContainerColor
                                      .withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.timelapse_rounded,
                                      size: 15,
                                      color: AppColors.primary,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        'Giờ kết thúc: ${_formatTimeOfDay(_computedScheduledEndTime)} (tự tính từ ${_currentDurationMinutes}p)',
                                        style: const TextStyle(
                                          fontSize: 12,
                                          fontWeight: FontWeight.w600,
                                          color: AppColors.primary,
                                        ),
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (_scheduleConflictError != null) ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    const Icon(
                                      Icons.warning_amber_rounded,
                                      color: AppColors.error,
                                      size: 16,
                                    ),
                                    const SizedBox(width: 6),
                                    Expanded(
                                      child: Text(
                                        _scheduleConflictError!,
                                        style: const TextStyle(
                                          color: AppColors.error,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w500,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ] else
                              Padding(
                                padding: const EdgeInsets.only(top: 4),
                                child: Text(
                                  'Không gán khung giờ cụ thể (chỉ nhắc hạn hoàn thành bên dưới)',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: context.textSecondaryColor,
                                    fontStyle: FontStyle.italic,
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),

                      // 5. Hạn hoàn thành (Bắt buộc chọn)
                      InkWell(
                        onTap: _pickDeadline,
                        borderRadius: BorderRadius.circular(12),
                        child: InputDecorator(
                          decoration: InputDecoration(
                            labelText: 'Hạn hoàn thành *',
                            errorText: _deadlineError,
                            prefixIcon: const Icon(
                              Icons.calendar_today_rounded,
                              size: 20,
                            ),
                            suffixIcon: const Icon(
                              Icons.arrow_drop_down_rounded,
                              size: 26,
                            ),
                          ),
                          child: Text(
                            _selectedDeadline != null
                                ? _formatDateTime(_selectedDeadline!)
                                : 'Chọn hạn hoàn thành...',
                            style: TextStyle(
                              fontSize: 15,
                              color: _selectedDeadline != null
                                  ? context.textPrimaryColor
                                  : context.textSecondaryColor,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),

                      // 6. Bật/tắt báo thức nhắc deadline (Phase 4.3)
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: const Text(
                          'Nhắc trước hạn hoàn thành',
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        subtitle: Text(
                          _reminderEnabled
                              ? (_reminderMinutes > 0
                                    ? 'Báo chuông trước $_reminderMinutes phút'
                                    : 'Báo chuông đúng giờ hạn chót')
                              : 'Tắt chuông báo cho công việc này',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.textSecondaryColor,
                          ),
                        ),
                        value: _reminderEnabled,
                        onChanged: (val) =>
                            setState(() => _reminderEnabled = val),
                      ),

                      if (_reminderEnabled) ...[
                        const SizedBox(height: 4),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [5, 10, 15, 30, 0].map((mins) {
                            final label = mins == 0 ? 'Đúng giờ' : '$mins phút';
                            return ChoiceChip(
                              label: Text(
                                label,
                                style: const TextStyle(fontSize: 12),
                              ),
                              selected: _reminderMinutes == mins,
                              onSelected: (_) =>
                                  setState(() => _reminderMinutes = mins),
                            );
                          }).toList(),
                        ),
                        const SizedBox(height: 8),
                      ],
                      const SizedBox(height: 16),

                      // Mức độ ưu tiên
                      Text(
                        'Mức độ ưu tiên',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.textSecondaryColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<TaskPriority>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          backgroundColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.selected)) {
                              return context.primaryContainerColor;
                            }
                            return context.surfaceColor;
                          }),
                          foregroundColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.selected)) {
                              return context.isDark
                                  ? AppColors.primaryLight
                                  : AppColors.primary;
                            }
                            return context.textSecondaryColor;
                          }),
                          side: WidgetStatePropertyAll(
                            BorderSide(color: context.borderColor, width: 1),
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        segments: const [
                          ButtonSegment(
                            value: TaskPriority.low,
                            label: Text(
                              'Thấp',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          ButtonSegment(
                            value: TaskPriority.medium,
                            label: Text(
                              'Trung bình',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          ButtonSegment(
                            value: TaskPriority.high,
                            label: Text(
                              'Cao',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                        selected: {_selectedPriority},
                        onSelectionChanged: (newSelection) {
                          setState(() {
                            _selectedPriority = newSelection.first;
                          });
                        },
                      ),
                      const SizedBox(height: 16),

                      // Trạng thái công việc
                      Text(
                        'Trạng thái',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: context.textSecondaryColor,
                        ),
                      ),
                      const SizedBox(height: 8),
                      SegmentedButton<TaskStatus>(
                        showSelectedIcon: false,
                        style: ButtonStyle(
                          backgroundColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.selected)) {
                              return context.primaryContainerColor;
                            }
                            return context.surfaceColor;
                          }),
                          foregroundColor: WidgetStateProperty.resolveWith((
                            states,
                          ) {
                            if (states.contains(WidgetState.selected)) {
                              return context.isDark
                                  ? AppColors.primaryLight
                                  : AppColors.primary;
                            }
                            return context.textSecondaryColor;
                          }),
                          side: WidgetStatePropertyAll(
                            BorderSide(color: context.borderColor, width: 1),
                          ),
                          shape: WidgetStatePropertyAll(
                            RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                            ),
                          ),
                        ),
                        segments: const [
                          ButtonSegment(
                            value: TaskStatus.todo,
                            label: Text(
                              'Chưa làm',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          ButtonSegment(
                            value: TaskStatus.inProgress,
                            label: Text(
                              'Đang làm',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                          ButtonSegment(
                            value: TaskStatus.completed,
                            label: Text(
                              'Xong',
                              style: TextStyle(fontWeight: FontWeight.w600),
                            ),
                          ),
                        ],
                        selected: {_selectedStatus},
                        onSelectionChanged: (newSelection) {
                          setState(() {
                            _selectedStatus = newSelection.first;
                          });
                        },
                      ),
                      const SizedBox(height: 16),

                      // Ghi chú / Nội dung khó hiểu
                      TextFormField(
                        controller: _notesController,
                        maxLines: 3,
                        style: TextStyle(
                          fontSize: 15,
                          color: context.textPrimaryColor,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Ghi chú / Nội dung khó hiểu',
                          hintText:
                              'Ghi chú kiến thức cần lưu ý hoặc nội dung chưa hiểu rõ...',
                          prefixIcon: Icon(Icons.note_alt_outlined, size: 20),
                          alignLabelWithHint: true,
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),
                Divider(height: 1, color: context.borderColor),
                const SizedBox(height: 16),

                // Footer Buttons (Chuẩn chiều cao 44-48dp)
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    SizedBox(
                      height: 44,
                      child: OutlinedButton(
                        onPressed: () => Navigator.of(context).pop(),
                        child: const Text('Hủy'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    SizedBox(
                      height: 44,
                      child: FilledButton.icon(
                        onPressed: _submit,
                        icon: const Icon(Icons.save_rounded, size: 18),
                        label: Text(isEditing ? 'Cập nhật' : 'Thêm công việc'),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
