using System.Collections.ObjectModel;
using System.Diagnostics;
using Avalonia.Media;
using Avalonia.Threading;
using WhisperTurbo.Core;

namespace WhisperTurbo.App.ViewModels;

public enum StatusKind { Ready, Recording, Busy, Warning }

/// <summary>Everything the main window shows. It takes data from <see cref="AppHost"/> and hands actions back to it.</summary>
public sealed class MainViewModel : ObservableObject
{
    private static readonly IBrush Green = new SolidColorBrush(Color.Parse("#3DD68C"));
    private static readonly IBrush Red = new SolidColorBrush(Color.Parse("#FF4F6D"));
    private static readonly IBrush Violet = new SolidColorBrush(Color.Parse("#8F6BFF"));
    private static readonly IBrush Amber = new SolidColorBrush(Color.Parse("#FFC93C"));
    private static IBrush Soft(string hex, byte alpha) => new SolidColorBrush(Color.Parse(hex), alpha / 255.0);

    private static readonly IBrush GreenSoft = Soft("#3DD68C", 40);
    private static readonly IBrush RedSoft = Soft("#FF4F6D", 40);
    private static readonly IBrush VioletSoft = Soft("#8F6BFF", 46);
    private static readonly IBrush AmberSoft = Soft("#FFC93C", 40);

    private readonly AppHost _host;
    private readonly Action _hideWindow;
    private readonly DispatcherTimer _clock = new() { Interval = TimeSpan.FromMilliseconds(250) };
    private Strings _l;
    private string[] _tabTitles = [], _languageTitles = [], _hotkeyTitles = [], _insertModeTitles = [], _retentionTitles = [];
    private int _tabIndex;
    private double _level;
    private string _recordingTime = "0:00";
    private string? _testLabel;
    private bool _historyConfirmClear;

    public MainViewModel(AppHost host, Action hideWindow)
    {
        _host = host;
        _hideWindow = hideWindow;
        _l = host.L;
        RebuildTitles();

        ToggleDictationCommand = new RelayCommand(host.Controller.Toggle);
        DownloadModelCommand = new RelayCommand(() => _ = host.DownloadModelAsync());
        CancelDownloadCommand = new RelayCommand(host.CancelDownload);
        RetryModelCommand = new RelayCommand(RetryModel);
        ClearHistoryCommand = new RelayCommand(ClearHistory);
        OpenLogCommand = new RelayCommand(() => OpenPath(AppPaths.LogFile));
        OpenFolderCommand = new RelayCommand(() => OpenPath(AppPaths.Home));
        TestInsertCommand = new RelayCommand(() => _ = TestInsertAsync());
        CopyLastCommand = new RelayCommand(() =>
        {
            if (host.History.Items.FirstOrDefault() is { } last) host.Inserter.CopyToClipboard(last.Text);
        });

        AutoLanguageOptions = new ObservableCollection<LanguageToggle>(
            LanguageCatalog.All.Select(l => new LanguageToggle(this, l)));
        Models = new ObservableCollection<ModelOptionViewModel>(
            ModelCatalog.All.Select(m => new ModelOptionViewModel(this, host, m)));
        HistoryItems = [];

        _clock.Tick += (_, _) => UpdateRecordingTime();
        host.StateChanged += () => Dispatcher.UIThread.Post(Refresh);
        host.History.Changed += () => Dispatcher.UIThread.Post(RebuildHistory);
        host.LevelChanged += level =>
        {
            _level = level;
            Raise(nameof(Level));
        };
        RebuildHistory();
    }

    public Strings L => _l;
    public AppHost Host => _host;
    public AppSettings Settings => _host.Settings;

    /// <summary>Re-reads everything: called on any change of the app's state.</summary>
    public void Refresh()
    {
        // The label lists are recreated only when the language changes: otherwise the tab list resets its selection on every refresh.
        if (!ReferenceEquals(_l, _host.L))
        {
            _l = _host.L;
            RebuildTitles();
        }
        var recording = _host.Controller.Phase == DictationPhase.Recording;
        if (recording && !_clock.IsEnabled)
        {
            UpdateRecordingTime();
            _clock.Start();
        }
        else if (!recording && _clock.IsEnabled)
        {
            _clock.Stop();
        }

        foreach (var toggle in AutoLanguageOptions) toggle.Refresh();
        foreach (var model in Models) model.Refresh();
        foreach (var item in HistoryItems) item.Relocalize(_l);
        RaiseAll();
    }

    // MARK: Tabs

    private void RebuildTitles()
    {
        _tabTitles = [_l.TabDictation, _l.TabSettings, _l.TabHistory];
        _languageTitles = [_l.AutoShort, .. LanguageCatalog.All.Select(l => l.Short)];
        _hotkeyTitles = Enum.GetValues<HotkeyKey>().Select(k => k.Title(Settings.Russian)).ToArray();
        _insertModeTitles = [_l.InsertPaste, _l.InsertType];
        _retentionTitles = [_l.RetentionOff, _l.RetentionOne, _l.RetentionTwo];
    }

    public string[] TabTitles => _tabTitles;

    public int TabIndex
    {
        get => _tabIndex;
        set
        {
            if (value < 0 || !Set(ref _tabIndex, value)) return;
            _historyConfirmClear = false;
            if (value == 2) _host.History.Refresh();
            Raise(nameof(IsDictationTab));
            Raise(nameof(IsSettingsTab));
            Raise(nameof(IsHistoryTab));
            Raise(nameof(ClearHistoryLabel));
        }
    }

    public bool IsDictationTab => _tabIndex == 0;
    public bool IsSettingsTab => _tabIndex == 1;
    public bool IsHistoryTab => _tabIndex == 2;

    // MARK: State

    private (StatusKind Kind, string Text) Status
    {
        get
        {
            switch (_host.Controller.Phase)
            {
                case DictationPhase.Recording: return (StatusKind.Recording, _l.StatusRecording);
                case DictationPhase.Processing: return (StatusKind.Busy, _l.StatusProcessing);
            }
            if (!_host.HotkeyAvailable) return (StatusKind.Warning, _l.HudHotkeyFailed);
            if (_host.DownloadPhase == DownloadPhase.Failed)
                return (StatusKind.Warning, _host.DownloadOffline ? _l.StatusOffline : _l.StatusFailed);
            return _host.Engine.State switch
            {
                EngineState.Missing => (StatusKind.Warning, _l.StatusMissing),
                EngineState.Downloading => (StatusKind.Busy, _l.StatusDownloading),
                EngineState.Loading => (StatusKind.Busy, _l.StatusLoading),
                EngineState.Failed => (StatusKind.Warning, _l.StatusFailed),
                _ => (StatusKind.Ready, _l.StatusReady)
            };
        }
    }

    public string StatusText => Status.Text;

    public IBrush StatusBrush => Status.Kind switch
    {
        StatusKind.Recording => Red,
        StatusKind.Busy => Violet,
        StatusKind.Warning => Amber,
        _ => Green
    };

    public IBrush StatusSoftBrush => Status.Kind switch
    {
        StatusKind.Recording => RedSoft,
        StatusKind.Busy => VioletSoft,
        StatusKind.Warning => AmberSoft,
        _ => GreenSoft
    };

    // MARK: Dictation

    public string HotkeyTitle => Settings.Hotkey.Title(Settings.Russian);
    public string HeroHold => _l.HeroHold;
    public string HeroAndSpeak => _l.HeroAndSpeak;

    public bool IsRecording => _host.Controller.Phase == DictationPhase.Recording;
    public bool IsProcessing => _host.Controller.Phase == DictationPhase.Processing;
    public bool IsIdle => _host.Controller.Phase == DictationPhase.Idle;

    public double Level => _level;
    public string RecordingTime => _recordingTime;

    public string RecordingCaption => _host.Controller.Mode == RecordingMode.Toggle
        ? _l.HudRecordingToggle
        : _l.HudRecording;

    public string PrimaryButtonText => _host.Controller.Phase switch
    {
        DictationPhase.Recording => _l.StopDictation,
        DictationPhase.Processing => _l.Transcribing,
        _ => _l.StartDictation
    };

    public bool PrimaryButtonEnabled
        => _host.Controller.Phase != DictationPhase.Processing
           && _host.Engine.State is not (EngineState.Missing or EngineState.Downloading or EngineState.Failed);

    private void UpdateRecordingTime()
    {
        if (_host.Controller.RecordingStartedAt is { } started)
        {
            var span = DateTimeOffset.Now - started;
            _recordingTime = $"{(int)span.TotalMinutes}:{span.Seconds:00}";
            Raise(nameof(RecordingTime));
        }
    }

    // MARK: Speech language

    public string[] LanguageTitles => _languageTitles;

    public int SpeechLanguageIndex
    {
        get
        {
            if (Settings.SpeechLanguage == LanguageCatalog.Auto) return 0;
            var index = LanguageCatalog.All.ToList().FindIndex(l => l.Code == Settings.SpeechLanguage);
            return index < 0 ? 0 : index + 1;
        }
        set
        {
            if (value < 0) return;
            var code = value == 0 ? LanguageCatalog.Auto : LanguageCatalog.All[value - 1].Code;
            if (code == Settings.SpeechLanguage) return;
            Settings.SpeechLanguage = code;
            Settings.Save();
        }
    }

    public bool IsAutoLanguage => Settings.SpeechLanguage == LanguageCatalog.Auto;
    public ObservableCollection<LanguageToggle> AutoLanguageOptions { get; }
    public string AutoLanguagesTitle => _l.AutoLanguagesTitle;
    public string AutoLanguagesHint => _l.AutoLanguagesHint;
    public string SpeechLanguageTitle => _l.SpeechLanguage;

    /// <summary>Turns a language on or off in the auto-detection list; at least one always stays.</summary>
    internal bool SetAutoLanguage(string code, bool enabled)
    {
        var current = Settings.EffectiveAutoLanguages.ToList();
        if (enabled && !current.Contains(code)) current.Add(code);
        else if (!enabled && current.Contains(code)) current.Remove(code);
        else return true;

        if (current.Count == 0) return false;
        Settings.AutoLanguages = LanguageCatalog.NormalizeAuto(current);
        Settings.Save();
        return true;
    }

    // MARK: Model

    public bool ShowModelMissing => _host.DownloadPhase == DownloadPhase.None && _host.Engine.State == EngineState.Missing;
    public bool ShowModelDownloading => _host.DownloadPhase == DownloadPhase.Downloading;
    public bool ShowModelFailed => _host.DownloadPhase == DownloadPhase.Failed
                                   || (_host.DownloadPhase == DownloadPhase.None && _host.Engine.State == EngineState.Failed);
    public bool ShowModelLoading => _host.Engine.State == EngineState.Loading;

    private ModelInfo CurrentModel => ModelCatalog.Find(Settings.ModelId) ?? ModelCatalog.All[0];
    private string Size(ModelInfo m) => Settings.Russian ? m.SizeText : m.SizeTextEn;

    public string ModelNeededTitle => _l.ModelNeededTitle;
    public string ModelNeededText => _l.ModelNeededText(Size(CurrentModel));
    public string DownloadButtonText => $"{_l.DownloadModel} · {Size(CurrentModel)}";
    public string RetryButtonText => _l.RetryDownload;
    public string CancelButtonText => _l.CancelDownload;
    public string ModelFailedTitle => _host.DownloadPhase == DownloadPhase.Failed && _host.DownloadOffline ? _l.ModelOfflineTitle : _l.ModelFailedTitle;
    public string ModelFailedDetail => _host.DownloadError ?? _host.Engine.FailureMessage ?? "";
    public string ModelLoadingText => _l.ModelLoadingText;

    public double DownloadPercent => _host.Progress.Fraction * 100;

    public string DownloadText
    {
        get
        {
            var p = _host.Progress;
            return _l.DownloadingFmt((int)Math.Round(p.Fraction * 100), Megabytes(p.Done), Megabytes(p.Total));
        }
    }

    private string Megabytes(long bytes) => $"{bytes / 1_000_000} {(Settings.Russian ? "МБ" : "MB")}";

    private void RetryModel()
    {
        if (_host.Engine.State == EngineState.Failed && _host.Engine.IsModelInstalled)
        {
            _host.Engine.RefreshInstalledState();
            _ = _host.Engine.PrepareAsync();
        }
        else
        {
            _ = _host.DownloadModelAsync();
        }
    }

    public ObservableCollection<ModelOptionViewModel> Models { get; }

    // MARK: Last phrase

    public bool HasLastPhrase => _host.History.Items.Count > 0;
    public string LastPhrase => _host.History.Items.FirstOrDefault()?.Text ?? "";

    public string LastPhraseMeta
    {
        get
        {
            if (_host.History.Items.FirstOrDefault() is not { } last) return "";
            return $"{HistoryTime.Format(last.Timestamp, Settings.Russian)} · {last.Language.ToUpperInvariant()} · {HistoryTime.Duration(last.Duration, Settings.Russian)}";
        }
    }

    public string CopyLabel => _l.Copy;

    // MARK: Settings

    public string SettingsGeneral => _l.GeneralSection;
    public string SettingsRecognition => _l.RecognitionSection;
    public string SettingsBehavior => _l.BehaviorSection;
    public string SettingsHistory => _l.HistorySection;
    public string SettingsDiagnostics => _l.DiagnosticsSection;
    public string SettingsModel => _l.ModelChoiceTitle;

    private static readonly string[] UiLanguages = ["Русский", "English"];
    public string[] UiLanguageTitles => UiLanguages;

    public int UiLanguageIndex
    {
        get => Settings.Russian ? 0 : 1;
        set
        {
            if (value < 0) return;
            var code = value == 0 ? "ru" : "en";
            if (Settings.UiLanguage == code) return;
            Settings.UiLanguage = code;
            Settings.Save();
        }
    }

    public string[] HotkeyTitles => _hotkeyTitles;

    public int HotkeyIndex
    {
        get => (int)Settings.Hotkey;
        set
        {
            if (value < 0 || !Enum.IsDefined((HotkeyKey)value) || Settings.Hotkey == (HotkeyKey)value) return;
            Settings.Hotkey = (HotkeyKey)value;
            Settings.Save();
        }
    }

    public string[] InsertModeTitles => _insertModeTitles;

    public int InsertModeIndex
    {
        get => (int)Settings.InsertMode;
        set
        {
            if (value < 0 || Settings.InsertMode == (InsertMode)value) return;
            Settings.InsertMode = (InsertMode)value;
            Settings.Save();
        }
    }

    public string InsertionHint => Settings.InsertMode == InsertMode.Paste ? _l.InsertionPasteHint : _l.InsertionTypeHint;

    public bool SmartPunctuation
    {
        get => Settings.SmartPunctuation;
        set { Settings.SmartPunctuation = value; Settings.Save(); }
    }

    public bool AppendSpace
    {
        get => Settings.AppendSpace;
        set { Settings.AppendSpace = value; Settings.Save(); }
    }

    public bool PlaySounds
    {
        get => Settings.PlaySounds;
        set { Settings.PlaySounds = value; Settings.Save(); }
    }

    public bool UseGpu
    {
        get => Settings.UseGpu;
        set { Settings.UseGpu = value; Settings.Save(); }
    }

    public bool LaunchAtLogin
    {
        get => _host.Platform.Autostart.IsEnabled;
        set
        {
            _host.Platform.Autostart.Set(value);
            Raise();
        }
    }

    public bool CanLaunchAtLogin => _host.Platform.IsWindows;

    public string[] RetentionTitles => _retentionTitles;

    public int RetentionIndex
    {
        get => (int)Settings.HistoryRetention;
        set
        {
            if (value < 0 || Settings.HistoryRetention == (HistoryRetention)value) return;
            Settings.HistoryRetention = (HistoryRetention)value;
            Settings.Save();
            _host.History.Refresh();
        }
    }

    public string HistoryKeptText => _l.HistoryKept(Settings.HistoryRetention);

    public string TestInsertButton => _testLabel ?? _l.Check;
    public string AboutText => $"Whisper Turbo {AppVersion} · {_l.AboutLine}";

    public static string AppVersion
        => System.Reflection.Assembly.GetEntryAssembly()?.GetName().Version?.ToString(3) ?? "1.0.0";

    private async Task TestInsertAsync()
    {
        if (_testLabel is not null) return;
        for (var i = 3; i >= 1; i--)
        {
            _testLabel = i.ToString();
            Raise(nameof(TestInsertButton));
            await Task.Delay(1000);
        }
        _testLabel = null;
        Raise(nameof(TestInsertButton));
        await _host.Controller.DeliverAsync(_l.TestInsertSample);
    }

    private static void OpenPath(string path)
    {
        try { Process.Start(new ProcessStartInfo(path) { UseShellExecute = true }); }
        catch (Exception ex) { AppLog.Write("could not open " + path + ": " + ex.Message); }
    }

    // MARK: History

    public ObservableCollection<HistoryItemViewModel> HistoryItems { get; }
    public bool HasHistory => HistoryItems.Count > 0;
    public bool IsHistoryEmpty => HistoryItems.Count == 0;
    public string HistoryCountText => _l.PhrasesCount(HistoryItems.Count);
    public string EmptyHistoryTitle => _l.EmptyHistory;
    public string EmptyHistoryHint => _l.EmptyHistoryHint;

    /// <summary>The first press asks for confirmation, the second erases: the history is deleted for good.</summary>
    public string ClearHistoryLabel => _historyConfirmClear ? $"{_l.Clear}?" : _l.ClearHistory;

    private void ClearHistory()
    {
        if (!_historyConfirmClear)
        {
            _historyConfirmClear = true;
            Raise(nameof(ClearHistoryLabel));
            return;
        }
        _historyConfirmClear = false;
        _host.History.Clear();
        Raise(nameof(ClearHistoryLabel));
    }

    private void RebuildHistory()
    {
        HistoryItems.Clear();
        foreach (var item in _host.History.Items)
            HistoryItems.Add(new HistoryItemViewModel(item, _l, _host, _hideWindow));
        Raise(nameof(HasHistory));
        Raise(nameof(IsHistoryEmpty));
        Raise(nameof(HistoryCountText));
        Raise(nameof(HasLastPhrase));
        Raise(nameof(LastPhrase));
        Raise(nameof(LastPhraseMeta));
    }

    // MARK: Commands

    public RelayCommand ToggleDictationCommand { get; }
    public RelayCommand DownloadModelCommand { get; }
    public RelayCommand CancelDownloadCommand { get; }
    public RelayCommand RetryModelCommand { get; }
    public RelayCommand ClearHistoryCommand { get; }
    public RelayCommand OpenLogCommand { get; }
    public RelayCommand OpenFolderCommand { get; }
    public RelayCommand TestInsertCommand { get; }
    public RelayCommand CopyLastCommand { get; }

    public string OpenLogTitle => _l.OpenLog;
    public string OpenLogHint => _l.OpenLogHint;
    public string OpenFolderTitle => _l.OpenFolder;
    public string OpenFolderHint => _l.OpenFolderHint;
    public string OpenText => _l.Open;
    public string TestInsertTitle => _l.TestInsert;
    public string TestInsertHint => _l.TestInsertHint;
}

/// <summary>A switch for one language in the auto-detection list.</summary>
public sealed class LanguageToggle : ObservableObject
{
    private readonly MainViewModel _owner;
    private readonly LanguageInfo _language;

    public LanguageToggle(MainViewModel owner, LanguageInfo language)
    {
        _owner = owner;
        _language = language;
    }

    public string Short => _language.Short;
    public string Title => _language.Title(_owner.Settings.Russian);

    public bool IsChecked
    {
        get => _owner.Settings.EffectiveAutoLanguages.Contains(_language.Code);
        set
        {
            // The last language cannot be turned off: there must be something to search among.
            if (!_owner.SetAutoLanguage(_language.Code, value)) Raise();
        }
    }

    public void Refresh() => RaiseAll();
}

/// <summary>A model choice row in the settings.</summary>
public sealed class ModelOptionViewModel : ObservableObject
{
    private readonly MainViewModel _owner;
    private readonly AppHost _host;
    private readonly ModelInfo _model;

    public ModelOptionViewModel(MainViewModel owner, AppHost host, ModelInfo model)
    {
        _owner = owner;
        _host = host;
        _model = model;
        SelectCommand = new RelayCommand(() =>
        {
            if (host.Settings.ModelId == model.Id) return;
            host.Settings.ModelId = model.Id;
            host.Settings.Save();
        });
        DownloadCommand = new RelayCommand(() =>
        {
            SelectCommand.Execute(null);
            _ = host.DownloadModelAsync(model);
        });
    }

    private bool Russian => _host.Settings.Russian;

    public string Title => _model.Title(Russian);
    public string Note => _model.Note(Russian);
    public string SizeText => Russian ? _model.SizeText : _model.SizeTextEn;
    public bool IsSelected => _host.Settings.ModelId == _model.Id;
    public bool IsInstalled => ModelCatalog.IsInstalled(_model);
    public bool NeedsDownload => !IsInstalled && _host.DownloadPhase != DownloadPhase.Downloading;

    public string StatusText
    {
        get
        {
            var l = _host.L;
            return IsSelected && IsInstalled ? l.ModelChosen : IsInstalled ? l.ModelInstalled : l.ModelNotInstalled;
        }
    }

    public string DownloadLabel => _host.L.DownloadModel;
    public RelayCommand SelectCommand { get; }
    public RelayCommand DownloadCommand { get; }
    public void Refresh() => RaiseAll();
}

/// <summary>One phrase in the history list.</summary>
public sealed class HistoryItemViewModel : ObservableObject
{
    private readonly RecentTranscription _item;
    private readonly AppHost _host;
    private Strings _l;
    private string[] _tabTitles = [], _languageTitles = [], _hotkeyTitles = [], _insertModeTitles = [], _retentionTitles = [];
    private bool _copied;

    public HistoryItemViewModel(RecentTranscription item, Strings l, AppHost host, Action hideWindow)
    {
        _item = item;
        _l = l;
        _host = host;
        CopyCommand = new RelayCommand(async () =>
        {
            host.Inserter.CopyToClipboard(item.Text);
            _copied = true;
            Raise(nameof(CopyLabel));
            await Task.Delay(1500);
            _copied = false;
            Raise(nameof(CopyLabel));
        });
        InsertAgainCommand = new RelayCommand(() => _ = host.InsertAgainAsync(item.Text, hideWindow));
    }

    public string Text => _item.Text;

    public string Meta
        => $"{HistoryTime.Format(_item.Timestamp, _host.Settings.Russian)} · {_item.Language.ToUpperInvariant()} · {HistoryTime.Duration(_item.Duration, _host.Settings.Russian)}";

    public string CopyLabel => _copied ? _l.Copied : _l.Copy;
    public string InsertAgainLabel => _l.InsertAgain;
    public RelayCommand CopyCommand { get; }
    public RelayCommand InsertAgainCommand { get; }

    public void Relocalize(Strings l)
    {
        _l = l;
        RaiseAll();
    }
}
