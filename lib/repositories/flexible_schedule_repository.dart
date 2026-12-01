import 'package:flutter/foundation.dart';
import 'package:sqflite/sqflite.dart';

import '../database/database_helper.dart';
import '../models/personal_time_block.dart';
import '../models/study_availability_config.dart';
import '../services/flexible_schedule_storage.dart';

/// Repository quản lý `StudyAvailabilityConfig` và `PersonalTimeBlock` trên cả SQLite và Web Preview.
class FlexibleScheduleRepository {
  static const String _defaultAvailabilityId = 'default_availability';

  final DatabaseHelper? _dbHelper;
  final bool _isWebPreviewForced;

  FlexibleScheduleRepository({
    DatabaseHelper? dbHelper,
    bool useWebPreview = false,
  }) : _isWebPreviewForced = useWebPreview,
       _dbHelper = useWebPreview
           ? null
           : (dbHelper ?? (kIsWeb ? null : DatabaseHelper.instance));

  bool get isWebPreview => _isWebPreviewForced || (kIsWeb && _dbHelper == null);

  Future<StudyAvailabilityConfig> getAvailabilityConfig() async {
    if (isWebPreview) {
      return WebFlexibleScheduleStorage.loadAvailability();
    }

    try {
      final db = await _dbHelper!.database;
      await DatabaseHelper.createFlexibleSchedulingTables(db);
      final rows = await db.query(
        DatabaseHelper.tableStudyAvailability,
        where: '${DatabaseHelper.columnAvailabilityId} = ?',
        whereArgs: [_defaultAvailabilityId],
      );
      if (rows.isEmpty) {
        return const StudyAvailabilityConfig();
      }
      return StudyAvailabilityConfig.fromJsonString(
        rows.first[DatabaseHelper.columnAvailabilityJson]?.toString(),
      );
    } catch (e) {
      debugPrint('Lỗi đọc StudyAvailabilityConfig: $e');
      return const StudyAvailabilityConfig();
    }
  }

  Future<void> saveAvailabilityConfig(StudyAvailabilityConfig config) async {
    if (isWebPreview) {
      WebFlexibleScheduleStorage.saveAvailability(config);
      return;
    }

    final db = await _dbHelper!.database;
    await DatabaseHelper.createFlexibleSchedulingTables(db);
    await db.insert(
      DatabaseHelper.tableStudyAvailability,
      {
        DatabaseHelper.columnAvailabilityId: _defaultAvailabilityId,
        DatabaseHelper.columnAvailabilityJson: config.toJsonString(),
        DatabaseHelper.columnAvailabilityUpdatedAt: DateTime.now()
            .toUtc()
            .toIso8601String(),
      },
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  Future<List<PersonalTimeBlock>> getAllTimeBlocks() async {
    if (isWebPreview) {
      return WebFlexibleScheduleStorage.loadTimeBlocks();
    }

    final db = await _dbHelper!.database;
    await DatabaseHelper.createFlexibleSchedulingTables(db);
    final rows = await db.query(
      DatabaseHelper.tablePersonalTimeBlocks,
      orderBy:
          '${DatabaseHelper.columnTimeBlockDate} ASC, ${DatabaseHelper.columnTimeBlockStartTime} ASC',
    );
    return rows.map((r) => PersonalTimeBlock.fromMap(r)).toList();
  }

  Future<PersonalTimeBlock> upsertTimeBlock(PersonalTimeBlock block) async {
    block.validate();
    if (isWebPreview) {
      final current = WebFlexibleScheduleStorage.loadTimeBlocks();
      current.removeWhere((b) => b.id == block.id);
      current.add(block);
      WebFlexibleScheduleStorage.saveTimeBlocks(current);
      return block;
    }

    final db = await _dbHelper!.database;
    await DatabaseHelper.createFlexibleSchedulingTables(db);
    await db.insert(
      DatabaseHelper.tablePersonalTimeBlocks,
      block.toMap(),
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
    return block;
  }

  Future<void> deleteTimeBlock(String id) async {
    if (isWebPreview) {
      final current = WebFlexibleScheduleStorage.loadTimeBlocks();
      current.removeWhere((b) => b.id == id);
      WebFlexibleScheduleStorage.saveTimeBlocks(current);
      return;
    }

    final db = await _dbHelper!.database;
    await DatabaseHelper.createFlexibleSchedulingTables(db);
    await db.delete(
      DatabaseHelper.tablePersonalTimeBlocks,
      where: '${DatabaseHelper.columnTimeBlockId} = ?',
      whereArgs: [id],
    );
  }

  Future<void> replaceAllTimeBlocks(List<PersonalTimeBlock> blocks) async {
    for (final b in blocks) {
      b.validate();
    }
    if (isWebPreview) {
      WebFlexibleScheduleStorage.saveTimeBlocks(blocks);
      return;
    }

    final db = await _dbHelper!.database;
    await db.transaction((txn) async {
      await DatabaseHelper.createFlexibleSchedulingTables(txn);
      await txn.delete(DatabaseHelper.tablePersonalTimeBlocks);
      for (final b in blocks) {
        await txn.insert(
          DatabaseHelper.tablePersonalTimeBlocks,
          b.toMap(),
          conflictAlgorithm: ConflictAlgorithm.replace,
        );
      }
    });
  }
}
