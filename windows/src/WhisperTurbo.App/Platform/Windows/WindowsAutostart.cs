using Microsoft.Win32;
using WhisperTurbo.Core;

namespace WhisperTurbo.App.Platform.Windows;

/// <summary>Launch at Windows sign-in: an entry in the current user's Run key, no administrator rights needed.</summary>
internal sealed class WindowsAutostart : IAutostart
{
    private const string RunKey = @"Software\Microsoft\Windows\CurrentVersion\Run";
    private const string ValueName = "WhisperTurbo";

    public bool IsEnabled
    {
        get
        {
            try
            {
                using var key = Registry.CurrentUser.OpenSubKey(RunKey);
                return key?.GetValue(ValueName) is string;
            }
            catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException)
            {
                return false;
            }
        }
    }

    public void Set(bool enabled)
    {
        try
        {
            using var key = Registry.CurrentUser.CreateSubKey(RunKey);
            if (enabled)
            {
                var path = Environment.ProcessPath;
                if (path is null) return;
                // "--background": at sign-in no window opens, the app goes straight to living in the tray.
                key.SetValue(ValueName, $"\"{path}\" --background");
            }
            else
            {
                key.DeleteValue(ValueName, throwOnMissingValue: false);
            }
        }
        catch (Exception ex) when (ex is System.Security.SecurityException or UnauthorizedAccessException or IOException)
        {
            AppLog.Write("could not change autostart: " + ex.Message);
        }
    }
}
