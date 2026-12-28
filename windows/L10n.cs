using Windows.System.UserProfile;

namespace Zhiyue;

/// UI strings in the app's five languages. Mirrors Zhiyue/Models/AppLocalization.swift.
internal sealed class L10n(string choice)
{
    public string Locale { get; } = choice == "system" ? ResolveSystem() : choice;

    private static string ResolveSystem()
    {
        foreach (var language in GlobalizationPreferences.Languages)
        {
            var tag = language.ToLowerInvariant();
            if (tag.StartsWith("zh-hant") || tag.StartsWith("zh-tw") || tag.StartsWith("zh-hk") || tag.StartsWith("zh-mo")) return "zh-TW";
            if (tag.StartsWith("zh")) return "zh-CN";
            if (tag.StartsWith("ja")) return "ja";
            if (tag.StartsWith("ko")) return "ko";
            if (tag.StartsWith("en")) return "en";
        }
        return "en";
    }

    private string T(string en, string zhCN, string zhTW, string ja, string ko) => Locale switch
    {
        "zh-CN" => zhCN,
        "zh-TW" => zhTW,
        "ja" => ja,
        "ko" => ko,
        _ => en,
    };

    public bool IsChinese => Locale is "zh-CN" or "zh-TW";
    public string AppName => IsChinese ? "指月" : "Zhiyue";

    // Menus
    public string FileMenu => T("File", "文件", "檔案", "ファイル", "파일");
    public string EditMenu => T("Edit", "编辑", "編輯", "編集", "편집");
    public string ViewMenu => T("View", "显示", "顯示方式", "表示", "보기");
    public string HelpMenu => T("Help", "帮助", "說明", "ヘルプ", "도움말");
    public string About => T("About Zhiyue", "关于指月", "關於指月", "Zhiyue について", "Zhiyue에 관하여");
    public string New => T("New", "新建", "新增", "新規", "새로 만들기");
    public string Open => T("Open…", "打开…", "開啟…", "開く…", "열기…");
    public string OpenSample => T("Open Showcase Document", "打开示例文档", "開啟範例文件", "サンプルドキュメントを開く", "샘플 문서 열기");
    public string Save => T("Save", "保存", "儲存", "保存", "저장");
    public string SaveAs => T("Save As…", "另存为…", "另存新檔…", "別名で保存…", "다른 이름으로 저장…");
    public string Reload => T("Reload File", "重新加载文件", "重新載入檔案", "ファイルを再読み込み", "파일 다시 불러오기");
    public string Reveal => T("Reveal in Explorer", "在资源管理器中显示", "在檔案總管中顯示", "エクスプローラーで表示", "탐색기에서 보기");
    public string ExportPdf => T("Export as PDF…", "导出为 PDF…", "匯出為 PDF…", "PDF として書き出す…", "PDF로 내보내기…");
    public string ExportHtml => T("Export as HTML…", "导出为 HTML…", "匯出為 HTML…", "HTML として書き出す…", "HTML로 내보내기…");
    public string CloseWindow => T("Close Window", "关闭窗口", "關閉視窗", "ウィンドウを閉じる", "창 닫기");
    public string EditMode => T("Edit Mode", "编辑模式", "編輯模式", "編集モード", "편집 모드");
    public string Find => T("Find…", "查找…", "尋找…", "検索…", "찾기…");
    public string FindNext => T("Find Next", "查找下一个", "尋找下一個", "次を検索", "다음 찾기");
    public string FindPrevious => T("Find Previous", "查找上一个", "尋找上一個", "前を検索", "이전 찾기");
    public string CloseFind => T("Close Find", "关闭查找", "關閉尋找", "検索を閉じる", "찾기 닫기");
    public string ToggleOutline => T("Toggle Outline", "显示/隐藏大纲", "顯示/隱藏大綱", "アウトラインを切り替え", "개요 토글");
    public string ShowFrontMatter => T("Show Front Matter", "显示 Front Matter", "顯示 Front Matter", "Front Matter を表示", "Front Matter 표시");
    public string Theme => T("Theme", "主题", "主題", "テーマ", "테마");
    public string PageWidth => T("Page Width", "版心宽度", "頁面寬度", "ページ幅", "페이지 너비");
    public string Language => T("Language", "语言", "語言", "言語", "언어");
    public string ZoomIn => T("Zoom In", "放大", "放大", "拡大", "확대");
    public string ZoomOut => T("Zoom Out", "缩小", "縮小", "縮小", "축소");
    public string ActualSize => T("Actual Size", "实际大小", "實際大小", "実際のサイズ", "실제 크기");
    public string Appearance => T("Appearance & Themes", "外观与主题", "外觀與主題", "外観とテーマ", "화면 및 테마");

    public string ThemeName(string theme) => theme switch
    {
        "github-light" => "GitHub Light",
        "night" => "Night",
        "newsprint" => "Newsprint",
        "vue" => "Vue",
        _ => T("GitHub (Auto)", "GitHub（跟随系统）", "GitHub（跟隨系統）", "GitHub（自動）", "GitHub (자동)"),
    };

    public string PageWidthName(int width) => width switch
    {
        720 => T("Narrow (720px)", "窄版 (720px)", "窄版 (720px)", "狭い (720px)", "좁게 (720px)"),
        860 => T("Standard (860px)", "标准 (860px)", "標準 (860px)", "標準 (860px)", "표준 (860px)"),
        1080 => T("Wide (1080px)", "宽版 (1080px)", "寬版 (1080px)", "広い (1080px)", "넓게 (1080px)"),
        _ => T("Full Width", "铺满窗口", "填滿視窗", "全幅", "전체 너비"),
    };

    public string LanguageName(string language) => language switch
    {
        "en" => "English",
        "zh-CN" => "简体中文",
        "zh-TW" => "繁體中文",
        "ja" => "日本語",
        "ko" => "한국어",
        _ => T("Follow System", "跟随系统", "跟隨系統", "システムに従う", "시스템 설정 따르기"),
    };

    // Welcome, outline and find
    public string WelcomeSubtitle => T(
        "Minimal, free & offline Markdown reader for Windows",
        "免费、离线、极简的 Windows Markdown 阅读器",
        "免費、離線、極簡的 Windows Markdown 閱讀器",
        "無料でオフライン動作するミニマルな Windows 用 Markdown リーダー",
        "무료 · 오프라인 미니멀 Windows Markdown 리더");
    public string WelcomeOpen => T("Open Markdown File…", "打开 Markdown 文件…", "開啟 Markdown 檔案…", "Markdown ファイルを開く…", "Markdown 파일 열기…");
    public string WelcomeNew => T("New Markdown File", "新建 Markdown 文件", "新增 Markdown 檔案", "新規 Markdown ファイル", "새 Markdown 파일");
    public string WelcomeSample => T("Open Showcase", "打开示例文档", "開啟範例文件", "サンプルを開く", "샘플 열기");
    public string WelcomeHint => T(
        "Or drag & drop any .md file onto this window  ·  Ctrl+O to open  ·  Ctrl+N for a new file",
        "或直接拖入任意 .md 文件到此窗口  ·  按 Ctrl+O 打开  ·  按 Ctrl+N 新建",
        "或直接拖曳任意 .md 檔案至此視窗  ·  按 Ctrl+O 開啟  ·  按 Ctrl+N 新增",
        "または .md ファイルをこのウィンドウへドラッグ＆ドロップ  ·  Ctrl+O で開く  ·  Ctrl+N で新規作成",
        "또는 .md 파일을 이 창으로 드래그 앤 드롭  ·  Ctrl+O로 열기  ·  Ctrl+N으로 새로 만들기");
    public string Outline => T("OUTLINE", "目录大纲", "目錄大綱", "アウトライン", "개요");
    public string NoHeadings => T("No Headings", "暂无标题", "尚無標題", "見出しなし", "제목 없음");
    public string Words(int n) => T($"{n} words", $"{n} 字", $"{n} 字", $"{n} 語", $"{n} 단어");
    public string Minutes(int n) => T($"~{n} min read", $"约 {n} 分钟", $"約 {n} 分鐘", $"約 {n} 分", $"약 {n}분");
    public string FindPlaceholder => T("Find in document…", "在文档中查找…", "在文件中尋找…", "ドキュメント内を検索…", "문서에서 찾기…");
    public string DropPrompt => T("Drop to read Markdown", "松开即可阅读 Markdown", "放開即可閱讀 Markdown", "ドロップして Markdown を開く", "놓아서 Markdown 읽기");
    public string Untitled => T("Untitled", "未命名", "未命名", "名称未設定", "제목 없음");

    // Dialogs
    public string OpenError => T("Unable to Open File", "无法打开文件", "無法開啟檔案", "ファイルを開けません", "파일을 열 수 없음");
    public string SaveError => T("Unable to Save File", "无法保存文件", "無法儲存檔案", "ファイルを保存できません", "파일을 저장할 수 없음");
    public string WebViewError => T(
        "Unable to Start the Reader (WebView2)", "无法启动阅读组件 (WebView2)", "無法啟動閱讀元件 (WebView2)",
        "リーダーを起動できません (WebView2)", "리더를 시작할 수 없음 (WebView2)");
    public string SavePrompt(string name) => T(
        $"Do you want to save the changes you made to “{name}”?",
        $"要保存对“{name}”所做的更改吗？",
        $"要儲存對「{name}」所做的變更嗎？",
        $"“{name}”に加えた変更を保存しますか？",
        $"“{name}”에 대한 변경 사항을 저장하겠습니까?");
    public string DiscardPrompt(string name) => T(
        $"Discard unsaved changes to “{name}”?",
        $"放弃对“{name}”未保存的更改？",
        $"放棄對「{name}」未儲存的變更？",
        $"“{name}”の未保存の変更を破棄しますか？",
        $"“{name}”의 저장하지 않은 변경 사항을 버리겠습니까?");
    public string UnsavedDetail => T(
        "Your changes will be lost if you don’t save them.",
        "如果不保存，你的更改将会丢失。",
        "如果不儲存，你的變更將會遺失。",
        "保存しないと、変更内容は失われます。",
        "저장하지 않으면 변경 사항이 손실됩니다.");
    public string DontSave => T("Don’t Save", "不保存", "不儲存", "保存しない", "저장 안 함");
    public string Discard => T("Discard Changes", "放弃更改", "放棄變更", "変更を破棄", "변경 사항 버리기");
    public string Cancel => T("Cancel", "取消", "取消", "キャンセル", "취소");
    public string Ok => T("OK", "好", "好", "OK", "확인");

    // About
    public string Version(string v) => T($"Version {v}", $"版本 {v}", $"版本 {v}", $"バージョン {v}", $"버전 {v}");
    /// 中文界面展示的两句经文（不写经名）；非中文界面不放经文
    public string? Scripture => Locale switch
    {
        "zh-CN" => "如人以手，指月示人；\n彼人因指，当应看月。",
        "zh-TW" => "如人以手，指月示人；\n彼人因指，當應看月。",
        _ => null,
    };
    public string Meaning => Locale switch
    {
        "zh-CN" => "Markdown 的符号是指，读到的内容是月。\n指月让你不看符号、只看内容，安安静静把文章读完。",
        "zh-TW" => "Markdown 的符號是指，讀到的內容是月。\n指月讓你不看符號、只看內容，安安靜靜把文章讀完。",
        _ => "Look past the Markdown syntax and read quietly.",
    };
    public string Tagline => IsChinese ? WelcomeSubtitle : "Free & offline local Markdown reader for Windows";
    public string? Family => Locale switch
    {
        "zh-CN" => "海印家族：海印 · 微信流 · 知量 · 指月 · 总持（筹备中）",
        "zh-TW" => "海印家族：海印 · 微信流 · 知量 · 指月 · 總持（籌備中）",
        _ => null,
    };

    // Online Update
    public string CheckForUpdates => T("Check for Updates…", "检查更新…", "檢查更新…", "アップデートを確認…", "업데이트 확인…");
    public string CheckingOrUpdating => T("Checking or Updating…", "正在检查或更新…", "正在檢查或更新…", "確認または更新中…", "확인 또는 업데이트 중…");
    public string UpdateChecking => T("Checking for updates…", "正在检查更新…", "正在檢查更新…", "アップデートを確認中…", "업데이트 확인 중…");
    public string UpdateDownloading(int? percent) => percent is int p
        ? T($"Downloading update {p}%", $"正在下载新版安装包 {p}%", $"正在下載新版安裝包 {p}%", $"ダウンロード中 {p}%", $"다운로드 중 {p}%")
        : T("Downloading update…", "正在下载新版安装包…", "正在下載新版安裝包…", "ダウンロード中…", "다운로드 중…");
    public string UpdateVerifying => T("Verifying package SHA-256…", "正在校验安装包完整性…", "正在校驗安裝包完整性…", "SHA-256 を検証中…", "패키지 무결성 확인 중…");
    public string UpdateLaunching => T("Launching installer…", "正在启动安装程序…", "正在啟動安裝程式…", "インストーラーを起動中…", "설치 프로그램 실행 중…");
    public string UpdateBanner(string version) => T(
        $"Zhiyue v{version} is available",
        $"发现指月新版本 v{version}",
        $"發現指月新版本 v{version}",
        $"Zhiyue v{version} が利用可能です",
        $"Zhiyue v{version} 업데이트가 있습니다");
    public string UpdateNow => T("Update Now", "立即更新", "立即更新", "今すぐ更新", "지금 업데이트");
    public string UpdateLater => T("Later", "稍后", "稍後", "あとで", "나중에");
    public string UpdateDownloadInstall => T("Download & Install", "下载并安装", "下載並安裝", "ダウンロードしてインストール", "다운로드 및 설치");
    public string OpenDownloadPage => T("Open Download Page", "打开下载页", "開啟下載頁", "ダウンロードページを開く", "다운로드 페이지 열기");
    public string UpdateNoNotes => T(
        "No release notes were provided for this version.",
        "本次发布未提供更新说明。",
        "本次發佈未提供更新說明。",
        "このバージョンのリリースノートはありません。",
        "이 버전에 대한 릴리스 노트가 없습니다.");
    public string UpdateAvailableTitle(string version) => T(
        $"Zhiyue v{version} Available",
        $"发现指月新版本 v{version}",
        $"發現指月新版本 v{version}",
        $"Zhiyue v{version} が利用可能です",
        $"Zhiyue v{version} 새 버전 발견");
    public string UpdateAvailableMessage(string current, string latest, string notes) => T(
        $"Current: v{current} → Latest: v{latest}\n\n{notes}\n\nZhiyue will close so the installer can update it.",
        $"当前版本：v{current} → 最新版本：v{latest}\n\n{notes}\n\n安装程序启动后指月将自动退出以完成更新。",
        $"目前版本：v{current} → 最新版本：v{latest}\n\n{notes}\n\n安裝程式啟動後指月將自動結束以完成更新。",
        $"現在: v{current} → 最新: v{latest}\n\n{notes}\n\nインストーラー実行のため、Zhiyue は終了します。",
        $"현재: v{current} → 최신: v{latest}\n\n{notes}\n\n설치를 완료하기 위해 Zhiyue가 종료됩니다.");
    public string UpdateUpToDateTitle(string version) => T(
        $"You’re Up to Date (v{version})",
        $"已是最新版 v{version}",
        $"已是最新版 v{version}",
        $"最新バージョンです (v{version})",
        $"최신 버전입니다 (v{version})");
    public string UpdateUpToDateMessage(string version) => T(
        $"Zhiyue v{version} is currently the newest version available.",
        $"当前安装的指月已是最新版本（v{version}）。",
        $"目前安裝的指月已是最新版本（v{version}）。",
        $"現在インストールされている Zhiyue（v{version}）は最新です。",
        $"현재 설치된 Zhiyue(v{version})는 최신 버전입니다.");
    public string UpdateCheckFailedTitle => T("Update Check Failed", "检查更新失败", "檢查更新失敗", "アップデート確認に失敗", "업데이트 확인 실패");
    public string UpdateFailedTitle => T("Update Failed", "更新失败", "更新失敗", "アップデートに失敗しました", "업데이트 실패");
    public string UpdateUnsavedError => T(
        "You have unsaved documents. Please save them first, then click Update again.",
        "当前有未保存的文档，请先保存后再点击更新。",
        "目前有未儲存的文件，請先儲存後再點擊更新。",
        "未保存のドキュメントがあります。先に保存してから再度更新してください。",
        "저장되지 않은 문서가 있습니다. 먼저 저장한 뒤 다시 업데이트해 주세요.");
    public string UpdateErrorMessage(UpdateErrorKind kind, string detail) => kind switch
    {
        UpdateErrorKind.DisallowedHost => T(
            $"Blocked non-zaiyinwen.com host: {detail}",
            $"已拦截非在音闻官网（zaiyinwen.com）域名请求：{detail}",
            $"已攔截非在音聞官網（zaiyinwen.com）網域請求：{detail}",
            $"zaiyinwen.com 以外のドメインへのリクエストをブロックしました: {detail}",
            $"zaiyinwen.com 이외의 도메인 요청을 차단했습니다: {detail}"),
        UpdateErrorKind.TimedOut => T(
            "Connection to zaiyinwen.com timed out. Please try again later.",
            "直连在音闻官网（zaiyinwen.com）超时，请稍后再试。",
            "直連在音聞官網（zaiyinwen.com）逾時，請稍後再試。",
            "zaiyinwen.com への接続がタイムアウトしました。",
            "zaiyinwen.com 연결 시간이 초과되었습니다."),
        UpdateErrorKind.ManifestNotFound => T(
            "No Windows update manifest is published on zaiyinwen.com yet.",
            "在音闻官网暂未发布 Windows 平台的更新清单。",
            "在音聞官網暫未發佈 Windows 平台的更新清單。",
            "zaiyinwen.com に Windows 向けの更新マニフェストがまだ公開されていません。",
            "zaiyinwen.com에 Windows 업데이트 매니페스트가 아직 게시되지 않았습니다."),
        UpdateErrorKind.AssetNotFound => T(
            "Update installer not found on zaiyinwen.com.",
            "在音闻官网找不到对应版本的更新安装包。",
            "在音聞官網找不到對應版本的更新安裝包。",
            "zaiyinwen.com に更新インストーラーが見つかりません。",
            "zaiyinwen.com에서 업데이트 설치 파일을 찾을 수 없습니다."),
        UpdateErrorKind.HttpStatus => T(
            $"Server returned an unexpected status (HTTP {detail}).",
            $"在音闻官网返回异常状态（HTTP {detail}）。",
            $"在音聞官網回傳異常狀態（HTTP {detail}）。",
            $"サーバーから予期しない応答が返されました（HTTP {detail}）。",
            $"서버에서 예기치 않은 상태(HTTP {detail})를 반환했습니다."),
        UpdateErrorKind.InvalidManifest => T(
            $"Update manifest validation failed: {detail}",
            $"更新清单校验未通过：{detail}",
            $"更新清單校驗未通過：{detail}",
            $"更新マニフェストの検証に失敗しました: {detail}",
            $"업데이트 매니페스트 검증 실패: {detail}"),
        UpdateErrorKind.Sha256Mismatch => T(
            "Package SHA-256 verification failed. The file may be corrupted or tampered with; update aborted.",
            "安装包 SHA-256 校验未通过，文件可能损坏或被篡改，已中止更新。",
            "安裝包 SHA-256 校驗未通過，檔案可能損毀或遭竄改，已中止更新。",
            "パッケージの SHA-256 検証に失敗しました。更新を中止しました。",
            "패키지 SHA-256 검증에 실패했습니다. 업데이트를 중단합니다."),
        _ => string.IsNullOrEmpty(detail)
            ? T("Unable to reach zaiyinwen.com. Please check your network connection.",
                "无法直连在音闻官网（zaiyinwen.com），请检查网络连接。",
                "無法直連在音聞官網（zaiyinwen.com），請檢查網路連線。",
                "zaiyinwen.com に接続できません。ネットワーク接続を確認してください。",
                "zaiyinwen.com에 연결할 수 없습니다. 네트워크 연결을 확인해 주세요.")
            : T($"Unable to reach zaiyinwen.com: {detail}",
                $"无法直连在音闻官网（zaiyinwen.com）：{detail}",
                $"無法直連在音聞官網（zaiyinwen.com）：{detail}",
                $"zaiyinwen.com に接続できません: {detail}",
                $"zaiyinwen.com에 연결할 수 없습니다: {detail}"),
    };
}
