; Whisper Turbo installer for Windows (Inno Setup 6).
; Build: ISCC windows\installer\WhisperTurbo.iss
; Publish the app to windows\dist\WhisperTurbo first (see windows/README.md).
; The version can be passed in the WT_VERSION environment variable (GitHub Actions does this).

#define AppName "Whisper Turbo"
#define AppExe "WhisperTurbo.exe"
#define AppVersion GetEnv("WT_VERSION")
#if AppVersion == ""
  #undef AppVersion
  #define AppVersion "1.0.0"
#endif

[Setup]
AppId={{37DEB19C-66FC-4ACD-8ADC-D669B61A6A13}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=Whisper Turbo
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
; No administrator rights: the app installs into the user profile (%LOCALAPPDATA%\Programs).
PrivilegesRequired=lowest
PrivilegesRequiredOverridesAllowed=dialog
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=WhisperTurbo-Windows-Setup
SetupIconFile=..\src\WhisperTurbo.App\Assets\AppIcon.ico
UninstallDisplayIcon={app}\{#AppExe}
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
; The app lives in the tray: ask the system to close it during an update, and do not relaunch it automatically.
CloseApplications=yes
RestartApplications=no

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"
Name: "english"; MessagesFile: "compiler:Default.isl"

[CustomMessages]
russian.Autostart=Запускать Whisper Turbo при входе в Windows
russian.Launch=Запустить Whisper Turbo
english.Autostart=Start Whisper Turbo when I sign in to Windows
english.Launch=Launch Whisper Turbo

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked
Name: "autostart"; Description: "{cm:Autostart}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\dist\WhisperTurbo\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Registry]
; The same autostart entry the app writes itself: "--background" starts it quietly, without a window.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: string; ValueName: "WhisperTurbo"; \
    ValueData: """{app}\{#AppExe}"" --background"; Tasks: autostart; Flags: uninsdeletevalue

[Run]
Filename: "{app}\{#AppExe}"; Description: "{cm:Launch}"; Flags: nowait postinstall skipifsilent

; The model, settings and history in %LOCALAPPDATA%\WhisperTurbo stay after uninstalling, so a reinstall need not download the model again.
