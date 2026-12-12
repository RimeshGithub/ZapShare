#define MyAppName "ZapShare"
#define MyAppVersion "1.0.0"
#define MyAppExeName "zapshare.exe"

[Setup]
; Unique ID for this app (different from Tank Battle / Ludo / ChessArena so all can be installed side by side).
AppId={{E55ECB65-A216-4E66-A7CF-3FC08C064975}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
OutputDir=installer_output
OutputBaseFilename=ZapShare-Setup
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExeName}

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; Flags: unchecked

[Files]
Source: "build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
; Let ZapShare discover nearby devices (UDP 45454) and transfer files (TCP 45455) on Private AND Public networks
; (phone hotspots are usually "Public", where Windows Firewall would otherwise block incoming discovery).
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall add rule name=""ZapShare"" dir=in action=allow program=""{app}\{#MyAppExeName}"" enable=yes profile=any"; Flags: runhidden; StatusMsg: "Allowing ZapShare through Windows Firewall..."
Filename: "{app}\{#MyAppExeName}"; Description: "Launch {#MyAppName}"; Flags: postinstall nowait skipifsilent

[UninstallRun]
Filename: "{sys}\netsh.exe"; Parameters: "advfirewall firewall delete rule name=""ZapShare"""; Flags: runhidden; RunOnceId: "RemoveZapShareFirewallRule"
