import 'dart:async';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// Bộ phát âm thanh trên Web Preview bằng Web Audio API (chỉ chạy khi tab đang mở
/// và trình duyệt cho phép sau thao tác người dùng).
class WebSoundPreviewPlayer {
  web.AudioContext? _audioContext;
  final List<web.OscillatorNode> _oscillators = [];
  Timer? _autoStopTimer;

  Future<void> playSystemTone({
    String? soundId,
    required bool isAlarmGroup,
    required bool loop,
    void Function()? onEnded,
  }) async {
    stop();
    try {
      final ctx = web.AudioContext();
      _audioContext = ctx;
      if (ctx.state == 'suspended') {
        await ctx.resume().toDart;
      }

      List<double> freqs;
      String oscType = isAlarmGroup ? 'triangle' : 'sine';
      double noteGap = isAlarmGroup ? 0.28 : 0.32;
      double noteDuration = 0.38;

      switch (soundId) {
        case 'alarm_8bit_coin':
          freqs = const [987.77, 1318.51];
          oscType = 'square';
          noteGap = 0.12;
          noteDuration = 0.25;
          break;
        case 'alarm_level_up':
          freqs = const [440.0, 554.37, 659.25, 880.0];
          oscType = 'triangle';
          noteGap = 0.14;
          noteDuration = 0.28;
          break;
        case 'alarm_arcade_start':
          freqs = const [523.25, 659.25, 783.99, 1046.50];
          oscType = 'sawtooth';
          noteGap = 0.12;
          noteDuration = 0.25;
          break;
        case 'alarm_funny_boing':
          freqs = const [220.0, 440.0, 330.0];
          oscType = 'sine';
          noteGap = 0.18;
          noteDuration = 0.3;
          break;
        case 'alarm_laser_pulse':
          freqs = const [1200.0, 800.0, 400.0];
          oscType = 'sawtooth';
          noteGap = 0.10;
          noteDuration = 0.2;
          break;
        case 'alarm_scifi_radar':
          freqs = const [880.0, 1174.66];
          oscType = 'sine';
          noteGap = 0.22;
          noteDuration = 0.3;
          break;
        case 'break_cute_bloop':
          freqs = const [440.0, 880.0];
          oscType = 'sine';
          noteGap = 0.15;
          noteDuration = 0.22;
          break;
        case 'break_squeaky_toy':
          freqs = const [1046.50, 1318.51];
          oscType = 'sine';
          noteGap = 0.12;
          noteDuration = 0.2;
          break;
        case 'break_morning_birds':
          freqs = const [1318.51, 1567.98, 1760.0];
          oscType = 'sine';
          noteGap = 0.15;
          noteDuration = 0.24;
          break;
        case 'break_soft_rain':
          freqs = const [392.0, 440.0, 523.25];
          oscType = 'sine';
          noteGap = 0.25;
          noteDuration = 0.35;
          break;
        case 'break_ocean_waves':
          freqs = const [261.63, 329.63, 392.0];
          oscType = 'sine';
          noteGap = 0.30;
          noteDuration = 0.45;
          break;
        case 'break_digital_chime':
          freqs = const [659.25, 783.99, 1046.50];
          oscType = 'triangle';
          noteGap = 0.20;
          noteDuration = 0.32;
          break;
        default:
          freqs = isAlarmGroup
              ? const [587.33, 783.99, 987.77]
              : const [523.25, 659.25];
      }

      final now = ctx.currentTime;

      for (var i = 0; i < freqs.length; i++) {
        final osc = ctx.createOscillator();
        final gain = ctx.createGain();
        osc.type = oscType;
        osc.frequency.setValueAtTime(freqs[i], now + i * noteGap);

        gain.gain.setValueAtTime(0.0001, now + i * noteGap);
        gain.gain.exponentialRampToValueAtTime(
          isAlarmGroup ? 0.16 : 0.12,
          now + i * noteGap + 0.03,
        );
        gain.gain.exponentialRampToValueAtTime(
          0.0001,
          now + i * noteGap + (noteDuration - 0.03),
        );

        osc.connect(gain);
        gain.connect(ctx.destination);
        osc.start(now + i * noteGap);
        osc.stop(now + i * noteGap + noteDuration);
        _oscillators.add(osc);
      }

      final totalMs = ((freqs.length * noteGap + noteDuration + 0.1) * 1000).round();
      if (loop) {
        _autoStopTimer = Timer.periodic(Duration(milliseconds: totalMs + 600), (
          _,
        ) {
          unawaited(
            playSystemTone(
              soundId: soundId,
              isAlarmGroup: isAlarmGroup,
              loop: true,
            ),
          );
        });
      } else {
        _autoStopTimer = Timer(Duration(milliseconds: totalMs), () {
          stop();
          onEnded?.call();
        });
      }
    } catch (_) {
      stop();
      onEnded?.call();
    }
  }

  void stop() {
    _autoStopTimer?.cancel();
    _autoStopTimer = null;
    for (final osc in _oscillators) {
      try {
        osc.stop();
        osc.disconnect();
      } catch (_) {}
    }
    _oscillators.clear();
    try {
      _audioContext?.close();
    } catch (_) {}
    _audioContext = null;
  }

  void dispose() {
    stop();
  }
}
