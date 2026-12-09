using System.Runtime.InteropServices;
using Avalonia.Threading;
using NAudio.CoreAudioApi;
using NAudio.Wave;
using WhisperTurbo.Core;

// NAudio 3 marks WasapiCapture obsolete in favour of the new WasapiRecorder; the old class has years of use behind it and works.
#pragma warning disable CS0618

namespace WhisperTurbo.App.Platform.Windows;

/// <summary>
/// Microphone capture from the default device through WASAPI. The sound is turned into 16 kHz mono right away, as recognition needs.
/// The microphone opens only for the duration of a recording: while you are not dictating, Windows does not show the "microphone in use" icon.
/// </summary>
internal sealed class WasapiRecorder : IAudioRecorder
{
    private const int E_ACCESSDENIED = unchecked((int)0x80070005);

    private readonly object _lock = new();
    private readonly List<float> _samples = [];
    private WasapiCapture? _capture;
    private StreamingResampler? _resampler;
    private WaveFormat? _format;
    private bool _isFloat;
    private bool _stopping;
    private long _lastLevelTicks;
    private ManualResetEventSlim? _stopped;

    public bool IsRecording { get; private set; }
    public event Action<float>? Level;
    public event Action? Interrupted;

    public void Start()
    {
        if (IsRecording) return;

        try
        {
            using var enumerator = new MMDeviceEnumerator();
            var device = enumerator.GetDefaultAudioEndpoint(DataFlow.Capture, Role.Console);
            // NAudio remembers the synchronisation context and delivers RecordingStopped through it, that is, to the UI thread.
            // On stop we wait for that event while standing on the same thread, which would stall. So create it without a context.
            var context = SynchronizationContext.Current;
            SynchronizationContext.SetSynchronizationContext(null);
            WasapiCapture capture;
            try { capture = new WasapiCapture(device, true, 50); }
            finally { SynchronizationContext.SetSynchronizationContext(context); }

            var format = capture.WaveFormat;
            var standard = format.Encoding == WaveFormatEncoding.Extensible && format is WaveFormatExtensible extensible
                ? extensible.ToStandardWaveFormat()
                : format;

            lock (_lock)
            {
                _samples.Clear();
                _resampler = new StreamingResampler(format.SampleRate);
            }
            _format = format;
            _isFloat = standard.Encoding == WaveFormatEncoding.IeeeFloat;
            _stopping = false;
            _stopped = new ManualResetEventSlim(false);
            _capture = capture;

            capture.DataAvailable += OnData;
            capture.RecordingStopped += OnStopped;
            capture.StartRecording();
            IsRecording = true;
            AppLog.Write($"microphone: {device.FriendlyName}, {format.SampleRate} Hz, {format.Channels} ch, {format.BitsPerSample} bit");
        }
        catch (COMException ex) when (ex.HResult == E_ACCESSDENIED)
        {
            Cleanup();
            throw new RecorderException("No access to the microphone", permissionDenied: true);
        }
        catch (UnauthorizedAccessException)
        {
            Cleanup();
            throw new RecorderException("No access to the microphone", permissionDenied: true);
        }
        catch (Exception ex) when (ex is COMException or InvalidOperationException or ArgumentException or NotSupportedException)
        {
            Cleanup();
            throw new RecorderException("The microphone is unavailable: " + ex.Message);
        }
    }

    public float[] Stop()
    {
        var capture = _capture;
        if (capture is null) return [];

        _stopping = true;
        try { capture.StopRecording(); }
        catch (Exception ex) when (ex is COMException or InvalidOperationException) { /* the device is already gone */ }

        // The last audio packets may still arrive: wait for the stop signal, but not for long.
        _stopped?.Wait(TimeSpan.FromMilliseconds(500));

        float[] result;
        lock (_lock) result = [.. _samples];
        Cleanup();
        return result;
    }

    private void OnData(object? sender, WaveInEventArgs e)
    {
        if (_format is null || _resampler is null || e.BytesRecorded == 0) return;

        var mono = AudioMath.ToMonoFloat(new ReadOnlySpan<byte>(e.Buffer, 0, e.BytesRecorded), _format.BitsPerSample, _isFloat, _format.Channels);
        lock (_lock) _resampler.Process(mono, _samples);

        // The level for the meter: no more than ~30 times a second.
        var now = Environment.TickCount64;
        if (now - _lastLevelTicks < 33) return;
        _lastLevelTicks = now;
        var level = AudioMath.Level(mono);
        Dispatcher.UIThread.Post(() => Level?.Invoke(level), DispatcherPriority.Background);
    }

    private void OnStopped(object? sender, StoppedEventArgs e)
    {
        _stopped?.Set();
        // A stop caused by an error (headphones unplugged) is not ours: report it, what was captured stays.
        if (e.Exception is not null && !_stopping && IsRecording)
        {
            AppLog.Write("microphone lost during recording: " + e.Exception.Message);
            Dispatcher.UIThread.Post(() => Interrupted?.Invoke());
        }
    }

    private void Cleanup()
    {
        IsRecording = false;
        var capture = _capture;
        _capture = null;
        if (capture is not null)
        {
            capture.DataAvailable -= OnData;
            capture.RecordingStopped -= OnStopped;
            try { capture.Dispose(); } catch (Exception) { /* the device is already closed */ }
        }
        _stopped?.Dispose();
        _stopped = null;
    }
}
