#define MyAppName "OilPro"
#ifndef MyAppVersion
  #define MyAppVersion "0.1.0"
#endif
#define MyAppExe "OilPro.exe"
#define BuildDir "..\build\windows\x64\runner\Release"

[Setup]
; Идентификатор приложения. НИКОГДА не меняйте: по нему обновления
; находят прежнюю установку.
AppId={{0154009E-FF41-441F-9BA2-2AB7BE8DD3DB}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher=OilPro
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
DisableProgramGroupPage=yes
; Без прав администратора: ставится в папку пользователя.
PrivilegesRequired=lowest
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=..\dist
OutputBaseFilename=OilPro-Setup-{#MyAppVersion}
SetupIconFile=..\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\{#MyAppExe}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
#ifdef SignEnabled
SignTool=oilsign
SignedUninstaller=yes
#endif

[Languages]
Name: "russian"; MessagesFile: "compiler:Languages\Russian.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"

[Files]
; Всё из сборки, кроме самого exe: его кладём под нужным именем ниже.
Source: "{#BuildDir}\*"; DestDir: "{app}"; Excludes: "flutter_next.exe,OilPro.exe"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#BuildDir}\flutter_next.exe"; DestDir: "{app}"; DestName: "{#MyAppExe}"; Flags: ignoreversion
; Библиотеки Visual C++ (из installer\redist).
Source: "redist\*.dll"; DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#MyAppExe}"; Description: "{cm:LaunchProgram,{#MyAppName}}"; Flags: nowait postinstall skipifsilent