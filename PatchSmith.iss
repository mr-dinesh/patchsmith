; PatchSmith installer (Inno Setup 6.3 or newer)
; Build:  ISCC.exe PatchSmith.iss   ->   Output\PatchSmith-Setup-2.0.2.exe

#define AppName    "PatchSmith"
#define AppVersion "2.0.2"

[Setup]
; Never change AppId: it is how upgrades find the old install.
AppId={{6F0B7C1E-3A52-4D7B-9E1D-5B2C8A41F7D3}
AppName={#AppName}
AppVersion={#AppVersion}
AppPublisher=mr-dinesh
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
PrivilegesRequired=admin
MinVersion=10.0
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir=Output
OutputBaseFilename=PatchSmith-Setup-{#AppVersion}
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
SetupIconFile=src\patchsmith.ico
UninstallDisplayIcon={app}\patchsmith.ico
UninstallDisplayName={#AppName} {#AppVersion}
LicenseFile=src\LICENSE.txt
InfoBeforeFile=src\README.txt

[Dirs]
; Reports and logs. Created here, by the installer, so the folder is owned by an administrator.
Name: "{commonappdata}\PatchSmith"; Flags: uninsneveruninstall

[Tasks]
Name: "desktopicon"; Description: "Create a &desktop shortcut"; GroupDescription: "Shortcuts:"

[Files]
Source: "src\PatchSmith.ps1";     DestDir: "{app}"; Flags: ignoreversion
Source: "src\PatchSmith-GUI.ps1"; DestDir: "{app}"; Flags: ignoreversion
Source: "src\README.txt";       DestDir: "{app}"; Flags: ignoreversion isreadme
Source: "src\LICENSE.txt";      DestDir: "{app}"; Flags: ignoreversion
Source: "src\patchsmith.ico";   DestDir: "{app}"; Flags: ignoreversion

[Icons]
Name: "{group}\{#AppName}"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
  Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\PatchSmith-GUI.ps1"""; \
  WorkingDir: "{app}"; IconFilename: "{app}\patchsmith.ico"; Comment: "Check and install Windows and app updates"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
  Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\PatchSmith-GUI.ps1"""; \
  WorkingDir: "{app}"; IconFilename: "{app}\patchsmith.ico"; Tasks: desktopicon

[Run]
Filename: "{sys}\WindowsPowerShell\v1.0\powershell.exe"; \
  Parameters: "-NoProfile -ExecutionPolicy Bypass -WindowStyle Hidden -File ""{app}\PatchSmith-GUI.ps1"""; \
  WorkingDir: "{app}"; Description: "Open {#AppName} now"; Flags: postinstall nowait skipifsilent

