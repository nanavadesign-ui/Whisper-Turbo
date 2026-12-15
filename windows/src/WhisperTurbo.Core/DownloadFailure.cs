using System.Net.Sockets;

namespace WhisperTurbo.Core;

/// <summary>The file arrived only in part: the connection dropped. What was received stays, the next try resumes from it.</summary>
public sealed class IncompleteDownloadException()
    : IOException("The model file was not downloaded completely. Please try again.");

/// <summary>Tells "there is no connection" (worth waiting for and retrying by itself) from every other failure of a download.</summary>
public static class DownloadFailure
{
    public static bool IsNetwork(Exception exception)
    {
        for (var current = exception; current is not null; current = current.InnerException)
        {
            switch (current)
            {
                case IncompleteDownloadException:
                case SocketException:
                    return true;
                // An answer with a status (404, 503) means the connection works.
                case HttpRequestException { StatusCode: null }:
                    return true;
            }
        }
        return false;
    }

    /// <summary>The text for the window: a plain sentence for a lost connection, the original message otherwise.</summary>
    public static string Describe(Exception exception, Strings texts)
        => IsNetwork(exception) ? texts.DownloadOffline : exception.Message;
}
