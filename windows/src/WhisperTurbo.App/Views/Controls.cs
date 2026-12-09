using Avalonia;
using Avalonia.Controls;
using Avalonia.Media;

namespace WhisperTurbo.App.Views;

/// <summary>A setting row: the title and explanation on the left, the control on the right.</summary>
public class SettingRow : ContentControl
{
    public static readonly StyledProperty<string?> TitleProperty = AvaloniaProperty.Register<SettingRow, string?>(nameof(Title));
    public static readonly StyledProperty<string?> HintProperty = AvaloniaProperty.Register<SettingRow, string?>(nameof(Hint));

    public string? Title
    {
        get => GetValue(TitleProperty);
        set => SetValue(TitleProperty, value);
    }

    public string? Hint
    {
        get => GetValue(HintProperty);
        set => SetValue(HintProperty, value);
    }
}

/// <summary>Sound level bars: a running tape of the latest values, like the recording waveform.</summary>
public class LevelMeter : Control
{
    public static readonly StyledProperty<double> LevelProperty = AvaloniaProperty.Register<LevelMeter, double>(nameof(Level));
    public static readonly StyledProperty<IBrush?> BrushProperty = AvaloniaProperty.Register<LevelMeter, IBrush?>(nameof(Brush));
    public static readonly StyledProperty<int> BarCountProperty = AvaloniaProperty.Register<LevelMeter, int>(nameof(BarCount), 28);

    private readonly Queue<double> _history = new();

    static LevelMeter()
    {
        AffectsRender<LevelMeter>(LevelProperty, BrushProperty, BarCountProperty);
        LevelProperty.Changed.AddClassHandler<LevelMeter>((meter, _) => meter.Push());
    }

    public double Level
    {
        get => GetValue(LevelProperty);
        set => SetValue(LevelProperty, value);
    }

    public IBrush? Brush
    {
        get => GetValue(BrushProperty);
        set => SetValue(BrushProperty, value);
    }

    public int BarCount
    {
        get => GetValue(BarCountProperty);
        set => SetValue(BarCountProperty, value);
    }

    private void Push()
    {
        // Speech is rarely louder than 0.3 in root-mean-square level: stretch it so the bars are noticeable.
        var shaped = Math.Clamp(Math.Sqrt(Math.Clamp(Level, 0, 1)) * 1.6, 0, 1);
        _history.Enqueue(shaped);
        while (_history.Count > Math.Max(BarCount, 1)) _history.Dequeue();
    }

    public override void Render(DrawingContext context)
    {
        var brush = Brush ?? Brushes.White;
        var count = Math.Max(BarCount, 1);
        var width = Bounds.Width;
        var height = Bounds.Height;
        if (width <= 0 || height <= 0) return;

        var slot = width / count;
        var barWidth = Math.Max(2, slot * 0.55);
        var values = _history.ToArray();
        var offset = count - values.Length;

        for (var i = 0; i < count; i++)
        {
            var value = i >= offset ? values[i - offset] : 0;
            var barHeight = Math.Max(barWidth, value * height);
            var x = i * slot + (slot - barWidth) / 2;
            var y = (height - barHeight) / 2;
            context.DrawRectangle(brush, null, new RoundedRect(new Rect(x, y, barWidth, barHeight), barWidth / 2));
        }
    }
}
