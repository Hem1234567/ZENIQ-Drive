; ZENIQ Drive for Windows installer script (Inno Setup 6).
; Build: ISCC.exe installers\windows\zeniq_drive.iss
; The Flutter Windows release build must exist first:
;   cd apps\windows && flutter build windows --release

#define AppName "ZENIQ Drive"
#define AppVersion "1.0.0"
#define AppPublisher "ZENIQ Drive"
#define AppExe "zeniq_drive_windows.exe"
#define ReleaseDir "..\..\apps\windows\build\windows\x64\runner\Release"

[Setup]
AppId={{7E6B1D2C-4B7A-4D9B-9E0D-5B2A9C3F1A11}
AppName={#AppName}
AppVersion={#AppVersion}
AppVerName={#AppName} {#AppVersion}
AppPublisher={#AppPublisher}
DefaultDirName={autopf}\{#AppName}
DefaultGroupName={#AppName}
DisableProgramGroupPage=yes
OutputDir=output
OutputBaseFilename=ZENIQ-Drive-Windows-Setup
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin
UninstallDisplayIcon={app}\{#AppExe}
UninstallDisplayName={#AppName}
SetupLogging=yes

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "Create a desktop shortcut"; GroupDescription: "Shortcuts:"; Flags: unchecked

[Files]
Source: "{#ReleaseDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{group}\{#AppName}"; Filename: "{app}\{#AppExe}"
Name: "{group}\Uninstall {#AppName}"; Filename: "{uninstallexe}"
Name: "{autodesktop}\{#AppName}"; Filename: "{app}\{#AppExe}"; Tasks: desktopicon

[Run]
Filename: "{app}\{#AppExe}"; Description: "Start {#AppName}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "{sys}\taskkill.exe"; Parameters: "/IM {#AppExe} /F"; Flags: runhidden; RunOnceId: "StopZeniqDrive"

[Code]
// The app keeps settings, pairings and its certificate in the user's app data
// folder. The uninstaller leaves that folder in place unless the user removes
// it manually. This is stated in the README and SECURITY.md.
