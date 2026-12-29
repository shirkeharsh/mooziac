#define MyAppName "Mooziac"
#define MyAppVersion "2.0.0"
#define MyAppPublisher "ThreeTen"
#define MyAppURL "https://mooziac.pages.dev"
#define MyAppExeName "Mooziac.exe"

[Setup]
AppId={{8F4B9C2A-3E1D-4A7B-9C5E-1D2E3F4A5B6C}
AppName={#MyAppName}
AppVersion={#MyAppVersion}
AppPublisher={#MyAppPublisher}
AppPublisherURL={#MyAppURL}
AppSupportURL={#MyAppURL}
AppUpdatesURL={#MyAppURL}
DefaultDirName={autopf}\{#MyAppName}
DefaultGroupName={#MyAppName}
AllowNoIcons=yes
OutputDir=Output
OutputBaseFilename=Mooziac-Setup-win-x64
SetupIconFile=..\Mooziac\Assets\AppIcon.ico
Compression=lzma2
SolidCompression=yes
WizardStyle=modern
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
PrivilegesRequired=admin

[Languages]
Name: "english"; MessagesFile: "compiler:Default.isl"

[Tasks]
Name: "desktopicon"; Description: "{cm:CreateDesktopIcon}"; GroupDescription: "{cm:AdditionalIcons}"; Flags: unchecked

[Files]
Source: "..\..\..\publish\{#MyAppExeName}"; DestDir: "{app}"; Flags: ignoreversion
Source: "..\..\..\publish\libmpv-2.dll"; DestDir: "{app}"; Flags: ignoreversion skipifsourcedoesntexist

[Icons]
Name: "{group}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"
Name: "{autodesktop}\{#MyAppName}"; Filename: "{app}\{#MyAppExeName}"; Tasks: desktopicon

[Run]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Mooziac Connect (TCP)"""; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Mooziac Connect (UDP Beacon)"""; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Mooziac Connect (TCP)"" dir=in action=allow protocol=TCP localport=47828 profile=private program=""{app}\{#MyAppExeName}"""; Flags: runhidden
Filename: "netsh"; Parameters: "advfirewall firewall add rule name=""Mooziac Connect (UDP Beacon)"" dir=in action=allow protocol=UDP localport=47829 profile=private program=""{app}\{#MyAppExeName}"""; Flags: runhidden
Filename: "{app}\{#MyAppExeName}"; Description: "{cm:LaunchProgram,{#StringChange(MyAppName, '&', '&&')}}"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Mooziac Connect (TCP)"""; Flags: runhidden; RunOnceId: "DelMooziacConnectTCP"
Filename: "netsh"; Parameters: "advfirewall firewall delete rule name=""Mooziac Connect (UDP Beacon)"""; Flags: runhidden; RunOnceId: "DelMooziacConnectUDP"
