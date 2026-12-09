using System.Runtime.InteropServices;
using WhisperTurbo.Core;

namespace WhisperTurbo.App.Platform.Windows;

/// <summary>
/// Inserting text into the active field. Two ways:
/// "Clipboard" puts the text on the clipboard and presses Ctrl+V, then restores the previous clipboard contents;
/// "Typing" enters the characters directly and does not touch the clipboard.
/// </summary>
internal sealed class WindowsTextInserter : ITextInserter
{
    // How long to wait for the program to read the clipboard before restoring the old contents.
    private const int RestoreDelayMs = 450;
    private const long MaxSnapshotBytes = 64L * 1024 * 1024;

    private readonly object _gate = new();
    private Task _pendingRestore = Task.CompletedTask;

    public Task<bool> InsertAsync(string text, InsertMode mode)
    {
        if (string.IsNullOrEmpty(text)) return Task.FromResult(true);
        return Task.Run(() => mode == InsertMode.Type ? TypeText(text) : Paste(text));
    }

    public void CopyToClipboard(string text)
    {
        // The earlier restore must not overwrite what we are putting there now.
        try { _pendingRestore.Wait(1000); } catch (AggregateException) { }
        SetClipboard([(Native.CF_UNICODETEXT, Encode(text))], markers: false);
    }

    // MARK: Insertion through the clipboard

    private bool Paste(string text)
    {
        try { _pendingRestore.Wait(2000); } catch (AggregateException) { }

        var snapshot = Snapshot.Capture();
        // The clipboard contents cannot be saved in full (a special kind of picture, a huge file): type, so nothing is lost.
        if (snapshot is { Complete: false }) return TypeText(text);

        if (!SetClipboard([(Native.CF_UNICODETEXT, Encode(text))], markers: true))
            return TypeText(text);

        var sequence = Native.GetClipboardSequenceNumber();
        if (!SendControlV())
        {
            // The program does not accept our input (for example, the window runs as administrator).
            return false;
        }

        if (snapshot is not null)
        {
            lock (_gate)
            {
                _pendingRestore = Task.Run(() =>
                {
                    Thread.Sleep(RestoreDelayMs);
                    // If someone else changed the clipboard in the meantime (the user copied), leave it alone.
                    if (Native.GetClipboardSequenceNumber() == sequence) snapshot.Restore();
                });
            }
        }
        return true;
    }

    private static bool SendControlV()
    {
        var inputs = new[]
        {
            Key(Native.VK_CONTROL, 0),
            Key(Native.VK_V, 0),
            Key(Native.VK_V, Native.KEYEVENTF_KEYUP),
            Key(Native.VK_CONTROL, Native.KEYEVENTF_KEYUP)
        };
        return Native.SendInput((uint)inputs.Length, inputs, Marshal.SizeOf<Native.INPUT>()) == inputs.Length;
    }

    private static Native.INPUT Key(ushort virtualKey, uint flags) => new()
    {
        type = Native.INPUT_KEYBOARD,
        U = new Native.InputUnion { ki = new Native.KEYBDINPUT { wVk = virtualKey, dwFlags = flags } }
    };

    // MARK: Typing character by character

    private static bool TypeText(string text)
    {
        var size = Marshal.SizeOf<Native.INPUT>();
        var batch = new List<Native.INPUT>(128);

        bool Flush()
        {
            if (batch.Count == 0) return true;
            var array = batch.ToArray();
            batch.Clear();
            var sent = Native.SendInput((uint)array.Length, array, size) == array.Length;
            Thread.Sleep(2);
            return sent;
        }

        foreach (var ch in text)
        {
            if (ch == '\r') continue;
            if (ch == '\n')
            {
                batch.Add(Key(Native.VK_RETURN, 0));
                batch.Add(Key(Native.VK_RETURN, Native.KEYEVENTF_KEYUP));
            }
            else
            {
                batch.Add(Unicode(ch, 0));
                batch.Add(Unicode(ch, Native.KEYEVENTF_KEYUP));
            }
            if (batch.Count >= 120 && !Flush()) return false;
        }
        return Flush();
    }

    private static Native.INPUT Unicode(char ch, uint flags) => new()
    {
        type = Native.INPUT_KEYBOARD,
        U = new Native.InputUnion { ki = new Native.KEYBDINPUT { wScan = ch, dwFlags = Native.KEYEVENTF_UNICODE | flags } }
    };

    // MARK: Clipboard

    private static byte[] Encode(string text) => System.Text.Encoding.Unicode.GetBytes(text + "\0");

    private static bool OpenWithRetry()
    {
        // Another program can occupy the clipboard for a moment (clipboard managers, remote desktop).
        for (var attempt = 0; attempt < 20; attempt++)
        {
            if (Native.OpenClipboard(0)) return true;
            Thread.Sleep(10);
        }
        return false;
    }

    /// <summary>Replaces the clipboard contents. markers: asks Windows not to record this in the clipboard history and the cloud.</summary>
    private static bool SetClipboard(IReadOnlyList<(uint Format, byte[] Data)> items, bool markers)
    {
        if (!OpenWithRetry()) return false;
        try
        {
            Native.EmptyClipboard();
            var ok = true;
            foreach (var (format, data) in items)
                ok &= Put(format, data);

            if (markers && items.Count > 0)
            {
                Put(Native.RegisterClipboardFormat("ExcludeClipboardContentFromMonitorProcessing"), [1, 0, 0, 0]);
                Put(Native.RegisterClipboardFormat("CanIncludeInClipboardHistory"), [0, 0, 0, 0]);
                Put(Native.RegisterClipboardFormat("CanUploadToCloudClipboard"), [0, 0, 0, 0]);
            }
            return ok;
        }
        finally
        {
            Native.CloseClipboard();
        }
    }

    private static bool Put(uint format, byte[] data)
    {
        if (format == 0) return false;
        var handle = Native.GlobalAlloc(Native.GMEM_MOVEABLE, (nuint)Math.Max(data.Length, 1));
        if (handle == 0) return false;

        var pointer = Native.GlobalLock(handle);
        if (pointer == 0)
        {
            Native.GlobalFree(handle);
            return false;
        }
        Marshal.Copy(data, 0, pointer, data.Length);
        Native.GlobalUnlock(handle);

        // After a successful hand-over the memory belongs to the system; on refusal we free it ourselves.
        if (Native.SetClipboardData(format, handle) == 0)
        {
            Native.GlobalFree(handle);
            return false;
        }
        return true;
    }

    /// <summary>A copy of the clipboard contents (all formats held in ordinary memory).</summary>
    private sealed class Snapshot
    {
        private readonly List<(uint Format, byte[] Data)> _items = [];

        /// <summary>false means part of the contents cannot be saved (graphics objects, huge data).</summary>
        public bool Complete { get; private set; } = true;

        public static Snapshot? Capture()
        {
            if (!OpenWithRetry()) return null;
            try
            {
                var snapshot = new Snapshot();
                long total = 0;
                uint format = 0;
                while ((format = Native.EnumClipboardFormats(format)) != 0)
                {
                    if (IsGraphicsObject(format))
                    {
                        // A bitmap always arrives as a DIB too, which is saved below.
                        // Anything else graphical (metafiles, program objects) cannot be saved.
                        if (format is not (Native.CF_BITMAP or Native.CF_PALETTE)) snapshot.Complete = false;
                        continue;
                    }

                    var handle = Native.GetClipboardData(format);
                    if (handle == 0) continue;
                    var size = (long)Native.GlobalSize(handle);
                    if (size <= 0) continue;
                    total += size;
                    if (total > MaxSnapshotBytes)
                    {
                        snapshot.Complete = false;
                        break;
                    }

                    var pointer = Native.GlobalLock(handle);
                    if (pointer == 0) continue;
                    try
                    {
                        var bytes = new byte[size];
                        Marshal.Copy(pointer, bytes, 0, (int)size);
                        snapshot._items.Add((format, bytes));
                    }
                    finally
                    {
                        Native.GlobalUnlock(handle);
                    }
                }
                return snapshot;
            }
            finally
            {
                Native.CloseClipboard();
            }
        }

        private static bool IsGraphicsObject(uint format)
            => format is Native.CF_BITMAP or Native.CF_PALETTE or Native.CF_METAFILEPICT or Native.CF_ENHMETAFILE
               or Native.CF_OWNERDISPLAY
               || format is >= Native.CF_DSPFIRST and <= Native.CF_DSPLAST
               || format is >= Native.CF_PRIVATEFIRST and <= Native.CF_PRIVATELAST
               || format is >= Native.CF_GDIOBJFIRST and <= Native.CF_GDIOBJLAST;

        public void Restore()
        {
            // An empty clipboard is restored too: our text goes away from it.
            SetClipboard(_items, markers: true);
        }
    }
}
