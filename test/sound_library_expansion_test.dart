import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:exampilot/models/notification_type.dart';
import 'package:exampilot/models/user_profile.dart';
import 'package:exampilot/services/audio_playback_gateway.dart';
import 'package:exampilot/services/sound_catalog.dart';
import 'package:exampilot/widgets/alarm_sound_selector.dart';
import 'package:exampilot/widgets/break_sound_selector.dart';

class _MockAudioPlaybackGateway extends ChangeNotifier
    implements AudioPlaybackGateway {
  String? _previewId;
  SoundGroup? _previewGroup;
  bool _isPlaying = false;
  final List<String> playedLog = [];

  @override
  String? get currentPreviewSoundId => _previewId;

  @override
  SoundGroup? get currentPreviewGroup => _previewGroup;

  @override
  bool get isPreviewPlaying => _isPlaying;

  @override
  bool get isAlarmLoopPlaying => false;

  @override
  String? get activeAlarmSoundId => null;

  @override
  Future<void> playPreview(String soundId, {required SoundGroup group}) async {
    _previewId = soundId;
    _previewGroup = group;
    _isPlaying = soundId != 'none';
    playedLog.add('$soundId:$group');
    notifyListeners();
  }

  @override
  Future<void> stopPreview() async {
    _previewId = null;
    _previewGroup = null;
    _isPlaying = false;
    notifyListeners();
  }

  @override
  Future<void> playOneShotCue(
    String soundId, {
    required SoundGroup group,
  }) async {}

  @override
  Future<void> startAlarmLoop(String soundId) async {}

  @override
  Future<void> stopAlarmLoop() async {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('Sound Library Expansion (12 New Sounds) Comprehensive Suite', () {
    const newAlarmSounds = [
      'alarm_8bit_coin',
      'alarm_level_up',
      'alarm_arcade_start',
      'alarm_funny_boing',
      'alarm_laser_pulse',
      'alarm_scifi_radar',
    ];

    const newBreakSounds = [
      'break_cute_bloop',
      'break_squeaky_toy',
      'break_morning_birds',
      'break_soft_rain',
      'break_ocean_waves',
      'break_digital_chime',
    ];

    final allTwelveSounds = [...newAlarmSounds, ...newBreakSounds];

    test('1. Kiểm tra 12 âm thanh mới và nhóm phân loại trong SoundCatalog', () {
      expect(allTwelveSounds.length, 12);

      // Game (3 âm thanh)
      final coin = SoundCatalog.alarmById('alarm_8bit_coin');
      expect(coin.label, 'Retro Coin');
      expect(coin.category, SoundCategory.game);
      expect(coin.group, SoundGroup.alarm);

      final levelUp = SoundCatalog.alarmById('alarm_level_up');
      expect(levelUp.label, 'Level Up');
      expect(levelUp.category, SoundCategory.game);
      expect(levelUp.group, SoundGroup.alarm);

      final arcade = SoundCatalog.alarmById('alarm_arcade_start');
      expect(arcade.label, 'Arcade Start');
      expect(arcade.category, SoundCategory.game);
      expect(arcade.group, SoundGroup.alarm);

      // Funny (3 âm thanh: 1 alarm, 2 break)
      final boing = SoundCatalog.alarmById('alarm_funny_boing');
      expect(boing.label, 'Funny Boing');
      expect(boing.category, SoundCategory.funny);
      expect(boing.group, SoundGroup.alarm);

      final bloop = SoundCatalog.breakById('break_cute_bloop');
      expect(bloop.label, 'Cute Bloop');
      expect(bloop.category, SoundCategory.funny);
      expect(bloop.group, SoundGroup.breakReminder);

      final squeaky = SoundCatalog.breakById('break_squeaky_toy');
      expect(squeaky.label, 'Squeaky Toy');
      expect(squeaky.category, SoundCategory.funny);
      expect(squeaky.group, SoundGroup.breakReminder);

      // Nature (3 âm thanh: 3 break)
      final birds = SoundCatalog.breakById('break_morning_birds');
      expect(birds.label, 'Morning Birds');
      expect(birds.category, SoundCategory.nature);
      expect(birds.group, SoundGroup.breakReminder);

      final rain = SoundCatalog.breakById('break_soft_rain');
      expect(rain.label, 'Soft Rain');
      expect(rain.category, SoundCategory.nature);
      expect(rain.group, SoundGroup.breakReminder);

      final waves = SoundCatalog.breakById('break_ocean_waves');
      expect(waves.label, 'Ocean Waves');
      expect(waves.category, SoundCategory.nature);
      expect(waves.group, SoundGroup.breakReminder);

      // Electronic (3 âm thanh: 2 alarm, 1 break)
      final laser = SoundCatalog.alarmById('alarm_laser_pulse');
      expect(laser.label, 'Laser Pulse');
      expect(laser.category, SoundCategory.electronic);
      expect(laser.group, SoundGroup.alarm);

      final radar = SoundCatalog.alarmById('alarm_scifi_radar');
      expect(radar.label, 'Sci-fi Radar');
      expect(radar.category, SoundCategory.electronic);
      expect(radar.group, SoundGroup.alarm);

      final digitalChime = SoundCatalog.breakById('break_digital_chime');
      expect(digitalChime.label, 'Digital Chime');
      expect(digitalChime.category, SoundCategory.electronic);
      expect(digitalChime.group, SoundGroup.breakReminder);
    });

    test('2. Bảo toàn các âm thanh cơ bản và tùy chọn Im lặng', () {
      final dawn = SoundCatalog.alarmById('alarm_dawn');
      expect(dawn.label, 'Rạng đông');
      expect(dawn.category, SoundCategory.standard);

      final bell = SoundCatalog.alarmById('alarm_school_bell');
      expect(bell.label, 'Chuông trường học');

      final energetic = SoundCatalog.alarmById('alarm_energetic');
      expect(energetic.label, 'Nhịp điệu sôi động');

      final silentAlarm = SoundCatalog.alarmById('none');
      expect(silentAlarm.isSilent, isTrue);

      final windchime = SoundCatalog.breakById('break_windchime');
      expect(windchime.label, 'Tiếng chuông gió');

      final waterdrop = SoundCatalog.breakById('break_waterdrop');
      expect(waterdrop.label, 'Giọt nước');

      final marimba = SoundCatalog.breakById('break_marimba');
      expect(marimba.label, 'Thư giãn');

      final silentBreak = SoundCatalog.breakById('none');
      expect(silentBreak.isSilent, isTrue);
    });

    test('3. Xác thực tài nguyên thực tế trong res/raw/ và assets/audio/', () {
      for (final soundId in allTwelveSounds) {
        final rawFile = File('android/app/src/main/res/raw/$soundId.wav');
        expect(
          rawFile.existsSync(),
          isTrue,
          reason: 'Thiếu tệp raw: android/app/src/main/res/raw/$soundId.wav',
        );
        final rawBytes = rawFile.readAsBytesSync();
        expect(
          rawBytes.length,
          greaterThan(100),
          reason: 'Tệp raw rỗng: $soundId.wav',
        );

        // Kiểm tra header RIFF WAV hợp lệ
        final riffHeader = String.fromCharCodes(rawBytes.sublist(0, 4));
        final waveHeader = String.fromCharCodes(rawBytes.sublist(8, 12));
        expect(riffHeader, 'RIFF');
        expect(waveHeader, 'WAVE');

        final assetFile = File('assets/audio/$soundId.wav');
        expect(
          assetFile.existsSync(),
          isTrue,
          reason: 'Thiếu tệp asset: assets/audio/$soundId.wav',
        );
        expect(assetFile.lengthSync(), rawBytes.length);
      }
    });

    test('4. UserProfile Schema v7 hỗ trợ đầy đủ 12 soundIds mới', () {
      for (final alarmId in newAlarmSounds) {
        expect(
          UserProfile.validAlarmSoundIds.contains(alarmId),
          isTrue,
          reason: 'validAlarmSoundIds không chứa $alarmId',
        );
        final profile = UserProfile(alarmSoundId: alarmId);
        expect(profile.alarmSoundId, alarmId);
      }

      for (final breakId in newBreakSounds) {
        expect(
          UserProfile.validBreakSoundIds.contains(breakId),
          isTrue,
          reason: 'validBreakSoundIds không chứa $breakId',
        );
        final profile = UserProfile(breakSoundId: breakId);
        expect(profile.breakSoundId, breakId);
      }

      // Fallback an toàn khi khởi tạo từ Map (DB/Storage) với soundId không hợp lệ
      final fromInvalidMap = UserProfile.fromMap({
        'alarm_sound_id': 'invalid_alarm_xyz',
        'break_sound_id': 'invalid_break_xyz',
      });
      expect(fromInvalidMap.alarmSoundId, UserProfile.defaultAlarmSoundId);
      expect(fromInvalidMap.breakSoundId, UserProfile.defaultBreakSoundId);

      // validate() từ chối soundId không hợp lệ bằng ArgumentError
      expect(
        () => const UserProfile(alarmSoundId: 'invalid_alarm_xyz').validate(),
        throwsArgumentError,
      );
      expect(
        () => const UserProfile(breakSoundId: 'invalid_break_xyz').validate(),
        throwsArgumentError,
      );
    });

    test('5. Notification Channel Registry tạo đúng Channel ID và âm thanh cho 12 soundId', () {
      for (final alarmId in newAlarmSounds) {
        final channelId = NotificationChannelRegistry.alarmChannelIdFor(alarmId);
        expect(channelId, 'exampilot_${alarmId}_v1');

        final spec = NotificationChannelRegistry.fixedAlarmChannels.firstWhere(
          (c) => c.id == channelId,
        );
        expect(spec.playSound, isTrue);
        expect(spec.sound, isA<RawResourceAndroidNotificationSound>());
        final rawSound = spec.sound as RawResourceAndroidNotificationSound;
        expect(rawSound.sound, alarmId);
        expect(spec.audioAttributesUsage, AudioAttributesUsage.alarm);
      }

      for (final breakId in newBreakSounds) {
        final channelId = NotificationChannelRegistry.breakChannelIdFor(breakId);
        expect(channelId, 'exampilot_${breakId}_v1');

        final spec = NotificationChannelRegistry.fixedBreakChannels.firstWhere(
          (c) => c.id == channelId,
        );
        expect(spec.playSound, isTrue);
        expect(spec.sound, isA<RawResourceAndroidNotificationSound>());
        final rawSound = spec.sound as RawResourceAndroidNotificationSound;
        expect(rawSound.sound, breakId);
        expect(spec.audioAttributesUsage, AudioAttributesUsage.notification);
      }

      // Im lặng có sound == null và playSound == false
      final silentAlarmSpec = NotificationChannelRegistry.fixedAlarmChannels.firstWhere(
        (c) => c.id == 'exampilot_none_v1',
      );
      expect(silentAlarmSpec.playSound, isFalse);
      expect(silentAlarmSpec.sound, isNull);
    });

    testWidgets('6. AlarmSoundSelector hiển thị nhãn và huy hiệu phân loại cho âm thanh mới', (tester) async {
      final gateway = _MockAudioPlaybackGateway();
      String selectedAlarm = 'alarm_8bit_coin';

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

      // Kiểm tra tiêu đề hiện tại
      expect(find.text('Âm thanh báo thức: Retro Coin'), findsOneWidget);

      // Kiểm tra huy hiệu Game xuất hiện
      expect(find.text('Game'), findsWidgets);
      // Kiểm tra huy hiệu Điện tử xuất hiện
      expect(find.text('Điện tử'), findsWidgets);
      // Kiểm tra huy hiệu Vui nhộn xuất hiện
      expect(find.text('Vui nhộn'), findsWidgets);

      // Bấm chọn một âm thanh điện tử: Laser Pulse
      final laserOption = find.byKey(const ValueKey('alarm_sound_option_alarm_laser_pulse'));
      expect(laserOption, findsOneWidget);
      await tester.ensureVisible(laserOption);
      await tester.pumpAndSettle();

      await tester.tap(laserOption);
      await tester.pumpAndSettle();
      expect(selectedAlarm, 'alarm_laser_pulse');

      // Bấm nút nghe thử Laser Pulse
      final previewLaser = find.byKey(const ValueKey('sound_preview_btn_alarm_laser_pulse'));
      expect(previewLaser, findsOneWidget);
      await tester.ensureVisible(previewLaser);
      await tester.pumpAndSettle();
      await tester.tap(previewLaser);
      await tester.pump();

      expect(gateway.playedLog.contains('alarm_laser_pulse:SoundGroup.alarm'), isTrue);
    });

    testWidgets('7. BreakSoundSelector hiển thị các âm nhắc nghỉ mới và thể loại tương ứng', (tester) async {
      final gateway = _MockAudioPlaybackGateway();
      String selectedBreak = 'break_morning_birds';

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: BreakSoundSelector(
                selectedSoundId: selectedBreak,
                audioGateway: gateway,
                onSelected: (val) => selectedBreak = val,
              ),
            ),
          ),
        ),
      );

      await tester.pumpAndSettle();

      // Kiểm tra tiêu đề
      expect(find.text('Âm thanh nhắc nghỉ: Morning Birds'), findsOneWidget);

      // Kiểm tra huy hiệu Thiên nhiên xuất hiện
      expect(find.text('Thiên nhiên'), findsWidgets);

      // Bấm chọn một âm break vui nhộn: Cute Bloop
      final bloopOption = find.byKey(const ValueKey('break_sound_option_break_cute_bloop'));
      expect(bloopOption, findsOneWidget);
      await tester.ensureVisible(bloopOption);
      await tester.pumpAndSettle();

      await tester.tap(bloopOption);
      await tester.pumpAndSettle();
      expect(selectedBreak, 'break_cute_bloop');

      // Bấm nút nghe thử Cute Bloop
      final previewBloop = find.byKey(const ValueKey('sound_preview_btn_break_cute_bloop'));
      expect(previewBloop, findsOneWidget);
      await tester.ensureVisible(previewBloop);
      await tester.pumpAndSettle();
      await tester.tap(previewBloop);
      await tester.pump();

      expect(gateway.playedLog.contains('break_cute_bloop:SoundGroup.breakReminder'), isTrue);
    });
  });
}
