; InnoSetup script for FrierenVPN Windows installer
; Installs the Flutter app, frieren-service.exe, WinTUN driver, Windows Service, and URI handlers.

[Setup]
AppName=FrierenVPN
AppVersion=1.0.0
AppPublisher=FrierenVPN
DefaultDirName={autopf}\FrierenVPN
DefaultGroupName=FrierenVPN
OutputBaseFilename=FrierenVPN-Setup-x64
Compression=lzma2/ultra64
SolidCompression=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible

[Files]
Source: "..\..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\core\build\frieren-service.exe"; DestDir: "{app}\core"; Flags: ignoreversion
Source: "..\..\assets\geo\*"; DestDir: "{app}\geo"; Flags: ignoreversion

[Registry]
; Register frierenvpn:// deep-link
Root: HKCR; Subkey: "frierenvpn"; ValueType: string; ValueName: ""; ValueData: "URL:FrierenVPN Protocol"; Flags: uninsdeletekey
Root: HKCR; Subkey: "frierenvpn"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCR; Subkey: "frierenvpn\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\frieren_vpn.exe"" ""%1"""

; Register happ:// deep-link compatibility
Root: HKCR; Subkey: "happ"; ValueType: string; ValueName: ""; ValueData: "URL:Happ Protocol"; Flags: uninsdeletekey
Root: HKCR; Subkey: "happ"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCR; Subkey: "happ\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\frieren_vpn.exe"" ""%1"""

[Icons]
Name: "{group}\FrierenVPN"; Filename: "{app}\frieren_vpn.exe"
Name: "{commondesktop}\FrierenVPN"; Filename: "{app}\frieren_vpn.exe"

[Run]
Filename: "sc.exe"; Parameters: "create FrierenVpnService binPath= ""\""{app}\core\frieren-service.exe\"" -geodir \""{app}\geo\"""" start= auto DisplayName= ""FrierenVPN Core Service"""; Flags: runhidden
Filename: "sc.exe"; Parameters: "start FrierenVpnService"; Flags: runhidden
Filename: "{app}\frieren_vpn.exe"; Description: "Запустить FrierenVPN"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "sc.exe"; Parameters: "stop FrierenVpnService"; Flags: runhidden
Filename: "sc.exe"; Parameters: "delete FrierenVpnService"; Flags: runhidden
