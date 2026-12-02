import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart';
import 'package:sqflite/sqflite.dart';
import '../models/subject.dart';

/// Lớp quản lý cơ sở dữ liệu SQLite cục bộ cho ExamPilot.
/// Hỗ trợ lưu trữ bền vững cho `subjects`, `study_tasks` và `study_activities` (Study Streak).
/// Chặn cuộc gọi sqflite trên Web để giữ an toàn cho trình duyệt.
class DatabaseHelper {
  static const _databaseName = 'exampilot.db';
  static const int databaseVersion =
      15; // Nâng version lên 15: Thêm ai_conversations & ai_messages (AI Assistant Continuity)
  static const _databaseVersion = databaseVersion;

  static const tableTasks = 'study_tasks';
  static const tableSubjects = 'subjects';
  static const tableActivities = 'study_activities';
  static const tableProfile = 'user_profile';
  static const tableSessions = 'study_sessions';
  static const tableScheduledSessions = 'scheduled_sessions';
  static const tableStudyAvailability = 'study_availability';
  static const tablePersonalTimeBlocks = 'personal_time_blocks';
  static const tableClassSchedules = 'class_schedules';
  static const tableScheduleOccurrences = 'class_schedule_occurrences';
  static const tableSecurity = 'app_security';
  static const tableAiConversations = 'ai_conversations';
  static const tableAiMessages = 'ai_messages';

  // Định nghĩa tên các cột trong bảng app_security (Phase 7A.3)
  static const columnSecurityKey = 'key';
  static const columnSecurityValue = 'value';

  // Định nghĩa tên các cột trong bảng study_tasks
  static const columnId = 'id';
  static const columnTitle = 'title';
  static const columnTaskSubjectId = 'subject_id';
  static const columnSubject = 'subject';
  static const columnDeadline = 'deadline';
  static const columnEstimatedMinutes = 'estimated_minutes';
  static const columnActualMinutes = 'actual_minutes';
  static const columnPriority = 'priority';
  static const columnStatus = 'status';
  static const columnNotes = 'notes';
  static const columnUnderstandingLevel = 'understanding_level';
  static const columnReviewNotes = 'review_notes';
  static const columnTaskReminderEnabled = 'reminder_enabled';
  static const columnTaskReminderMinutes = 'reminder_minutes';
  static const columnTaskScheduledDate = 'scheduled_date';
  static const columnTaskStartTime = 'start_time';
  static const columnTaskEndTime = 'end_time';

  // Định nghĩa tên các cột trong bảng class_schedules (Schema v8 - Phase 4.3)
  static const columnScheduleId = 'id';
  static const columnScheduleSubjectId = 'subject_id';
  static const columnScheduleSubjectName = 'subject_name';
  static const columnScheduleDayOfWeek = 'day_of_week';
  static const columnScheduleStartTime = 'start_time';
  static const columnScheduleEndTime = 'end_time';
  static const columnScheduleLocation = 'location';
  static const columnScheduleTeacher = 'teacher';
  static const columnScheduleNotes = 'notes';
  static const columnScheduleIsActive = 'is_active';
  static const columnScheduleRepeatWeekly = 'repeat_weekly';

  // Định nghĩa tên các cột trong bảng class_schedule_occurrences (Schema v10 - Phase 6D)
  static const columnOccId = 'id';
  static const columnOccScheduleId = 'schedule_id';
  static const columnOccSubjectId = 'subject_id';
  static const columnOccSubjectName = 'subject_name';
  static const columnOccClassDate = 'class_date';
  static const columnOccStartTime = 'start_time';
  static const columnOccEndTime = 'end_time';
  static const columnOccStartPeriod = 'start_period';
  static const columnOccEndPeriod = 'end_period';
  static const columnOccTeacher = 'teacher';
  static const columnOccLocation = 'location';
  static const columnOccNotes = 'notes';
  static const columnOccStatus = 'status';
  static const columnOccSource = 'source';
  static const columnOccCreatedAt = 'created_at';
  static const columnOccUpdatedAt = 'updated_at';

  // Định nghĩa tên các cột trong bảng subjects
  static const columnSubjectId = 'id';
  static const columnSubjectName = 'name';
  static const columnSubjectDescription = 'description';
  static const columnSubjectIcon = 'icon_code';
  static const columnSubjectColor = 'color_value';

  // Định nghĩa tên các cột trong bảng study_activities (Study Streak & Thống kê G4)
  static const columnActivityId = 'id';
  static const columnActivityDate = 'activity_date';
  static const columnActivityTaskId = 'task_id';
  static const columnActivityCompletedAt = 'completed_at';
  static const columnActivityActualMinutes = 'actual_minutes';
  static const columnActivitySubjectId = 'subject_id';

  // Định nghĩa tên các cột trong bảng user_profile (Hồ sơ & Cài đặt G5 + Mở rộng G8.8 Phase 1)
  static const columnProfileId = 'id';
  static const columnProfileName = 'name';
  static const columnProfileUniversity = 'university';
  static const columnProfileMajor = 'major';
  static const columnProfileAcademicYear = 'academic_year';
  static const columnProfileAvatarId = 'avatar_id';
  static const columnProfileTargetHours = 'weekly_target_hours';
  static const columnProfileTargetTasks = 'weekly_target_tasks';
  static const columnProfileThemeMode = 'theme_mode';
  static const columnProfileReminderEnabled = 'reminder_enabled';
  static const columnProfileAlarmSoundId = 'alarm_sound_id';
  static const columnProfileBreakSoundId = 'break_sound_id';
  static const columnProfilePreReminderMinutes = 'pre_reminder_minutes';
  static const columnProfileBreakPresetId = 'break_preset_id';
  static const columnProfileCustomStudyMinutes = 'custom_study_minutes';
  static const columnProfileCustomBreakMinutes = 'custom_break_minutes';
  static const columnProfileAutoBreakReminder = 'auto_break_reminder';
  static const columnProfileNotifyPreStudy = 'notify_pre_study';
  static const columnProfileNotifyAlarmOnTime = 'notify_alarm_on_time';
  static const columnProfileNotifySessionStart = 'notify_session_start';
  static const columnProfileNotifyBreakStart = 'notify_break_start';
  static const columnProfileNotifyBreakEnd = 'notify_break_end';
  static const columnProfileNotifyDailyMotivation = 'notify_daily_motivation';
  static const columnProfileDailyStudyLimitMinutes =
      'daily_study_limit_minutes';

  // Định nghĩa tên các cột trong bảng study_sessions (Schema v7 - G8.8 Phase 1)
  static const columnSessionId = 'id';
  static const columnSessionSubjectId = 'subject_id';
  static const columnSessionSubjectNameSnapshot = 'subject_name_snapshot';
  static const columnSessionSubjectColorSnapshot = 'subject_color_snapshot';
  static const columnSessionTaskId = 'task_id';
  static const columnSessionTaskTitleSnapshot = 'task_title_snapshot';
  static const columnSessionScheduledId = 'scheduled_session_id';
  static const columnSessionStartedAt = 'started_at';
  static const columnSessionEndedAt = 'ended_at';
  static const columnSessionLastHeartbeatAt = 'last_heartbeat_at';
  static const columnSessionLastStateChangedAt = 'last_state_changed_at';
  static const columnSessionStudyDate = 'study_date';
  static const columnSessionVerifiedStudySeconds = 'verified_study_seconds';
  static const columnSessionAccumulatedBreakSeconds =
      'accumulated_break_seconds';
  static const columnSessionStatus = 'status';
  static const columnSessionMode = 'session_mode';
  static const columnSessionPlannedStudyMinutes = 'planned_study_minutes';
  static const columnSessionPlannedBreakMinutes = 'planned_break_minutes';
  static const columnSessionNotes = 'notes';

  // Định nghĩa tên các cột trong bảng scheduled_sessions (Schema v13 - G9.0.1)
  static const columnScheduledSessionId = 'id';
  static const columnScheduledSessionTaskId = 'task_id';
  static const columnScheduledSessionSubjectId = 'subject_id';
  static const columnScheduledSessionDate = 'scheduled_date';
  static const columnScheduledSessionStartTime = 'start_time';
  static const columnScheduledSessionEndTime = 'end_time';
  static const columnScheduledSessionStatus = 'status';
  static const columnScheduledSessionSource = 'source';
  static const columnScheduledSessionIsLocked = 'is_locked';
  static const columnScheduledSessionCreatedAt = 'created_at';
  static const columnScheduledSessionUpdatedAt = 'updated_at';

  // Định nghĩa tên các cột trong bảng study_availability & personal_time_blocks (Schema v14)
  static const columnAvailabilityId = 'id';
  static const columnAvailabilityJson = 'config_json';
  static const columnAvailabilityUpdatedAt = 'updated_at';

  static const columnTimeBlockId = 'id';
  static const columnTimeBlockTitle = 'title';
  static const columnTimeBlockDate = 'block_date';
  static const columnTimeBlockStartTime = 'start_time';
  static const columnTimeBlockEndTime = 'end_time';
  static const columnTimeBlockNote = 'note';
  static const columnTimeBlockCreatedAt = 'created_at';
  static const columnTimeBlockUpdatedAt = 'updated_at';

  /// Danh sách cột mở rộng v7 của bảng `user_profile` kèm kiểu và giá trị mặc định.
  static const Map<String, String> profileV7ColumnDefs = {
    columnProfileAlarmSoundId: "TEXT NOT NULL DEFAULT 'alarm_dawn'",
    columnProfileBreakSoundId: "TEXT NOT NULL DEFAULT 'break_windchime'",
    columnProfilePreReminderMinutes: 'INTEGER NOT NULL DEFAULT 10',
    columnProfileBreakPresetId: "TEXT NOT NULL DEFAULT 'pomodoro_25_5'",
    columnProfileCustomStudyMinutes: 'INTEGER NOT NULL DEFAULT 25',
    columnProfileCustomBreakMinutes: 'INTEGER NOT NULL DEFAULT 5',
    columnProfileAutoBreakReminder: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifyPreStudy: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifyAlarmOnTime: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifySessionStart: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifyBreakStart: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifyBreakEnd: 'INTEGER NOT NULL DEFAULT 1',
    columnProfileNotifyDailyMotivation: 'INTEGER NOT NULL DEFAULT 0',
    columnProfileDailyStudyLimitMinutes: 'INTEGER NOT NULL DEFAULT 240',
  };

  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();

  static Database? _database;
  static Future<Database>? _databaseFuture;

  /// Lấy instance cơ sở dữ liệu (tự động mở nếu chưa mở và đồng bộ hóa các cuộc gọi đồng thời).
  Future<Database> get database async {
    if (kIsWeb) {
      throw UnsupportedError(
        'SQLite qua sqflite không được hỗ trợ trên nền tảng Web. '
        'Vui lòng sử dụng chế độ Web Preview trên trình duyệt.',
      );
    }
    if (_database != null && _database!.isOpen) return _database!;
    _databaseFuture ??= _initDatabase();
    _database = await _databaseFuture!;
    return _database!;
  }

  /// Kiểm tra xem kết nối cơ sở dữ liệu đã được mở hay chưa.
  bool get isOpen => _database != null && _database!.isOpen;

  /// Cho phép gán Database tùy biến (hỗ trợ kiểm thử hoặc test in-memory).
  void setDatabaseForTesting(Database? db) {
    _database = db;
    _databaseFuture = db != null ? Future.value(db) : null;
  }

  Future<Database> _initDatabase() async {
    final databasesPath = await getDatabasesPath();
    final path = join(databasesPath, _databaseName);

    return await openDatabase(
      path,
      version: _databaseVersion,
      onConfigure: configureDatabase,
      onCreate: _onCreate,
      onUpgrade: _onUpgrade,
    );
  }

  /// Kích hoạt kiểm soát khóa ngoại trong SQLite ngay khi mở kết nối.
  static Future<void> configureDatabase(Database db) async {
    await db.execute('PRAGMA foreign_keys = ON');
  }

  /// Tạo bảng `user_profile` với toàn bộ cột chuẩn của Schema v7.
  static Future<void> createProfileTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableProfile (
        $columnProfileId TEXT PRIMARY KEY,
        $columnProfileName TEXT NOT NULL DEFAULT '',
        $columnProfileUniversity TEXT NOT NULL DEFAULT '',
        $columnProfileMajor TEXT NOT NULL DEFAULT '',
        $columnProfileAcademicYear TEXT NOT NULL DEFAULT '',
        $columnProfileAvatarId TEXT NOT NULL DEFAULT 'school',
        $columnProfileTargetHours REAL NOT NULL DEFAULT 10.0,
        $columnProfileTargetTasks INTEGER NOT NULL DEFAULT 5,
        $columnProfileThemeMode TEXT NOT NULL DEFAULT 'system',
        $columnProfileReminderEnabled INTEGER NOT NULL DEFAULT 0,
        $columnProfileAlarmSoundId TEXT NOT NULL DEFAULT 'alarm_dawn',
        $columnProfileBreakSoundId TEXT NOT NULL DEFAULT 'break_windchime',
        $columnProfilePreReminderMinutes INTEGER NOT NULL DEFAULT 10,
        $columnProfileBreakPresetId TEXT NOT NULL DEFAULT 'pomodoro_25_5',
        $columnProfileCustomStudyMinutes INTEGER NOT NULL DEFAULT 25,
        $columnProfileCustomBreakMinutes INTEGER NOT NULL DEFAULT 5,
        $columnProfileAutoBreakReminder INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifyPreStudy INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifyAlarmOnTime INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifySessionStart INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifyBreakStart INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifyBreakEnd INTEGER NOT NULL DEFAULT 1,
        $columnProfileNotifyDailyMotivation INTEGER NOT NULL DEFAULT 0,
        $columnProfileDailyStudyLimitMinutes INTEGER NOT NULL DEFAULT 240
      )
    ''');
  }

  /// Tạo bảng `study_sessions` và các index phục vụ thống kê, lọc và Recovery.
  static Future<void> createSessionsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSessions (
        $columnSessionId TEXT PRIMARY KEY,
        $columnSessionSubjectId TEXT,
        $columnSessionSubjectNameSnapshot TEXT NOT NULL,
        $columnSessionSubjectColorSnapshot INTEGER,
        $columnSessionTaskId TEXT,
        $columnSessionTaskTitleSnapshot TEXT,
        $columnSessionScheduledId TEXT,
        $columnSessionStartedAt TEXT NOT NULL,
        $columnSessionEndedAt TEXT,
        $columnSessionLastHeartbeatAt TEXT NOT NULL,
        $columnSessionLastStateChangedAt TEXT NOT NULL,
        $columnSessionStudyDate TEXT NOT NULL,
        $columnSessionVerifiedStudySeconds INTEGER NOT NULL DEFAULT 0 CHECK ($columnSessionVerifiedStudySeconds >= 0),
        $columnSessionAccumulatedBreakSeconds INTEGER NOT NULL DEFAULT 0 CHECK ($columnSessionAccumulatedBreakSeconds >= 0),
        $columnSessionStatus TEXT NOT NULL CHECK (
          $columnSessionStatus IN (
            'running',
            'paused',
            'in_break',
            'interrupted_pending',
            'completed',
            'cancelled'
          )
        ),
        $columnSessionMode TEXT NOT NULL DEFAULT 'stopwatch',
        $columnSessionPlannedStudyMinutes INTEGER NOT NULL DEFAULT 0 CHECK ($columnSessionPlannedStudyMinutes >= 0),
        $columnSessionPlannedBreakMinutes INTEGER NOT NULL DEFAULT 0 CHECK ($columnSessionPlannedBreakMinutes >= 0),
        $columnSessionNotes TEXT NOT NULL DEFAULT '',
        FOREIGN KEY ($columnSessionSubjectId) REFERENCES $tableSubjects($columnSubjectId) ON DELETE SET NULL,
        FOREIGN KEY ($columnSessionTaskId) REFERENCES $tableTasks($columnId) ON DELETE SET NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_status ON $tableSessions($columnSessionStatus)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_study_date ON $tableSessions($columnSessionStudyDate)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_subject_id ON $tableSessions($columnSessionSubjectId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_task_id ON $tableSessions($columnSessionTaskId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_started_at ON $tableSessions($columnSessionStartedAt)',
    );
  }

  /// Tạo bảng `class_schedules` và các index phục vụ Lịch học cố định theo tuần (Schema v8 - Phase 4.3).
  static Future<void> createClassSchedulesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableClassSchedules (
        $columnScheduleId TEXT PRIMARY KEY,
        $columnScheduleSubjectId TEXT NOT NULL,
        $columnScheduleSubjectName TEXT NOT NULL,
        $columnScheduleDayOfWeek INTEGER NOT NULL CHECK ($columnScheduleDayOfWeek >= 1 AND $columnScheduleDayOfWeek <= 7),
        $columnScheduleStartTime TEXT NOT NULL,
        $columnScheduleEndTime TEXT NOT NULL,
        $columnScheduleLocation TEXT NOT NULL DEFAULT '',
        $columnScheduleTeacher TEXT NOT NULL DEFAULT '',
        $columnScheduleNotes TEXT NOT NULL DEFAULT '',
        $columnScheduleIsActive INTEGER NOT NULL DEFAULT 1,
        $columnScheduleRepeatWeekly INTEGER NOT NULL DEFAULT 1,
        FOREIGN KEY ($columnScheduleSubjectId) REFERENCES $tableSubjects($columnSubjectId) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_class_schedules_day ON $tableClassSchedules($columnScheduleDayOfWeek)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_class_schedules_subject ON $tableClassSchedules($columnScheduleSubjectId)',
    );
  }

  /// Tạo bảng `class_schedule_occurrences` và các index phục vụ Lịch học theo ngày / ghi đè (Schema v10 - Phase 6D).
  static Future<void> createScheduleOccurrencesTable(
    DatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableScheduleOccurrences (
        $columnOccId TEXT PRIMARY KEY,
        $columnOccScheduleId TEXT,
        $columnOccSubjectId TEXT NOT NULL,
        $columnOccSubjectName TEXT NOT NULL,
        $columnOccClassDate TEXT NOT NULL,
        $columnOccStartTime TEXT NOT NULL,
        $columnOccEndTime TEXT NOT NULL,
        $columnOccStartPeriod INTEGER,
        $columnOccEndPeriod INTEGER,
        $columnOccTeacher TEXT NOT NULL DEFAULT '',
        $columnOccLocation TEXT NOT NULL DEFAULT '',
        $columnOccNotes TEXT NOT NULL DEFAULT '',
        $columnOccStatus TEXT NOT NULL DEFAULT 'scheduled' CHECK ($columnOccStatus IN ('scheduled', 'cancelled', 'completed')),
        $columnOccSource TEXT NOT NULL DEFAULT 'image_import',
        $columnOccCreatedAt TEXT NOT NULL,
        $columnOccUpdatedAt TEXT NOT NULL,
        FOREIGN KEY ($columnOccScheduleId) REFERENCES $tableClassSchedules($columnScheduleId) ON DELETE CASCADE,
        FOREIGN KEY ($columnOccSubjectId) REFERENCES $tableSubjects($columnSubjectId) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_occ_date ON $tableScheduleOccurrences($columnOccClassDate)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_occ_schedule ON $tableScheduleOccurrences($columnOccScheduleId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_occ_subject ON $tableScheduleOccurrences($columnOccSubjectId)',
    );
  }

  /// Tạo bảng `app_security` lưu trữ thông tin mã PIN bảo mật (Phase 7A.3).
  static Future<void> createSecurityTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableSecurity (
        $columnSecurityKey TEXT PRIMARY KEY,
        $columnSecurityValue TEXT NOT NULL
      )
    ''');
  }

  /// Tạo bảng `scheduled_sessions` và các index phục vụ Smart Timetable (Schema v13 - G9.0.1).
  static Future<void> createScheduledSessionsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableScheduledSessions (
        $columnScheduledSessionId TEXT PRIMARY KEY,
        $columnScheduledSessionTaskId TEXT,
        $columnScheduledSessionSubjectId TEXT NOT NULL,
        $columnScheduledSessionDate TEXT NOT NULL,
        $columnScheduledSessionStartTime TEXT NOT NULL,
        $columnScheduledSessionEndTime TEXT NOT NULL,
        $columnScheduledSessionStatus TEXT NOT NULL DEFAULT 'planned' CHECK (
          $columnScheduledSessionStatus IN (
            'planned',
            'in_progress',
            'completed',
            'missed',
            'cancelled'
          )
        ),
        $columnScheduledSessionSource TEXT NOT NULL DEFAULT 'manual' CHECK (
          $columnScheduledSessionSource IN ('smart_timetable', 'manual')
        ),
        $columnScheduledSessionIsLocked INTEGER NOT NULL DEFAULT 0 CHECK (
          $columnScheduledSessionIsLocked IN (0, 1)
        ),
        $columnScheduledSessionCreatedAt TEXT NOT NULL,
        $columnScheduledSessionUpdatedAt TEXT NOT NULL,
        FOREIGN KEY ($columnScheduledSessionTaskId) REFERENCES $tableTasks($columnId) ON DELETE CASCADE,
        FOREIGN KEY ($columnScheduledSessionSubjectId) REFERENCES $tableSubjects($columnSubjectId) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sched_sessions_date ON $tableScheduledSessions($columnScheduledSessionDate)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sched_sessions_task_id ON $tableScheduledSessions($columnScheduledSessionTaskId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sched_sessions_subject_id ON $tableScheduledSessions($columnScheduledSessionSubjectId)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sched_sessions_status ON $tableScheduledSessions($columnScheduledSessionStatus)',
    );
  }

  /// Tạo bảng `study_availability` và `personal_time_blocks` (Schema v14).
  static Future<void> createFlexibleSchedulingTables(
    DatabaseExecutor db,
  ) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableStudyAvailability (
        $columnAvailabilityId TEXT PRIMARY KEY,
        $columnAvailabilityJson TEXT NOT NULL,
        $columnAvailabilityUpdatedAt TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tablePersonalTimeBlocks (
        $columnTimeBlockId TEXT PRIMARY KEY,
        $columnTimeBlockTitle TEXT NOT NULL,
        $columnTimeBlockDate TEXT NOT NULL,
        $columnTimeBlockStartTime TEXT NOT NULL,
        $columnTimeBlockEndTime TEXT NOT NULL,
        $columnTimeBlockNote TEXT NOT NULL DEFAULT '',
        $columnTimeBlockCreatedAt TEXT NOT NULL,
        $columnTimeBlockUpdatedAt TEXT NOT NULL
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_time_blocks_date ON $tablePersonalTimeBlocks($columnTimeBlockDate)',
    );
  }

  /// Bổ sung các cột v7 còn thiếu vào bảng `user_profile` một cách an toàn và idempotent.
  static Future<void> upgradeProfileColumnsToV7(DatabaseExecutor db) async {
    final tableInfo = await db.rawQuery('PRAGMA table_info($tableProfile)');
    final existingCols = tableInfo
        .map((col) => col['name']?.toString())
        .whereType<String>()
        .toSet();

    for (final entry in profileV7ColumnDefs.entries) {
      if (!existingCols.contains(entry.key)) {
        await db.execute(
          'ALTER TABLE $tableProfile ADD COLUMN ${entry.key} ${entry.value}',
        );
      }
    }
  }

  /// Tạo bảng lưu trữ lịch sử hội thoại & bộ nhớ ngữ cảnh AI Assistant (Schema v15).
  static Future<void> createAiAssistantTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAiConversations (
        id TEXT PRIMARY KEY,
        title TEXT NOT NULL DEFAULT '',
        summary TEXT NOT NULL DEFAULT '',
        context_json TEXT NOT NULL DEFAULT '{}',
        created_at TEXT NOT NULL,
        updated_at TEXT NOT NULL
      )
    ''');

    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAiMessages (
        id TEXT PRIMARY KEY,
        conversation_id TEXT NOT NULL,
        role TEXT NOT NULL,
        content TEXT NOT NULL,
        created_at TEXT NOT NULL,
        payload_json TEXT NOT NULL DEFAULT '{}',
        sort_order INTEGER NOT NULL DEFAULT 0,
        FOREIGN KEY (conversation_id) REFERENCES $tableAiConversations(id) ON DELETE CASCADE
      )
    ''');

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_ai_messages_conv_order ON $tableAiMessages(conversation_id, sort_order, created_at)',
    );
  }

  /// Bổ sung các cột v8 còn thiếu vào bảng `study_tasks` một cách an toàn và idempotent.
  static Future<void> upgradeTasksColumnsToV8(DatabaseExecutor db) async {
    final tasksInfo = await db.rawQuery('PRAGMA table_info($tableTasks)');
    final hasReminderEnabled = tasksInfo.any(
      (col) => col['name'] == columnTaskReminderEnabled,
    );
    if (!hasReminderEnabled) {
      await db.execute(
        'ALTER TABLE $tableTasks ADD COLUMN $columnTaskReminderEnabled INTEGER DEFAULT 0',
      );
    }

    final hasReminderMinutes = tasksInfo.any(
      (col) => col['name'] == columnTaskReminderMinutes,
    );
    if (!hasReminderMinutes) {
      await db.execute(
        'ALTER TABLE $tableTasks ADD COLUMN $columnTaskReminderMinutes INTEGER DEFAULT 10',
      );
    }
  }

  /// Bổ sung các cột v11 còn thiếu (lên lịch học cụ thể) vào bảng `study_tasks` một cách an toàn và idempotent.
  static Future<void> upgradeTasksColumnsToV11(DatabaseExecutor db) async {
    final tasksInfo = await db.rawQuery('PRAGMA table_info($tableTasks)');
    final hasScheduledDate = tasksInfo.any(
      (col) => col['name'] == columnTaskScheduledDate,
    );
    if (!hasScheduledDate) {
      await db.execute(
        'ALTER TABLE $tableTasks ADD COLUMN $columnTaskScheduledDate TEXT',
      );
    }

    final hasStartTime = tasksInfo.any(
      (col) => col['name'] == columnTaskStartTime,
    );
    if (!hasStartTime) {
      await db.execute(
        'ALTER TABLE $tableTasks ADD COLUMN $columnTaskStartTime TEXT',
      );
    }

    final hasEndTime = tasksInfo.any((col) => col['name'] == columnTaskEndTime);
    if (!hasEndTime) {
      await db.execute(
        'ALTER TABLE $tableTasks ADD COLUMN $columnTaskEndTime TEXT',
      );
    }
  }

  /// Bổ sung cột teacher vào bảng `class_schedules` một cách an toàn và idempotent.
  static Future<void> upgradeClassSchedulesColumns(DatabaseExecutor db) async {
    final tableInfo = await db.rawQuery(
      'PRAGMA table_info($tableClassSchedules)',
    );
    final hasTeacher = tableInfo.any(
      (col) => col['name'] == columnScheduleTeacher,
    );
    if (!hasTeacher) {
      await db.execute(
        'ALTER TABLE $tableClassSchedules ADD COLUMN $columnScheduleTeacher TEXT NOT NULL DEFAULT \'\'',
      );
    }
  }

  /// Khởi tạo cấu trúc bảng khi CSDL được tạo lần đầu tiên.
  Future<void> _onCreate(Database db, int version) async {
    // 1. Tạo bảng môn học (subjects)
    await db.execute('''
      CREATE TABLE $tableSubjects (
        $columnSubjectId TEXT PRIMARY KEY,
        $columnSubjectName TEXT NOT NULL,
        $columnSubjectDescription TEXT NOT NULL,
        $columnSubjectIcon INTEGER NOT NULL,
        $columnSubjectColor INTEGER NOT NULL
      )
    ''');

    // 2. Tạo bảng công việc học tập (study_tasks) có khóa ngoại subject_id, thời lượng thực tế và các trường đánh giá
    await db.execute('''
      CREATE TABLE $tableTasks (
        $columnId TEXT PRIMARY KEY,
        $columnTitle TEXT NOT NULL,
        $columnTaskSubjectId TEXT NOT NULL,
        $columnSubject TEXT NOT NULL,
        $columnDeadline TEXT NOT NULL,
        $columnEstimatedMinutes INTEGER NOT NULL,
        $columnActualMinutes INTEGER,
        $columnPriority TEXT NOT NULL,
        $columnStatus TEXT NOT NULL,
        $columnNotes TEXT NOT NULL DEFAULT '',
        $columnUnderstandingLevel TEXT,
        $columnReviewNotes TEXT,
        $columnTaskReminderEnabled INTEGER NOT NULL DEFAULT 0,
        $columnTaskReminderMinutes INTEGER NOT NULL DEFAULT 10,
        $columnTaskScheduledDate TEXT,
        $columnTaskStartTime TEXT,
        $columnTaskEndTime TEXT
      )
    ''');

    // 3. Tạo bảng ghi nhận lịch sử học tập (study_activities) phục vụ Study Streak & Thống kê
    await db.execute('''
      CREATE TABLE $tableActivities (
        $columnActivityId TEXT PRIMARY KEY,
        $columnActivityDate TEXT NOT NULL,
        $columnActivityTaskId TEXT,
        $columnActivityCompletedAt TEXT NOT NULL,
        $columnActivityActualMinutes INTEGER DEFAULT 0,
        $columnActivitySubjectId TEXT
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_activity_date ON $tableActivities($columnActivityDate)',
    );

    // 4. Tạo bảng hồ sơ cá nhân và cài đặt (user_profile v7)
    await createProfileTable(db);

    // 5. Tạo bảng phiên học thực tế (study_sessions v7)
    await createSessionsTable(db);

    // 6. Tạo bảng lịch học cố định theo tuần (class_schedules v8 - Phase 4.3)
    await createClassSchedulesTable(db);

    // 7. Tạo bảng buổi học theo ngày / ghi đè (class_schedule_occurrences v10 - Phase 6D)
    await createScheduleOccurrencesTable(db);

    // 8. Tạo bảng bảo mật và mã PIN (app_security v12 - Phase 7A.3)
    await createSecurityTable(db);

    // 9. Tạo bảng buổi học dự kiến Smart Timetable (scheduled_sessions v13 - G9.0.1)
    await createScheduledSessionsTable(db);

    // 10. Tạo bảng khung giờ học linh hoạt & khoảng thời gian bận cá nhân (v14)
    await createFlexibleSchedulingTables(db);

    // 11. Tạo bảng lưu trữ hội thoại & bộ nhớ ngữ cảnh AI Assistant (v15)
    await createAiAssistantTables(db);

    // Chèn dữ liệu mẫu ban đầu cho CSDL mới tạo (Chỉ nạp danh mục môn học cấu trúc, không tự nạp task mẫu)
    await _seedInitialSubjects(db);
  }

  @visibleForTesting
  Future<void> createForTesting(Database db, int version) =>
      _onCreate(db, version);

  @visibleForTesting
  Future<void> upgradeForTesting(Database db, int oldVersion, int newVersion) =>
      _onUpgrade(db, oldVersion, newVersion);

  /// Nạp danh mục môn học mẫu ban đầu (chỉ khi bảng chưa có dữ liệu).
  Future<void> _seedInitialSubjects(Database db) async {
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM $tableSubjects'),
    );
    if (count != null && count > 0) {
      return; // Đã có dữ liệu môn học thì không ghi đè
    }

    final defaultSubjects = [
      const Subject(
        id: 'subj_1',
        name: 'Toán cao cấp',
        description: 'Đạo hàm, tích phân và đại số tuyến tính',
        icon: Icons.functions_rounded,
        color: Color(0xFF3B5BDB),
      ),
      const Subject(
        id: 'subj_2',
        name: 'Lập trình Web',
        description: 'HTML, CSS, JavaScript và kiến trúc Web',
        icon: Icons.code_rounded,
        color: Color(0xFF0284C7),
      ),
      const Subject(
        id: 'subj_3',
        name: 'Cơ sở dữ liệu',
        description: 'Mô hình quan hệ, SQL và chuẩn hóa dữ liệu',
        icon: Icons.storage_rounded,
        color: Color(0xFFD97706),
      ),
      const Subject(
        id: 'subj_4',
        name: 'Tiếng Anh',
        description: 'Từ vựng chuyên ngành CNTT và ngữ pháp',
        icon: Icons.language_rounded,
        color: Color(0xFFE11D48),
      ),
    ];

    final batch = db.batch();
    for (final s in defaultSubjects) {
      batch.insert(
        tableSubjects,
        s.toMap(),
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    }
    await batch.commit(noResult: true);
  }

  /// Nâng cấp schema an toàn không làm mất dữ liệu người dùng.
  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    if (oldVersion < 2) {
      // 1. Tạo bảng subjects nếu chưa có
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableSubjects (
          $columnSubjectId TEXT PRIMARY KEY,
          $columnSubjectName TEXT NOT NULL,
          $columnSubjectDescription TEXT NOT NULL,
          $columnSubjectIcon INTEGER NOT NULL,
          $columnSubjectColor INTEGER NOT NULL
        )
      ''');

      // 2. Chèn các môn mặc định nếu bảng subjects còn rỗng
      final count = Sqflite.firstIntValue(
        await db.rawQuery('SELECT COUNT(*) FROM $tableSubjects'),
      );
      if (count == null || count == 0) {
        await _seedInitialSubjects(db);
      }

      // 3. Bổ sung cột subject_id vào bảng study_tasks nếu chưa có
      final tableInfo = await db.rawQuery('PRAGMA table_info($tableTasks)');
      final hasSubjectId = tableInfo.any(
        (col) => col['name'] == columnTaskSubjectId,
      );

      if (!hasSubjectId) {
        await db.execute(
          'ALTER TABLE $tableTasks ADD COLUMN $columnTaskSubjectId TEXT',
        );
      }

      // 4. Cập nhật subject_id cho các bản ghi cũ dựa theo tên môn học
      await db.rawUpdate(
        "UPDATE $tableTasks SET $columnTaskSubjectId = 'subj_1' WHERE $columnSubject = 'Toán cao cấp' AND ($columnTaskSubjectId IS NULL OR $columnTaskSubjectId = '')",
      );
      await db.rawUpdate(
        "UPDATE $tableTasks SET $columnTaskSubjectId = 'subj_2' WHERE $columnSubject = 'Lập trình Web' AND ($columnTaskSubjectId IS NULL OR $columnTaskSubjectId = '')",
      );
      await db.rawUpdate(
        "UPDATE $tableTasks SET $columnTaskSubjectId = 'subj_3' WHERE $columnSubject = 'Cơ sở dữ liệu' AND ($columnTaskSubjectId IS NULL OR $columnTaskSubjectId = '')",
      );
      await db.rawUpdate(
        "UPDATE $tableTasks SET $columnTaskSubjectId = 'subj_4' WHERE $columnSubject = 'Tiếng Anh' AND ($columnTaskSubjectId IS NULL OR $columnTaskSubjectId = '')",
      );
      await db.rawUpdate(
        "UPDATE $tableTasks SET $columnTaskSubjectId = 'subj_1' WHERE $columnTaskSubjectId IS NULL OR $columnTaskSubjectId = ''",
      );
    }

    if (oldVersion < 3) {
      // Bổ sung các cột tự đánh giá mức độ hiểu bài vào bảng study_tasks
      final tableInfo = await db.rawQuery('PRAGMA table_info($tableTasks)');
      final hasUnderstandingLevel = tableInfo.any(
        (col) => col['name'] == columnUnderstandingLevel,
      );
      if (!hasUnderstandingLevel) {
        await db.execute(
          'ALTER TABLE $tableTasks ADD COLUMN $columnUnderstandingLevel TEXT',
        );
      }

      final hasReviewNotes = tableInfo.any(
        (col) => col['name'] == columnReviewNotes,
      );
      if (!hasReviewNotes) {
        await db.execute(
          'ALTER TABLE $tableTasks ADD COLUMN $columnReviewNotes TEXT',
        );
      }
    }

    if (oldVersion < 4) {
      // Bổ sung bảng study_activities phục vụ tính năng Study Streak
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableActivities (
          $columnActivityId TEXT PRIMARY KEY,
          $columnActivityDate TEXT NOT NULL,
          $columnActivityTaskId TEXT,
          $columnActivityCompletedAt TEXT NOT NULL
        )
      ''');
      await db.execute(
        'CREATE INDEX IF NOT EXISTS idx_activity_date ON $tableActivities($columnActivityDate)',
      );
    }

    if (oldVersion < 5) {
      // 1. Bổ sung cột actual_minutes vào bảng study_tasks nếu chưa có
      final tasksInfo = await db.rawQuery('PRAGMA table_info($tableTasks)');
      final hasActualMinutes = tasksInfo.any(
        (col) => col['name'] == columnActualMinutes,
      );
      if (!hasActualMinutes) {
        await db.execute(
          'ALTER TABLE $tableTasks ADD COLUMN $columnActualMinutes INTEGER',
        );
      }

      // 2. Bổ sung cột actual_minutes và subject_id vào bảng study_activities nếu chưa có
      final activitiesInfo = await db.rawQuery(
        'PRAGMA table_info($tableActivities)',
      );
      final hasActMinutes = activitiesInfo.any(
        (col) => col['name'] == columnActivityActualMinutes,
      );
      if (!hasActMinutes) {
        await db.execute(
          'ALTER TABLE $tableActivities ADD COLUMN $columnActivityActualMinutes INTEGER DEFAULT 0',
        );
      }
      final hasActSubjectId = activitiesInfo.any(
        (col) => col['name'] == columnActivitySubjectId,
      );
      if (!hasActSubjectId) {
        await db.execute(
          'ALTER TABLE $tableActivities ADD COLUMN $columnActivitySubjectId TEXT',
        );
      }
    }

    if (oldVersion < 6) {
      await db.execute('''
        CREATE TABLE IF NOT EXISTS $tableProfile (
          $columnProfileId TEXT PRIMARY KEY,
          $columnProfileName TEXT NOT NULL DEFAULT '',
          $columnProfileUniversity TEXT NOT NULL DEFAULT '',
          $columnProfileMajor TEXT NOT NULL DEFAULT '',
          $columnProfileAcademicYear TEXT NOT NULL DEFAULT '',
          $columnProfileAvatarId TEXT NOT NULL DEFAULT 'school',
          $columnProfileTargetHours REAL NOT NULL DEFAULT 10.0,
          $columnProfileTargetTasks INTEGER NOT NULL DEFAULT 5,
          $columnProfileThemeMode TEXT NOT NULL DEFAULT 'system',
          $columnProfileReminderEnabled INTEGER NOT NULL DEFAULT 0
        )
      ''');
    }

    if (oldVersion < 7) {
      await createSessionsTable(db);
      await createProfileTable(db);
      await upgradeProfileColumnsToV7(db);
    }

    if (oldVersion < 8) {
      // 1. Tạo bảng class_schedules nếu chưa có
      await createClassSchedulesTable(db);

      // 2. Bổ sung các cột nhắc nhở deadline vào bảng study_tasks nếu chưa có
      await upgradeTasksColumnsToV8(db);
    }

    if (oldVersion < 9) {
      // Nâng cấp bổ sung cột teacher cho class_schedules
      await createClassSchedulesTable(db);
      await upgradeClassSchedulesColumns(db);
    }

    if (oldVersion < 10) {
      // Nâng cấp bổ sung bảng class_schedule_occurrences (Phase 6D)
      await createScheduleOccurrencesTable(db);
    }

    if (oldVersion < 11) {
      // Nâng cấp bổ sung cột scheduled_date, start_time, end_time cho study_tasks (Phase 7A)
      await upgradeTasksColumnsToV11(db);
    }

    if (oldVersion < 12) {
      // Nâng cấp bổ sung bảng app_security quản lý mã PIN bảo mật (Phase 7A.3)
      await createSecurityTable(db);
    }

    if (oldVersion < 13) {
      // Nâng cấp bổ sung bảng scheduled_sessions cho Smart Timetable (G9.0.1)
      await createScheduledSessionsTable(db);
    }

    if (oldVersion < 14) {
      // Nâng cấp bổ sung bảng study_availability & personal_time_blocks
      await createFlexibleSchedulingTables(db);
    }

    if (oldVersion < 15) {
      // Nâng cấp bổ sung bảng ai_conversations & ai_messages
      await createAiAssistantTables(db);
    }
  }

  /// Đóng kết nối cơ sở dữ liệu.
  Future<void> close() async {
    final db = _database;
    if (db != null && db.isOpen) {
      await db.close();
      _database = null;
      _databaseFuture = null;
    }
  }

  /// Đặt lại có chọn lọc các nhóm dữ liệu theo yêu cầu (Phase 7A.2).
  /// Đảm bảo tính toàn vẹn dữ liệu, xóa an toàn theo thứ tự ràng buộc khóa ngoại,
  /// tuyệt đối không xóa nhầm các nhóm không được chọn.
  Future<void> resetSelectedData({
    bool resetSubjects = false,
    bool resetTasks = false,
    bool resetSchedules = false,
    bool resetSessions = false,
    bool resetActivities = false,
  }) async {
    final db = await database;
    await db.transaction((txn) async {
      final scheduledSessionsTableCheck = await txn.rawQuery(
        "SELECT name FROM sqlite_master WHERE type='table' AND name=?",
        [tableScheduledSessions],
      );
      final hasScheduledSessions = scheduledSessionsTableCheck.isNotEmpty;

      // 1. Xóa thời khóa biểu (occurrences trước, schedules sau)
      if (resetSchedules) {
        await txn.delete(tableScheduleOccurrences);
        await txn.delete(tableClassSchedules);
      }

      // 2. Xóa công việc học tập (cascade xóa các buổi học dự kiến gắn với task)
      if (resetTasks) {
        if (hasScheduledSessions) {
          await txn.delete(
            tableScheduledSessions,
            where: '$columnScheduledSessionTaskId IS NOT NULL',
          );
        }
        await txn.delete(tableTasks);
      }

      // 3. Xóa lịch sử hoạt động & chuỗi học tập (Streak)
      if (resetActivities) {
        await txn.delete(tableActivities);
      }

      // 4. Xóa lịch sử các phiên học Study Timer
      if (resetSessions) {
        await txn.delete(tableSessions);
      }

      // 5. Xóa danh mục môn học (nếu chọn). Lưu ý: cascade sạch lịch học & buổi học dự kiến phụ thuộc
      if (resetSubjects) {
        if (hasScheduledSessions) {
          await txn.delete(tableScheduledSessions);
        }
        await txn.delete(tableScheduleOccurrences);
        await txn.delete(tableClassSchedules);
        await txn.delete(tableSubjects);
      }
    });
  }
}
