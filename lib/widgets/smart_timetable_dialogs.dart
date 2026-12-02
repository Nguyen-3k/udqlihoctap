import 'package:flutter/material.dart';

import '../models/class_schedule.dart';
import '../models/class_schedule_occurrence.dart';
import '../models/scheduled_study_session.dart';
import '../models/smart_timetable_proposal.dart';
import '../models/study_session.dart';
import '../models/study_task.dart';
import '../services/schedule_conflict_service.dart';
import '../services/smart_scheduling_engine.dart';
import '../services/smart_timetable_save_coordinator.dart';
import '../theme/app_colors.dart';

/// Kết quả cấu hình từ màn hình thiết lập Smart Timetable.
class SmartTimetableSetupResult {
  final SmartSchedulingConfig config;
  final List<StudyTask> selectedTasks;

  const SmartTimetableSetupResult({
    required this.config,
    required this.selectedTasks,
  });
}

/// Màn hình thiết lập thông số tạo kế hoạch thông minh (G9.0.3).
class SmartTimetableSetupDialog extends StatefulWidget {
  final List<StudyTask> candidateTasks;
  final int initialMaxDailyMinutes;
  final int initialPreferredSessionMinutes;
  final int initialHorizonDays;

  const SmartTimetableSetupDialog({
    super.key,
    required this.candidateTasks,
    this.initialMaxDailyMinutes = 240,
    this.initialPreferredSessionMinutes = 60,
    this.initialHorizonDays = 7,
  });

  @override
  State<SmartTimetableSetupDialog> createState() =>
      _SmartTimetableSetupDialogState();
}

class _SmartTimetableSetupDialogState extends State<SmartTimetableSetupDialog> {
  late int _horizonDays;
  late int _maxDailyMinutes;
  late int _preferredSessionMinutes;
  late Set<String> _selectedTaskIds;

  @override
  void initState() {
    super.initState();
    _horizonDays = widget.initialHorizonDays;
    _maxDailyMinutes = widget.initialMaxDailyMinutes;
    _preferredSessionMinutes = widget.initialPreferredSessionMinutes;
    _selectedTaskIds = widget.candidateTasks
        .where(
          (t) =>
              !t.isCompleted &&
              !t.hasScheduledTime &&
              t.estimatedMinutes > 0,
        )
        .map((t) => t.id)
        .toSet();
  }

  @override
  Widget build(BuildContext context) {
    final eligibleTasks = widget.candidateTasks
        .where((t) => !t.isCompleted && !t.hasScheduledTime)
        .toList();

    return AlertDialog(
      key: const ValueKey('smart_timetable_setup_dialog'),
      title: const Row(
        children: [
          Icon(Icons.auto_awesome_rounded, color: AppColors.primary),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Thiết lập Lịch thông minh',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Ứng dụng chỉ tạo đề xuất ngoại tuyến để bạn xem trước và xác nhận trước khi lưu.',
                style: TextStyle(
                  fontSize: 12.5,
                  color: context.textSecondaryColor,
                ),
              ),
              const SizedBox(height: 14),
              DropdownButtonFormField<int>(
                key: const ValueKey('setup_horizon_dropdown'),
                initialValue: _horizonDays,
                decoration: const InputDecoration(
                  labelText: 'Khoảng ngày lập lịch',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                items: const [
                  DropdownMenuItem(value: 3, child: Text('3 ngày tới')),
                  DropdownMenuItem(value: 7, child: Text('7 ngày tới')),
                  DropdownMenuItem(value: 14, child: Text('14 ngày tới')),
                ],
                onChanged: (v) {
                  if (v != null) setState(() => _horizonDays = v);
                },
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: const ValueKey('setup_daily_limit_dropdown'),
                      initialValue: _maxDailyMinutes,
                      decoration: const InputDecoration(
                        labelText: 'Tối đa / ngày',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 120, child: Text('2 giờ')),
                        DropdownMenuItem(value: 180, child: Text('3 giờ')),
                        DropdownMenuItem(value: 240, child: Text('4 giờ')),
                        DropdownMenuItem(value: 300, child: Text('5 giờ')),
                        DropdownMenuItem(value: 360, child: Text('6 giờ')),
                      ],
                      onChanged: (v) {
                        if (v != null) setState(() => _maxDailyMinutes = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      key: const ValueKey('setup_session_duration_dropdown'),
                      initialValue: _preferredSessionMinutes,
                      decoration: const InputDecoration(
                        labelText: 'Mỗi buổi học',
                        border: OutlineInputBorder(),
                        isDense: true,
                      ),
                      items: const [
                        DropdownMenuItem(value: 45, child: Text('45 phút')),
                        DropdownMenuItem(value: 60, child: Text('60 phút')),
                        DropdownMenuItem(value: 90, child: Text('90 phút')),
                      ],
                      onChanged: (v) {
                        if (v != null) {
                          setState(() => _preferredSessionMinutes = v);
                        }
                      },
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Text(
                'Công việc đưa vào kế hoạch (${_selectedTaskIds.length}/${eligibleTasks.length})',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: context.textPrimaryColor,
                ),
              ),
              const SizedBox(height: 6),
              if (eligibleTasks.isEmpty)
                Container(
                  width: double.infinity,
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: context.surfaceMutedColor,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: Text(
                    'Không có công việc chưa lên lịch hợp lệ để tạo kế hoạch.',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: context.textSecondaryColor,
                    ),
                  ),
                )
              else
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: ListView.builder(
                    shrinkWrap: true,
                    itemCount: eligibleTasks.length,
                    itemBuilder: (ctx, idx) {
                      final t = eligibleTasks[idx];
                      final checked = _selectedTaskIds.contains(t.id);
                      return CheckboxListTile(
                        key: ValueKey('setup_task_checkbox_${t.id}'),
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        value: checked,
                        title: Text(
                          t.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 13),
                        ),
                        subtitle: Text(
                          '${t.subject} • Ước tính ${t.estimatedMinutes}p',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: context.textSecondaryColor,
                          ),
                        ),
                        onChanged: (val) {
                          setState(() {
                            if (val == true) {
                              _selectedTaskIds.add(t.id);
                            } else {
                              _selectedTaskIds.remove(t.id);
                            }
                          });
                        },
                      );
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('setup_cancel_button'),
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        FilledButton.icon(
          key: const ValueKey('setup_generate_button'),
          onPressed: _selectedTaskIds.isEmpty
              ? null
              : () {
                  final selected = eligibleTasks
                      .where((t) => _selectedTaskIds.contains(t.id))
                      .toList();
                  Navigator.of(context).pop(
                    SmartTimetableSetupResult(
                      config: SmartSchedulingConfig(
                        horizonDays: _horizonDays,
                        maxDailyStudyMinutes: _maxDailyMinutes,
                        preferredSessionMinutes: _preferredSessionMinutes,
                      ),
                      selectedTasks: selected,
                    ),
                  );
                },
          icon: const Icon(Icons.auto_awesome_rounded, size: 18),
          label: const Text('Tạo đề xuất'),
        ),
      ],
    );
  }
}

/// Màn hình xem trước, chỉnh sửa, kiểm tra xung đột và xác nhận lưu đề xuất Smart Timetable (G9.0.3).
class SmartTimetablePreviewDialog extends StatefulWidget {
  final SmartTimetableProposal initialProposal;
  final SmartSchedulingConfig config;
  final List<StudyTask> selectedTasks;
  final List<ClassSchedule> fixedSchedules;
  final List<ClassScheduleOccurrence> occurrences;
  final List<StudyTask> allTasks;
  final List<ScheduledStudySession> confirmedSessions;
  final List<StudySession> studySessions;
  final SmartSchedulingEngine engine;
  final ScheduleConflictService conflictService;
  final Future<SmartTimetableConfirmResult> Function(
    List<ProposedStudySession> sessions,
    bool replaceExistingSmartPlanned,
  ) onConfirm;
  final DateTime? Function()? nowProvider;
  final String? aiAdvice;

  const SmartTimetablePreviewDialog({
    super.key,
    required this.initialProposal,
    required this.config,
    required this.selectedTasks,
    required this.fixedSchedules,
    required this.occurrences,
    required this.allTasks,
    required this.confirmedSessions,
    required this.studySessions,
    required this.onConfirm,
    this.engine = const SmartSchedulingEngine(),
    this.conflictService = const ScheduleConflictService(),
    this.nowProvider,
    this.aiAdvice,
  });

  @override
  State<SmartTimetablePreviewDialog> createState() =>
      _SmartTimetablePreviewDialogState();
}

class _SmartTimetablePreviewDialogState
    extends State<SmartTimetablePreviewDialog> {
  late SmartTimetableProposal _proposal;
  late List<ProposedStudySession> _editableSessions;
  Map<String, ConflictCheckResult> _conflicts = {};
  bool _isSaving = false;
  bool _replaceExistingSmartPlanned = false;
  String? _statusError;

  @override
  void initState() {
    super.initState();
    _proposal = widget.initialProposal;
    _editableSessions = List<ProposedStudySession>.from(
      widget.initialProposal.proposedSessions,
    );
    _recheckConflicts();
  }

  int get _replaceableExistingCount => widget.confirmedSessions
      .where(
        (s) =>
            s.source == ScheduledStudySessionSource.smartTimetable &&
            s.status == ScheduledStudySessionStatus.planned &&
            !s.isLocked,
      )
      .length;

  void _recheckConflicts() {
    final activeBackground = _replaceExistingSmartPlanned
        ? widget.confirmedSessions
              .where(
                (s) =>
                    !(s.source == ScheduledStudySessionSource.smartTimetable &&
                        s.status == ScheduledStudySessionStatus.planned &&
                        !s.isLocked),
              )
              .toList()
        : widget.confirmedSessions;

    final wrapper = SmartTimetableProposal(
      generatedAt: _proposal.generatedAt,
      proposedSessions: _editableSessions,
      unscheduledTasks: _proposal.unscheduledTasks,
      warnings: _proposal.warnings,
    );

    _conflicts = widget.conflictService.validateProposalConflicts(
      proposal: wrapper,
      fixedSchedules: widget.fixedSchedules,
      occurrences: widget.occurrences,
      existingTasks: widget.allTasks,
      confirmedSessions: activeBackground,
      activeStudySessions: widget.studySessions,
    );
  }

  void _regenerateProposal() {
    if (_isSaving) return;
    final regenerated = widget.engine.generateProposal(
      tasks: widget.selectedTasks,
      studySessions: widget.studySessions,
      fixedSchedules: widget.fixedSchedules,
      occurrences: widget.occurrences,
      confirmedScheduledSessions: _replaceExistingSmartPlanned
          ? widget.confirmedSessions
                .where(
                  (s) =>
                      !(s.source ==
                              ScheduledStudySessionSource.smartTimetable &&
                          s.status == ScheduledStudySessionStatus.planned &&
                          !s.isLocked),
                )
                .toList()
          : widget.confirmedSessions,
      config: widget.config,
      now: widget.nowProvider?.call(),
    );

    setState(() {
      _proposal = regenerated;
      _editableSessions = List<ProposedStudySession>.from(
        regenerated.proposedSessions,
      );
      _statusError = null;
      _recheckConflicts();
    });
  }

  Future<void> _editSessionAt(int index) async {
    if (_isSaving) return;
    final item = _editableSessions[index];
    final current = item.session;

    var pickedDate = current.scheduledDate;
    var startMin =
        ScheduledStudySession.parseTimeToMinutes(current.startTime) ?? 480;
    var duration = current.durationMinutes.clamp(
      widget.config.minSessionMinutes,
      widget.config.maxSessionMinutes,
    );

    final updated = await showDialog<ProposedStudySession>(
      context: context,
      builder: (ctx) {
        return StatefulBuilder(
          builder: (ctx, setLocalState) {
            final dateObj = DateTime.tryParse(pickedDate) ?? DateTime.now();
            final maxDur = (1440 - startMin).clamp(
              widget.config.minSessionMinutes,
              widget.config.maxSessionMinutes,
            );
            if (duration > maxDur) duration = maxDur;
            final endStr = SmartSchedulingEngine.formatMinutes(
              startMin + duration,
            );
            final startStr = SmartSchedulingEngine.formatMinutes(startMin);

            return AlertDialog(
              key: ValueKey('edit_proposed_session_dialog_${current.id}'),
              title: Text(
                'Sửa buổi học: ${item.task.title}',
                style: const TextStyle(fontSize: 16),
              ),
              content: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_today_rounded),
                    title: Text('Ngày: $pickedDate'),
                    trailing: const Text('Đổi'),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: dateObj,
                        firstDate: DateTime.now().subtract(
                          const Duration(days: 1),
                        ),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (d != null) {
                        setLocalState(() {
                          pickedDate = ScheduleConflictService.formatDateKey(d);
                        });
                      }
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.access_time_rounded),
                    title: Text('Khung giờ: $startStr - $endStr'),
                    trailing: const Text('Đổi giờ'),
                    onTap: () async {
                      final t = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay(
                          hour: startMin ~/ 60,
                          minute: startMin % 60,
                        ),
                      );
                      if (t != null) {
                        setLocalState(() {
                          startMin = t.hour * 60 + t.minute;
                        });
                      }
                    },
                  ),
                  const SizedBox(height: 8),
                  DropdownButtonFormField<int>(
                    key: const ValueKey('edit_session_duration_dropdown'),
                    initialValue: duration,
                    decoration: const InputDecoration(
                      labelText: 'Thời lượng (phút)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                    items: [30, 45, 60, 75, 90]
                        .where(
                          (d) =>
                              d >= widget.config.minSessionMinutes &&
                              d <= maxDur,
                        )
                        .map(
                          (d) => DropdownMenuItem(
                            value: d,
                            child: Text('$d phút'),
                          ),
                        )
                        .toList(),
                    onChanged: (v) {
                      if (v != null) setLocalState(() => duration = v);
                    },
                  ),
                ],
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('Hủy'),
                ),
                FilledButton(
                  key: const ValueKey('edit_session_apply_button'),
                  onPressed: () {
                    final newSession = current.copyWith(
                      scheduledDate: pickedDate,
                      startTime: startStr,
                      endTime: endStr,
                      updatedAt: DateTime.now().toUtc(),
                    );
                    Navigator.of(ctx).pop(
                      ProposedStudySession(
                        session: newSession,
                        task: item.task,
                        priorityScore: item.priorityScore,
                        reason: '${item.reason} (đã chỉnh tay)',
                      ),
                    );
                  },
                  child: const Text('Áp dụng'),
                ),
              ],
            );
          },
        );
      },
    );

    if (updated != null && mounted) {
      setState(() {
        _editableSessions[index] = updated;
        _statusError = null;
        _recheckConflicts();
      });
    }
  }

  void _removeSessionAt(int index) {
    if (_isSaving) return;
    setState(() {
      _editableSessions.removeAt(index);
      _statusError = null;
      _recheckConflicts();
    });
  }

  Future<void> _handleConfirmPressed() async {
    if (_isSaving || _editableSessions.isEmpty || _conflicts.isNotEmpty) return;

    setState(() {
      _isSaving = true;
      _statusError = null;
    });

    final result = await widget.onConfirm(
      List<ProposedStudySession>.from(_editableSessions),
      _replaceExistingSmartPlanned,
    );

    if (!mounted) return;
    if (result.succeeded) {
      Navigator.of(context).pop(result);
    } else {
      setState(() {
        _isSaving = false;
        _statusError = result.message;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final totalMinutes = _editableSessions.fold<int>(
      0,
      (sum, e) => sum + e.durationMinutes,
    );
    final grouped = <String, List<MapEntry<int, ProposedStudySession>>>{};
    for (var i = 0; i < _editableSessions.length; i++) {
      final item = _editableSessions[i];
      grouped.putIfAbsent(item.scheduledDate, () => []).add(MapEntry(i, item));
    }
    final sortedDates = grouped.keys.toList()..sort();

    return AlertDialog(
      key: const ValueKey('smart_timetable_preview_dialog'),
      title: const Row(
        children: [
          Icon(Icons.event_note_rounded, color: AppColors.primary),
          SizedBox(width: 8),
          Expanded(
            child: Text(
              'Xem trước kế hoạch đề xuất',
              style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700),
            ),
          ),
        ],
      ),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (widget.aiAdvice != null && widget.aiAdvice!.trim().isNotEmpty) ...[
                Container(
                  width: double.infinity,
                  margin: const EdgeInsets.only(bottom: 10),
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.08),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: AppColors.primary.withValues(alpha: 0.25),
                    ),
                  ),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Icon(
                        Icons.auto_awesome_rounded,
                        size: 16,
                        color: AppColors.primary,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.aiAdvice!.trim(),
                          style: const TextStyle(fontSize: 12),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              // Tổng quan đề xuất
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: context.surfaceMutedColor,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  '${_editableSessions.length} buổi đề xuất • Tổng $totalMinutes phút • ${_proposal.unscheduledTasks.length} công việc chưa xếp đủ',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimaryColor,
                  ),
                ),
              ),

              if (_statusError != null) ...[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey('preview_error_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.red.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.red.withValues(alpha: 0.4),
                    ),
                  ),
                  child: Text(
                    _statusError!,
                    style: const TextStyle(fontSize: 12, color: Colors.red),
                  ),
                ),
              ],

              if (_conflicts.isNotEmpty) ...[
                const SizedBox(height: 10),
                Container(
                  key: const ValueKey('preview_conflict_banner'),
                  width: double.infinity,
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(
                    color: Colors.orange.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: Colors.orange.withValues(alpha: 0.5),
                    ),
                  ),
                  child: Text(
                    'Phát hiện ${_conflicts.length} xung đột lịch. Vui lòng sửa hoặc xóa buổi bị trùng trước khi xác nhận lưu.',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Colors.deepOrange,
                    ),
                  ),
                ),
              ],

              if (_replaceableExistingCount > 0) ...[
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const ValueKey('preview_replace_existing_checkbox'),
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: _replaceExistingSmartPlanned,
                  title: Text(
                    'Thay thế $_replaceableExistingCount buổi Smart Timetable cũ chưa khóa',
                    style: const TextStyle(fontSize: 12.5),
                  ),
                  subtitle: Text(
                    'Mặc định giữ nguyên kế hoạch cũ đã xác nhận.',
                    style: TextStyle(
                      fontSize: 11,
                      color: context.textSecondaryColor,
                    ),
                  ),
                  onChanged: _isSaving
                      ? null
                      : (val) {
                          setState(() {
                            _replaceExistingSmartPlanned = val == true;
                            _recheckConflicts();
                          });
                        },
                ),
              ],

              const SizedBox(height: 12),
              if (_editableSessions.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'Chưa có buổi học nào trong danh sách đề xuất.',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.textSecondaryColor,
                    ),
                  ),
                )
              else
                ...sortedDates.map((dateKey) {
                  final items = grouped[dateKey]!;
                  return Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dateKey,
                          style: const TextStyle(
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.primary,
                          ),
                        ),
                        const SizedBox(height: 4),
                        ...items.map((entry) {
                          final idx = entry.key;
                          final item = entry.value;
                          final conflict = _conflicts[item.session.id];
                          return Card(
                            elevation: 0,
                            margin: const EdgeInsets.only(bottom: 6),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(10),
                              side: BorderSide(
                                color: conflict != null
                                    ? Colors.red
                                    : context.borderColor,
                              ),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(10),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          '${item.startTime} - ${item.endTime} (${item.durationMinutes}p)',
                                          style: const TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      IconButton(
                                        key: ValueKey(
                                          'preview_edit_btn_${item.session.id}',
                                        ),
                                        icon: const Icon(
                                          Icons.edit_outlined,
                                          size: 18,
                                        ),
                                        tooltip: 'Sửa buổi',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: _isSaving
                                            ? null
                                            : () => _editSessionAt(idx),
                                      ),
                                      IconButton(
                                        key: ValueKey(
                                          'preview_delete_btn_${item.session.id}',
                                        ),
                                        icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          size: 18,
                                          color: Colors.red,
                                        ),
                                        tooltip: 'Xóa buổi',
                                        visualDensity: VisualDensity.compact,
                                        onPressed: _isSaving
                                            ? null
                                            : () => _removeSessionAt(idx),
                                      ),
                                    ],
                                  ),
                                  Text(
                                    '${item.task.title} • ${item.task.subject}',
                                    style: const TextStyle(
                                      fontSize: 13,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    item.reason,
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: context.textSecondaryColor,
                                    ),
                                  ),
                                  if (conflict != null) ...[
                                    const SizedBox(height: 4),
                                    Text(
                                      conflict.errorMessage ?? 'Xung đột lịch',
                                      style: const TextStyle(
                                        fontSize: 11.5,
                                        color: Colors.red,
                                        fontWeight: FontWeight.w600,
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
                }),

              if (_proposal.unscheduledTasks.isNotEmpty) ...[
                const SizedBox(height: 8),
                const Text(
                  'Chưa xếp được đủ thời lượng:',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: Colors.deepOrange,
                  ),
                ),
                const SizedBox(height: 4),
                ..._proposal.unscheduledTasks.map(
                  (u) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Text(
                      '• ${u.task.title} (thiếu ${u.unallocatedMinutes}p): ${u.reason}',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: context.textSecondaryColor,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          key: const ValueKey('preview_cancel_button'),
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Hủy'),
        ),
        TextButton.icon(
          key: const ValueKey('preview_regenerate_button'),
          onPressed: _isSaving ? null : _regenerateProposal,
          icon: const Icon(Icons.refresh_rounded, size: 17),
          label: const Text('Tạo lại'),
        ),
        FilledButton.icon(
          key: const ValueKey('preview_confirm_button'),
          onPressed:
              (_isSaving || _editableSessions.isEmpty || _conflicts.isNotEmpty)
              ? null
              : _handleConfirmPressed,
          icon: _isSaving
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.check_rounded, size: 18),
          label: Text(_isSaving ? 'Đang lưu...' : 'Xác nhận lưu'),
        ),
      ],
    );
  }
}
