import math
import os
import random
import struct
import wave

SAMPLE_RATE = 44100

def write_wav(path, samples):
    os.makedirs(os.path.dirname(path), exist_ok=True)
    max_val = max(abs(s) for s in samples) if samples else 1.0
    if max_val < 1e-5:
        max_val = 1.0
    norm = 26000.0 / max_val
    with wave.open(path, 'wb') as f:
        f.setnchannels(1)
        f.setsampwidth(2)
        f.setframerate(SAMPLE_RATE)
        buf = bytearray()
        for s in samples:
            val = int(s * norm)
            val = max(-32767, min(32767, val))
            buf.extend(struct.pack('<h', val))
        f.writeframes(buf)
    size_kb = os.path.getsize(path) / 1024.0
    duration = len(samples) / SAMPLE_RATE
    print(f"Written: {path} ({duration:.2f}s, {size_kb:.1f} KB)")

def square_wave(freq, t, duty=0.5):
    cycle = (t * freq) % 1.0
    return 1.0 if cycle < duty else -1.0

def sine_wave(freq, t):
    return math.sin(2.0 * math.pi * freq * t)

def triangle_wave(freq, t):
    cycle = (t * freq) % 1.0
    if cycle < 0.25:
        return 4.0 * cycle
    elif cycle < 0.75:
        return 2.0 - 4.0 * cycle
    else:
        return -4.0 + 4.0 * cycle

# 1. alarm_8bit_coin
def gen_8bit_coin():
    total_len = int(SAMPLE_RATE * 0.45)
    samples = []
    p1_len = int(SAMPLE_RATE * 0.08)
    for i in range(total_len):
        t = i / SAMPLE_RATE
        if i < p1_len:
            freq = 987.77 # B5
            env = min(1.0, i / (SAMPLE_RATE * 0.005))
        else:
            freq = 1318.51 # E6
            t_rel = (i - p1_len) / SAMPLE_RATE
            env = math.exp(-t_rel * 7.5)
        s = 0.7 * square_wave(freq, t, 0.4) + 0.3 * sine_wave(freq * 2, t)
        samples.append(s * env)
    return samples

# 2. alarm_level_up
def gen_level_up():
    notes = [523.25, 659.25, 783.99, 1046.50] # C5, E5, G5, C6
    durations = [0.09, 0.09, 0.09, 0.38]
    samples = []
    for idx, (freq, dur) in enumerate(zip(notes, durations)):
        n_samples = int(SAMPLE_RATE * dur)
        for i in range(n_samples):
            t = i / SAMPLE_RATE
            if idx < 3:
                env = math.exp(-t * 2.0)
            else:
                env = math.exp(-t * 4.5)
            s = 0.65 * square_wave(freq, t, 0.5) + 0.35 * triangle_wave(freq, t)
            samples.append(s * env)
    return samples

# 3. alarm_arcade_start
def gen_arcade_start():
    # Fast upbeat retro arcade start sequence
    melody = [(392.0, 0.07), (523.25, 0.07), (659.25, 0.07), (783.99, 0.07), 
              (880.0, 0.07), (987.77, 0.07), (1046.50, 0.35), (783.99, 0.08), (1046.50, 0.45)]
    samples = []
    for idx, (freq, dur) in enumerate(melody):
        n = int(SAMPLE_RATE * dur)
        for i in range(n):
            t = i / SAMPLE_RATE
            vib = 1.0 + 0.02 * math.sin(2.0 * math.pi * 8.0 * t)
            f = freq * vib
            env = math.exp(-t * (3.0 if idx == len(melody)-1 else 2.0))
            s = 0.5 * square_wave(f, t, 0.45) + 0.3 * square_wave(f * 2, t, 0.5) + 0.2 * sine_wave(f, t)
            samples.append(s * env)
    return samples

# 4. alarm_funny_boing
def gen_funny_boing():
    dur = 0.85
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        if t < 0.12:
            # Rapid upward sweep
            freq = 180.0 + (680.0 - 180.0) * (t / 0.12) ** 1.5
            env = min(1.0, t / 0.01)
        else:
            t_rem = t - 0.12
            # Damped spring bounce
            freq = 320.0 + 160.0 * math.sin(2.0 * math.pi * 18.0 * t_rem) * math.exp(-t_rem * 4.0)
            env = math.exp(-t_rem * 4.2)
        s = 0.75 * sine_wave(freq, t) + 0.25 * triangle_wave(freq * 2, t)
        samples.append(s * env)
    return samples

# 5. break_cute_bloop
def gen_cute_bloop():
    dur = 0.25
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        # Upward bubble sweep
        freq = 460.0 + (980.0 - 460.0) * math.sin(math.pi * min(1.0, t / 0.14) * 0.5)
        env = math.sin(math.pi * min(1.0, t / 0.04) * 0.5) * math.exp(-t * 12.0)
        s = sine_wave(freq, t) + 0.15 * sine_wave(freq * 2, t)
        samples.append(s * env)
    return samples

# 6. break_squeaky_toy
def gen_squeaky_toy():
    dur = 0.40
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        if t < 0.15:
            # Squeeze (upward chirp)
            freq = 1600.0 + 800.0 * (t / 0.15)
            env = math.exp(-t * 4.0)
        elif t < 0.20:
            freq = 2400.0
            env = 0.05
        else:
            # Release (downward chirp)
            t2 = t - 0.20
            freq = 2200.0 - 800.0 * (t2 / 0.20)
            env = math.exp(-t2 * 6.0)
        s = 0.8 * sine_wave(freq, t) + 0.2 * triangle_wave(freq * 2, t)
        samples.append(s * env)
    return samples

# 7. break_morning_birds
def gen_morning_birds():
    dur = 1.9
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        # Chirp 1 at 0.1s
        if 0.1 <= t < 0.45:
            tc = t - 0.1
            f = 3400.0 + 900.0 * math.sin(2.0 * math.pi * 12.0 * tc) + 400.0 * tc
            env = math.sin(math.pi * (tc / 0.35)) * math.exp(-tc * 3.0)
            s += sine_wave(f, t) * env
        # Chirp 2 at 0.65s
        if 0.65 <= t < 1.05:
            tc = t - 0.65
            f = 3800.0 + 1100.0 * math.sin(2.0 * math.pi * 15.0 * tc)
            env = math.sin(math.pi * (tc / 0.40)) * math.exp(-tc * 2.5)
            s += sine_wave(f, t) * env
        # Chirp 3 at 1.25s
        if 1.25 <= t < 1.65:
            tc = t - 1.25
            f = 4200.0 + 700.0 * math.sin(2.0 * math.pi * 18.0 * tc)
            env = math.sin(math.pi * (tc / 0.40)) * math.exp(-tc * 3.5)
            s += sine_wave(f, t) * env
        samples.append(s)
    return samples

# 8. break_soft_rain
def gen_soft_rain():
    random.seed(42)
    dur = 2.5
    n = int(SAMPLE_RATE * dur)
    samples = []
    # Rain droplets + white noise low-pass
    last_noise = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        # Envelope: soft fade in and fade out
        env = min(1.0, t / 0.4) * min(1.0, (dur - t) / 0.6)
        # Low-pass filtered noise
        raw_noise = random.uniform(-1.0, 1.0)
        last_noise = 0.88 * last_noise + 0.12 * raw_noise
        # Occasional droplet impulse
        drop = 0.0
        if random.random() < 0.0025:
            drop = random.uniform(0.3, 0.8) * sine_wave(random.uniform(900, 2200), t)
        samples.append((0.6 * last_noise + 0.4 * drop) * env)
    return samples

# 9. break_ocean_waves
def gen_ocean_waves():
    random.seed(123)
    dur = 3.0
    n = int(SAMPLE_RATE * dur)
    samples = []
    lp1 = 0.0
    lp2 = 0.0
    for i in range(n):
        t = i / SAMPLE_RATE
        # Swell envelope: rising 1.2s, falling 1.8s
        if t < 1.2:
            env = (t / 1.2) ** 1.8
        else:
            env = ((dur - t) / 1.8) ** 1.5
        noise = random.uniform(-1.0, 1.0)
        # Two-stage low-pass filter
        lp1 = 0.94 * lp1 + 0.06 * noise
        lp2 = 0.92 * lp2 + 0.08 * lp1
        # Add deep resonant ocean harmonic
        deep = 0.15 * sine_wave(55.0, t) + 0.1 * sine_wave(110.0, t)
        samples.append((lp2 + deep) * env)
    return samples

# 10. alarm_laser_pulse
def gen_laser_pulse():
    dur = 0.75
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        pulse_idx = int(t / 0.22)
        if pulse_idx < 3:
            t_pulse = t - pulse_idx * 0.22
            if t_pulse < 0.18:
                f = 2400.0 * math.exp(-t_pulse * 18.0) + 180.0
                env = math.exp(-t_pulse * 9.0)
                s = 0.7 * square_wave(f, t, 0.3) + 0.3 * sine_wave(f, t)
                samples.append(s * env)
            else:
                samples.append(0.0)
        else:
            samples.append(0.0)
    return samples

# 11. alarm_scifi_radar
def gen_scifi_radar():
    dur = 1.6
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        s = 0.0
        # Ping 1 at 0.05s
        if t >= 0.05:
            tp1 = t - 0.05
            f = 1480.0
            env = math.exp(-tp1 * 4.0)
            # High-tech ring modulation
            ring = 1.0 + 0.3 * sine_wave(65.0, tp1)
            s += sine_wave(f, tp1) * ring * env
        # Ping 2 at 0.75s
        if t >= 0.75:
            tp2 = t - 0.75
            f = 1760.0
            env = math.exp(-tp2 * 4.0)
            ring = 1.0 + 0.3 * sine_wave(75.0, tp2)
            s += sine_wave(f, tp2) * ring * env
        samples.append(s)
    return samples

# 12. break_digital_chime
def gen_digital_chime():
    dur = 1.3
    n = int(SAMPLE_RATE * dur)
    samples = []
    # Pentatonic crystal chime chord: F#5 (740Hz), A#5 (932Hz), C#6 (1109Hz), F#6 (1480Hz)
    chord = [(739.99, 0.0, 3.5), (932.33, 0.04, 3.8), (1108.73, 0.08, 4.2), (1479.98, 0.12, 4.6)]
    for i in range(n):
        t = i / SAMPLE_RATE
        val = 0.0
        for freq, delay, decay in chord:
            if t >= delay:
                t_rel = t - delay
                env = math.exp(-t_rel * decay)
                # Multi-harmonic bell
                tone = 0.6 * sine_wave(freq, t_rel) + 0.25 * sine_wave(freq * 2.02, t_rel) + 0.15 * sine_wave(freq * 3.01, t_rel)
                val += tone * env
        samples.append(val)
    return samples

# 13-18: Original 6 sounds so all sounds have real native files
def gen_dawn():
    dur = 1.8
    notes = [(329.63, 0.0, 3.0), (415.30, 0.15, 3.2), (493.88, 0.30, 3.5), (659.25, 0.45, 4.0)]
    n = int(SAMPLE_RATE * dur)
    samples = [0.0] * n
    for freq, delay, decay in notes:
        for i in range(int(SAMPLE_RATE * delay), n):
            t_rel = (i - int(SAMPLE_RATE * delay)) / SAMPLE_RATE
            env = math.exp(-t_rel * decay)
            s = sine_wave(freq, t_rel) + 0.3 * sine_wave(freq * 2, t_rel)
            samples[i] += s * env
    return samples

def gen_school_bell():
    dur = 1.4
    melody = [(440.0, 0.0), (349.23, 0.25), (392.0, 0.50), (261.63, 0.75)]
    n = int(SAMPLE_RATE * dur)
    samples = [0.0] * n
    for freq, delay in melody:
        for i in range(int(SAMPLE_RATE * delay), n):
            t_rel = (i - int(SAMPLE_RATE * delay)) / SAMPLE_RATE
            env = math.exp(-t_rel * 4.0)
            s = sine_wave(freq, t_rel) + 0.4 * sine_wave(freq * 3, t_rel)
            samples[i] += s * env
    return samples

def gen_energetic():
    dur = 1.2
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        step = int(t / 0.15)
        f = 440.0 + (step % 4) * 110.0
        env = math.exp(-(t % 0.15) * 8.0)
        s = 0.5 * square_wave(f, t, 0.4) + 0.5 * triangle_wave(f * 2, t)
        samples.append(s * env)
    return samples

def gen_windchime():
    dur = 1.8
    n = int(SAMPLE_RATE * dur)
    chimes = [(1200.0, 0.0), (1440.0, 0.12), (1800.0, 0.22), (2160.0, 0.35), (2700.0, 0.48)]
    samples = [0.0] * n
    for freq, delay in chimes:
        for i in range(int(SAMPLE_RATE * delay), n):
            t_rel = (i - int(SAMPLE_RATE * delay)) / SAMPLE_RATE
            env = math.exp(-t_rel * 3.5)
            s = sine_wave(freq, t_rel) + 0.3 * sine_wave(freq * 2.76, t_rel)
            samples[i] += s * env
    return samples

def gen_waterdrop():
    dur = 0.5
    n = int(SAMPLE_RATE * dur)
    samples = []
    for i in range(n):
        t = i / SAMPLE_RATE
        f = 800.0 + 800.0 * math.exp(-t * 20.0)
        env = math.exp(-t * 8.0)
        s = sine_wave(f, t)
        samples.append(s * env)
    return samples

def gen_marimba():
    dur = 1.0
    n = int(SAMPLE_RATE * dur)
    notes = [(523.25, 0.0), (659.25, 0.15), (783.99, 0.30)]
    samples = [0.0] * n
    for freq, delay in notes:
        for i in range(int(SAMPLE_RATE * delay), n):
            t_rel = (i - int(SAMPLE_RATE * delay)) / SAMPLE_RATE
            env = math.exp(-t_rel * 6.0)
            s = sine_wave(freq, t_rel) + 0.2 * sine_wave(freq * 4, t_rel)
            samples[i] += s * env
    return samples

GENERATORS = {
    # 12 new sounds
    'alarm_8bit_coin': gen_8bit_coin,
    'alarm_level_up': gen_level_up,
    'alarm_arcade_start': gen_arcade_start,
    'alarm_funny_boing': gen_funny_boing,
    'break_cute_bloop': gen_cute_bloop,
    'break_squeaky_toy': gen_squeaky_toy,
    'break_morning_birds': gen_morning_birds,
    'break_soft_rain': gen_soft_rain,
    'break_ocean_waves': gen_ocean_waves,
    'alarm_laser_pulse': gen_laser_pulse,
    'alarm_scifi_radar': gen_scifi_radar,
    'break_digital_chime': gen_digital_chime,
    # 6 base sounds
    'alarm_dawn': gen_dawn,
    'alarm_school_bell': gen_school_bell,
    'alarm_energetic': gen_energetic,
    'break_windchime': gen_windchime,
    'break_waterdrop': gen_waterdrop,
    'break_marimba': gen_marimba,
}

def main():
    android_raw_dir = os.path.abspath('android/app/src/main/res/raw')
    assets_dir = os.path.abspath('assets/audio')
    
    for sound_id, gen_fn in GENERATORS.items():
        samples = gen_fn()
        raw_path = os.path.join(android_raw_dir, f"{sound_id}.wav")
        asset_path = os.path.join(assets_dir, f"{sound_id}.wav")
        write_wav(raw_path, samples)
        write_wav(asset_path, samples)
        
    print("\nAll 18 CC0 sound files generated successfully in both res/raw/ and assets/audio/!")

if __name__ == '__main__':
    main()
