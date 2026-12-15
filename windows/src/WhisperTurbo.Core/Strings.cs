namespace WhisperTurbo.Core;

/// <summary>All interface texts in two languages. Russian for the user, English for everyone else.</summary>
public sealed class Strings
{
    private readonly bool _ru;
    private readonly string _hotkeyName;

    public Strings(bool russian, HotkeyKey hotkey)
    {
        _ru = russian;
        _hotkeyName = hotkey.Title(russian);
    }

    public static Strings For(AppSettings settings) => new(settings.Russian, settings.Hotkey);

    private string T(string en, string ru) => _ru ? ru : en;

    // The bar over the screen
    public string HudCancelled => T("Cancelled", "Отменено");
    public string HudLoadingModel => T("Loading model…", "Загружаю модель…");
    public string HudDidNotCatch => T("Didn't catch that", "Не расслышал");
    public string HudTranscriptionFailed => T("Transcription failed", "Ошибка распознавания");
    public string HudCopiedInstead => T("Can't type here — copied. Press Ctrl+V", "Сюда не вставить — скопировано, нажмите Ctrl+V");
    public string HudRecordingLimit => T("10-minute limit — text copied. Press Ctrl+V", "Лимит 10 минут — текст скопирован, нажмите Ctrl+V");
    public string HudMicLost => T("Microphone disconnected", "Микрофон отключился");
    public string HudNeedMicrophone => T("No microphone access. Check Windows privacy settings", "Нет доступа к микрофону. Проверьте настройки конфиденциальности Windows");
    public string HudMicSilent => T("The microphone is silent. Check Windows microphone privacy settings and the mute switch", "Микрофон молчит. Проверьте доступ к микрофону в настройках Windows и переключатель на устройстве");
    public string HudNoMicrophone => T("No microphone found", "Микрофон не найден");
    public string HudModelMissing => T("Download the model first — open the window", "Сначала скачайте модель: откройте окно");
    public string HudModelDownloading => T("The model is still downloading…", "Модель ещё скачивается…");
    public string HudModelFailed => T("The model didn't load — open the window", "Модель не загрузилась: откройте окно");
    public string HudReady => T($"Ready — hold {_hotkeyName}", $"Готово — зажмите {_hotkeyName}");
    public string HudRunsInBackground => T($"In the background — hold {_hotkeyName}", $"Работаю в фоне — зажмите {_hotkeyName}");
    public string HudAlreadyRunning => T($"Whisper Turbo is running — hold {_hotkeyName}", $"Whisper Turbo уже запущен — зажмите {_hotkeyName}");
    public string HudHotkeyFailed => T("The dictation key isn't available", "Клавиша диктовки недоступна");
    public string HudRecording => T("Listening…", "Слушаю…");
    public string HudRecordingToggle => T("Listening — press again to finish", "Слушаю — нажмите ещё раз, чтобы закончить");
    public string HudProcessing => T("Transcribing…", "Распознаю…");

    // Tabs and common words
    public string TabDictation => T("Dictation", "Диктовка");
    public string TabSettings => T("Settings", "Настройки");
    public string TabHistory => T("History", "История");
    public string AppName => "Whisper Turbo";

    // Status
    public string StatusReady => T("Ready", "Готово");
    public string StatusRecording => T("Recording", "Запись");
    public string StatusProcessing => T("Transcribing", "Распознаю");
    public string StatusLoading => T("Loading model", "Загружаю модель");
    public string StatusMissing => T("Model needed", "Нужна модель");
    public string StatusDownloading => T("Downloading", "Скачиваю");
    public string StatusFailed => T("Model error", "Ошибка модели");

    // The "Dictation" tab
    public string HeroHold => T("Hold", "Зажмите");
    public string HeroAndSpeak => T("and speak", "и говорите");
    public string HeroTapHint => T("Tap once to keep recording · Esc cancels", "Короткое нажатие — запись без удержания · Esc отменяет");
    public string StartDictation => T("Start dictation", "Начать диктовку");
    public string StopDictation => T("Finish and insert", "Закончить и вставить");
    public string Listening => T("Listening…", "Слушаю…");
    public string Transcribing => T("Transcribing…", "Распознаю…");

    // Model
    public string ModelSection => T("Model", "Модель");
    public string ModelNeededTitle => T("One-time download", "Нужно один раз скачать модель");
    public string ModelNeededText(string size) => T(
        $"Recognition runs on your computer, so nothing leaves it. The model is {size}.",
        $"Распознавание идёт на вашем компьютере, поэтому ничего не уходит в сеть. Размер модели — {size}.");
    public string DownloadModel => T("Download", "Скачать");
    public string CancelDownload => T("Cancel", "Отмена");
    public string RetryDownload => T("Try again", "Повторить");
    public string DownloadOffline => T(
        "What was downloaded is kept: the download continues by itself when the connection is back, or press Try again.",
        "Скачанное сохранено: загрузка продолжится сама, когда сеть появится, или нажмите «Повторить».");
    public string DownloadingFmt(int percent, string done, string total) => T(
        $"Downloading… {percent}% ({done} of {total})", $"Скачиваю… {percent}% ({done} из {total})");
    public string ModelFailedTitle => T("The model didn't load", "Модель не загрузилась");
    public string ModelOfflineTitle => T("No internet connection", "Нет подключения к интернету");
    public string StatusOffline => T("Offline", "Нет сети");
    public string ModelLoadingText => T("Loading the model into memory…", "Загружаю модель в память…");
    public string SlowHint => T(
        "Slow? Pick a faster model in Settings.", "Долго? Выберите модель попроще в настройках.");

    // Recognition
    public string RecognitionSection => T("Recognition", "Распознавание");
    public string SpeechLanguage => T("Language", "Язык");
    public string AutoDetect => T("Auto-detect", "Автоопределение");
    public string AutoShort => T("Auto", "Авто");
    public string AutoLanguagesTitle => T("Detect only these", "Искать только среди");
    public string AutoLanguagesHint => T("Fewer languages, fewer mix-ups", "Чем меньше языков, тем реже путаница");
    public string SmartPunctuation => T("Smart punctuation", "Умная пунктуация");
    public string SmartPunctuationHint => T("Capitalize and finish sentences", "Заглавная буква и знак в конце фразы");

    // Behaviour
    public string BehaviorSection => T("Behavior", "Поведение");
    public string Insertion => T("Insertion", "Вставка");
    public string InsertionPasteHint => T("Uses the clipboard, then restores it", "Через буфер обмена, затем вернёт его");
    public string InsertionTypeHint => T("Types characters, leaves the clipboard alone", "Печатает символы, буфер не трогает");
    public string InsertPaste => T("Ctrl+V Paste", "Ctrl+V Буфер");
    public string InsertType => T("Type", "Печать");
    public string TrailingSpace => T("Trailing space", "Пробел в конце");
    public string TrailingSpaceHint => T("Add a space after the inserted text", "Пробел после вставленного текста");
    public string Sounds => T("Sound effects", "Звуковые сигналы");
    public string SoundsHint => T("Short sounds on start, finish and cancel", "Короткие звуки начала, окончания и отмены");

    // Settings
    public string GeneralSection => T("General", "Основные");
    public string AppLanguage => T("App language", "Язык приложения");
    public string AppLanguageHint => T("Menus, windows and notifications", "Меню, окна и уведомления");
    public string DictationKey => T("Dictation key", "Клавиша диктовки");
    public string DictationKeyHint => T("Hold and speak. A short tap keeps recording", "Зажать и говорить. Короткое нажатие держит запись");
    public string LaunchAtLogin => T("Launch at login", "Запуск при входе");
    public string LaunchAtLoginHint => T("Starts quietly in the tray", "Стартует тихо, значок в трее");
    public string HistorySection => T("History", "История");
    public string KeepHistory => T("Keep history", "Хранить историю");
    public string KeepHistoryHint => T("Stored only on this PC", "Хранится только на этом компьютере");
    public string RetentionOff => T("Off", "Нет");
    public string RetentionOne => T("1 day", "1 день");
    public string RetentionTwo => T("2 days", "2 дня");
    public string ClearHistory => T("Clear history", "Очистить историю");
    public string Clear => T("Clear", "Очистить");
    public string PhrasesCount(int n) => _ru ? RussianPlural(n, "фраза", "фразы", "фраз", true) : $"{n} phrase{(n == 1 ? "" : "s")}";
    public string EmptyHistory => T("Your dictations will appear here", "Здесь появятся ваши диктовки");
    public string EmptyHistoryHint => T("Kept for at most 2 days, only on this PC.", "Хранятся не больше двух дней, только на этом компьютере.");
    public string HistoryKept(HistoryRetention r) => r switch
    {
        HistoryRetention.Off => T("Not saved to disk", "Не сохраняется на диск"),
        HistoryRetention.OneDay => T("Kept for 1 day", "Хранится 1 день"),
        _ => T("Kept for 2 days", "Хранится 2 дня")
    };
    public string InsertAgain => T("Insert again", "Вставить ещё раз");
    public string Copy => T("Copy", "Скопировать");
    public string Copied => T("Copied", "Скопировано");

    public string ModelChoiceTitle => T("Recognition model", "Модель распознавания");
    public string UseGpu => T("Use graphics card", "Использовать видеокарту");
    public string UseGpuHint => T("Much faster when it works. Turn off if the app crashes while loading",
        "Намного быстрее, если работает. Выключите, если приложение падает при загрузке");
    public string ModelInstalled => T("Downloaded", "Скачана");
    public string ModelNotInstalled => T("Not downloaded", "Не скачана");
    public string ModelChosen => T("In use", "Выбрана");

    public string DiagnosticsSection => T("Diagnostics", "Диагностика");
    public string OpenLog => T("Open log", "Открыть журнал");
    public string OpenLogHint => T("A local record of what the app does", "Локальный журнал работы");
    public string OpenFolder => T("Open data folder", "Открыть папку с данными");
    public string OpenFolderHint => T("Models, settings and history", "Модели, настройки и история");
    public string Open => T("Open", "Открыть");
    public string TestInsert => T("Test insertion", "Проверить вставку");
    public string TestInsertHint => T("Types a test phrase in 3 seconds — click into any text field", "Через 3 секунды напечатает тестовую фразу: щёлкните в любое текстовое поле");
    public string Check => T("Check", "Проверить");
    public string TestInsertSample => T("Whisper Turbo is connected — text insertion works.", "Whisper Turbo на связи — вставка работает.");
    public string AboutLine => T("Runs locally · whisper.cpp", "Работает локально · whisper.cpp");

    // Tray
    public string TrayOpen => T("Open Whisper Turbo", "Открыть Whisper Turbo");
    public string TrayStart => T("Start dictation", "Начать диктовку");
    public string TrayStop => T("Finish dictation", "Закончить диктовку");
    public string TrayQuit => T("Quit completely", "Выйти полностью");
    public string TrayTooltipReady => T($"Whisper Turbo — hold {_hotkeyName}", $"Whisper Turbo — зажмите {_hotkeyName}");

    public string DictationKeyNotice => T(
        "The key stopped working? Another program may be using it.", "Клавиша не срабатывает? Возможно, её занимает другая программа.");

    private static string RussianPlural(int n, string one, string few, string many, bool feminine = false)
    {
        var tail = n % 100;
        if (tail is >= 11 and <= 14) return $"{n} {many}";
        return (n % 10) switch
        {
            1 => $"{n} {one}",
            >= 2 and <= 4 => $"{n} {few}",
            _ => $"{n} {many}"
        };
    }
}
