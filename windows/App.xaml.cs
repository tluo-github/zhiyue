using Microsoft.UI.Dispatching;
using Microsoft.UI.Xaml;

namespace Zhiyue;

/// Owns the reader windows and decides which one a file opens in.
public partial class App : Application
{
    private readonly List<MainWindow> _windows = [];
    private readonly LaunchRequest _initialRequest;
    private DispatcherQueue? _dispatcher;

    public static new App Current => (App)Application.Current;

    internal App(LaunchRequest initialRequest)
    {
        _initialRequest = initialRequest;
        InitializeComponent();
    }

    protected override void OnLaunched(LaunchActivatedEventArgs args)
    {
        _dispatcher = DispatcherQueue.GetForCurrentThread();
        Handle(_initialRequest);
        SingleInstance.Listen(request => _dispatcher.TryEnqueue(() => Handle(request)));
        AppUpdater.ScheduleLaunchCheck();
    }

    public bool HasUnsavedDocuments => _windows.Any(w => w.IsDirty);

    private void Handle(LaunchRequest request)
    {
        foreach (var path in request.Paths) OpenFile(path);
        if (request.NewDocument) NewDocument();
        if (request.Paths.Count > 0 || request.NewDocument) return;

        if (_windows.Count > 0) _windows[^1].BringToFront();
        else CreateWindow();
    }

    /// Focuses the window already showing `path`, fills a welcome window, or opens a new one.
    public void OpenFile(string path)
    {
        var window = _windows.Find(w => string.Equals(w.FilePath, path, StringComparison.OrdinalIgnoreCase));
        if (window is null)
        {
            window = _windows.Find(w => !w.HasDocument) ?? CreateWindow();
            window.LoadFile(path);
        }
        window.BringToFront();
    }

    public void NewDocument()
    {
        var window = _windows.Find(w => !w.HasDocument) ?? CreateWindow();
        window.StartNewDocument();
        window.BringToFront();
    }

    private MainWindow CreateWindow()
    {
        var window = new MainWindow();
        _windows.Add(window);
        window.Closed += (_, _) => _windows.Remove(window);
        window.Activate();
        return window;
    }
}
