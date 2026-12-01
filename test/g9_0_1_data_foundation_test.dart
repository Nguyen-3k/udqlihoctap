import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:exampilot/database/database_helper.dart';
import 'package:exampilot/models/scheduled_study_session.dart';
import 'package:exampilot/models/study_session.dart';
import 'package:exampilot/models/study_task.dart';
import 'package:exampilot/models/subject.dart';
import 'package:exampilot/repositories/profile_repository.dart';
import 'package:exampilot/repositories/schedule_repository.dart';
import 'package:exampilot/repositories/scheduled_session_repository.dart';
import 'package:exampilot/repositories/session_repository.dart';
import 'package:exampilot/repositories/subject_repository.dart';
import 'package:exampilot/repositories/task_repository.dart';
import 'package:exampilot/services/backup_service.dart';
import 'package:exampilot/services/scheduled_session_storage.dart';
import 'package:exampilot/services/scheduled_session_storage_codec.dart';

void main() {
  sqfliteFfiInit();
  databaseFactory = databaseFactoryFfi;

  Future<Database> openFreshV13Db() async {
    final db = await databaseFactory.openDatabase(
      inMemoryDatabasePath,
      options: OpenDatabaseOptions(
        version: DatabaseHelper.databaseVersion,
        onConfigure: DatabaseHelper.configureDatabase,
        onCreate: (db, version) =>
            DatabaseHelper.instance.createForTesting(db, version),
        onUpgrade: (db, oldVersion, newVersion) =>
            DatabaseHelper.instance.upgradeForTesting(db, oldVersion, newVersion),
      ),
    );
    DatabaseHelper.instance.setDatabaseForTesting(db);
    return db;
  }

  group('G9.0.1 – 1. ScheduledStudySession Model & Derived State', () {
    test('Serialization / deserialization, UTC timestamps & derived duration', () {
      final created = DateTime.utc(2026, 11, 29, 10, 0);
      final updated = DateTime.utc(2026, 11, 29, 10, 30);

      final session = ScheduledStudySession(
        id: 'sched_sess_1',
        taskId: 'task_1',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '19:00',
        endTime: '20:30',
        status: ScheduledStudySessionStatus.planned,
        source: ScheduledStudySessionSource.smartTimetable,
        isLocked: true,
        createdAt: created,
        updatedAt: updated,
      );

      expect(session.durationMinutes, 90);
      expect(session.estimatedMinutes, 90);
      expect(session.status.isActive, isTrue);

      final map = session.toMap();
      expect(map['is_locked'], 1);
      expect(map['status'], 'planned');
      expect(map['source'], 'smart_timetable');
      expect(map.containsKey('estimated_minutes'), isFalse);

      final restored = ScheduledStudySession.fromMap(map);
      expect(restored, equals(session));
    });

    test('Validation rejects invalid date, time, empty subjectId or endTime <= startTime', () {
      final now = DateTime.utc(2026, 11, 29, 10, 0);

      expect(
        () => ScheduledStudySession(
          id: 's1',
          subjectId: '',
          scheduledDate: '2026-12-01',
          startTime: '08:00',
          endTime: '09:00',
          createdAt: now,
          updatedAt: now,
        ).validate(),
        throwsArgumentError,
      );

      expect(
        () => ScheduledStudySession(
          id: 's1',
          subjectId: 'subj_1',
          scheduledDate: '2026-02-30',
          startTime: '08:00',
          endTime: '09:00',
          createdAt: now,
          updatedAt: now,
        ).validate(),
        throwsArgumentError,
      );

      expect(
        () => ScheduledStudySession(
          id: 's1',
          subjectId: 'subj_1',
          scheduledDate: '2026-12-01',
          startTime: '10:00',
          endTime: '09:00',
          createdAt: now,
          updatedAt: now,
        ).validate(),
        throwsArgumentError,
      );
    });

    test('Derived missed status computes safely without mutating DB state', () {
      final now = DateTime.utc(2026, 11, 29, 10, 0);
      final planned = ScheduledStudySession(
        id: 's1',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '14:00',
        endTime: '15:30',
        status: ScheduledStudySessionStatus.planned,
        createdAt: now,
        updatedAt: now,
      );

      expect(planned.isMissedAt(DateTime(2026, 12, 1, 15, 0)), isFalse);
      expect(
        planned.effectiveStatusAt(DateTime(2026, 12, 1, 15, 0)),
        ScheduledStudySessionStatus.planned,
      );

      expect(planned.isMissedAt(DateTime(2026, 12, 1, 15, 31)), isTrue);
      expect(
        planned.effectiveStatusAt(DateTime(2026, 12, 1, 15, 31)),
        ScheduledStudySessionStatus.missed,
      );

      final completed = planned.copyWith(
        status: ScheduledStudySessionStatus.completed,
      );
      expect(completed.isMissedAt(DateTime(2026, 12, 5, 10, 0)), isFalse);
    });
  });

  group('G9.0.1 – 2. SQLite Migration v12 -> v13 & Legacy Compatibility', () {
    test('Upgrades v12 DB to v13, creates scheduled_sessions & preserves legacy task schedule', () async {
      final tempDir = Directory.systemTemp.createTempSync('exampilot_v12_');
      addTearDown(() {
        if (tempDir.existsSync()) {
          tempDir.deleteSync(recursive: true);
        }
      });
      final dbPath = p.join(tempDir.path, 'migration_test.db');

      final db = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: 12,
          onConfigure: DatabaseHelper.configureDatabase,
          onCreate: (db, version) async {
            await DatabaseHelper.instance.createForTesting(db, 12);
          },
        ),
      );

      // Insert legacy task with scheduled_date, start_time, end_time in v12 DB
      await db.insert(DatabaseHelper.tableTasks, {
        'id': 'legacy_task_1',
        'title': 'Ôn tập chương 1',
        'subject_id': 'subj_1',
        'subject': 'Toán cao cấp',
        'deadline': '2026-12-10T23:59:00.000',
        'estimated_minutes': 60,
        'priority': 'high',
        'status': 'todo',
        'notes': 'Giữ nguyên lịch cũ',
        'reminder_enabled': 0,
        'reminder_minutes': 10,
        'scheduled_date': '2026-12-05',
        'start_time': '08:00',
        'end_time': '09:00',
      });

      await db.close();

      // Reopen as v13 triggering _onUpgrade(12 -> 13)
      final upgradedDb = await databaseFactory.openDatabase(
        dbPath,
        options: OpenDatabaseOptions(
          version: DatabaseHelper.databaseVersion,
          onConfigure: DatabaseHelper.configureDatabase,
          onUpgrade: (db, oldVersion, newVersion) =>
              DatabaseHelper.instance.upgradeForTesting(db, oldVersion, newVersion),
        ),
      );

      expect(DatabaseHelper.databaseVersion, greaterThanOrEqualTo(14));

      final tables = await upgradedDb.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [DatabaseHelper.tableScheduledSessions],
      );
      expect(tables, isNotEmpty);

      // Legacy task schedule data untouched & NOT auto-copied into scheduled_sessions
      final tasks = await upgradedDb.query(DatabaseHelper.tableTasks);
      expect(tasks.length, 1);
      expect(tasks.first['scheduled_date'], '2026-12-05');
      expect(tasks.first['start_time'], '08:00');
      expect(tasks.first['end_time'], '09:00');

      final schedRows = await upgradedDb.query(
        DatabaseHelper.tableScheduledSessions,
      );
      expect(schedRows, isEmpty);

      await upgradedDb.close();
    });
  });

  group('G9.0.1 – 3. SQLite CRUD, Foreign Keys & StudySession History Preservation', () {
    late TaskRepository taskRepo;
    late SubjectRepository subjectRepo;
    late SessionRepository sessionRepo;
    late ScheduledSessionRepository scheduledRepo;

    setUp(() async {
      await openFreshV13Db();
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      subjectRepo = SubjectRepository(dbHelper: DatabaseHelper.instance);
      sessionRepo = SessionRepository(dbHelper: DatabaseHelper.instance);
      scheduledRepo = ScheduledSessionRepository(
        dbHelper: DatabaseHelper.instance,
      );
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    test('CRUD & queries by date, range, taskId, subjectId', () async {
      await taskRepo.insertTask(
        StudyTask(
          id: 't1',
          title: 'Bài tập tích phân',
          subjectId: 'subj_1',
          subject: 'Toán cao cấp',
          estimatedMinutes: 90,
        ),
      );

      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final s1 = ScheduledStudySession(
        id: 'ss_1',
        taskId: 't1',
        subjectId: 'subj_1',
        scheduledDate: '2026-12-01',
        startTime: '09:00',
        endTime: '10:30',
        source: ScheduledStudySessionSource.smartTimetable,
        isLocked: false,
        createdAt: now,
        updatedAt: now,
      );
      final s2 = ScheduledStudySession(
        id: 'ss_2',
        taskId: null,
        subjectId: 'subj_2',
        scheduledDate: '2026-12-03',
        startTime: '19:00',
        endTime: '20:00',
        source: ScheduledStudySessionSource.manual,
        isLocked: true,
        createdAt: now,
        updatedAt: now,
      );

      await scheduledRepo.createSessionsBatch([s1, s2]);

      expect((await scheduledRepo.getAllSessions()).length, 2);
      expect((await scheduledRepo.getSessionsByDate('2026-12-01')).length, 1);
      expect(
        (await scheduledRepo.getSessionsInDateRange(
          '2026-12-01',
          '2026-12-02',
        )).length,
        1,
      );
      expect((await scheduledRepo.getSessionsByTaskId('t1')).length, 1);
      expect((await scheduledRepo.getSessionsBySubjectId('subj_2')).length, 1);

      final updated = await scheduledRepo.updateStatus(
        'ss_1',
        ScheduledStudySessionStatus.inProgress,
      );
      expect(updated.status, ScheduledStudySessionStatus.inProgress);

      await scheduledRepo.deleteSession('ss_2');
      expect(await scheduledRepo.getSessionById('ss_2'), isNull);
      expect((await scheduledRepo.getAllSessions()).length, 1);
    });

    test('Deleting task/subject cascades scheduled_sessions but preserves StudySession history', () async {
      await taskRepo.insertTask(
        StudyTask(
          id: 't_del',
          title: 'Ôn SQL',
          subjectId: 'subj_3',
          subject: 'Cơ sở dữ liệu',
        ),
      );

      final now = DateTime.utc(2026, 11, 29, 12, 0);
      final planned = ScheduledStudySession(
        id: 'ss_linked',
        taskId: 't_del',
        subjectId: 'subj_3',
        scheduledDate: '2026-12-02',
        startTime: '14:00',
        endTime: '15:00',
        createdAt: now,
        updatedAt: now,
      );
      await scheduledRepo.createSession(planned);

      // Actual StudySession linked to scheduledSessionId
      final actual = StudySession(
        id: 'act_1',
        subjectId: 'subj_3',
        subjectNameSnapshot: 'Cơ sở dữ liệu',
        taskId: 't_del',
        taskTitleSnapshot: 'Ôn SQL',
        scheduledSessionId: 'ss_linked',
        startedAt: now,
        endedAt: now.add(const Duration(minutes: 50)),
        lastHeartbeatAt: now.add(const Duration(minutes: 50)),
        lastStateChangedAt: now.add(const Duration(minutes: 50)),
        studyDate: '2026-12-02',
        verifiedStudySeconds: 3000,
        status: StudySessionStatus.completed,
      );
      await sessionRepo.createSession(actual);

      // 1. Delete task -> scheduled_session deleted by CASCADE, StudySession preserved!
      await taskRepo.deleteTask('t_del');
      expect(await scheduledRepo.getSessionById('ss_linked'), isNull);

      final preservedAfterTaskDelete = await sessionRepo.getSessionById('act_1');
      expect(preservedAfterTaskDelete, isNotNull);
      expect(preservedAfterTaskDelete!.verifiedStudySeconds, 3000);
      expect(preservedAfterTaskDelete.taskTitleSnapshot, 'Ôn SQL');

      // 2. Create subject-level session, then delete subject -> scheduled_session deleted, StudySession preserved!
      await scheduledRepo.createSession(
        ScheduledStudySession(
          id: 'ss_subj_only',
          taskId: null,
          subjectId: 'subj_3',
          scheduledDate: '2026-12-04',
          startTime: '09:00',
          endTime: '10:00',
          createdAt: now,
          updatedAt: now,
        ),
      );

      await subjectRepo.deleteSubject('subj_3');
      expect(await scheduledRepo.getSessionById('ss_subj_only'), isNull);

      final preservedAfterSubjectDelete = await sessionRepo.getSessionById('act_1');
      expect(preservedAfterSubjectDelete, isNotNull);
      expect(preservedAfterSubjectDelete!.subjectNameSnapshot, 'Cơ sở dữ liệu');
    });
  });

  group('G9.0.1 – 4. Web Preview Persistence & Cascade Consistency', () {
    setUp(() {
      WebScheduledSessionStorage.resetAllSimulatedStorageForTesting();
    });

    test('Web CRUD, corrupt JSON safety & cascade delete when deleting task/subject', () async {
      final taskRepo = TaskRepository(useWebPreview: true);
      final subjectRepo = SubjectRepository(useWebPreview: true);
      final scheduledRepo = ScheduledSessionRepository(useWebPreview: true);

      await subjectRepo.insertSubject(
        const Subject(
          id: 'web_subj_1',
          name: 'Mạng máy tính',
          description: '',
          icon: Icons.lan_rounded,
          color: Color(0xFF0284C7),
        ),
      );
      await taskRepo.insertTask(
        StudyTask(
          id: 'web_task_1',
          title: 'Đọc TCP/IP',
          subjectId: 'web_subj_1',
          subject: 'Mạng máy tính',
        ),
      );

      final now = DateTime.utc(2026, 11, 29, 13, 0);
      await scheduledRepo.createSessionsBatch([
        ScheduledStudySession(
          id: 'w_1',
          taskId: 'web_task_1',
          subjectId: 'web_subj_1',
          scheduledDate: '2026-12-02',
          startTime: '20:00',
          endTime: '21:00',
          source: ScheduledStudySessionSource.smartTimetable,
          createdAt: now,
          updatedAt: now,
        ),
        ScheduledStudySession(
          id: 'w_2',
          taskId: null,
          subjectId: 'web_subj_1',
          scheduledDate: '2026-12-01',
          startTime: '08:00',
          endTime: '09:00',
          source: ScheduledStudySessionSource.manual,
          createdAt: now,
          updatedAt: now,
        ),
      ]);

      final loaded = await scheduledRepo.getAllSessions();
      expect(loaded.map((e) => e.id).toList(), ['w_2', 'w_1']);

      // Deleting task cascades w_1, keeps w_2
      await taskRepo.deleteTask('web_task_1');
      expect((await scheduledRepo.getAllSessions()).map((e) => e.id).toList(), [
        'w_2',
      ]);

      // Deleting subject cascades w_2
      await subjectRepo.deleteSubject('web_subj_1');
      expect(await scheduledRepo.getAllSessions(), isEmpty);

      // Corrupt JSON does not throw
      WebScheduledSessionStorage.setRawStorageValueForTesting(
        ScheduledSessionStorageCodec.scheduledSessionsStorageKey,
        '{not valid json',
      );
      expect(await scheduledRepo.getAllSessions(), isEmpty);
    });
  });

  group('G9.0.1 – 5. Backup & Restore Compatibility', () {
    late TaskRepository taskRepo;
    late SubjectRepository subjectRepo;
    late ProfileRepository profileRepo;
    late ScheduleRepository scheduleRepo;
    late ScheduledSessionRepository scheduledRepo;
    late BackupService backupService;

    setUp(() async {
      await openFreshV13Db();
      taskRepo = TaskRepository(dbHelper: DatabaseHelper.instance);
      subjectRepo = SubjectRepository(dbHelper: DatabaseHelper.instance);
      profileRepo = ProfileRepository(dbHelper: DatabaseHelper.instance);
      scheduleRepo = ScheduleRepository(dbHelper: DatabaseHelper.instance);
      scheduledRepo = ScheduledSessionRepository(
        dbHelper: DatabaseHelper.instance,
      );
      backupService = BackupService(
        taskRepository: taskRepo,
        subjectRepository: subjectRepo,
        profileRepository: profileRepo,
        scheduleRepository: scheduleRepo,
        scheduledSessionRepository: scheduledRepo,
        dbHelper: DatabaseHelper.instance,
      );
    });

    tearDown(() async {
      await DatabaseHelper.instance.close();
      DatabaseHelper.instance.setDatabaseForTesting(null);
    });

    test('Exports and restores scheduled_sessions on SQLite while preserving backward compatibility', () async {
      await taskRepo.insertTask(
        StudyTask(
          id: 'bk_t1',
          title: 'Ôn thi cuối kỳ',
          subjectId: 'subj_1',
          subject: 'Toán cao cấp',
          scheduledDate: '2026-12-08',
          startTime: '08:00',
          endTime: '09:30',
        ),
      );

      final now = DateTime.utc(2026, 11, 29, 14, 0);
      await scheduledRepo.createSession(
        ScheduledStudySession(
          id: 'bk_ss1',
          taskId: 'bk_t1',
          subjectId: 'subj_1',
          scheduledDate: '2026-12-06',
          startTime: '19:00',
          endTime: '20:30',
          source: ScheduledStudySessionSource.smartTimetable,
          isLocked: true,
          createdAt: now,
          updatedAt: now,
        ),
      );

      final backupMap = await backupService.createBackupData();
      final jsonStr = backupService.exportBackupJson(backupMap);

      final validation = backupService.validateBackupJson(jsonStr);
      expect(validation.isValid, isTrue);
      expect(validation.preview!.totalScheduledSessions, 1);

      // Wipe and restore
      await scheduledRepo.deleteSession('bk_ss1');
      await taskRepo.deleteTask('bk_t1');
      expect(await scheduledRepo.getAllSessions(), isEmpty);

      await backupService.restoreBackup(backupMap);

      final restoredSessions = await scheduledRepo.getAllSessions();
      expect(restoredSessions.length, 1);
      expect(restoredSessions.first.id, 'bk_ss1');
      expect(restoredSessions.first.isLocked, isTrue);
      expect(
        restoredSessions.first.source,
        ScheduledStudySessionSource.smartTimetable,
      );

      final restoredTasks = await taskRepo.getAllTasks();
      final restoredTask = restoredTasks.firstWhere((t) => t.id == 'bk_t1');
      expect(restoredTask.scheduledDate, '2026-12-08');
    });
  });
}
