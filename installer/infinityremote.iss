; Installer Windows per InfinityRemote PC: App PC Host + Server Rendez-Vous.
; Compilare con ISCC.exe (Inno Setup 6). Definire HostDir, ServerExe e OutDir se serve.

#ifndef AppVersion
  #define AppVersion "1.9.3"
#endif
#ifndef HostDir
  #define HostDir "..\pc_host_app\build\windows\x64\runner\Release"
#endif
#ifndef ServerExe
  #define ServerExe "..\rendezvous_server\target\release\rendezvous_server.exe"
#endif
#ifndef OutDir
  #define OutDir "..\dist"
#endif

[Setup]
AppId={{8C9E5B10-5C1C-4F0A-9D2B-1E2B3C4D5E6F}
AppName=InfinityRemote PC
AppVersion={#AppVersion}
AppVerName=InfinityRemote PC {#AppVersion}
AppPublisher=InfinityRemote
DefaultDirName={autopf}\InfinityRemote
DefaultGroupName=InfinityRemote
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
OutputDir={#OutDir}
OutputBaseFilename=InfinityRemote-PC-Setup-{#AppVersion}
SetupIconFile=..\pc_host_app\windows\runner\resources\app_icon.ico
UninstallDisplayIcon={app}\pc_host_app.exe
Compression=lzma2/max
SolidCompression=yes
WizardStyle=modern
SetupLogging=yes
DisableDirPage=auto

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "Crea icona sul Desktop"; GroupDescription: "Collegamenti:"; Flags: unchecked

[Files]
Source: "{#HostDir}\*"; DestDir: "{app}"; Excludes: "AVVIA_HOST.bat"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ServerExe}"; DestDir: "{app}\server"; Flags: ignoreversion

[Dirs]
Name: "{commonappdata}\InfinityRemote"; Permissions: users-modify

[Icons]
Name: "{group}\InfinityRemote PC (Host)"; Filename: "{app}\pc_host_app.exe"; WorkingDir: "{app}"
Name: "{group}\Server Rendez-vous"; Filename: "{app}\server\rendezvous_server.exe"; Parameters: "--db ""{commonappdata}\InfinityRemote\rendezvous_registry.tsv"""; WorkingDir: "{commonappdata}\InfinityRemote"
Name: "{group}\Disinstalla InfinityRemote"; Filename: "{uninstallexe}"
Name: "{autodesktop}\InfinityRemote PC"; Filename: "{app}\pc_host_app.exe"; WorkingDir: "{app}"; Tasks: desktopicon

[Run]
Filename: "{app}\pc_host_app.exe"; Description: "Avvia InfinityRemote PC"; Flags: nowait postinstall skipifsilent

[Code]
procedure ExecHidden(const Params: String);
var
  ResultCode: Integer;
begin
  Exec('netsh.exe', Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
end;

procedure AddFirewallRule(const Name, Rule: String);
begin
  ExecHidden('advfirewall firewall delete rule name="' + Name + '"');
  ExecHidden('advfirewall firewall add rule name="' + Name + '" ' + Rule);
end;

procedure CurStepChanged(CurStep: TSetupStep);
begin
  if CurStep = ssPostInstall then
  begin
    AddFirewallRule('InfinityRemote (UDP 21116)', 'dir=in action=allow protocol=UDP localport=21116 profile=any');
    AddFirewallRule('InfinityRemote PC Host', 'dir=in action=allow program="' + ExpandConstant('{app}\pc_host_app.exe') + '" profile=any enable=yes');
    AddFirewallRule('InfinityRemote Server', 'dir=in action=allow program="' + ExpandConstant('{app}\server\rendezvous_server.exe') + '" profile=any enable=yes');
  end;
end;

[UninstallRun]
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote (UDP 21116)"""; Flags: runhidden; RunOnceId: "FwUdpDel"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote PC Host"""; Flags: runhidden; RunOnceId: "FwHostDel"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote Server"""; Flags: runhidden; RunOnceId: "FwServerDel"
