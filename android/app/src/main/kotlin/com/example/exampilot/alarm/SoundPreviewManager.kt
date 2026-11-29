package com.example.exampilot.alarm

import android.content.Context
import android.media.AudioAttributes
import android.media.MediaPlayer
import android.media.RingtoneManager
import android.net.Uri
import android.os.Handler
import android.os.Looper

/**
 * Quản lý phát nghe thử một âm thanh duy nhất tại một thời điểm trên Android.
 * Ưu tiên tệp âm thanh trong `res/raw/` theo soundId.
 * Nếu soundId không tồn tại trong `res/raw/`, chỉ fallback sang âm thanh hệ thống mặc định
 * cho nhóm soundId cơ bản. Đối với soundId mở rộng không có file thật, báo lỗi chứ không
 * tự ý phát âm khác.
 */
class SoundPreviewManager(private val context: Context) {
    private var player: MediaPlayer? = null
    private var currentSoundId: String? = null
    private val mainHandler = Handler(Looper.getMainLooper())
    private var autoStopRunnable: Runnable? = null

    fun playPreview(
        soundId: String,
        isAlarmGroup: Boolean,
        onCompleted: () -> Unit,
    ): Boolean {
        stopPreview()
        if (soundId == "none") {
            onCompleted()
            return true
        }

        val candidateUris = mutableListOf<Uri>()
        var hasRawResource = false

        // 1. Kiểm tra tài nguyên âm thanh trong res/raw/
        try {
            val rawResId = context.resources.getIdentifier(
                soundId.lowercase().trim(),
                "raw",
                context.packageName,
            )
            if (rawResId != 0) {
                candidateUris.add(
                    Uri.parse("android.resource://${context.packageName}/$rawResId")
                )
                hasRawResource = true
            }
        } catch (_: Throwable) {}

        // 2. Nếu không tìm thấy raw resource: chỉ fallback sang hệ thống với các soundId cơ bản
        if (!hasRawResource) {
            val isKnownFallback = when (soundId) {
                "alarm_dawn", "alarm_school_bell", "alarm_energetic",
                "break_windchime", "break_waterdrop", "break_marimba" -> true
                else -> false
            }
            if (!isKnownFallback) {
                // Không tự ý phát âm khác khi thiếu tài nguyên thật của soundId mở rộng
                return false
            }

            if (isAlarmGroup) {
                try { RingtoneManager.getActualDefaultRingtoneUri(context.applicationContext, RingtoneManager.TYPE_ALARM)?.let { candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getActualDefaultRingtoneUri(context.applicationContext, RingtoneManager.TYPE_NOTIFICATION)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
            } else {
                try { RingtoneManager.getActualDefaultRingtoneUri(context.applicationContext, RingtoneManager.TYPE_NOTIFICATION)?.let { candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_NOTIFICATION)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_ALARM)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
                try { RingtoneManager.getDefaultUri(RingtoneManager.TYPE_RINGTONE)?.let { if (!candidateUris.contains(it)) candidateUris.add(it) } } catch (_: Throwable) {}
            }
        }

        if (candidateUris.isEmpty()) {
            return false
        }

        for (uri in candidateUris) {
            try {
                val mediaPlayer = MediaPlayer().apply {
                    setAudioAttributes(
                        AudioAttributes.Builder()
                            .setUsage(
                                if (isAlarmGroup) {
                                    AudioAttributes.USAGE_ALARM
                                } else {
                                    AudioAttributes.USAGE_NOTIFICATION
                                },
                            )
                            .setContentType(AudioAttributes.CONTENT_TYPE_SONIFICATION)
                            .build(),
                    )
                    setDataSource(context.applicationContext, uri)
                    isLooping = false
                    setOnCompletionListener {
                        stopPreview()
                        onCompleted()
                    }
                    prepare()
                    start()
                }
                player = mediaPlayer
                currentSoundId = soundId

                // Giới hạn tối đa 4 giây nếu thiết bị dùng âm alarm mặc định lặp dài trên một số ROM
                val stopper = Runnable {
                    if (currentSoundId == soundId) {
                        stopPreview()
                        onCompleted()
                    }
                }
                autoStopRunnable = stopper
                mainHandler.postDelayed(stopper, 4000L)
                return true
            } catch (_: Throwable) {
                stopPreview()
            }
        }
        onCompleted()
        return false
    }

    fun stopPreview() {
        autoStopRunnable?.let { mainHandler.removeCallbacks(it) }
        autoStopRunnable = null
        currentSoundId = null
        try {
            player?.let { p ->
                if (p.isPlaying) {
                    p.stop()
                }
                p.reset()
                p.release()
            }
        } catch (_: Throwable) {
        } finally {
            player = null
        }
    }
}
