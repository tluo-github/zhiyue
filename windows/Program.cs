using System.IO.Pipes;
using System.Runtime.InteropServices;
using System.Text;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace Zhiyue;

/// What a launch asks for: files to open, or a new document.
internal sealed record LaunchRequest(IReadOnlyList<string> Paths, bool NewDocument)
{
    private const string NewFlag = "--new";

    public static LaunchRequest Parse(IEnumerable<string> args)
    {
        var paths = new List<string>();
        var isNew = false;
        foreach (var arg in args)
        {
            if (arg == NewFlag) isNew = true;
            else if (!arg.StartsWith('-') && File.Exists(arg)) paths.Add(Path.GetFullPath(arg));
        }
        return new LaunchRequest(paths, isNew);
    }

    public IEnumerable<string> ToArgs() => NewDocument ? Paths.Append(NewFlag) : Paths;
}

public static class Program
{
    [STAThread]
    private static void Main(string[] args)
    {
        var request = LaunchRequest.Parse(args);
        if (SingleInstance.TryForward(request)) return;

        WinRT.ComWrappersSupport.InitializeComWrappers();
        Application.Start(callback =>
        {
            SynchronizationContext.SetSynchronizationContext(
                new DispatcherQueueSynchronizationContext(DispatcherQueue.GetForCurrentThread()));
            _ = new App(request);
        });
    }
}

/// One process hosts every window; later launches hand their files to it over a pipe.
internal static partial class SingleInstance
{
    private static readonly string Name =
        $"Zhiyue.{Environment.UserName}.{System.Diagnostics.Process.GetCurrentProcess().SessionId}";
    private static Mutex? _mutex;
    private static Mutex? _runningMutex;

    /// True when a running instance took the request.
    public static bool TryForward(LaunchRequest request)
    {
        _runningMutex = new Mutex(false, @"Local\Zhiyue.Running"); // Checked by installer.iss.
        _mutex = new Mutex(true, $@"Local\{Name}", out var isFirst);
        if (isFirst) return false;
        try
        {
            using var pipe = new NamedPipeClientStream(".", Name, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            pipe.Connect(3000);
            // Let the running instance bring its window in front of the one we were started from.
            if (GetNamedPipeServerProcessId(pipe.SafePipeHandle.DangerousGetHandle(), out var pid))
                AllowSetForegroundWindow(pid);
            pipe.Write(Encoding.UTF8.GetBytes(string.Join('\n', request.ToArgs())));
            return true;
        }
        catch (Exception e) when (e is IOException or TimeoutException or UnauthorizedAccessException)
        {
            return false; // The other instance is shutting down: run on our own.
        }
    }

    /// Releases the installer/single-instance mutexes right before launching the setup executable.
    public static void ReleaseForUpdate()
    {
        try { _runningMutex?.Dispose(); } catch { }
        _runningMutex = null;
        try { _mutex?.Dispose(); } catch { }
        _mutex = null;
    }

    public static void Listen(Action<LaunchRequest> onRequest) => Task.Run(async () =>
    {
        while (true)
        {
            try
            {
                using var pipe = new NamedPipeServerStream(Name, PipeDirection.In, 1,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                await pipe.WaitForConnectionAsync();
                using var reader = new StreamReader(pipe, Encoding.UTF8);
                var text = await reader.ReadToEndAsync();
                onRequest(LaunchRequest.Parse(text.Split('\n', StringSplitOptions.RemoveEmptyEntries)));
            }
            catch (Exception e) when (e is IOException or UnauthorizedAccessException)
            {
                await Task.Delay(500);
            }
        }
    });

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool AllowSetForegroundWindow(uint processId);

    [LibraryImport("kernel32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool GetNamedPipeServerProcessId(nint pipe, out uint processId);
}
