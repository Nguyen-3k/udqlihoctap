import 'dart:convert';
import 'package:flutter/foundation.dart';
import '../models/personal_time_block.dart';
import '../models/study_availability_config.dart';

/// Lưu trữ giả lập `StudyAvailabilityConfig` và `PersonalTimeBlock` trên non-Web (Desktop/Test).
class WebFlexibleScheduleStorage {
  static const String availabilityKey = 'exampilot_web_study_availability_v1';
  static const String timeBlocksKey = 'exampilot_web_personal_time_blocks_v1';

  static final Map<String, String> _simulatedStorage = {};

  static StudyAvailabilityConfig loadAvailability() {
    return StudyAvailabilityConfig.fromJsonString(
      _simulatedStorage[availabilityKey],
    );
  }

  static void saveAvailability(StudyAvailabilityConfig config) {
    _simulatedStorage[availabilityKey] = config.toJsonString();
  }

  static List<PersonalTimeBlock> loadTimeBlocks() {
    final raw = _simulatedStorage[timeBlocksKey];
    if (raw == null || raw.trim().isEmpty) return [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return [];
      final list = <PersonalTimeBlock>[];
      for (final item in decoded) {
        if (item is Map) {
          try {
            list.add(
              PersonalTimeBlock.fromMap(Map<String, dynamic>.from(item)),
            );
          } catch (_) {}
        }
      }
      return list..sort((a, b) {
        final d = a.date.compareTo(b.date);
        if (d != 0) return d;
        return a.startTime.compareTo(b.startTime);
      });
    } catch (_) {
      return [];
    }
  }

  static void saveTimeBlocks(List<PersonalTimeBlock> blocks) {
    _simulatedStorage[timeBlocksKey] = jsonEncode(
      blocks.map((b) => b.toMap()).toList(),
    );
  }

  @visibleForTesting
  static void resetAllSimulatedStorageForTesting() {
    _simulatedStorage.clear();
  }
}
