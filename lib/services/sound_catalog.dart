import '../models/user_profile.dart';

/// Nhóm âm thanh hỗ trợ trong ExamPilot.
enum SoundGroup { alarm, breakReminder }

/// Thể loại phong cách âm thanh trong ExamPilot.
enum SoundCategory {
  standard,
  game,
  funny,
  nature,
  electronic,
}

extension SoundCategoryX on SoundCategory {
  String get label {
    switch (this) {
      case SoundCategory.standard:
        return 'Cơ bản';
      case SoundCategory.game:
        return 'Game';
      case SoundCategory.funny:
        return 'Vui nhộn';
      case SoundCategory.nature:
        return 'Thiên nhiên';
      case SoundCategory.electronic:
        return 'Điện tử';
    }
  }
}

/// Mô tả một lựa chọn âm thanh được lưu trong `UserProfile`.
class SoundOption {
  final String id;
  final String label;
  final SoundGroup group;
  final SoundCategory category;
  final String description;
  final String? assetPath;

  const SoundOption({
    required this.id,
    required this.label,
    required this.group,
    this.category = SoundCategory.standard,
    required this.description,
    this.assetPath,
  });

  bool get isSilent => id == 'none';
  bool get hasBundledAsset => assetPath != null && assetPath!.isNotEmpty;
}

/// Danh mục âm thanh hợp lệ khớp hoàn toàn với Schema v7 (`UserProfile`).
/// Toàn bộ các tùy chọn âm thanh (ngoại trừ Im lặng) đều có tệp tài nguyên PCM/WAV
/// được nhúng sẵn trong `android/app/src/main/res/raw/` và `assets/audio/`.
class SoundCatalog {
  const SoundCatalog._();

  static const List<SoundOption> alarmOptions = [
    // 1. Nhóm cơ bản
    SoundOption(
      id: 'alarm_dawn',
      label: 'Rạng đông',
      group: SoundGroup.alarm,
      category: SoundCategory.standard,
      description: 'Âm báo thức rạng đông ấm áp, khởi đầu ngày mới nhẹ nhàng.',
      assetPath: 'assets/audio/alarm_dawn.wav',
    ),
    SoundOption(
      id: 'alarm_school_bell',
      label: 'Chuông trường học',
      group: SoundGroup.alarm,
      category: SoundCategory.standard,
      description: 'Tiếng chuông vào lớp quen thuộc, nâng cao tính kỷ luật.',
      assetPath: 'assets/audio/alarm_school_bell.wav',
    ),
    SoundOption(
      id: 'alarm_energetic',
      label: 'Nhịp điệu sôi động',
      group: SoundGroup.alarm,
      category: SoundCategory.standard,
      description: 'Giai điệu tràn đầy năng lượng, đánh thức tinh thần học tập.',
      assetPath: 'assets/audio/alarm_energetic.wav',
    ),

    // 2. Nhóm Game
    SoundOption(
      id: 'alarm_8bit_coin',
      label: 'Retro Coin',
      group: SoundGroup.alarm,
      category: SoundCategory.game,
      description: 'Âm thanh coin 8-bit phong cách game cổ điển.',
      assetPath: 'assets/audio/alarm_8bit_coin.wav',
    ),
    SoundOption(
      id: 'alarm_level_up',
      label: 'Level Up',
      group: SoundGroup.alarm,
      category: SoundCategory.game,
      description: 'Âm thanh thăng cấp vui nhộn, tạo động lực bứt phá.',
      assetPath: 'assets/audio/alarm_level_up.wav',
    ),
    SoundOption(
      id: 'alarm_arcade_start',
      label: 'Arcade Start',
      group: SoundGroup.alarm,
      category: SoundCategory.game,
      description: 'Âm báo khởi động game arcade kịch tính, sẵn sàng tập trung.',
      assetPath: 'assets/audio/alarm_arcade_start.wav',
    ),

    // 3. Nhóm Funny
    SoundOption(
      id: 'alarm_funny_boing',
      label: 'Funny Boing',
      group: SoundGroup.alarm,
      category: SoundCategory.funny,
      description: 'Tiếng nảy boing hoạt hình dí dỏm, xua tan căng thẳng.',
      assetPath: 'assets/audio/alarm_funny_boing.wav',
    ),

    // 4. Nhóm Electronic
    SoundOption(
      id: 'alarm_laser_pulse',
      label: 'Laser Pulse',
      group: SoundGroup.alarm,
      category: SoundCategory.electronic,
      description: 'Xung laser điện tử dứt khoát, báo thức chuẩn xác.',
      assetPath: 'assets/audio/alarm_laser_pulse.wav',
    ),
    SoundOption(
      id: 'alarm_scifi_radar',
      label: 'Sci-fi Radar',
      group: SoundGroup.alarm,
      category: SoundCategory.electronic,
      description: 'Tiếng quét radar công nghệ cao, thu hút sự chú ý.',
      assetPath: 'assets/audio/alarm_scifi_radar.wav',
    ),

    // 5. Im lặng
    SoundOption(
      id: 'none',
      label: 'Im lặng',
      group: SoundGroup.alarm,
      category: SoundCategory.standard,
      description: 'Chỉ hiển thị thông báo/rung, không phát âm thanh báo thức.',
    ),
  ];

  static const List<SoundOption> breakOptions = [
    // 1. Nhóm cơ bản
    SoundOption(
      id: 'break_windchime',
      label: 'Tiếng chuông gió',
      group: SoundGroup.breakReminder,
      category: SoundCategory.standard,
      description: 'Tiếng chuông gió ngân nga, mang lại cảm giác thanh thản.',
      assetPath: 'assets/audio/break_windchime.wav',
    ),
    SoundOption(
      id: 'break_waterdrop',
      label: 'Giọt nước',
      group: SoundGroup.breakReminder,
      category: SoundCategory.standard,
      description: 'Tiếng giọt nước tí tách mát lành, thư giãn tinh thần.',
      assetPath: 'assets/audio/break_waterdrop.wav',
    ),
    SoundOption(
      id: 'break_marimba',
      label: 'Thư giãn',
      group: SoundGroup.breakReminder,
      category: SoundCategory.standard,
      description: 'Giai điệu marimba êm dịu, thả lỏng tâm trí sau phiên học.',
      assetPath: 'assets/audio/break_marimba.wav',
    ),

    // 2. Nhóm Funny
    SoundOption(
      id: 'break_cute_bloop',
      label: 'Cute Bloop',
      group: SoundGroup.breakReminder,
      category: SoundCategory.funny,
      description: 'Tiếng bloop dễ thương nhắc nhở nghỉ ngơi nhẹ nhàng.',
      assetPath: 'assets/audio/break_cute_bloop.wav',
    ),
    SoundOption(
      id: 'break_squeaky_toy',
      label: 'Squeaky Toy',
      group: SoundGroup.breakReminder,
      category: SoundCategory.funny,
      description: 'Tiếng đồ chơi bóp bíp tinh nghịch giúp thư giãn đầu óc.',
      assetPath: 'assets/audio/break_squeaky_toy.wav',
    ),

    // 3. Nhóm Nature
    SoundOption(
      id: 'break_morning_birds',
      label: 'Morning Birds',
      group: SoundGroup.breakReminder,
      category: SoundCategory.nature,
      description: 'Tiếng chim hót ban mai dịu êm, hòa mình cùng thiên nhiên.',
      assetPath: 'assets/audio/break_morning_birds.wav',
    ),
    SoundOption(
      id: 'break_soft_rain',
      label: 'Soft Rain',
      group: SoundGroup.breakReminder,
      category: SoundCategory.nature,
      description: 'Tiếng mưa rơi nhẹ nhàng đem lại sự an yên, tĩnh lặng.',
      assetPath: 'assets/audio/break_soft_rain.wav',
    ),
    SoundOption(
      id: 'break_ocean_waves',
      label: 'Ocean Waves',
      group: SoundGroup.breakReminder,
      category: SoundCategory.nature,
      description: 'Âm thanh sóng biển vỗ bờ rì rào tái tạo năng lượng.',
      assetPath: 'assets/audio/break_ocean_waves.wav',
    ),

    // 4. Nhóm Electronic
    SoundOption(
      id: 'break_digital_chime',
      label: 'Digital Chime',
      group: SoundGroup.breakReminder,
      category: SoundCategory.electronic,
      description: 'Chuông kỹ thuật số hiện đại, ngân vang trong trẻo.',
      assetPath: 'assets/audio/break_digital_chime.wav',
    ),

    // 5. Im lặng
    SoundOption(
      id: 'none',
      label: 'Im lặng',
      group: SoundGroup.breakReminder,
      category: SoundCategory.standard,
      description: 'Chỉ hiển thị thông báo trực quan khi bắt đầu/kết thúc nghỉ.',
    ),
  ];

  static bool get hasAnyCustomBundledAssets =>
      alarmOptions.any((o) => o.hasBundledAsset) ||
      breakOptions.any((o) => o.hasBundledAsset);

  static SoundOption alarmById(String soundId) {
    final normalized = UserProfile.validAlarmSoundIds.contains(soundId)
        ? soundId
        : UserProfile.defaultAlarmSoundId;
    return alarmOptions.firstWhere(
      (o) => o.id == normalized,
      orElse: () => alarmOptions.first,
    );
  }

  static SoundOption breakById(String soundId) {
    final normalized = UserProfile.validBreakSoundIds.contains(soundId)
        ? soundId
        : UserProfile.defaultBreakSoundId;
    return breakOptions.firstWhere(
      (o) => o.id == normalized,
      orElse: () => breakOptions.first,
    );
  }
}
