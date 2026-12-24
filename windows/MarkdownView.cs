using System.Text.Json;
using System.Text.RegularExpressions;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Web.WebView2.Core;
using Windows.ApplicationModel.DataTransfer;

namespace Zhiyue;

/// Hosts shared/web in the system WebView2 and speaks renderer.js's bridge protocol.
internal sealed partial class MarkdownView(WebView2 webView)
{
    private const string AppOrigin = "https://app.zhiyue.example/";
    private const string LocalBase = "https://local.zhiyue.example/file/";
    private static readonly string WebRoot = Path.Combine(AppContext.BaseDirectory, "web");

    // Documents may contain raw HTML; only the bundled scripts may run.
    private const string ContentPolicy =
        "default-src 'none'; script-src 'self'; style-src 'self' 'unsafe-inline'; " +
        "img-src 'self' https://local.zhiyue.example https: http: data: blob:; " +
        "media-src https://local.zhiyue.example https: data:; font-src 'self' data:; " +
        "frame-src https:; base-uri 'none'; form-action 'none'";

    /// Connects the renderer to this app. Key presses and file drops land in the page while
    /// it has focus, so the ones the window handles are passed on.
    private const string Bootstrap = """
        (() => {
          if (window !== window.top) return;
          const post = (m) => window.chrome.webview.postMessage(m);
          window.__ZHIYUE_BRIDGE__ = post;
          window.__ZHIYUE_LOCAL_BASE__ = "https://local.zhiyue.example/file/";
          const ctrlKeys = new Set([48, 69, 70, 77, 78, 79, 80, 82, 83, 87, 96, 107, 109, 187, 189]);
          const plainKeys = new Set([114, 116]);
          window.addEventListener("keydown", (e) => {
            if (e.altKey || e.metaKey) return;
            const handled = e.ctrlKey ? ctrlKeys.has(e.keyCode) : plainKeys.has(e.keyCode);
            if (handled) e.preventDefault();
            if (handled || e.key === "Escape")
              post({ type: "key", key: e.keyCode, ctrl: e.ctrlKey, shift: e.shiftKey });
          }, true);
          const hasFiles = (e) => e.dataTransfer && Array.from(e.dataTransfer.types).includes("Files");
          let depth = 0;
          window.addEventListener("dragenter", (e) => {
            if (hasFiles(e) && ++depth === 1) post({ type: "drag", over: true });
          });
          window.addEventListener("dragleave", (e) => {
            if (hasFiles(e) && --depth <= 0) { depth = 0; post({ type: "drag", over: false }); }
          });
          window.addEventListener("dragover", (e) => {
            e.preventDefault();
            e.dataTransfer.dropEffect = hasFiles(e) ? "copy" : "none";
          });
          window.addEventListener("drop", (e) => {
            e.preventDefault();
            depth = 0;
            post({ type: "drag", over: false });
            if (e.dataTransfer.files.length)
              window.chrome.webview.postMessageWithAdditionalObjects({ type: "drop" }, e.dataTransfer.files);
          });
        })();
        """;

    private static Task<CoreWebView2Environment>? _environment;
    private bool _isReady;

    /// Folder that relative images and links are resolved against.
    public string? BaseFolder { get; set; }

    public event Action? Ready;
    public event Action<Heading[]>? HeadingsChanged;
    public event Action<string>? ActiveHeadingChanged;
    public event Action<int, int>? FindResult;
    public event Action<string>? LinkClicked;
    public event Action<int, bool, bool>? KeyPressed;
    public event Action<bool>? DragOver;
    public event Action<IReadOnlyList<string>>? FilesDropped;

    public async Task InitializeAsync()
    {
        _environment ??= CoreWebView2Environment.CreateWithOptionsAsync(
            null, Path.Combine(Preferences.DataFolder, "WebView2"), new CoreWebView2EnvironmentOptions()).AsTask();
        await webView.EnsureCoreWebView2Async(await _environment);

        var core = webView.CoreWebView2;
        core.Settings.AreBrowserAcceleratorKeysEnabled = false;
        core.Settings.IsZoomControlEnabled = false;
        core.Settings.IsStatusBarEnabled = false;
        core.Settings.IsSwipeNavigationEnabled = false;
        core.Settings.IsGeneralAutofillEnabled = false;
#if !DEBUG
        core.Settings.AreDevToolsEnabled = false;
#endif
        core.AddWebResourceRequestedFilter(AppOrigin + "*", CoreWebView2WebResourceContext.All);
        core.AddWebResourceRequestedFilter(LocalBase + "*", CoreWebView2WebResourceContext.All);
        core.WebResourceRequested += OnWebResourceRequested;
        core.WebMessageReceived += (_, e) => HandleMessage(e);
        core.NavigationStarting += (_, e) => e.Cancel = !e.Uri.StartsWith(AppOrigin, StringComparison.Ordinal);
        core.NewWindowRequested += (_, e) => e.Handled = true;
        core.ContextMenuRequested += (_, e) => KeepReadingCommands(e.MenuItems);
        core.ProcessFailed += (_, e) =>
        {
            if (e.ProcessFailedKind != CoreWebView2ProcessFailedKind.RenderProcessExited) return;
            _isReady = false;
            core.Reload();
        };
        await core.AddScriptToExecuteOnDocumentCreatedAsync(Bootstrap);
        core.Navigate(AppOrigin + "index.html");
    }

    public void Render(RenderPayload payload) => Call("render", JsonSerializer.Serialize(payload, AppJson.Default.RenderPayload));
    public void UpdatePreferences(RenderPayload payload) => Call("updatePreferences", JsonSerializer.Serialize(payload, AppJson.Default.RenderPayload));
    public void ScrollToHeading(string id) => Call("scrollToHeading", Json(id));
    public void Find(string query) => Call("find", Json(query));
    public void FindNext() => Call("findNext");
    public void FindPrevious() => Call("findPrev");
    public void ClearFind() => Call("clearFind");

    public async Task ExportPdfAsync(string path)
    {
        var settings = webView.CoreWebView2.Environment.CreatePrintSettings();
        settings.ShouldPrintBackgrounds = true;
        if (!await webView.CoreWebView2.PrintToPdfAsync(path, settings))
            throw new IOException(path);
    }

    public async Task ExportHtmlAsync(string path, string title)
    {
        var json = await webView.ExecuteScriptAsync($"window.Zhiyue.getStandaloneHTML({Json(title)})");
        var html = JsonSerializer.Deserialize(json, AppJson.Default.String) ?? throw new IOException(path);
        // The page's address for local images means nothing outside the app: embed them.
        html = LocalImage().Replace(html, match =>
        {
            var file = ResolveLocal(new Uri(match.Value));
            return file is null ? match.Value : $"data:{MimeType(file)};base64,{Convert.ToBase64String(File.ReadAllBytes(file))}";
        });
        await File.WriteAllTextAsync(path, html);
    }

    [GeneratedRegex("""https://local\.zhiyue\.example/file/[^"'\s<>]+""")]
    private static partial Regex LocalImage();

    private static string Json(string value) => JsonSerializer.Serialize(value, AppJson.Default.String);

    private void Call(string function, string argument = "")
    {
        if (_isReady) _ = webView.ExecuteScriptAsync($"window.Zhiyue.{function}({argument})");
    }

    /// Leaves copy, select-all and similar; removes browser commands such as Reload and Save As.
    private static void KeepReadingCommands(IList<CoreWebView2ContextMenuItem> items)
    {
        string[] keep = ["copy", "selectAll", "copyImage", "copyLinkLocation", "inspectElement"];
        for (var i = items.Count - 1; i >= 0; i--)
            if (!keep.Contains(items[i].Name)) items.RemoveAt(i);
    }

    

    private void HandleMessage(CoreWebView2WebMessageReceivedEventArgs e)
    {
        if (!e.Source.StartsWith(AppOrigin, StringComparison.Ordinal)) return;
        using var document = JsonDocument.Parse(e.WebMessageAsJson);
        var message = document.RootElement;
        switch (message.GetProperty("type").GetString())
        {
            case "ready":
                _isReady = true;
                Ready?.Invoke();
                break;
            case "toc":
                HeadingsChanged?.Invoke(message.GetProperty("items").Deserialize(AppJson.Default.HeadingArray) ?? []);
                break;
            case "activeHeading":
                ActiveHeadingChanged?.Invoke(message.GetProperty("id").GetString() ?? "");
                break;
            case "findResult":
                FindResult?.Invoke(message.GetProperty("current").GetInt32(), message.GetProperty("total").GetInt32());
                break;
            case "copyText":
                var package = new DataPackage();
                package.SetText(message.GetProperty("text").GetString() ?? "");
                Clipboard.SetContent(package);
                break;
            case "openExternal":
                LinkClicked?.Invoke(message.GetProperty("url").GetString() ?? "");
                break;
            case "openRelativeMarkdown":
                LinkClicked?.Invoke(message.GetProperty("path").GetString() ?? "");
                break;
            case "key":
                KeyPressed?.Invoke(message.GetProperty("key").GetInt32(),
                    message.GetProperty("ctrl").GetBoolean(), message.GetProperty("shift").GetBoolean());
                break;
            case "drag":
                DragOver?.Invoke(message.GetProperty("over").GetBoolean());
                break;
            case "drop":
                FilesDropped?.Invoke([.. e.AdditionalObjects.OfType<CoreWebView2File>().Select(f => f.Path)]);
                break;
        }
    }

    private void OnWebResourceRequested(CoreWebView2 sender, CoreWebView2WebResourceRequestedEventArgs e)
    {
        var uri = new Uri(e.Request.Uri);
        var isApp = e.Request.Uri.StartsWith(AppOrigin, StringComparison.Ordinal);
        var file = isApp ? ResolveAsset(uri) : ResolveLocal(uri);
        byte[]? bytes = null;
        try { if (file is not null) bytes = File.ReadAllBytes(file); }
        catch (Exception ex) when (ex is IOException or UnauthorizedAccessException) { }

        if (bytes is null)
        {
            e.Response = sender.Environment.CreateWebResourceResponse(null, 404, "Not Found", "");
            return;
        }
        // Different documents use the same relative image names, so nothing may be cached.
        var headers = $"Content-Type: {MimeType(file!)}\r\nCache-Control: no-store\r\nX-Content-Type-Options: nosniff";
        if (isApp) headers += $"\r\nContent-Security-Policy: {ContentPolicy}";
        e.Response = sender.Environment.CreateWebResourceResponse(new MemoryStream(bytes).AsRandomAccessStream(), 200, "OK", headers);
    }

    private static string? ResolveAsset(Uri uri)
    {
        var file = Path.GetFullPath(Path.Combine(WebRoot, uri.AbsolutePath.TrimStart('/')));
        return file.StartsWith(WebRoot + Path.DirectorySeparatorChar, StringComparison.OrdinalIgnoreCase) && File.Exists(file) ? file : null;
    }

    private string? ResolveLocal(Uri uri)
    {
        var path = uri.AbsolutePath["/file/".Length..];
        // markdown-it and the renderer both escape, so names such as 图片.png arrive escaped twice.
        for (var i = 0; i < 2; i++)
        {
            path = Uri.UnescapeDataString(path);
            if (ResolveRelative(path) is { } file) return file;
        }
        return null;
    }

    /// Full path of an existing file named by a link or image in the document. Leading slashes
    /// are dropped, so a document cannot make the app contact a network share.
    public string? ResolveRelative(string path)
    {
        path = path.TrimStart('/', '\\');
        if (path.Length == 0 || (BaseFolder is null && !Path.IsPathFullyQualified(path))) return null;
        try
        {
            var full = Path.GetFullPath(Path.Combine(BaseFolder ?? "", path));
            return File.Exists(full) ? full : null;
        }
        catch (Exception e) when (e is ArgumentException or IOException or NotSupportedException) { return null; }
    }

    private static string MimeType(string file) => Path.GetExtension(file).ToLowerInvariant() switch
    {
        ".html" => "text/html; charset=utf-8",
        ".css" => "text/css; charset=utf-8",
        ".js" => "text/javascript; charset=utf-8",
        ".svg" => "image/svg+xml",
        ".png" => "image/png",
        ".jpg" or ".jpeg" => "image/jpeg",
        ".gif" => "image/gif",
        ".webp" => "image/webp",
        ".avif" => "image/avif",
        ".bmp" => "image/bmp",
        ".ico" => "image/x-icon",
        ".mp4" => "video/mp4",
        ".webm" => "video/webm",
        ".mp3" => "audio/mpeg",
        _ => "application/octet-stream",
    };
}
