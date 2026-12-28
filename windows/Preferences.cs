using System.Text.Json;
using System.Text.Json.Serialization;
using Windows.UI;

namespace Zhiyue;

internal sealed class SettingsData
{
    public string Theme { get; set; } = "github-auto";
    public int FontSize { get; set; } = 16;
    public int PageWidth { get; set; } = 860;
    public bool ShowFrontMatter { get; set; }
    public string Language { get; set; } = "system";
}

/// Reading preferences shared by all windows, stored as JSON in the user's local app data.
internal static class Preferences
{
    public static readonly string DataFolder =
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Zhiyue");
    private static readonly string FilePath = Path.Combine(DataFolder, "settings.json");

    public static readonly string[] Themes = ["github-auto", "github-light", "night", "newsprint", "vue"];
    public static readonly int[] PageWidths = [720, 860, 1080, 0];
    public static readonly string[] Languages = ["system", "en", "zh-CN", "zh-TW", "ja", "ko"];

    public static SettingsData Current { get; } = Load();
    public static L10n L10n { get; private set; } = new(Current.Language);

    public static event Action? Changed;

    public static void Update(Action<SettingsData> change)
    {
        change(Current);
        Sanitize(Current);
        L10n = new L10n(Current.Language);
        try
        {
            Directory.CreateDirectory(DataFolder);
            File.WriteAllText(FilePath, JsonSerializer.Serialize(Current, AppJson.Default.SettingsData));
        }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException) { }
        Changed?.Invoke();
    }

    private static SettingsData Load()
    {
        SettingsData data;
        try { data = JsonSerializer.Deserialize(File.ReadAllText(FilePath), AppJson.Default.SettingsData) ?? new(); }
        catch (Exception e) when (e is IOException or UnauthorizedAccessException or JsonException) { data = new(); }
        Sanitize(data);
        return data;
    }

    private static void Sanitize(SettingsData data)
    {
        if (!Themes.Contains(data.Theme)) data.Theme = "github-auto";
        if (!PageWidths.Contains(data.PageWidth)) data.PageWidth = 860;
        if (!Languages.Contains(data.Language)) data.Language = "system";
        data.FontSize = Math.Clamp(data.FontSize, 12, 28);
    }
}

/// Window colours matching shared/web/themes.css, so the chrome and the page read as one.
internal sealed record Palette(Color Window, Color Sidebar, Color Editor, Color Border, Color Accent)
{
    private static readonly Palette Light = Create(0xffffff, 0xf6f8fa, 0xf1f2f4, 0xeaeef2, 0x0969da);
    private static readonly Palette Dark = Create(0x111419, 0x181c23, 0x0b0d11, 0x202630, 0x58a6ff);
    private static readonly Palette Night = Create(0x1b1e23, 0x22262d, 0x131519, 0x282d37, 0x6cb6ff);
    private static readonly Palette Newsprint = Create(0xf3f2ee, 0xeae7df, 0xe7e5de, 0xe2ddd2, 0x8b3a2b);
    private static readonly Palette Vue = Create(0xffffff, 0xf7faf9, 0xf1f2f4, 0xebf0f2, 0x3ea876);

    public static Palette For(string theme, bool isDark) => theme switch
    {
        "night" => Night,
        "newsprint" => Newsprint,
        "vue" => Vue,
        "github-light" => Light,
        _ => isDark ? Dark : Light,
    };

    private static Palette Create(int window, int sidebar, int editor, int border, int accent) =>
        new(Rgb(window), Rgb(sidebar), Rgb(editor), Rgb(border), Rgb(accent));

    private static Color Rgb(int v) => Color.FromArgb(255, (byte)(v >> 16), (byte)(v >> 8), (byte)v);
}

/// Argument of window.Zhiyue.render / updatePreferences in shared/web/renderer.js.
internal sealed record RenderPayload(
    string? Markdown, string Theme, int FontSize, int PageWidth, bool ShowFrontMatter, string Locale, bool PreserveScroll);

internal sealed record Heading(string Id, int Level, string Title);

[JsonSourceGenerationOptions(PropertyNamingPolicy = JsonKnownNamingPolicy.CamelCase)]
[JsonSerializable(typeof(SettingsData))]
[JsonSerializable(typeof(RenderPayload))]
[JsonSerializable(typeof(Heading[]))]
[JsonSerializable(typeof(string))]
internal sealed partial class AppJson : JsonSerializerContext;
