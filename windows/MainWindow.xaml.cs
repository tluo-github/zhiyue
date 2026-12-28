using System.Diagnostics;
using System.Reflection;
using System.Runtime.InteropServices;
using Microsoft.UI.Dispatching;
using Microsoft.UI.Input;
using Microsoft.UI.Text;
using Microsoft.UI.Windowing;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.Storage.Pickers;
using Windows.ApplicationModel.DataTransfer;
using Windows.Storage;
using Windows.System;
using Windows.UI.Core;
using DispatcherQueueTimer = Microsoft.UI.Dispatching.DispatcherQueueTimer;

namespace Zhiyue;

/// A reader window: one document, its preview, outline and optional editor.
public sealed partial class MainWindow : Window
{
    private static readonly string[] MarkdownExtensions = [".md", ".markdown", ".mdown", ".mkd", ".mkdn", ".mdtxt", ".mdtext", ".txt"];

    private enum DocumentKind { None, Sample, Untitled, File }

    private readonly MarkdownView _view;
    private readonly DispatcherQueueTimer _renderTimer;
    private readonly DispatcherQueueTimer _reloadTimer;

    private DocumentKind _kind;
    private TextFormat? _format = TextFormat.Default;
    private string _text = "";
    private string _savedText = "";
    private FileSystemWatcher? _watcher;
    private Heading[] _headings = [];
    private string? _activeHeading;
    private bool _isEditing;
    private bool _isDialogOpen;

    private L10n L => Preferences.L10n;
    public string? FilePath { get; private set; }
    public bool HasDocument => _kind != DocumentKind.None;
    internal bool IsDirty => _text != _savedText;
    /// The sample and files we could not decode exactly are read-only.
    private bool IsEditable => _kind is DocumentKind.File or DocumentKind.Untitled && _format is not null;
    private string DocumentName => _kind switch
    {
        DocumentKind.File => Path.GetFileName(FilePath!),
        DocumentKind.Sample => "Sample.md",
        DocumentKind.Untitled => L.Untitled,
        _ => L.AppName,
    };

    public MainWindow()
    {
        InitializeComponent();
        ExtendsContentIntoTitleBar = true;
        SetTitleBar(AppTitleBar);
        AppWindow.TitleBar.PreferredHeightOption = TitleBarHeightOption.Tall;
        AppWindow.SetIcon(Path.Combine(AppContext.BaseDirectory, "Assets", "icon.ico"));

        var scale = GetDpiForWindow(WinRT.Interop.WindowNative.GetWindowHandle(this)) / 96.0;
        AppWindow.Resize(new((int)(1020 * scale), (int)(740 * scale)));
        if (AppWindow.Presenter is OverlappedPresenter presenter)
        {
            presenter.PreferredMinimumWidth = (int)(640 * scale);
            presenter.PreferredMinimumHeight = (int)(420 * scale);
        }

        _renderTimer = CreateTimer(250, () => { UpdateStats(); Render(preserveScroll: true); });
        _reloadTimer = CreateTimer(140, ReloadAfterExternalChange);

        _view = new MarkdownView(Web);
        ConnectView();
        ConnectControls();

        Preferences.Changed += OnPreferencesChanged;
        AppUpdater.StateChanged += OnUpdaterStateChanged;
        Root.ActualThemeChanged += (_, _) => ApplyTheme();
        AppTitleBar.Loaded += (_, _) => UpdateChrome(); // Loading it resets the window title.
        Root.Loaded += (_, _) => FocusContent(); // Controls cannot take focus before this.
        AppWindow.Closing += OnClosing;
        Closed += (_, _) =>
        {
            Preferences.Changed -= OnPreferencesChanged;
            AppUpdater.StateChanged -= OnUpdaterStateChanged;
            _watcher?.Dispose();
            _renderTimer.Stop();
            _reloadTimer.Stop();
            Web.Close();
        };

        ApplyTheme();
        UpdateTexts();
        UpdateChrome();
        UpdateUpdateBanner();
        _ = StartViewAsync();
    }

    public void BringToFront()
    {
        if (AppWindow.Presenter is OverlappedPresenter { State: OverlappedPresenterState.Minimized } presenter)
            presenter.Restore();
        Activate();
        SetForegroundWindow(WinRT.Interop.WindowNative.GetWindowHandle(this));
    }

    // MARK: Document

    public void LoadFile(string path, bool preserveScroll = false)
    {
        TextFile file;
        try { file = TextFile.Read(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            _ = ShowErrorAsync(L.OpenError, e.Message);
            return;
        }
        if (_watcher is null || FilePath != path) Watch(path);
        SetDocument(DocumentKind.File, path, file.Text, file.Format, preserveScroll);
    }

    public void StartNewDocument()
    {
        SetDocument(DocumentKind.Untitled, null, "", TextFormat.Default, false);
        SetEditing(true);
    }

    private void LoadSample()
    {
        var file = TextFile.Read(Path.Combine(AppContext.BaseDirectory, "Sample.md"));
        SetDocument(DocumentKind.Sample, null, file.Text, null, false);
    }

    private void SetDocument(DocumentKind kind, string? path, string text, TextFormat? format, bool preserveScroll)
    {
        if (path is null)
        {
            _watcher?.Dispose();
            _watcher = null;
        }
        var isFirst = !HasDocument;
        _kind = kind;
        FilePath = path;
        _format = format;
        _text = _savedText = text;
        _view.BaseFolder = path is null ? null : Path.GetDirectoryName(path);
        if (!IsEditable) SetEditing(false);
        else if (_isEditing) ShowTextInEditor();
        UpdateStats();
        UpdateChrome();
        Render(preserveScroll);
        if (isFirst) FocusContent();
    }

    private void Render(bool preserveScroll)
    {
        _renderTimer.Stop();
        if (HasDocument) _view.Render(CreatePayload(_text, preserveScroll));
    }

    private static RenderPayload CreatePayload(string? markdown, bool preserveScroll)
    {
        var p = Preferences.Current;
        return new(markdown, p.Theme, p.FontSize, p.PageWidth, p.ShowFrontMatter, Preferences.L10n.Locale, preserveScroll);
    }

    private void Watch(string path)
    {
        _watcher?.Dispose();
        _watcher = null;
        try
        {
            var watcher = new FileSystemWatcher(Path.GetDirectoryName(path)!, Path.GetFileName(path));
            void Changed(object sender, FileSystemEventArgs e) => DispatcherQueue.TryEnqueue(() =>
            {
                if (_watcher != watcher) return;
                _reloadTimer.Stop();
                _reloadTimer.Start();
            });
            watcher.Changed += Changed;
            watcher.Created += Changed;
            watcher.Renamed += Changed; // Editors that save to a temporary file and rename it.
            watcher.EnableRaisingEvents = true;
            _watcher = watcher;
        }
        catch (Exception e) when (e is IOException or ArgumentException) { } // No live reload here.
    }

    /// Unsaved edits are never replaced by what is on disk, and our own saves change nothing.
    private void ReloadAfterExternalChange()
    {
        if (FilePath is null || IsDirty) return;
        try
        {
            if (TextFile.Read(FilePath).Text != _text) LoadFile(FilePath, preserveScroll: true);
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
    }

    private async Task ReloadAsync()
    {
        if (FilePath is { } path && await ConfirmDiscardAsync()) LoadFile(path, preserveScroll: true);
    }

    /// Opens here, unless this window has unsaved edits: then the file goes to another window.
    private void OpenHere(string path)
    {
        if (IsDirty) App.Current.OpenFile(path);
        else LoadFile(path);
    }

    private async Task OpenWithPickerAsync()
    {
        var picker = new FileOpenPicker(AppWindow.Id);
        foreach (var extension in MarkdownExtensions) picker.FileTypeFilter.Add(extension);
        if (await picker.PickSingleFileAsync() is { } file) OpenHere(file.Path);
    }

    private async Task OpenSampleAsync()
    {
        if (await ConfirmDiscardAsync()) LoadSample();
    }

    private async Task<bool> SaveAsync(bool chooseLocation = false)
    {
        if (!IsEditable) return false;
        var path = FilePath;
        if (path is null || chooseLocation)
        {
            path = await PickSavePathAsync(path is null ? L.Untitled : Path.GetFileNameWithoutExtension(path), "Markdown", ".md");
            if (path is null) return false;
        }
        else if (!IsDirty) return true;

        var text = _text;
        try { TextFile.Write(path, text, _format!); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException)
        {
            await ShowErrorAsync(L.SaveError, e.Message);
            return false;
        }

        var moved = FilePath != path;
        _kind = DocumentKind.File;
        FilePath = path;
        _savedText = text;
        if (moved)
        {
            Watch(path);
            _view.BaseFolder = Path.GetDirectoryName(path);
            Render(preserveScroll: true); // Relative images now resolve from the new folder.
        }
        UpdateChrome();
        return true;
    }

    private async Task<string?> PickSavePathAsync(string name, string typeName, string extension)
    {
        var picker = new FileSavePicker(AppWindow.Id) { SuggestedFileName = name, DefaultFileExtension = extension };
        picker.FileTypeChoices.Add(typeName, new List<string> { extension }); // A type WinRT can marshal under AOT.
        if (_view.BaseFolder is { } folder) picker.SuggestedFolder = folder;
        return (await picker.PickSaveFileAsync())?.Path;
    }

    private async Task ExportAsync(string typeName, string extension, Func<string, Task> export)
    {
        if (!HasDocument) return;
        if (await PickSavePathAsync(Path.GetFileNameWithoutExtension(DocumentName), typeName, extension) is not { } path) return;
        if (_renderTimer.IsRunning) Render(preserveScroll: true);
        try { await export(path); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or COMException)
        {
            await ShowErrorAsync(L.SaveError, e.Message);
        }
    }

    private Task ExportPdfAsync() => ExportAsync("PDF", ".pdf", _view.ExportPdfAsync);
    private Task ExportHtmlAsync() => ExportAsync("HTML", ".html", path => _view.ExportHtmlAsync(path, DocumentName));

    private void Reveal(string? path)
    {
        if (path is not null) Process.Start("explorer.exe", $"/select,\"{path}\"");
    }

    private void OpenLink(string link)
    {
        if (Uri.TryCreate(link, UriKind.Absolute, out var uri) && uri.Scheme is "http" or "https" or "mailto")
        {
            _ = Launcher.LaunchUriAsync(uri);
            return;
        }
        var path = link.Split('#')[0];
        var file = _view.ResolveRelative(path) ?? _view.ResolveRelative(Uri.UnescapeDataString(path));
        if (file is null) return;
        if (IsMarkdown(file)) OpenHere(file);
        else Reveal(file); // Show other files instead of running whatever a document points to.
    }

    private static bool IsMarkdown(string path) => MarkdownExtensions.Contains(Path.GetExtension(path).ToLowerInvariant());

    // MARK: Editing

    private void SetEditing(bool editing)
    {
        editing &= IsEditable;
        _isEditing = editing;
        if (editing) ShowTextInEditor();
        EditorColumn.Width = editing ? new GridLength(1, GridUnitType.Star) : new GridLength(0);
        EditorPane.Visibility = editing ? Visibility.Visible : Visibility.Collapsed;
        UpdateChrome();
        FocusContent();
    }

    /// Hiding the focused control leaves the window without focus, and so without shortcuts.
    private void FocusContent() => DispatcherQueue.TryEnqueue(() =>
    {
        if (_isEditing) Editor.Focus(FocusState.Programmatic);
        else if (HasDocument) Web.Focus(FocusState.Programmatic);
    });

    /// Only when the text changed elsewhere, so the cursor and undo history survive typing.
    private void ShowTextInEditor()
    {
        if (TextFile.Normalize(Editor.Text) == _text) return;
        var position = Editor.SelectionStart;
        Editor.Text = _text;
        Editor.SelectionStart = Math.Min(position, Editor.Text.Length);
    }

    private void OnEditorTextChanged(object sender, TextChangedEventArgs e)
    {
        if (!_isEditing) return;
        var text = TextFile.Normalize(Editor.Text);
        if (text == _text) return;
        _text = text;
        UpdateChrome();
        _renderTimer.Stop();
        _renderTimer.Start();
    }

    private void OnEditorKeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (e.Key != VirtualKey.Tab || IsDown(VirtualKey.Shift) || IsDown(VirtualKey.Control)) return;
        e.Handled = true;
        var end = Editor.SelectionStart + 1;
        Editor.SelectedText = "\t";
        Editor.Select(end, 0);
    }

    // MARK: Dialogs

    private async Task<ContentDialogResult> ShowDialogAsync(ContentDialog dialog)
    {
        // XAML allows one dialog per window; a second request counts as cancelled.
        if (_isDialogOpen) return ContentDialogResult.None;
        _isDialogOpen = true;
        try
        {
            if (Root.XamlRoot is null)
            {
                var loaded = new TaskCompletionSource();
                Root.Loaded += (_, _) => loaded.TrySetResult();
                await loaded.Task;
            }
            dialog.XamlRoot = Root.XamlRoot;
            dialog.RequestedTheme = Root.RequestedTheme;
            return await dialog.ShowAsync();
        }
        finally { _isDialogOpen = false; }
    }

    /// Runs a command to its end and reports anything unexpected instead of failing silently.
    private async void Run(Task command)
    {
        try { await command; }
        catch (Exception e) { await ShowErrorAsync(L.AppName, e.Message); }
    }

    private Task ShowErrorAsync(string title, string message) =>
        ShowDialogAsync(new ContentDialog { Title = title, Content = message, CloseButtonText = L.Ok });

    private async Task<bool> ConfirmDiscardAsync() => !IsDirty || await ShowDialogAsync(new ContentDialog
    {
        Title = L.DiscardPrompt(DocumentName),
        Content = L.UnsavedDetail,
        PrimaryButtonText = L.Discard,
        CloseButtonText = L.Cancel,
        DefaultButton = ContentDialogButton.Close,
    }) == ContentDialogResult.Primary;

    private void OnClosing(AppWindow sender, AppWindowClosingEventArgs args)
    {
        if (!IsDirty) return;
        args.Cancel = true;
        Run(CloseAsync());
    }

    private async Task CloseAsync()
    {
        if (IsDirty)
        {
            var result = await ShowDialogAsync(new ContentDialog
            {
                Title = L.SavePrompt(DocumentName),
                Content = L.UnsavedDetail,
                PrimaryButtonText = L.Save,
                SecondaryButtonText = L.DontSave,
                CloseButtonText = L.Cancel,
                DefaultButton = ContentDialogButton.Primary,
            });
            if (result == ContentDialogResult.None) return;
            if (result == ContentDialogResult.Primary && !await SaveAsync()) return;
        }
        Close();
    }

    private Task ShowAboutAsync()
    {
        var kai = new FontFamily("KaiTi, STKaiti, Microsoft YaHei UI");
        var panel = new StackPanel { Width = 380, Spacing = 6 };
        void Add(string? text, double size, double opacity, double top, FontFamily? font = null)
        {
            if (text is null) return;
            var block = new TextBlock
            {
                Text = text, FontSize = size, Opacity = opacity, Margin = new Thickness(0, top, 0, 0),
                TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, LineHeight = size * 1.6,
            };
            if (font is not null) block.FontFamily = font;
            panel.Children.Add(block);
        }

        panel.Children.Add(new Image
        {
            Source = new BitmapImage(new Uri(Path.Combine(AppContext.BaseDirectory, "Assets", "icon.png"))),
            Width = 64, Height = 64,
        });
        Add(L.AppName, 26, 1, 0, L.IsChinese ? kai : null);
        Add(L.Version(Assembly.GetExecutingAssembly().GetName().Version!.ToString(3)), 11.5, 0.6, 0);
        Add(L.Scripture, 20, 1, 12, kai);
        Add(L.Meaning, 12.5, 0.9, 12);
        Add(L.Tagline, 11, 0.7, 12);
        Add(L.Family, 11, 0.5, 0);
        return ShowDialogAsync(new ContentDialog { Content = panel, CloseButtonText = L.Ok });
    }

    // MARK: Online Update

    private void OnUpdaterStateChanged() => DispatcherQueue.TryEnqueue(() =>
    {
        UpdateUpdateBanner();
        BuildMenus();
    });

    private void UpdateUpdateBanner()
    {
        if (AppUpdater.ActiveStage is { } stage)
        {
            UpdateBanner.Visibility = Visibility.Visible;
            UpdateBannerActions.Visibility = Visibility.Collapsed;
            UpdateProgressBar.Visibility = Visibility.Visible;
            if (stage == UpdateProgressStage.Downloading)
            {
                if (AppUpdater.DownloadPercent is int pct)
                {
                    UpdateProgressBar.IsIndeterminate = false;
                    UpdateProgressBar.Value = pct;
                }
                else
                {
                    UpdateProgressBar.IsIndeterminate = true;
                }
                UpdateBannerText.Text = L.UpdateDownloading(AppUpdater.DownloadPercent);
            }
            else if (stage == UpdateProgressStage.Verifying)
            {
                UpdateProgressBar.IsIndeterminate = true;
                UpdateBannerText.Text = L.UpdateVerifying;
            }
            else
            {
                UpdateProgressBar.IsIndeterminate = true;
                UpdateBannerText.Text = L.UpdateLaunching;
            }
            return;
        }

        if (AppUpdater.AvailableUpdate is { } manifest)
        {
            UpdateBanner.Visibility = Visibility.Visible;
            UpdateProgressBar.Visibility = Visibility.Collapsed;
            UpdateBannerActions.Visibility = Visibility.Visible;
            UpdateBannerText.Text = L.UpdateBanner(AppUpdater.NormalizedVersion(manifest.Version));
            UpdateNowButton.Content = L.UpdateNow;
            UpdateLaterButton.Content = L.UpdateLater;
            return;
        }

        UpdateBanner.Visibility = Visibility.Collapsed;
    }

    private async Task CheckForUpdatesAsync()
    {
        if (AppUpdater.IsBusy) return;
        try
        {
            var (hasUpdate, manifest) = await AppUpdater.CheckManuallyAsync();
            if (hasUpdate)
            {
                await PromptUpdateAsync(manifest);
            }
            else
            {
                var current = AppUpdater.CurrentVersion;
                await ShowDialogAsync(new ContentDialog
                {
                    Title = L.UpdateUpToDateTitle(current),
                    Content = L.UpdateUpToDateMessage(AppUpdater.NormalizedVersion(manifest.Version)),
                    CloseButtonText = L.Ok,
                });
            }
        }
        catch (UpdateException e)
        {
            await ShowUpdateErrorAsync(L.UpdateCheckFailedTitle, L.UpdateErrorMessage(e.Kind, e.Detail), null);
        }
        catch (Exception e)
        {
            await ShowUpdateErrorAsync(L.UpdateCheckFailedTitle, e.Message, null);
        }
    }

    private async Task PromptUpdateAsync(UpdateManifest manifest)
    {
        var current = AppUpdater.CurrentVersion;
        var latest = AppUpdater.NormalizedVersion(manifest.Version);
        var notes = AppUpdater.TruncatedReleaseNotes(manifest.Notes, L.UpdateNoNotes);
        var result = await ShowDialogAsync(new ContentDialog
        {
            Title = L.UpdateAvailableTitle(latest),
            Content = new ScrollViewer
            {
                MaxHeight = 260,
                Content = new TextBlock
                {
                    Text = L.UpdateAvailableMessage(current, latest, notes),
                    TextWrapping = TextWrapping.Wrap,
                },
            },
            PrimaryButtonText = L.UpdateDownloadInstall,
            CloseButtonText = L.UpdateLater,
            DefaultButton = ContentDialogButton.Primary,
        });
        if (result == ContentDialogResult.Primary)
            await DownloadAndInstallAsync(manifest);
    }

    private async Task DownloadAndInstallAsync(UpdateManifest manifest)
    {
        if (App.Current.HasUnsavedDocuments)
        {
            await ShowErrorAsync(L.UpdateFailedTitle, L.UpdateUnsavedError);
            return;
        }
        try
        {
            await AppUpdater.DownloadAndLaunchInstallerAsync(manifest);
            App.Current.Exit();
        }
        catch (UpdateException e)
        {
            await ShowUpdateErrorAsync(L.UpdateFailedTitle, L.UpdateErrorMessage(e.Kind, e.Detail), manifest);
        }
        catch (Exception e)
        {
            await ShowUpdateErrorAsync(L.UpdateFailedTitle, e.Message, manifest);
        }
    }

    private async Task ShowUpdateErrorAsync(string title, string message, UpdateManifest? manifest)
    {
        var dialog = new ContentDialog
        {
            Title = title,
            Content = message,
            CloseButtonText = L.Ok,
        };
        if (manifest is not null)
        {
            dialog.SecondaryButtonText = L.OpenDownloadPage;
        }
        var result = await ShowDialogAsync(dialog);
        if (result == ContentDialogResult.Secondary)
        {
            _ = Launcher.LaunchUriAsync(AppUpdater.SafeDownloadPageUri(manifest));
        }
    }

    // MARK: Find and outline

    private void OpenFind()
    {
        if (!HasDocument) return;
        FindBar.Visibility = Visibility.Visible;
        FindBox.Focus(FocusState.Programmatic);
        FindBox.SelectAll();
    }

    private void CloseFind()
    {
        if (FindBar.Visibility == Visibility.Collapsed) return;
        FindBar.Visibility = Visibility.Collapsed;
        FindBox.Text = "";
        _view.ClearFind();
        FocusContent();
    }

    private void ToggleOutline()
    {
        if (HasDocument)
            Sidebar.Visibility = Sidebar.Visibility == Visibility.Visible ? Visibility.Collapsed : Visibility.Visible;
        UpdateChrome();
    }

    private void ShowHeadings(Heading[] headings)
    {
        if (_headings.SequenceEqual(headings) && OutlineList.Items.Count == headings.Length) return;
        _headings = headings;
        OutlineList.Items.Clear();
        NoHeadingsText.Visibility = headings.Length == 0 ? Visibility.Visible : Visibility.Collapsed;
        var top = headings.Length == 0 ? 1 : headings.Min(h => h.Level);
        foreach (var heading in headings)
        {
            var text = new TextBlock { Text = heading.Title, FontSize = 12.5, TextTrimming = TextTrimming.CharacterEllipsis, Tag = heading.Id };
            ToolTipService.SetToolTip(text, heading.Title);
            OutlineList.Items.Add(new ListViewItem
            {
                Content = text, MinHeight = 30, Padding = new Thickness(12 + (heading.Level - top) * 12, 0, 8, 0),
            });
        }
        MarkActiveHeading();
    }

    private void MarkActiveHeading()
    {
        var accent = new SolidColorBrush(CurrentPalette.Accent);
        foreach (var item in OutlineList.Items.Cast<ListViewItem>())
        {
            var text = (TextBlock)item.Content;
            var isActive = (string)text.Tag == _activeHeading;
            text.FontWeight = isActive ? FontWeights.SemiBold : FontWeights.Normal;
            if (isActive) text.Foreground = accent;
            else text.ClearValue(TextBlock.ForegroundProperty);
        }
    }

    // MARK: Wiring

    private async Task StartViewAsync()
    {
        try { await _view.InitializeAsync(); }
        catch (Exception e) { await ShowErrorAsync(L.WebViewError, e.Message); }
    }

    private void ConnectView()
    {
        _view.Ready += () => Render(preserveScroll: false);
        _view.HeadingsChanged += ShowHeadings;
        _view.ActiveHeadingChanged += id => { _activeHeading = id; MarkActiveHeading(); };
        _view.FindResult += (current, total) =>
        {
            FindCount.Text = FindBox.Text.Length > 0 ? $"{current} / {total}" : "";
            FindNextButton.IsEnabled = FindPreviousButton.IsEnabled = total > 0;
        };
        _view.LinkClicked += OpenLink;
        _view.KeyPressed += (key, ctrl, shift) => HandleKey((VirtualKey)key, ctrl, shift);
        _view.DragOver += over => DropOverlay.Visibility = over ? Visibility.Visible : Visibility.Collapsed;
        _view.FilesDropped += OpenDropped;
    }

    private void ConnectControls()
    {
        WelcomeOpen.Click += (_, _) => Run(OpenWithPickerAsync());
        WelcomeNew.Click += (_, _) => StartNewDocument();
        WelcomeSample.Click += (_, _) => LoadSample();
        OutlineButton.Click += (_, _) => ToggleOutline();
        EditButton.Click += (_, _) => SetEditing(!_isEditing);
        FindButton.Click += (_, _) => OpenFind();
        UpdateNowButton.Click += (_, _) =>
        {
            if (AppUpdater.AvailableUpdate is { } m && !AppUpdater.IsBusy) Run(PromptUpdateAsync(m));
        };
        UpdateLaterButton.Click += (_, _) => AppUpdater.DismissAvailableBanner();
        OutlineList.ItemClick += (_, e) => _view.ScrollToHeading((string)((FrameworkElement)e.ClickedItem).Tag);

        FindBox.TextChanged += (_, _) => _view.Find(FindBox.Text);
        FindBox.KeyDown += (_, e) =>
        {
            if (e.Key != VirtualKey.Enter) return;
            e.Handled = true;
            if (IsDown(VirtualKey.Shift)) _view.FindPrevious();
            else _view.FindNext();
        };
        FindNextButton.Click += (_, _) => _view.FindNext();
        FindPreviousButton.Click += (_, _) => _view.FindPrevious();
        FindCloseButton.Click += (_, _) => CloseFind();

        Editor.TextChanged += OnEditorTextChanged;
        Editor.PreviewKeyDown += OnEditorKeyDown;

        // One place handles shortcuts, whether a control or the page has focus.
        Root.PreviewKeyDown += (_, e) =>
        {
            if (!_isDialogOpen && !IsDown(VirtualKey.Menu))
                e.Handled = HandleKey(e.Key, IsDown(VirtualKey.Control), IsDown(VirtualKey.Shift));
        };

        Root.DragOver += (_, e) =>
        {
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            e.AcceptedOperation = DataPackageOperation.Copy;
            DropOverlay.Visibility = Visibility.Visible;
        };
        Root.DragLeave += (_, _) => DropOverlay.Visibility = Visibility.Collapsed;
        Root.Drop += async (_, e) =>
        {
            DropOverlay.Visibility = Visibility.Collapsed;
            if (!e.DataView.Contains(StandardDataFormats.StorageItems)) return;
            var items = await e.DataView.GetStorageItemsAsync();
            OpenDropped([.. items.OfType<StorageFile>().Select(f => f.Path)]);
        };
    }

    private void OpenDropped(IReadOnlyList<string> paths)
    {
        var files = paths.Where(IsMarkdown).ToList();
        if (files.Count == 0) return;
        OpenHere(files[0]);
        foreach (var other in files.Skip(1)) App.Current.OpenFile(other);
    }

    private static bool IsDown(VirtualKey key) =>
        InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(CoreVirtualKeyStates.Down);

    private bool HandleKey(VirtualKey key, bool ctrl, bool shift)
    {
        const VirtualKey plus = (VirtualKey)187, minus = (VirtualKey)189;
        Action? action = (key, ctrl, shift) switch
        {
            (VirtualKey.N, true, false) => NewDocument,
            (VirtualKey.O, true, false) => () => Run(OpenWithPickerAsync()),
            (VirtualKey.S, true, false) => () => Run(SaveAsync()),
            (VirtualKey.S, true, true) => () => Run(SaveAsync(chooseLocation: true)),
            (VirtualKey.R, true, false) or (VirtualKey.F5, false, false) => () => Run(ReloadAsync()),
            (VirtualKey.R, true, true) => () => Reveal(FilePath),
            (VirtualKey.P, true, _) => () => Run(ExportPdfAsync()),
            (VirtualKey.E, true, true) => () => Run(ExportHtmlAsync()),
            (VirtualKey.W, true, false) => () => Run(CloseAsync()),
            (VirtualKey.E, true, false) => () => SetEditing(!_isEditing),
            (VirtualKey.F, true, false) => OpenFind,
            (VirtualKey.F3, false, false) => _view.FindNext,
            (VirtualKey.F3, false, true) => _view.FindPrevious,
            (VirtualKey.O, true, true) => ToggleOutline,
            (VirtualKey.M, true, true) => ToggleFrontMatter,
            (plus or VirtualKey.Add, true, _) => () => Zoom(1),
            (minus or VirtualKey.Subtract, true, _) => () => Zoom(-1),
            (VirtualKey.Number0 or VirtualKey.NumberPad0, true, false) => () => Zoom(0),
            (VirtualKey.Escape, false, false) when FindBar.Visibility == Visibility.Visible => CloseFind,
            _ => null,
        };
        action?.Invoke();
        return action is not null;
    }

    private void NewDocument()
    {
        if (HasDocument) App.Current.NewDocument();
        else StartNewDocument();
    }

    private static void ToggleFrontMatter() => Preferences.Update(p => p.ShowFrontMatter = !p.ShowFrontMatter);
    private static void Zoom(int step) => Preferences.Update(p => p.FontSize = step == 0 ? 16 : p.FontSize + step);

    // MARK: Appearance

    private Palette CurrentPalette => Palette.For(Preferences.Current.Theme, Root.ActualTheme == ElementTheme.Dark);

    private void OnPreferencesChanged()
    {
        ApplyTheme();
        UpdateTexts();
        UpdateChrome();
        _view.UpdatePreferences(CreatePayload(null, true));
    }

    private void ApplyTheme()
    {
        var theme = Preferences.Current.Theme;
        Root.RequestedTheme = theme switch
        {
            "github-auto" => ElementTheme.Default,
            "night" => ElementTheme.Dark,
            _ => ElementTheme.Light,
        };
        AppWindow.TitleBar.PreferredTheme = Root.ActualTheme == ElementTheme.Dark ? TitleBarTheme.Dark : TitleBarTheme.Light;

        var palette = CurrentPalette;
        var border = new SolidColorBrush(palette.Border);
        Root.Background = Welcome.Background = new SolidColorBrush(palette.Window);
        Web.DefaultBackgroundColor = palette.Window;
        Sidebar.Background = new SolidColorBrush(palette.Sidebar);
        EditorPane.Background = new SolidColorBrush(palette.Editor);
        DropOverlay.Background = new SolidColorBrush(palette.Window) { Opacity = 0.92 };
        Sidebar.BorderBrush = EditorPane.BorderBrush = border;
        Editor.FontSize = Math.Max(Preferences.Current.FontSize - 2, 11);
        MarkActiveHeading();
    }

    private void UpdateTexts()
    {
        OutlineTitle.Text = L.Outline;
        NoHeadingsText.Text = L.NoHeadings;
        WelcomeName.Text = L.AppName;
        WelcomeSubtitle.Text = L.WelcomeSubtitle;
        WelcomeOpen.Content = L.WelcomeOpen;
        WelcomeNew.Content = L.WelcomeNew;
        WelcomeSample.Content = L.WelcomeSample;
        WelcomeHint.Text = L.WelcomeHint;
        DropText.Text = L.DropPrompt;
        FindBox.PlaceholderText = L.FindPlaceholder;
        Label(OutlineButton, $"{L.ToggleOutline} (Ctrl+Shift+O)");
        Label(EditButton, $"{L.EditMode} (Ctrl+E)");
        Label(FindButton, $"{L.Find} (Ctrl+F)");
        Label(AppearanceButton, L.Appearance);
        Label(FindPreviousButton, $"{L.FindPrevious} (Shift+F3)");
        Label(FindNextButton, $"{L.FindNext} (F3)");
        Label(FindCloseButton, $"{L.CloseFind} (Esc)");
        UpdateStats();
        UpdateUpdateBanner();
    }

    private static void Label(FrameworkElement control, string text)
    {
        ToolTipService.SetToolTip(control, text);
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(control, text);
    }

    private void UpdateStats()
    {
        var (words, minutes) = TextFile.Stats(_text);
        WordsText.Text = L.Words(words);
        MinutesText.Text = L.Minutes(minutes);
    }

    private void UpdateChrome()
    {
        var name = (IsDirty ? "● " : "") + DocumentName;
        AppTitleBar.Title = HasDocument ? name : "";
        Title = HasDocument ? $"{name} — {L.AppName}" : L.AppName;
        Welcome.Visibility = HasDocument ? Visibility.Collapsed : Visibility.Visible;
        OutlineButton.IsEnabled = FindButton.IsEnabled = HasDocument;
        OutlineButton.IsChecked = Sidebar.Visibility == Visibility.Visible;
        EditButton.IsEnabled = IsEditable;
        EditButton.IsChecked = _isEditing;
        BuildMenus();
    }

    // MARK: Menus

    private (DocumentKind, bool, bool, bool, string)? _menuState;

    private void BuildMenus()
    {
        var p = Preferences.Current;
        var state = (_kind, IsEditable, _isEditing, AppUpdater.IsBusy, $"{L.Locale}|{p.Language}|{p.Theme}|{p.PageWidth}|{p.ShowFrontMatter}");
        if (_menuState == state) return; // Typing changes the title only.
        _menuState = state;

        var hasFile = _kind == DocumentKind.File;
        Menu.Items.Clear();
        AddMenu(L.FileMenu,
            Item(L.New, "Ctrl+N", NewDocument),
            Item(L.Open, "Ctrl+O", () => Run(OpenWithPickerAsync())),
            Item(L.OpenSample, null, () => Run(OpenSampleAsync())),
            new MenuFlyoutSeparator(),
            Item(L.Save, "Ctrl+S", () => Run(SaveAsync()), IsEditable),
            Item(L.SaveAs, "Ctrl+Shift+S", () => Run(SaveAsync(chooseLocation: true)), IsEditable),
            new MenuFlyoutSeparator(),
            Item(L.Reload, "Ctrl+R", () => Run(ReloadAsync()), hasFile),
            Item(L.Reveal, "Ctrl+Shift+R", () => Reveal(FilePath), hasFile),
            new MenuFlyoutSeparator(),
            Item(L.ExportPdf, "Ctrl+P", () => Run(ExportPdfAsync()), HasDocument),
            Item(L.ExportHtml, "Ctrl+Shift+E", () => Run(ExportHtmlAsync()), HasDocument),
            new MenuFlyoutSeparator(),
            Item(L.CloseWindow, "Ctrl+W", () => Run(CloseAsync())));
        AddMenu(L.EditMenu,
            Toggle(L.EditMode, "Ctrl+E", () => SetEditing(!_isEditing), _isEditing, IsEditable),
            new MenuFlyoutSeparator(),
            Item(L.Find, "Ctrl+F", OpenFind, HasDocument),
            Item(L.FindNext, "F3", _view.FindNext, HasDocument),
            Item(L.FindPrevious, "Shift+F3", _view.FindPrevious, HasDocument));
        AddMenu(L.ViewMenu,
            [Item(L.ToggleOutline, "Ctrl+Shift+O", ToggleOutline, HasDocument), new MenuFlyoutSeparator(), .. AppearanceItems()]);
        AddMenu(L.HelpMenu,
            Item(L.About, null, () => Run(ShowAboutAsync())),
            Item(AppUpdater.IsBusy ? L.CheckingOrUpdating : L.CheckForUpdates, null, () => Run(CheckForUpdatesAsync()), !AppUpdater.IsBusy));

        AppearanceFlyout.Items.Clear();
        foreach (var item in AppearanceItems()) AppearanceFlyout.Items.Add(item);
        AppearanceFlyout.Items.Add(new MenuFlyoutSeparator());
        AppearanceFlyout.Items.Add(Item(AppUpdater.IsBusy ? L.CheckingOrUpdating : L.CheckForUpdates, null, () => Run(CheckForUpdatesAsync()), !AppUpdater.IsBusy));
    }

    private IEnumerable<MenuFlyoutItemBase> AppearanceItems()
    {
        var p = Preferences.Current;
        yield return Choices(L.Theme, Preferences.Themes, p.Theme, L.ThemeName, (s, v) => s.Theme = v);
        yield return Choices(L.PageWidth, Preferences.PageWidths, p.PageWidth, L.PageWidthName, (s, v) => s.PageWidth = v);
        yield return Choices(L.Language, Preferences.Languages, p.Language, L.LanguageName, (s, v) => s.Language = v);
        yield return new MenuFlyoutSeparator();
        yield return Toggle(L.ShowFrontMatter, "Ctrl+Shift+M", ToggleFrontMatter, p.ShowFrontMatter);
        yield return new MenuFlyoutSeparator();
        yield return Item(L.ZoomIn, "Ctrl++", () => Zoom(1));
        yield return Item(L.ZoomOut, "Ctrl+-", () => Zoom(-1));
        yield return Item(L.ActualSize, "Ctrl+0", () => Zoom(0));
    }

    private void AddMenu(string title, params IEnumerable<MenuFlyoutItemBase> items)
    {
        var menu = new MenuBarItem { Title = title };
        foreach (var item in items) menu.Items.Add(item);
        Menu.Items.Add(menu);
    }

    /// The menu closes before the action runs, because the action may rebuild the menu.
    private void OnClick(MenuFlyoutItem item, Action action) =>
        item.Click += (_, _) => DispatcherQueue.TryEnqueue(() => action());

    private MenuFlyoutItem Item(string text, string? shortcut, Action action, bool enabled = true)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = enabled };
        if (shortcut is not null) item.KeyboardAcceleratorTextOverride = shortcut;
        OnClick(item, action);
        return item;
    }

    private ToggleMenuFlyoutItem Toggle(string text, string shortcut, Action action, bool isChecked, bool enabled = true)
    {
        var item = new ToggleMenuFlyoutItem { Text = text, IsChecked = isChecked, IsEnabled = enabled, KeyboardAcceleratorTextOverride = shortcut };
        OnClick(item, action);
        return item;
    }

    private MenuFlyoutSubItem Choices<TValue>(
        string title, TValue[] values, TValue current, Func<TValue, string> name, Action<SettingsData, TValue> set)
    {
        var menu = new MenuFlyoutSubItem { Text = title };
        foreach (var value in values)
        {
            var item = new RadioMenuFlyoutItem
            {
                Text = name(value), GroupName = title, IsChecked = EqualityComparer<TValue>.Default.Equals(value, current),
            };
            OnClick(item, () => Preferences.Update(p => set(p, value)));
            menu.Items.Add(item);
        }
        return menu;
    }

    private DispatcherQueueTimer CreateTimer(int milliseconds, Action action)
    {
        var timer = DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(milliseconds);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => action();
        return timer;
    }

    [LibraryImport("user32.dll")]
    private static partial uint GetDpiForWindow(nint window);

    [LibraryImport("user32.dll")]
    [return: MarshalAs(UnmanagedType.Bool)]
    private static partial bool SetForegroundWindow(nint window);
}
