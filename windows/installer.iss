; Per-user installer, built by scripts/build-windows.ps1, which passes AppVersion, SourceDir and OutputDir.
#define ProgId "Zhiyue.Markdown"

[Setup]
AppId={{8E1B6A53-3C0B-4C0E-9B57-6A1D3F0C7E42}
AppName=Zhiyue
AppVersion={#AppVersion}
AppVerName=Zhiyue {#AppVersion}
AppPublisher=Zhiyue
AppPublisherURL=https://github.com/tluo-github/zhiyue
VersionInfoVersion={#AppVersion}
DefaultDirName={localappdata}\Programs\Zhiyue
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
; The app holds this mutex while running. Setup asks the user to close it, so no unsaved text is lost.
AppMutex=Local\Zhiyue.Running
CloseApplications=no
ChangesAssociations=yes
DisableProgramGroupPage=yes
DisableReadyPage=yes
WizardStyle=modern
SetupIconFile=Assets\icon.ico
UninstallDisplayIcon={app}\Zhiyue.exe
Compression=lzma2/max
SolidCompression=yes
OutputDir={#OutputDir}
OutputBaseFilename=Zhiyue_{#AppVersion}_x64-setup

[Languages]
Name: "en"; MessagesFile: "compiler:Default.isl"
Name: "zhCN"; MessagesFile: "compiler:Languages\ChineseSimplified.isl"
Name: "zhTW"; MessagesFile: "compiler:Languages\ChineseTraditional.isl"
Name: "ja"; MessagesFile: "compiler:Languages\Japanese.isl"
Name: "ko"; MessagesFile: "compiler:Languages\Korean.isl"

[InstallDelete]
Type: filesandordirs; Name: "{app}\web"

[Files]
Source: "{#SourceDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs

[Icons]
Name: "{userprograms}\Zhiyue"; Filename: "{app}\Zhiyue.exe"

; Offers Zhiyue for Markdown files. Windows leaves the choice of default app to the user.
[Registry]
Root: HKCU; Subkey: "Software\Classes\{#ProgId}"; ValueType: string; ValueData: "Markdown Document"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\DefaultIcon"; ValueType: string; ValueData: "{app}\Zhiyue.exe,0"
Root: HKCU; Subkey: "Software\Classes\{#ProgId}\shell\open\command"; ValueType: string; ValueData: """{app}\Zhiyue.exe"" ""%1"""
Root: HKCU; Subkey: "Software\Zhiyue"; Flags: uninsdeletekey
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities"; ValueType: string; ValueName: "ApplicationName"; ValueData: "Zhiyue"
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities"; ValueType: string; ValueName: "ApplicationDescription"; ValueData: "Minimal, offline Markdown reader"
Root: HKCU; Subkey: "Software\RegisteredApplications"; ValueType: string; ValueName: "Zhiyue"; ValueData: "Software\Zhiyue\Capabilities"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Classes\.md\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities\FileAssociations"; ValueType: string; ValueName: ".md"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\Classes\.markdown\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities\FileAssociations"; ValueType: string; ValueName: ".markdown"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\Classes\.mdown\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mdown"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\Classes\.mkd\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkd"; ValueData: "{#ProgId}"
Root: HKCU; Subkey: "Software\Classes\.mkdn\OpenWithProgids"; ValueType: string; ValueName: "{#ProgId}"; Flags: uninsdeletevalue
Root: HKCU; Subkey: "Software\Zhiyue\Capabilities\FileAssociations"; ValueType: string; ValueName: ".mkdn"; ValueData: "{#ProgId}"

[Run]
Filename: "{app}\Zhiyue.exe"; Description: "{cm:LaunchProgram,Zhiyue}"; Flags: nowait postinstall skipifsilent

[Code]
const
  OldKey = 'Software\Microsoft\Windows\CurrentVersion\Uninstall\Zhiyue';

// Versions up to 0.2.2 were a different (Tauri) app with its own per-user installer.
// Remove it first, so that upgrading does not leave two Zhiyues behind.
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  Uninstaller, Folder: String;
  ResultCode: Integer;
begin
  Result := '';
  if not RegQueryStringValue(HKCU, OldKey, 'UninstallString', Uninstaller) then Exit;
  Uninstaller := RemoveQuotes(Uninstaller);
  if (CompareText(ExtractFileName(Uninstaller), 'uninstall.exe') <> 0) or not FileExists(Uninstaller) then Exit;
  Folder := ExtractFileDir(Uninstaller);
  // "_?=" makes the NSIS uninstaller finish before returning; it then cannot delete itself.
  if Exec(Uninstaller, '/S _?=' + Folder, '', SW_HIDE, ewWaitUntilTerminated, ResultCode) and (ResultCode = 0) then
  begin
    DeleteFile(Uninstaller);
    RemoveDir(Folder); // Only succeeds when empty.
  end
  else
    Log('Could not remove the previous Zhiyue version.');
end;
