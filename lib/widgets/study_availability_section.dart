import 'package:flutter/material.dart';

import '../models/personal_time_block.dart';
import '../models/study_availability_config.dart';
import '../services/schedule_conflict_service.dart';
import '../services/smart_scheduling_engine.dart';
import '../theme/app_colors.dart';

/// Khu vực cài đặt Thời gian học linh hoạt (Sáng / Chiều / Tối, ngày trong tuần, nghỉ, giới hạn ngày)
/// và Quản lý khoảng thời gian bận cá nhân trong tab Cá nhân.
class StudyAvailabilitySection extends StatelessWidget {
  final StudyAvailabilityConfig config;
  final List<PersonalTimeBlock> timeBlocks;
  final ValueChanged<StudyAvailabilityConfig> onUpdateConfig;
  final ValueChanged<PersonalTimeBlock>? onAddTimeBlock;
  final ValueChanged<PersonalTimeBlock>? onDeleteTimeBlock;

  const StudyAvailabilitySection({
    super.key,
    required this.config,
    required this.timeBlocks,
    required this.onUpdateConfig,
    this.onAddTimeBlock,
    this.onDeleteTimeBlock,
  });

  static const _weekdayLabels = <int, String>{
    1: 'T2',
    2: 'T3',
    3: 'T4',
    4: 'T5',
    5: 'T6',
    6: 'T7',
    7: 'CN',
  };

  Future<void> _pickPeriodTime(
    BuildContext context, {
    required StudyPeriodSlot slot,
    required bool isStart,
    required ValueChanged<StudyPeriodSlot> onChanged,
  }) async {
    final initialMin = isStart ? slot.startMinutes : slot.endMinutes;
    final picked = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(hour: initialMin ~/ 60, minute: initialMin % 60),
    );
    if (picked == null) return;
    final formatted = SmartSchedulingEngine.formatMinutes(
      picked.hour * 60 + picked.minute,
    );
    final updated = isStart
        ? slot.copyWith(startTime: formatted)
        : slot.copyWith(endTime: formatted);
    if (updated.isValid) {
      onChanged(updated);
    } else if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Giờ kết thúc phải lớn hơn giờ bắt đầu.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _openAddTimeBlockDialog(BuildContext context) async {
    if (onAddTimeBlock == null) return;
    final titleController = TextEditingController();
    var selectedDate = DateTime.now().add(const Duration(days: 1));
    var startMin = 13 * 60;
    var endMin = 17 * 60 + 30;

    final created = await showDialog<PersonalTimeBlock>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setLocal) {
          final dateStr = ScheduleConflictService.formatDateKey(selectedDate);
          final startStr = SmartSchedulingEngine.formatMinutes(startMin);
          final endStr = SmartSchedulingEngine.formatMinutes(endMin);
          return AlertDialog(
            title: const Text('Thêm thời gian bận cá nhân'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  TextField(
                    key: const ValueKey('time_block_title_input'),
                    controller: titleController,
                    decoration: const InputDecoration(
                      labelText: 'Lý do bận (vd: Đi chơi, Việc gia đình)',
                      border: OutlineInputBorder(),
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 10),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.calendar_today_rounded),
                    title: Text('Ngày: $dateStr'),
                    trailing: const Text('Chọn'),
                    onTap: () async {
                      final d = await showDatePicker(
                        context: ctx,
                        initialDate: selectedDate,
                        firstDate: DateTime.now().subtract(
                          const Duration(days: 1),
                        ),
                        lastDate: DateTime.now().add(const Duration(days: 365)),
                      );
                      if (d != null) setLocal(() => selectedDate = d);
                    },
                  ),
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    leading: const Icon(Icons.access_time_rounded),
                    title: Text('Từ $startStr đến $endStr'),
                    trailing: const Text('Đổi giờ'),
                    onTap: () async {
                      final s = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay(
                          hour: startMin ~/ 60,
                          minute: startMin % 60,
                        ),
                      );
                      if (s == null || !ctx.mounted) return;
                      final e = await showTimePicker(
                        context: ctx,
                        initialTime: TimeOfDay(
                          hour: endMin ~/ 60,
                          minute: endMin % 60,
                        ),
                      );
                      if (e != null) {
                        setLocal(() {
                          startMin = s.hour * 60 + s.minute;
                          endMin = e.hour * 60 + e.minute;
                        });
                      }
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Hủy'),
              ),
              FilledButton(
                key: const ValueKey('time_block_save_button'),
                onPressed: () {
                  final title = titleController.text.trim();
                  if (title.isEmpty || endMin <= startMin) return;
                  final now = DateTime.now().toUtc();
                  Navigator.of(ctx).pop(
                    PersonalTimeBlock(
                      id: 'ptb_${now.microsecondsSinceEpoch}',
                      title: title,
                      date: dateStr,
                      startTime: startStr,
                      endTime: endStr,
                      createdAt: now,
                      updatedAt: now,
                    ),
                  );
                },
                child: const Text('Lưu'),
              ),
            ],
          );
        },
      ),
    );
    titleController.dispose();
    if (created != null) {
      onAddTimeBlock!(created);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      key: const ValueKey('study_availability_section'),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: context.surfaceColor,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: context.borderColor),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(
                Icons.schedule_send_rounded,
                size: 20,
                color: AppColors.primary,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Thời gian học có thể lựa chọn',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: context.textPrimaryColor,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          _PeriodRow(
            keyPrefix: 'morning',
            slot: config.morning,
            onToggle: (v) =>
                onUpdateConfig(config.copyWith(morning: config.morning.copyWith(enabled: v))),
            onTapStart: () => _pickPeriodTime(
              context,
              slot: config.morning,
              isStart: true,
              onChanged: (s) => onUpdateConfig(config.copyWith(morning: s)),
            ),
            onTapEnd: () => _pickPeriodTime(
              context,
              slot: config.morning,
              isStart: false,
              onChanged: (s) => onUpdateConfig(config.copyWith(morning: s)),
            ),
          ),
          const SizedBox(height: 8),
          _PeriodRow(
            keyPrefix: 'afternoon',
            slot: config.afternoon,
            onToggle: (v) => onUpdateConfig(
              config.copyWith(afternoon: config.afternoon.copyWith(enabled: v)),
            ),
            onTapStart: () => _pickPeriodTime(
              context,
              slot: config.afternoon,
              isStart: true,
              onChanged: (s) => onUpdateConfig(config.copyWith(afternoon: s)),
            ),
            onTapEnd: () => _pickPeriodTime(
              context,
              slot: config.afternoon,
              isStart: false,
              onChanged: (s) => onUpdateConfig(config.copyWith(afternoon: s)),
            ),
          ),
          const SizedBox(height: 8),
          _PeriodRow(
            keyPrefix: 'evening',
            slot: config.evening,
            onToggle: (v) =>
                onUpdateConfig(config.copyWith(evening: config.evening.copyWith(enabled: v))),
            onTapStart: () => _pickPeriodTime(
              context,
              slot: config.evening,
              isStart: true,
              onChanged: (s) => onUpdateConfig(config.copyWith(evening: s)),
            ),
            onTapEnd: () => _pickPeriodTime(
              context,
              slot: config.evening,
              isStart: false,
              onChanged: (s) => onUpdateConfig(config.copyWith(evening: s)),
            ),
          ),
          const SizedBox(height: 12),
          Text(
            'Ngày trong tuần có thể học',
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: context.textPrimaryColor,
            ),
          ),
          const SizedBox(height: 6),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: _weekdayLabels.entries.map((e) {
              final selected = config.allowedWeekdays.contains(e.key);
              return FilterChip(
                key: ValueKey('availability_weekday_${e.key}'),
                label: Text(e.value),
                selected: selected,
                visualDensity: VisualDensity.compact,
                onSelected: (val) {
                  final next = Set<int>.from(config.allowedWeekdays);
                  if (val) {
                    next.add(e.key);
                  } else if (next.length > 1) {
                    next.remove(e.key);
                  }
                  onUpdateConfig(config.copyWith(allowedWeekdays: next));
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: const ValueKey('availability_daily_limit'),
                  initialValue: [120, 180, 240, 300, 360].contains(
                    config.maxDailyStudyMinutes,
                  )
                      ? config.maxDailyStudyMinutes
                      : 240,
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
                    if (v != null) {
                      onUpdateConfig(config.copyWith(maxDailyStudyMinutes: v));
                    }
                  },
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: DropdownButtonFormField<int>(
                  key: const ValueKey('availability_break_gap'),
                  initialValue: [0, 10, 15, 20, 30].contains(
                    config.breakGapMinutes,
                  )
                      ? config.breakGapMinutes
                      : 15,
                  decoration: const InputDecoration(
                    labelText: 'Nghỉ giữa buổi',
                    border: OutlineInputBorder(),
                    isDense: true,
                  ),
                  items: const [
                    DropdownMenuItem(value: 0, child: Text('0 phút')),
                    DropdownMenuItem(value: 10, child: Text('10 phút')),
                    DropdownMenuItem(value: 15, child: Text('15 phút')),
                    DropdownMenuItem(value: 20, child: Text('20 phút')),
                    DropdownMenuItem(value: 30, child: Text('30 phút')),
                  ],
                  onChanged: (v) {
                    if (v != null) {
                      onUpdateConfig(config.copyWith(breakGapMinutes: v));
                    }
                  },
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                child: Text(
                  'Thời gian bận cá nhân (${timeBlocks.length})',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: context.textPrimaryColor,
                  ),
                ),
              ),
              if (onAddTimeBlock != null)
                TextButton.icon(
                  key: const ValueKey('add_personal_time_block_btn'),
                  onPressed: () => _openAddTimeBlockDialog(context),
                  icon: const Icon(Icons.add_rounded, size: 17),
                  label: const Text('Thêm lịch bận'),
                ),
            ],
          ),
          if (timeBlocks.isNotEmpty)
            ...timeBlocks.take(5).map(
              (b) => Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '• ${b.date} (${b.startTime}-${b.endTime}): ${b.title}',
                        style: TextStyle(
                          fontSize: 12,
                          color: context.textSecondaryColor,
                        ),
                      ),
                    ),
                    if (onDeleteTimeBlock != null)
                      IconButton(
                        icon: const Icon(
                          Icons.close_rounded,
                          size: 16,
                          color: Colors.red,
                        ),
                        visualDensity: VisualDensity.compact,
                        onPressed: () => onDeleteTimeBlock!(b),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _PeriodRow extends StatelessWidget {
  final String keyPrefix;
  final StudyPeriodSlot slot;
  final ValueChanged<bool> onToggle;
  final VoidCallback onTapStart;
  final VoidCallback onTapEnd;

  const _PeriodRow({
    required this.keyPrefix,
    required this.slot,
    required this.onToggle,
    required this.onTapStart,
    required this.onTapEnd,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
      decoration: BoxDecoration(
        color: context.surfaceMutedColor,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  slot.label.toUpperCase(),
                  style: const TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                    color: AppColors.primary,
                  ),
                ),
                const SizedBox(height: 2),
                Wrap(
                  spacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    InkWell(
                      onTap: slot.enabled ? onTapStart : null,
                      child: Text(
                        slot.startTime,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: slot.enabled
                              ? context.textPrimaryColor
                              : context.textSecondaryColor,
                        ),
                      ),
                    ),
                    const Text('–'),
                    InkWell(
                      onTap: slot.enabled ? onTapEnd : null,
                      child: Text(
                        slot.endTime,
                        style: TextStyle(
                          fontSize: 13.5,
                          fontWeight: FontWeight.w600,
                          color: slot.enabled
                              ? context.textPrimaryColor
                              : context.textSecondaryColor,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
          Switch(
            key: ValueKey('availability_switch_$keyPrefix'),
            value: slot.enabled,
            onChanged: onToggle,
          ),
        ],
      ),
    );
  }
}
