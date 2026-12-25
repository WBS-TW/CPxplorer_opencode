#define MyAppName "CPxplorer"
#define MyAppVersion "1.0"
#define MyAppPublisher "CPxplorer"
#define MyAppId "{{7E3A91C2-4F5B-4D8E-9A1C-2B6D5E4F3A01}}"
#define MyAppOutputBaseFilename "CPxplorer-1.0-Windows-Setup"

#ifndef SourceRoot
  #error "SourceRoot must be passed: ISCC /DSourceRoot=<staging dir> CPxplorer.iss"
#endif
#ifndef OutputDir
  #define OutputDir "Output"
#endif

[Setup]
AppId={#MyAppId}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
DefaultDirName={localappdata}\Programs\{#MyAppName}
DefaultGroupName={#MyAppName}
UninstallDisplayName={#MyAppName}
PrivilegesRequired=lowest
MinVersion=10.0
ArchitecturesAllowed=x64
ArchitecturesInstallIn64BitMode=x64
OutputDir={#OutputDir}
OutputBaseFilename={#MyAppOutputBaseFilename}
Compression=lzma2/max

; Per-user install, no admin rights, x64 Windows 10/11 only. The payload
; is a staged tree: bundled R, CRAN binary packages, slim CPxplorer,
; the native launchers, and README.txt. Build intermediates
; (package-src, *.tar.gz, *.zip) are deliberately not listed here.

[Files]
Source: "{#SourceRoot}\R\*"; DestDir: "{app}\R"; Flags: recursesubdirs createallsubdirs
Source: "{#SourceRoot}\library\*"; DestDir: "{app}\library"; Flags: recursesubdirs createallsubdirs
Source: "{#SourceRoot}\app\*"; DestDir: "{app}\app"; Flags: recursesubdirs createallsubdirs
Source: "{#SourceRoot}\CPions.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceRoot}\CPquant.exe"; DestDir: "{app}"; Flags: ignoreversion
Source: "{#SourceRoot}\README.txt"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\CPions"; Filename: "{app}\CPions.exe"; WorkingDir: "{app}"
Name: "{group}\CPquant"; Filename: "{app}\CPquant.exe"; WorkingDir: "{app}"
Name: "{group}\README"; Filename: "{app}\README.txt"; WorkingDir: "{app}"

; Runtime-generated files are not tracked by the installer, so remove
; them explicitly or app\ survives uninstall.
[UninstallDelete]
Type: filesandordirs; Name: "{app}\app\browser-profile-*"
Type: files; Name: "{app}\app\launch.log"
Type: files; Name: "{app}\app\launch-error.log"
