; InnoSetup script for FrierenVPN App Windows installer
; Installs the Flutter app, frieren-service.exe, WinTUN driver, and URI handlers.

#ifndef MyAppVersion
  #define MyAppVersion "1.0.36"
#endif

[Setup]
AppName=FrierenVPN App
AppVersion={#MyAppVersion}
AppPublisher=FrierenVPN
DefaultDirName={autopf}\FrierenVPN App
DefaultGroupName=FrierenVPN App
UsePreviousAppDir=yes
UsePreviousGroup=yes
DisableWelcomePage=yes
DisableDirPage=auto
DisableProgramGroupPage=auto
DisableReadyPage=yes
OutputBaseFilename=FrierenVPN-App-Setup-{#MyAppVersion}-x64
Compression=lzma2/ultra64
SolidCompression=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
SetupIconFile=..\..\app\assets\icons\app_icon.ico
UninstallDisplayIcon={app}\frieren_vpn.exe
CloseApplications=yes
CloseApplicationsFilter=*.exe
RestartApplications=no

[Files]
Source: "..\..\app\build\windows\x64\runner\Release\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "..\..\core\build\frieren-service.exe"; DestDir: "{app}\core"; Flags: ignoreversion
Source: "..\..\core\build\wintun.dll"; DestDir: "{app}\core"; Flags: ignoreversion
Source: "..\..\core\build\sing-box.exe"; DestDir: "{app}\core"; Flags: ignoreversion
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
Filename: "sc.exe"; Parameters: "stop FrierenVpnService"; Flags: runhidden
Filename: "sc.exe"; Parameters: "delete FrierenVpnService"; Flags: runhidden
Filename: "{app}\frieren_vpn.exe"; Description: "Запустить FrierenVPN App"; Flags: nowait postinstall skipifsilent shellexec

[UninstallRun]
Filename: "taskkill.exe"; Parameters: "/F /IM frieren_vpn.exe /T"; Flags: runhidden
Filename: "taskkill.exe"; Parameters: "/F /IM frieren-service.exe /T"; Flags: runhidden
Filename: "taskkill.exe"; Parameters: "/F /IM sing-box.exe /T"; Flags: runhidden
Filename: "reg.exe"; Parameters: "add ""HKCU\Software\Microsoft\Windows\CurrentVersion\Internet Settings"" /v ProxyEnable /t REG_DWORD /d 0 /f"; Flags: runhidden
Filename: "route.exe"; Parameters: "delete 0.0.0.0 mask 128.0.0.0 172.29.0.2"; Flags: runhidden
Filename: "route.exe"; Parameters: "delete 128.0.0.0 mask 128.0.0.0 172.29.0.2"; Flags: runhidden
Filename: "sc.exe"; Parameters: "stop FrierenVpnService"; Flags: runhidden
Filename: "sc.exe"; Parameters: "delete FrierenVpnService"; Flags: runhidden

[Code]
function PrepareToInstall(var NeedsRestart: Boolean): String;
var
  ResultCode: Integer;
begin
  Exec('sc.exe', 'stop FrierenVpnService', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('sc.exe', 'delete FrierenVpnService', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('taskkill.exe', '/F /IM frieren-service.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('taskkill.exe', '/F /IM sing-box.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('taskkill.exe', '/F /IM frieren_vpn.exe /T', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('route.exe', 'delete 0.0.0.0 mask 128.0.0.0 172.29.0.2', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Exec('route.exe', 'delete 128.0.0.0 mask 128.0.0.0 172.29.0.2', '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := '';
end;
