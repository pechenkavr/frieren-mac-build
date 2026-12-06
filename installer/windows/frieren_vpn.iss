; InnoSetup script for FrierenVPN App Windows installer
; Installs the Flutter app, frieren-service.exe, WinTUN driver, Windows Service, and URI handlers.

#ifndef MyAppVersion
  #define MyAppVersion "1.0.0-beta"
#endif

[Setup]
AppName=FrierenVPN App
AppVersion={#MyAppVersion}
AppPublisher=FrierenVPN
DefaultDirName={autopf}\FrierenVPN App
DefaultGroupName=FrierenVPN App
OutputBaseFilename=FrierenVPN-App-Setup-{#MyAppVersion}-x64
Compression=lzma2/ultra64
SolidCompression=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\..\app\assets\icons\app_icon.ico

[Files]
Source: "..\..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\core\build\frieren-service.exe"; DestDir: "{app}\core"; Flags: ignoreversion
Source: "..\..\core\build\wintun.dll"; DestDir: "{app}\core"; Flags: ignoreversion
Source: "..\..\assets\geo\*"; DestDir: "{app}\geo"; Flags: ignoreversion skipifsourcedoesntexist

[Registry]
; Register frierenvpn:// deep-link
Root: HKCR; Subkey: "frierenvpn"; ValueType: string; ValueName: ""; ValueData: "URL:FrierenVPN App Protocol"; Flags: uninsdeletekey
Root: HKCR; Subkey: "frierenvpn"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCR; Subkey: "frierenvpn\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\frieren_vpn.exe"" ""%1"""

; Register happ:// deep-link compatibility
Root: HKCR; Subkey: "happ"; ValueType: string; ValueName: ""; ValueData: "URL:Happ Protocol"; Flags: uninsdeletekey
Root: HKCR; Subkey: "happ"; ValueType: string; ValueName: "URL Protocol"; ValueData: ""
Root: HKCR; Subkey: "happ\shell\open\command"; ValueType: string; ValueName: ""; ValueData: """{app}\frieren_vpn.exe"" ""%1"""

[Icons]
Name: "{group}\FrierenVPN App"; Filename: "{app}\frieren_vpn.exe"
Name: "{commondesktop}\FrierenVPN App"; Filename: "{app}\frieren_vpn.exe"

[Run]
Filename: "sc.exe"; Parameters: "create FrierenVpnService binPath= ""\""{app}\core\frieren-service.exe\"" -geodir \""{app}\geo\"""" start= auto DisplayName= ""FrierenVPN App Core Service"""; Flags: runhidden
Filename: "sc.exe"; Parameters: "start FrierenVpnService"; Flags: runhidden
Filename: "{app}\frieren_vpn.exe"; Description: "Запустить FrierenVPN App"; Flags: nowait postinstall skipifsilent

[UninstallRun]
Filename: "sc.exe"; Parameters: "stop FrierenVpnService"; Flags: runhidden
Filename: "sc.exe"; Parameters: "delete FrierenVpnService"; Flags: runhidden
