namespace WhisperTurbo.Core;

/// <summary>Pure audio math: conversion to 16 kHz mono, silence trimming, signal level.</summary>
public static class AudioMath
{
    /// <summary>The sample rate Whisper expects.</summary>
    public const int TargetSampleRate = 16_000;

    /// <summary>
    /// Converts a raw device buffer (16/24/32-bit PCM or float32, any number of channels)
    /// to mono float in the range −1…1: channels are averaged.
    /// </summary>
    public static float[] ToMonoFloat(ReadOnlySpan<byte> data, int bitsPerSample, bool isFloat, int channels)
    {
        if (channels < 1) throw new ArgumentOutOfRangeException(nameof(channels));
        var bytesPerSample = bitsPerSample / 8;
        var frameBytes = bytesPerSample * channels;
        if (frameBytes == 0) return [];

        var frames = data.Length / frameBytes;
        var mono = new float[frames];
        for (var frame = 0; frame < frames; frame++)
        {
            float sum = 0;
            for (var channel = 0; channel < channels; channel++)
            {
                var offset = frame * frameBytes + channel * bytesPerSample;
                sum += ReadSample(data.Slice(offset, bytesPerSample), bitsPerSample, isFloat);
            }
            mono[frame] = sum / channels;
        }
        return mono;
    }

    private static float ReadSample(ReadOnlySpan<byte> bytes, int bitsPerSample, bool isFloat)
    {
        if (isFloat && bitsPerSample == 32) return BitConverter.ToSingle(bytes);
        return bitsPerSample switch
        {
            16 => BitConverter.ToInt16(bytes) / 32768f,
            24 => (((bytes[2] << 24) | (bytes[1] << 16) | (bytes[0] << 8)) >> 8) / 8388608f,
            32 => BitConverter.ToInt32(bytes) / 2147483648f,
            _ => throw new NotSupportedException($"Audio format of {bitsPerSample} bits is not supported")
        };
    }

    /// <summary>Signal level 0…1 for the meter: the root-mean-square value in decibels, on a −55…0 dB scale.</summary>
    public static float Level(ReadOnlySpan<float> samples)
    {
        if (samples.Length == 0) return 0;
        double sum = 0;
        foreach (var s in samples) sum += s * s;
        var rms = Math.Sqrt(sum / samples.Length);
        if (rms <= 0) return 0;
        var decibels = 20 * Math.Log10(rms);
        return (float)Math.Min(1, Math.Max(0, (decibels + 55) / 55));
    }

    /// <summary>
    /// Trims silence at both ends: removes phantom hallucinations on quiet tails and speeds up recognition.
    /// A 20 ms window and a 150 ms margin at the edges.
    /// </summary>
    public static float[] TrimSilence(float[] samples, float threshold = 0.004f)
    {
        if (samples.Length == 0) return [];
        const int window = 320;

        bool IsVoiced(int start)
        {
            var end = Math.Min(start + window, samples.Length);
            if (end <= start) return false;
            double sum = 0;
            for (var i = start; i < end; i++) sum += samples[i] * samples[i];
            return Math.Sqrt(sum / (end - start)) > threshold;
        }

        var first = 0;
        while (first < samples.Length && !IsVoiced(first)) first += window;
        if (first >= samples.Length) return [];

        var last = samples.Length;
        while (last > first && !IsVoiced(Math.Max(first, last - window))) last -= window;

        const int padding = 2_400;
        var from = Math.Max(0, first - padding);
        var to = Math.Min(samples.Length, last + padding);
        return samples[from..to];
    }
}

/// <summary>
/// A streaming resampler to 16 kHz: window averaging. For ordinary 44.1 and 48 kHz this is enough
/// (the window also works as an anti-aliasing filter), and the state is kept between buffers.
/// </summary>
public sealed class StreamingResampler
{
    private readonly double _ratio;
    private double _need;
    private double _acc;

    public StreamingResampler(int inputRate, int outputRate = AudioMath.TargetSampleRate)
    {
        if (inputRate <= 0) throw new ArgumentOutOfRangeException(nameof(inputRate));
        _ratio = (double)inputRate / outputRate;
        _need = _ratio;
    }

    public void Process(ReadOnlySpan<float> mono, List<float> output)
    {
        foreach (var sample in mono)
        {
            var weight = 1.0;
            while (weight > 1e-9)
            {
                var take = Math.Min(weight, _need);
                _acc += sample * take;
                _need -= take;
                weight -= take;
                if (_need > 1e-9) continue;

                output.Add((float)(_acc / _ratio));
                _acc = 0;
                _need = _ratio;
            }
        }
    }
}
