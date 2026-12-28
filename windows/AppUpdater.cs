using System.Diagnostics;
using System.Net;
using System.Net.Http.Headers;
using System.Reflection;
using System.Security.Cryptography;
using System.Text.Json;

namespace Zhiyue;

internal enum UpdateErrorKind
{
    DisallowedHost,
    TimedOut,
    NetworkUnavailable,
    ManifestNotFound,
    AssetNotFound,
    HttpStatus,
    InvalidManifest,
    Sha256Mismatch,
}

internal sealed class UpdateException(UpdateErrorKind kind, string detail = "") : Exception(detail)
{
    public UpdateErrorKind Kind { get; } = kind;
    public string Detail { get; } = detail;
}

internal sealed record UpdateManifest(
    string Version,
    long? Build,
    string? Notes,
    string? PubDate,
    string Url,
    string Sha256,
    long? Size,
    string? DownloadPage);

internal enum UpdateProgressStage
{
    Downloading,
    Verifying,
    Launching,
}

/// 指月（Zhiyue）Windows 原生 WinUI 3 在线更新器（100% Native AOT 安全，零反射）：
/// - 清单仅允许 HTTPS 直连 zaiyinwen.com，更新包仅允许 OSS 的 /software/zhiyue/；明确禁用系统代理，重定向守卫逐跳照此检查；
/// - 启动 3 秒后静默检查一次（仅发现新版时通知窗口温和提示）+ 菜单栏/外观菜单手动检查；
/// - 流式下载 Inno Setup 安装包并实时上报进度，强校验 64 位小写 SHA-256 后释放运行互斥锁、拉起安装程序并退出旧进程。
internal static class AppUpdater
{
    public const string AllowedHost = "zaiyinwen.com";
    public const string UpdateBaseUrl = "https://zaiyinwen.com/updates/zhiyue/";
    /// <summary>更新包所在的 OSS 域名和目录（下载流量不走网站）</summary>
    public const string PackageHost = "zaiyinwen.oss-cn-shanghai.aliyuncs.com";
    public const string PackagePathPrefix = "/software/zhiyue/";
    public const string DownloadPageUrl = "https://zaiyinwen.com/apps/zhiyue/";
    public const string WindowsManifestUrl = UpdateBaseUrl + "windows-x86_64.json";

    private static readonly TimeSpan CheckTimeout = TimeSpan.FromSeconds(20);
    private static readonly TimeSpan DownloadTimeout = TimeSpan.FromMinutes(10);
    private static readonly HttpClient DirectClient = CreateDirectClient();

    private static int _launchCheckScheduled;
    private static volatile bool _isBusy;

    public static bool IsBusy => _isBusy;
    public static UpdateManifest? AvailableUpdate { get; private set; }
    public static UpdateProgressStage? ActiveStage { get; private set; }
    public static int? DownloadPercent { get; private set; }

    public static event Action? StateChanged;

    public static string CurrentVersion
    {
        get
        {
            var v = Assembly.GetExecutingAssembly().GetName().Version;
            return v is null ? "0.0.0" : v.ToString(3);
        }
    }

    public static void ScheduleLaunchCheck()
    {
        if (Interlocked.Exchange(ref _launchCheckScheduled, 1) != 0) return;
        _ = Task.Run(async () =>
        {
            try
            {
                await Task.Delay(TimeSpan.FromSeconds(3));
                if (_isBusy) return;
                var manifest = await FetchLatestManifestAsync(CancellationToken.None);
                if (IsUpdateAvailable(CurrentVersion, manifest.Version))
                {
                    AvailableUpdate = manifest;
                    NotifyStateChanged();
                }
            }
            catch
            {
                // 启动静默检查失败完全不打扰
            }
        });
    }

    public static void DismissAvailableBanner()
    {
        AvailableUpdate = null;
        NotifyStateChanged();
    }

    public static async Task<(bool HasUpdate, UpdateManifest Manifest)> CheckManuallyAsync(CancellationToken ct = default)
    {
        if (_isBusy) throw new InvalidOperationException("Update already in progress.");
        _isBusy = true;
        ActiveStage = null;
        DownloadPercent = null;
        NotifyStateChanged();
        try
        {
            var manifest = await FetchLatestManifestAsync(ct);
            var hasUpdate = IsUpdateAvailable(CurrentVersion, manifest.Version);
            AvailableUpdate = hasUpdate ? manifest : null;
            return (hasUpdate, manifest);
        }
        finally
        {
            _isBusy = false;
            NotifyStateChanged();
        }
    }

    public static async Task DownloadAndLaunchInstallerAsync(UpdateManifest manifest, CancellationToken ct = default)
    {
        if (_isBusy) throw new InvalidOperationException("Update already in progress.");
        ValidateManifest(manifest);

        _isBusy = true;
        ActiveStage = UpdateProgressStage.Downloading;
        DownloadPercent = 0;
        NotifyStateChanged();

        var workDir = Path.Combine(Path.GetTempPath(), $"zhiyue-update-{DateTimeOffset.UtcNow.ToUnixTimeMilliseconds()}");
        var keepWorkDir = false;
        try
        {
            Directory.CreateDirectory(workDir);
            var assetUri = new Uri(manifest.Url, UriKind.Absolute);
            var fileName = Path.GetFileName(assetUri.AbsolutePath);
            if (string.IsNullOrWhiteSpace(fileName)) fileName = "zhiyue-windows-x64-setup.exe";
            var installerPath = Path.Combine(workDir, fileName);

            using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
            cts.CancelAfter(DownloadTimeout);

            using var response = await SendWithWhitelistRedirectsAsync(assetUri, isAsset: true, cts.Token);
            if (response.StatusCode == HttpStatusCode.NotFound)
                throw new UpdateException(UpdateErrorKind.AssetNotFound, fileName);
            if (!response.IsSuccessStatusCode)
                throw new UpdateException(UpdateErrorKind.HttpStatus, ((int)response.StatusCode).ToString());

            var totalBytes = response.Content.Headers.ContentLength ?? manifest.Size;
            using var hasher = IncrementalHash.CreateHash(HashAlgorithmName.SHA256);
            await using (var remoteStream = await response.Content.ReadAsStreamAsync(cts.Token))
            await using (var localStream = new FileStream(installerPath, FileMode.Create, FileAccess.Write, FileShare.None, 81920, useAsync: true))
            {
                var buffer = new byte[81920];
                long downloaded = 0;
                int lastPercent = 0;
                while (true)
                {
                    var read = await remoteStream.ReadAsync(buffer, cts.Token);
                    if (read <= 0) break;
                    await localStream.WriteAsync(buffer.AsMemory(0, read), cts.Token);
                    hasher.AppendData(buffer, 0, read);
                    downloaded += read;

                    int? pct = totalBytes is > 0
                        ? (int)Math.Clamp(Math.Round((double)downloaded * 100.0 / totalBytes.Value), 0, 100)
                        : null;
                    if (pct is null || pct != lastPercent)
                    {
                        if (pct is int p) lastPercent = p;
                        DownloadPercent = pct;
                        NotifyStateChanged();
                    }
                }
                await localStream.FlushAsync(cts.Token);
            }

            ActiveStage = UpdateProgressStage.Verifying;
            DownloadPercent = 100;
            NotifyStateChanged();

            var actualSha = Convert.ToHexString(hasher.GetHashAndReset()).ToLowerInvariant();
            if (!string.Equals(actualSha, manifest.Sha256, StringComparison.Ordinal))
                throw new UpdateException(UpdateErrorKind.Sha256Mismatch);

            ActiveStage = UpdateProgressStage.Launching;
            AvailableUpdate = null;
            NotifyStateChanged();

            // 先释放 Local\Zhiyue.Running 互斥锁，避免 Inno Setup 提示旧进程未关闭
            SingleInstance.ReleaseForUpdate();
            Process.Start(new ProcessStartInfo(installerPath) { UseShellExecute = true });
            keepWorkDir = true;
        }
        finally
        {
            if (!keepWorkDir)
            {
                try { if (Directory.Exists(workDir)) Directory.Delete(workDir, recursive: true); } catch { }
            }
            _isBusy = false;
            ActiveStage = null;
            DownloadPercent = null;
            NotifyStateChanged();
        }
    }

    public static Uri SafeDownloadPageUri(UpdateManifest? manifest)
    {
        if (manifest?.DownloadPage is { } raw
            && Uri.TryCreate(raw.Trim(), UriKind.Absolute, out var uri)
            && IsAllowedUrl(uri))
        {
            return uri;
        }
        return new Uri(DownloadPageUrl, UriKind.Absolute);
    }

    // MARK: 网络层（强制直连 + 手动白名单重定向守卫）

    private static HttpClient CreateDirectClient()
    {
        var handler = new SocketsHttpHandler
        {
            UseProxy = false,
            AllowAutoRedirect = false,
            ConnectTimeout = CheckTimeout,
            PooledConnectionLifetime = TimeSpan.FromMinutes(2),
        };
        var client = new HttpClient(handler)
        {
            Timeout = Timeout.InfiniteTimeSpan,
        };
        client.DefaultRequestHeaders.UserAgent.ParseAdd($"Zhiyue/{CurrentVersion}");
        client.DefaultRequestHeaders.CacheControl = new CacheControlHeaderValue { NoCache = true };
        return client;
    }

    private static async Task<UpdateManifest> FetchLatestManifestAsync(CancellationToken ct)
    {
        using var cts = CancellationTokenSource.CreateLinkedTokenSource(ct);
        cts.CancelAfter(CheckTimeout);

        var uri = new Uri(WindowsManifestUrl, UriKind.Absolute);
        using var response = await SendWithWhitelistRedirectsAsync(uri, isAsset: false, cts.Token);
        if (response.StatusCode == HttpStatusCode.NotFound)
            throw new UpdateException(UpdateErrorKind.ManifestNotFound);
        if (!response.IsSuccessStatusCode)
            throw new UpdateException(UpdateErrorKind.HttpStatus, ((int)response.StatusCode).ToString());

        var bytes = await response.Content.ReadAsByteArrayAsync(cts.Token);
        return ParseManifest(bytes);
    }

    private static async Task<HttpResponseMessage> SendWithWhitelistRedirectsAsync(Uri startUri, bool isAsset, CancellationToken ct)
    {
        bool IsAllowed(Uri uri) => isAsset ? IsAllowedUpdateAssetUrl(uri.AbsoluteUri) : IsAllowedUrl(uri);
        var current = startUri;
        for (var hops = 0; hops <= 5; hops++)
        {
            if (!IsAllowed(current))
                throw new UpdateException(UpdateErrorKind.DisallowedHost, current.Host);

            HttpResponseMessage response;
            try
            {
                using var req = new HttpRequestMessage(HttpMethod.Get, current);
                if (!isAsset) req.Headers.Accept.ParseAdd("application/json");
                response = await DirectClient.SendAsync(req, HttpCompletionOption.ResponseHeadersRead, ct);
            }
            catch (TaskCanceledException) when (!ct.IsCancellationRequested)
            {
                throw new UpdateException(UpdateErrorKind.TimedOut);
            }
            catch (OperationCanceledException) when (ct.IsCancellationRequested)
            {
                throw new UpdateException(UpdateErrorKind.TimedOut);
            }
            catch (HttpRequestException e)
            {
                throw new UpdateException(UpdateErrorKind.NetworkUnavailable, e.Message);
            }

            var code = (int)response.StatusCode;
            if (code is 301 or 302 or 303 or 307 or 308 && response.Headers.Location is { } loc)
            {
                var next = loc.IsAbsoluteUri ? loc : new Uri(current, loc);
                response.Dispose();
                if (!IsAllowed(next))
                    throw new UpdateException(UpdateErrorKind.DisallowedHost, next.Host);
                current = next;
                continue;
            }
            return response;
        }
        throw new UpdateException(UpdateErrorKind.NetworkUnavailable, "Too many redirects");
    }

    // MARK: 纯函数校验与版本比较（与 Swift AppUpdateCore 100% 对齐）

    public static bool IsAllowedUrl(Uri uri) => IsSecureUrl(uri, AllowedHost);

    private static bool IsSecureUrl(Uri uri, string host) =>
        uri.Scheme.Equals("https", StringComparison.OrdinalIgnoreCase)
        && uri.Host.Equals(host, StringComparison.OrdinalIgnoreCase);

    public static bool IsAllowedUpdateAssetUrl(string raw)
    {
        var lower = raw.ToLowerInvariant();
        if (lower.Contains("/../") || lower.EndsWith("/..") || lower.Contains("%2e%2e"))
            return false;
        if (!Uri.TryCreate(raw, UriKind.Absolute, out var uri) || !IsSecureUrl(uri, PackageHost))
            return false;
        var path = uri.AbsolutePath;
        return path.StartsWith(PackagePathPrefix, StringComparison.Ordinal)
            && path.Length > PackagePathPrefix.Length
            && !path.EndsWith('/')
            && !path.Split('/').Contains("..");
    }

    public static bool IsValidSha256Hex(string value)
    {
        if (value.Length != 64) return false;
        foreach (var ch in value)
        {
            if (!((ch >= '0' && ch <= '9') || (ch >= 'a' && ch <= 'f')))
                return false;
        }
        return true;
    }

    public static UpdateManifest ParseManifest(byte[] bytes)
    {
        try
        {
            using var doc = JsonDocument.Parse(bytes);
            var root = doc.RootElement;
            if (root.ValueKind != JsonValueKind.Object)
                throw new UpdateException(UpdateErrorKind.InvalidManifest, "root must be JSON object");

            string? GetString(string name) =>
                root.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.String ? prop.GetString() : null;
            long? GetInt64(string name) =>
                root.TryGetProperty(name, out var prop) && prop.ValueKind == JsonValueKind.Number && prop.TryGetInt64(out var val) ? val : null;

            var version = GetString("version") ?? "";
            var url = GetString("url") ?? "";
            var sha256 = GetString("sha256") ?? "";
            var manifest = new UpdateManifest(
                Version: version,
                Build: GetInt64("build"),
                Notes: GetString("notes"),
                PubDate: GetString("pub_date"),
                Url: url,
                Sha256: sha256,
                Size: GetInt64("size"),
                DownloadPage: GetString("download_page"));
            ValidateManifest(manifest);
            return manifest;
        }
        catch (UpdateException) { throw; }
        catch (JsonException)
        {
            throw new UpdateException(UpdateErrorKind.InvalidManifest, "malformed JSON");
        }
    }

    public static void ValidateManifest(UpdateManifest manifest)
    {
        if (string.IsNullOrWhiteSpace(NormalizedVersion(manifest.Version)))
            throw new UpdateException(UpdateErrorKind.InvalidManifest, "empty version");
        if (!Uri.TryCreate(manifest.Url, UriKind.Absolute, out var uri) || !IsSecureUrl(uri, PackageHost))
        {
            var host = Uri.TryCreate(manifest.Url, UriKind.Absolute, out var parsed) ? parsed.Host : manifest.Url;
            throw new UpdateException(UpdateErrorKind.DisallowedHost, host);
        }
        if (!IsAllowedUpdateAssetUrl(manifest.Url))
            throw new UpdateException(UpdateErrorKind.InvalidManifest, $"asset URL must be under {PackagePathPrefix}");
        if (!IsValidSha256Hex(manifest.Sha256))
            throw new UpdateException(UpdateErrorKind.InvalidManifest, "sha256 must be 64 lowercase hex chars");
    }

    public static string NormalizedVersion(string raw)
    {
        var trimmed = raw.Trim();
        return trimmed.StartsWith('v') || trimmed.StartsWith('V') ? trimmed[1..] : trimmed;
    }

    public static string TruncatedReleaseNotes(string? notes, string fallback, int maxLength = 800)
    {
        var trimmed = (notes ?? "").Trim();
        if (string.IsNullOrEmpty(trimmed)) return fallback;
        if (trimmed.Length <= maxLength) return trimmed;
        return trimmed[..maxLength].TrimEnd() + "…";
    }

    public static bool IsUpdateAvailable(string current, string latest) =>
        CompareVersions(current, latest) < 0;

    public static int CompareVersions(string lhs, string rhs)
    {
        var a = ParseSemVer(lhs);
        var b = ParseSemVer(rhs);

        var count = Math.Max(a.Core.Length, b.Core.Length);
        for (var i = 0; i < count; i++)
        {
            var va = i < a.Core.Length ? a.Core[i] : 0;
            var vb = i < b.Core.Length ? b.Core[i] : 0;
            if (va != vb) return va.CompareTo(vb);
        }

        if (a.Prerelease is null && b.Prerelease is null) return 0;
        if (a.Prerelease is not null && b.Prerelease is null) return -1;
        if (a.Prerelease is null && b.Prerelease is not null) return 1;

        var segsA = a.Prerelease!.Split('.');
        var segsB = b.Prerelease!.Split('.');
        var n = Math.Max(segsA.Length, segsB.Length);
        for (var i = 0; i < n; i++)
        {
            if (i >= segsA.Length) return -1;
            if (i >= segsB.Length) return 1;
            var sa = segsA[i];
            var sb = segsB[i];
            if (long.TryParse(sa, out var na) && long.TryParse(sb, out var nb))
            {
                if (na != nb) return na.CompareTo(nb);
            }
            else
            {
                var cmp = string.CompareOrdinal(sa, sb);
                if (cmp != 0) return cmp;
            }
        }
        return 0;
    }

    private readonly record struct ParsedSemVer(long[] Core, string? Prerelease);

    private static ParsedSemVer ParseSemVer(string raw)
    {
        var s = NormalizedVersion(raw);
        var plusIdx = s.IndexOf('+');
        if (plusIdx >= 0) s = s[..plusIdx];

        string corePart;
        string? prerelease = null;
        var dashIdx = s.IndexOf('-');
        if (dashIdx >= 0)
        {
            corePart = s[..dashIdx];
            var pre = s[(dashIdx + 1)..];
            if (!string.IsNullOrEmpty(pre)) prerelease = pre;
        }
        else
        {
            corePart = s;
        }

        var parts = corePart.Split('.');
        var nums = new long[parts.Length];
        for (var i = 0; i < parts.Length; i++)
            nums[i] = long.TryParse(parts[i], out var v) ? v : 0;
        return new ParsedSemVer(nums, prerelease);
    }

    private static void NotifyStateChanged() => StateChanged?.Invoke();
}
