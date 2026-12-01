import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:web/web.dart' as web;
import '../models/personal_time_block.dart';
import '../models/study_availability_config.dart';

/// Lưu trữ bền vững `StudyAvailabilityConfig` và `PersonalTimeBlock` trên Web (`localStorage`).
class WebFlexibleScheduleStorage {
  static const String availabilityKey = 'exampilot_web_study_availability_v1';
  static const String timeBlocksKey = 'exampilot_web_personal_time_blocks_v1';

  static StudyAvailabilityConfig loadAvailability() {
    try {
      final raw = web.window.localStorage.getItem(availabilityKey);
      return StudyAvailabilityConfig.fromJsonString(raw);
    } catch (_) {
      return const StudyAvailabilityConfig();
    }
  }

  static void saveAvailability(StudyAvailabilityConfig config) {
    try {
      web.window.localStorage.setItem(availabilityKey, config.toJsonString());
    } catch (e) {
      debugPrint('Lỗi lưu StudyAvailabilityConfig trên Web: $e');
    }
  }

  static List<PersonalTimeBlock> loadTimeBlocks() {
    try {
      final raw = web.window.localStorage.getItem(timeBlocksKey);
      if (raw == null || raw.trim().isEmpty) return [];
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
    try {
      web.window.localStorage.setItem(
        timeBlocksKey,
        jsonEncode(blocks.map((b) => b.toMap()).toList()),
      );
    } catch (e) {
      debugPrint('Lỗi lưu PersonalTimeBlock trên Web: $e');
    }
  }

  @visibleForTesting
  static void resetAllSimulatedStorageForTesting() {
    try {
      web.window.localStorage.removeItem(availabilityKey);
      web.window.localStorage.removeItem(timeBlocksKey);
    } catch (_) {}
  }
}
