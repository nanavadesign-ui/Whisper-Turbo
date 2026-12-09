using System.Runtime.InteropServices;
using WhisperTurbo.Core;

namespace WhisperTurbo.App.Platform.Windows;

/// <summary>Three short soft cues. The sound is drawn in memory at startup, no files or libraries are needed.</summary>
internal sealed class WindowsSounds : ISoundPlayer
{
    private readonly AppSettings _settings;
    private readonly Dictionary<SoundCue, nint> _clips = [];

    public WindowsSounds(AppSettings settings)
    {
        _settings = settings;
        // Two rising tones mean start, two falling ones mean end, one low one means cancel.
        _clips[SoundCue.Start] = Pin(Wave([(660, 0.07), (880, 0.09)]));
        _clips[SoundCue.Stop] = Pin(Wave([(880, 0.07), (660, 0.09)]));
        _clips[SoundCue.Cancel] = Pin(Wave([(330, 0.12)]));
    }

    public void Play(SoundCue cue)
    {
        if (!_settings.PlaySounds || !_clips.TryGetValue(cue, out var clip)) return;
        // Asynchronous: dictation does not wait for the cue to finish.
        Native.PlaySound(clip, 0, Native.SND_MEMORY | Native.SND_ASYNC | Native.SND_NODEFAULT);
    }

    /// <summary>Pins the array in memory for good: with asynchronous playback the system reads it later.</summary>
    private static nint Pin(byte[] wave)
    {
        var handle = GCHandle.Alloc(wave, GCHandleType.Pinned);
        return handle.AddrOfPinnedObject();
    }

    private static byte[] Wave(IEnumerable<(double Hz, double Seconds)> notes)
    {
        const int rate = 44_100;
        var samples = new List<short>();
        foreach (var (hz, seconds) in notes)
        {
            var count = (int)(rate * seconds);
            for (var i = 0; i < count; i++)
            {
                // A smooth fade in and out so it does not click.
                var envelope = Math.Min(1.0, Math.Min(i / (rate * 0.008), (count - i) / (rate * 0.02)));
                samples.Add((short)(Math.Sin(2 * Math.PI * hz * i / rate) * envelope * 0.28 * short.MaxValue));
            }
        }

        using var stream = new MemoryStream();
        using var writer = new BinaryWriter(stream);
        var dataBytes = samples.Count * 2;
        writer.Write("RIFF"u8);
        writer.Write(36 + dataBytes);
        writer.Write("WAVEfmt "u8);
        writer.Write(16);
        writer.Write((short)1);
        writer.Write((short)1);
        writer.Write(rate);
        writer.Write(rate * 2);
        writer.Write((short)2);
        writer.Write((short)16);
        writer.Write("data"u8);
        writer.Write(dataBytes);
        foreach (var sample in samples) writer.Write(sample);
        return stream.ToArray();
    }
}
