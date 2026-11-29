import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:exampilot/models/notification_type.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/services/audio_playback_gateway.dart';
import 'package:exampilot/services/motivational_notification_service.dart';
import 'package:exampilot/services/notification_permission_service.dart';
import 'package:exampilot/services/notification_service.dart';
import 'package:exampilot/services/sound_catalog.dart';
import 'package:exampilot/services/study_notification_coordinator.dart';
import 'package:exampilot/services/study_timer_engine.dart';
import 'package:exampilot/widgets/alarm_sound_selector.dart';
import 'package:exampilot/widgets/notification_settings_section.dart';

class _FakeNotificationRecord {
  final int id;
  final AppNotificationType type;
  final String title;
  final String body;
  final String? payload;
  final DateTime? scheduledAtUtc;
  final bool usedExact;

  const _FakeNotificationRecord({
    required this.id,
    required this.type,
    required this.title,
    required this.body,
    this.payload,
    this.scheduledAtUtc,
    this.usedExact = false,
  });
}

class _TestNotificationService implements NotificationService {
  final Map<int, _FakeNotificationRecord> scheduled = {};
  final List<int> cancelledIds = [];

  @override
  Future<void> initialize({
    void Function(String? payload, String? actionId)? onResponse,
  }) async {}

  @override
  Future<NotificationDispatchResult> showImmediate({
    required int id,
    required AppNotificationType type,
    required UserProfile profile,
    required String title,
    required String body,
    String? payload,
    bool ongoing = false,
  }) async {
    return NotificationDispatchResult.ok;
  }

  @override
  Future<NotificationDispatchResult> scheduleAt({
    required int id,
    required DateTime scheduledAtUtc,
    required AppNotificationType type,
    required UserProfile profile,
    required String title,
    required String body,
    String? payload,
    bool allowExact = true,
  }) async {
    scheduled[id] = _FakeNotificationRecord(
      id: id,
      type: type,
      title: title,
      body: body,
      payload: payload,
      scheduledAtUtc: scheduledAtUtc,
      usedExact: allowExact,
    );
    return NotificationDispatchResult.ok;
  }

  @override
  Future<void> cancel(int id) async {
    scheduled.remove(id);
    cancelledIds.add(id);
  }

  @override
  Future<void> cancelAll() async {
    cancelledIds.addAll(scheduled.keys);
    scheduled.clear();
  }

  @override
  Future<List<int>> getPendingNotificationIds() async => scheduled.keys.toList();
}

class _TestPermissionService implements NotificationPermissionService {
  bool notificationsGranted = true;
  bool exactAlarmsGranted = true;

  @override
  Future<NotificationPermissionStatus> checkStatus() async {
    return NotificationPermissionStatus(
      notificationsGranted: notificationsGranted,
      exactAlarmsGranted: exactAlarmsGranted,
    );
  }

  @override
  Future<bool> requestNotificationPermission() async => notificationsGranted;

  @override
  Future<bool> requestExactAlarmPermission() async => exactAlarmsGranted;

  @override
  Future<bool> openSystemNotificationSettings() async => true;
}

class _TestAudioPlaybackGateway extends ChangeNotifier
    implements AudioPlaybackGateway {
  String? _currentPreview;
  SoundGroup? _currentGroup;
  bool _alarmLoop = false;

  @override
  String? get currentPreviewSoundId => _currentPreview;
  @override
  SoundGroup? get currentPreviewGroup => _currentGroup;
  @override
  bool get isPreviewPlaying => _currentPreview != null;
  @override
  bool get isAlarmLoopPlaying => _alarmLoop;
  @override
  String? get activeAlarmSoundId => null;

  @override
  Future<void> playPreview(String soundId, {required SoundGroup group}) async {
    await stopPreview();
    if (soundId == 'none') return;
    _currentPreview = soundId;
    _currentGroup = group;
    notifyListeners();
  }

  @override
  Future<void> stopPreview() async {
    if (_currentPreview != null) {
      _currentPreview = null;
      _currentGroup = null;
      notifyListeners();
    }
  }

  @override
  Future<void> playOneShotCue(String soundId, {required SoundGroup group}) async {}

  @override
  Future<void> startAlarmLoop(String soundId) async {
    _alarmLoop = soundId != 'none';
    notifyListeners();
  }

  @override
  Future<void> stopAlarmLoop() async {
    _alarmLoop = false;
    notifyListeners();
  }
}

void main() {
  group('Phase 7D – Daily Motivational Notifications Tests', () {
    late _TestNotificationService notifService;
    late MemoryMotivationalStorage storage;
    late FakeTimerClock clock;
    late MotivationalNotificationService motivationService;

    setUp(() {
      notifService = _TestNotificationService();
      storage = MemoryMotivationalStorage();
      clock = FakeTimerClock(DateTime.utc(2026, 11, 16, 1, 0)); // 08:00 local (UTC+7)
      motivationService = MotivationalNotificationService(
        notificationService: notifService,
        storage: storage,
        clock: clock,
      );
    });

    test('1. Lập lịch thông báo ngẫu nhiên trong khoảng 07:00 đến 21:00 giờ địa phương', () {
      final nowLocal = DateTime(2026, 11, 16, 6, 30); // 06:30 sáng
      final scheduled = motivationService.calculateNextScheduleTime(
        nowLocal: nowLocal,
        rng: Random(42),
      );

      expect(scheduled.year, 2026);
      expect(scheduled.month, 11);
      expect(scheduled.day, 16); // Lên lịch ngay hôm nay vì 06:30 < giờ ngẫu nhiên
      expect(scheduled.hour, greaterThanOrEqualTo(7));
      expect(scheduled.hour, lessThan(21));
    });

    test('2. Mở ứng dụng sau giờ hẹn hôm nay: TUYỆT ĐỐI KHÔNG gửi bù; lập lịch cho ngày mai', () {
      // Giả sử mốc giờ ngẫu nhiên hôm nay là 10:15, nhưng người dùng mở app lúc 16:45
      final nowLocal = DateTime(2026, 11, 16, 16, 45); // 16:45 chiều
      // Dùng seeded Random để giờ hôm nay sinh ra là < 16:45 (ví dụ 07:00 + 3 = 10:00)
      final scheduled = motivationService.calculateNextScheduleTime(
        nowLocal: nowLocal,
        rng: Random(12345),
      );

      // Phải chuyển sang ngày mai (17/11/2026), không được phát thông báo bù trong quá khứ
      expect(scheduled.isAfter(nowLocal), isTrue);
      expect(scheduled.day, 17);
      expect(scheduled.hour, greaterThanOrEqualTo(7));
      expect(scheduled.hour, lessThan(21));
    });

    test('3. Mở ứng dụng sau 21:00 đêm: Lập lịch cho ngày mai giữa 07:00 và 21:00', () {
      final nowLocal = DateTime(2026, 11, 16, 21, 30); // 21:30 tối
      final scheduled = motivationService.calculateNextScheduleTime(
        nowLocal: nowLocal,
      );

      expect(scheduled.day, 17);
      expect(scheduled.hour, greaterThanOrEqualTo(7));
      expect(scheduled.hour, lessThan(21));
      expect(scheduled.isAfter(nowLocal), isTrue);
    });

    test('4. Bộ danh ngôn tiếng Việt 30 câu phong phú, 100% offline, không số liệu giả mạo', () {
      final quotes = MotivationalNotificationService.defaultMotivationalQuotes;
      expect(quotes.length, 30);

      for (final q in quotes) {
        expect(q.title.trim().isNotEmpty, isTrue);
        expect(q.message.trim().isNotEmpty, isTrue);
        // Không chứa thông tin giả mạo số giờ học hay streak
        expect(q.message.contains('chuỗi ngày'), isFalse);
        expect(q.message.contains('tiếng hôm qua'), isFalse);
      }
    });

    test('5. Cơ chế chống lặp danh ngôn: Không lặp lại câu của ngày liền kề', () {
      const lastIndex = 7;
      final rng = Random(99);

      // Chọn 50 lần liên tiếp với lastIndex = 7
      for (var i = 0; i < 50; i++) {
        final chosen = motivationService.selectQuoteIndex(
          lastQuoteIndex: lastIndex,
          quotesLength: 30,
          rng: rng,
        );
        expect(chosen, isNot(equals(lastIndex)));
        expect(chosen, inInclusiveRange(0, 29));
      }
    });

    test('6. Giới hạn tối đa 1 thông báo/ngày: Không tạo thông báo trùng lặp', () async {
      const profile = UserProfile(
        reminderEnabled: true,
        notifyDailyMotivation: true,
      );

      // Lần 1: Lên lịch thành công
      final res1 = await motivationService.syncDailyMotivation(
        profile: profile,
        hasNotificationPermission: true,
        customNowLocal: DateTime(2026, 11, 16, 6, 0),
      );
      expect(res1.scheduled, isTrue);
      expect(notifService.scheduled.containsKey(NotificationIds.dailyMotivation), isTrue);

      // Lần 2: Gọi lại ngay trong cùng ngày khi đã có lịch tương lai -> Skip, không lập trùng
      final res2 = await motivationService.syncDailyMotivation(
        profile: profile,
        hasNotificationPermission: true,
        customNowLocal: DateTime(2026, 11, 16, 6, 30),
      );
      expect(res2.scheduled, isFalse);
      expect(res2.reason, contains('Đã có thông báo động viên đang lên lịch'));
    });

    test('7. Tắt công tắc: Chỉ hủy riêng thông báo động viên, bảo toàn chuông và lịch học', () async {
      const profile = UserProfile(
        reminderEnabled: true,
        notifyDailyMotivation: true,
      );

      await motivationService.syncDailyMotivation(
        profile: profile,
        hasNotificationPermission: true,
        customNowLocal: DateTime(2026, 11, 16, 6, 0),
      );
      expect(notifService.scheduled.containsKey(NotificationIds.dailyMotivation), isTrue);

      // Thêm một thông báo slot học giả lập để kiểm tra tính cô lập
      const dummySlotAlarmId = 123456;
      await notifService.scheduleAt(
        id: dummySlotAlarmId,
        scheduledAtUtc: DateTime.utc(2026, 11, 16, 10, 0),
        type: AppNotificationType.alarmOnTime,
        profile: profile,
        title: 'Báo thức học Toán',
        body: 'Đến giờ học Toán',
      );

      // Tắt riêng thông báo động viên
      await motivationService.cancelDailyMotivation();

      // Chỉ thông báo động viên bị xóa; báo thức học tập vẫn còn nguyên
      expect(notifService.scheduled.containsKey(NotificationIds.dailyMotivation), isFalse);
      expect(notifService.scheduled.containsKey(dummySlotAlarmId), isTrue);
    });
  });

  group('Phase 7D – Sound Settings & Android Channel Immutability Tests', () {
    test('8. Danh mục âm thanh báo thức & nhắc nghỉ riêng biệt, hỗ trợ Im lặng (none)', () {
      expect(SoundCatalog.alarmOptions.length, 10);
      expect(SoundCatalog.breakOptions.length, 10);

      // Báo thức: mặc định alarm_dawn
      expect(UserProfile.defaultAlarmSoundId, 'alarm_dawn');
      final dawn = SoundCatalog.alarmById('alarm_dawn');
      expect(dawn.label, 'Rạng đông');
      expect(dawn.group, SoundGroup.alarm);
      expect(dawn.isSilent, isFalse);

      // Nhắc nghỉ: mặc định break_windchime
      expect(UserProfile.defaultBreakSoundId, 'break_windchime');
      final windchime = SoundCatalog.breakById('break_windchime');
      expect(windchime.label, 'Tiếng chuông gió');
      expect(windchime.group, SoundGroup.breakReminder);
      expect(windchime.isSilent, isFalse);

      // Tùy chọn Im lặng
      final silentAlarm = SoundCatalog.alarmById('none');
      expect(silentAlarm.isSilent, isTrue);
      final silentBreak = SoundCatalog.breakById('none');
      expect(silentBreak.isSilent, isTrue);
    });

    test('9. Tính bất biến của Android Notification Channel: Đổi âm thanh đổi Channel ID', () {
      // Kênh báo thức Rạng đông vs Chuông trường học
      final channelDawn = NotificationChannelRegistry.alarmChannelIdFor('alarm_dawn');
      final channelBell = NotificationChannelRegistry.alarmChannelIdFor('alarm_school_bell');
      final channelEnergetic = NotificationChannelRegistry.alarmChannelIdFor('alarm_energetic');

      expect(channelDawn, 'exampilot_alarm_dawn_v1');
      expect(channelBell, 'exampilot_alarm_school_bell_v1');
      expect(channelEnergetic, 'exampilot_alarm_energetic_v1');
      expect(channelDawn, isNot(equals(channelBell)));

      // Kênh nhắc nghỉ
      final channelWind = NotificationChannelRegistry.breakChannelIdFor('break_windchime');
      final channelWater = NotificationChannelRegistry.breakChannelIdFor('break_waterdrop');
      expect(channelWind, 'exampilot_break_windchime_v1');
      expect(channelWater, 'exampilot_break_waterdrop_v1');
      expect(channelWind, isNot(equals(channelWater)));

      // Kênh động viên hằng ngày cố định
      expect(NotificationChannelRegistry.dailyMotivationChannelId, 'exampilot_daily_motivation_v1');
      expect(NotificationChannelRegistry.dailyMotivationChannel.importance, Importance.defaultImportance);
      expect(
        NotificationChannelRegistry.allFixedChannels.any((c) => c.id == 'exampilot_daily_motivation_v1'),
        isTrue,
      );
    });

    test('10. UserProfile lưu và bảo toàn độc lập alarmSoundId và breakSoundId', () {
      const profile = UserProfile(
        alarmSoundId: 'alarm_school_bell',
        breakSoundId: 'break_waterdrop',
        notifyDailyMotivation: true,
      );

      final map = profile.toMap();
      expect(map['alarm_sound_id'], 'alarm_school_bell');
      expect(map['break_sound_id'], 'break_waterdrop');
      expect(map['notify_daily_motivation'], 1);

      final restored = UserProfile.fromMap(map);
      expect(restored.alarmSoundId, 'alarm_school_bell');
      expect(restored.breakSoundId, 'break_waterdrop');
      expect(restored.notifyDailyMotivation, isTrue);
    });
  });

  group('Phase 7D – UI Widgets & Coordinator Integration Tests', () {
    testWidgets('11. NotificationSettingsSection hiển thị công tắc động viên và kích hoạt callback', (tester) async {
      bool updatedMotivation = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: NotificationSettingsSection(
                profile: const UserProfile(
                  reminderEnabled: true,
                  notifyDailyMotivation: false,
                ),
                showMasterSwitch: false,
                initiallyExpanded: true,
                onUpdateReminderEnabled: (_) {},
                onUpdateDailyMotivation: (val) {
                  updatedMotivation = val;
                },
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      final switchFinder = find.byKey(const ValueKey('switch_notify_daily_motivation'));
      expect(switchFinder, findsOneWidget);

      await tester.ensureVisible(switchFinder);
      await tester.tap(switchFinder);
      await tester.pumpAndSettle();

      expect(updatedMotivation, isTrue);
    });

    testWidgets('12. SoundPreviewControl chỉ phát 1 âm tại 1 thời điểm và dừng khi chọn âm khác', (tester) async {
      final gateway = _TestAudioPlaybackGateway();
      String selectedAlarm = 'alarm_dawn';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: AlarmSoundSelector(
                selectedSoundId: selectedAlarm,
                audioGateway: gateway,
                onSelected: (val) => selectedAlarm = val,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Nút nghe thử Rạng đông
      final previewDawn = find.byKey(const ValueKey('sound_preview_btn_alarm_dawn'));
      expect(previewDawn, findsOneWidget);

      await tester.tap(previewDawn);
      await tester.pump();

      expect(gateway.isPreviewPlaying, isTrue);
      expect(gateway.currentPreviewSoundId, 'alarm_dawn');

      // Nút chuyển thành Dừng
      final stopDawn = find.byKey(const ValueKey('sound_stop_btn_alarm_dawn'));
      expect(stopDawn, findsOneWidget);

      // Nghe thử Chuông trường học -> Rạng đông tự dừng
      final previewBell = find.byKey(const ValueKey('sound_preview_btn_alarm_school_bell'));
      await tester.tap(previewBell);
      await tester.pump();

      expect(gateway.currentPreviewSoundId, 'alarm_school_bell');
      expect(gateway.isPreviewPlaying, isTrue);
    });

    test('13. StudyNotificationCoordinator tích hợp MotivationalNotificationService mượt mà', () async {
      final notifService = _TestNotificationService();
      final clock = FakeTimerClock(DateTime.utc(2026, 11, 16, 1, 0));
      final permService = _TestPermissionService();

      final coordinator = StudyNotificationCoordinator(
        initialProfile: const UserProfile(
          reminderEnabled: true,
          notifyDailyMotivation: true,
        ),
        notificationService: notifService,
        permissionService: permService,
        clock: clock,
      );

      await coordinator.initialize();

      // Khi initialize với notifyDailyMotivation = true, tự động lên lịch
      expect(notifService.scheduled.containsKey(NotificationIds.dailyMotivation), isTrue);

      // Tắt thông báo động viên qua applyProfile
      await coordinator.applyProfile(
        const UserProfile(
          reminderEnabled: true,
          notifyDailyMotivation: false,
        ),
      );

      // Đã bị hủy
      expect(notifService.scheduled.containsKey(NotificationIds.dailyMotivation), isFalse);

      coordinator.dispose();
    });
  });
}
