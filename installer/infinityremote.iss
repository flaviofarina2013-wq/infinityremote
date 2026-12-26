; Installer Windows per InfinityRemote PC: App PC Host + Server Rendez-Vous.
; Compilare con ISCC.exe (Inno Setup 6). Definire HostDir, ServerExe e OutDir se serve.

#ifndef AppVersion
  #define AppVersion "2.4.0"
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
UsedUserAreasWarning=no

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "Crea icona sul Desktop"; GroupDescription: "Collegamenti:"; Flags: unchecked
Name: "externalnet"; Description: "Consenti accesso da reti pubbliche o VPN (profilo Pubblico)"; GroupDescription: "Firewall di Windows:"; Flags: unchecked

[Files]
Source: "{#HostDir}\*"; DestDir: "{app}"; Excludes: "AVVIA_HOST.bat"; Flags: ignoreversion recursesubdirs createallsubdirs
Source: "{#ServerExe}"; DestDir: "{app}\server"; Flags: ignoreversion

[Registry]
; L'avvio con Windows lo decide l'app; disinstallando non deve restare.
Root: HKCU; Subkey: "Software\Microsoft\Windows\CurrentVersion\Run"; ValueType: none; ValueName: "InfinityRemote"; Flags: uninsdeletevalue dontcreatekey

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
var
  FwSetupFailed: Boolean;
  FwErrors: String;

{ Esegue netsh e controlla sia l'avvio sia il codice restituito.
  In caso di errore registra nel log del setup l'operazione fallita. }
function ExecNetsh(const Op, Params: String; var ResultCode: Integer): Boolean;
var
  Started: Boolean;
begin
  Started := Exec('netsh.exe', Params, '', SW_HIDE, ewWaitUntilTerminated, ResultCode);
  Result := Started and (ResultCode = 0);
  if not Result then
  begin
    FwSetupFailed := True;
    if FwErrors <> '' then
      FwErrors := FwErrors + #13#10;
    if not Started then
    begin
      FwErrors := FwErrors + '- ' + Op + ': impossibile avviare netsh.exe';
      Log('InfinityRemote: operazione firewall fallita (' + Op + '): impossibile avviare netsh.exe, codice ' + IntToStr(ResultCode));
    end
    else
    begin
      FwErrors := FwErrors + '- ' + Op + ': netsh.exe ha restituito il codice ' + IntToStr(ResultCode);
      Log('InfinityRemote: operazione firewall fallita (' + Op + '): codice ' + IntToStr(ResultCode));
    end;
  end;
end;

{ True se esiste una regola con il nome esatto indicato. }
function FirewallRuleExists(const Name: String): Boolean;
var
  ResultCode: Integer;
begin
  Result := Exec('netsh.exe', 'advfirewall firewall show rule name="' + Name + '"', '', SW_HIDE, ewWaitUntilTerminated, ResultCode)
    and (ResultCode = 0);
end;

{ Rimuove solo la regola con il nome esatto, se presente. }
procedure RemoveFirewallRuleIfExists(const Name: String);
var
  ResultCode: Integer;
begin
  if FirewallRuleExists(Name) then
    ExecNetsh('rimozione regola "' + Name + '"',
      'advfirewall firewall delete rule name="' + Name + '"', ResultCode);
end;

procedure AddFirewallRule(const Name, Rule: String);
var
  ResultCode: Integer;
begin
  RemoveFirewallRuleIfExists(Name);
  if ExecNetsh('aggiunta regola "' + Name + '"',
      'advfirewall firewall add rule name="' + Name + '" ' + Rule, ResultCode) then
  begin
    if not FirewallRuleExists(Name) then
    begin
      FwSetupFailed := True;
      if FwErrors <> '' then
        FwErrors := FwErrors + #13#10;
      FwErrors := FwErrors + '- verifica regola "' + Name + '": regola non trovata dopo l''aggiunta';
      Log('InfinityRemote: operazione firewall fallita (verifica regola "' + Name + '"): regola non trovata dopo l''aggiunta');
    end;
  end;
end;

procedure CurStepChanged(CurStep: TSetupStep);
var
  Profiles: String;
begin
  if CurStep = ssPostInstall then
  begin
    FwSetupFailed := False;
    FwErrors := '';

    { Reti pubbliche/VPN solo con scelta esplicita dell'utente. }
    if WizardIsTaskSelected('externalnet') then
      Profiles := 'domain,private,public'
    else
      Profiles := 'domain,private';

    { Regola generica delle versioni precedenti (porta 21116 per tutte le reti):
      non serve più, le regole sotto sono legate ai soli programmi. }
    RemoveFirewallRuleIfExists('InfinityRemote (UDP 21116)');

    AddFirewallRule('InfinityRemote PC Host',
      'dir=in action=allow protocol=UDP program="' + ExpandConstant('{app}\pc_host_app.exe') +
      '" profile=' + Profiles + ' enable=yes');
    AddFirewallRule('InfinityRemote Server',
      'dir=in action=allow protocol=UDP program="' + ExpandConstant('{app}\server\rendezvous_server.exe') +
      '" profile=' + Profiles + ' enable=yes');

    if FwSetupFailed then
    begin
      Log('InfinityRemote: configurazione firewall incompleta:' + #13#10 + FwErrors);
      if not WizardSilent then
        MsgBox('Le regole del firewall di Windows non sono state configurate completamente:' + #13#10#13#10 +
          FwErrors + #13#10#13#10 +
          'L''installazione è completata. InfinityRemote funziona in modalità LAN (stessa rete Wi-Fi/Ethernet). ' +
          'Per l''accesso da altri dispositivi o da fuori casa, esegui di nuovo l''installer come amministratore ' +
          'oppure aggiungi a mano le regole in ingresso UDP per pc_host_app.exe e per il server ' +
          '(rendezvous_server.exe) in Windows Defender Firewall.' + #13#10#13#10 +
          'I dettagli sono nel file di log del setup.', mbError, MB_OK);
    end;
  end;
end;

[UninstallRun]
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote (UDP 21116)"""; Flags: runhidden; RunOnceId: "FwUdpDel"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote PC Host"""; Flags: runhidden; RunOnceId: "FwHostDel"
Filename: "netsh.exe"; Parameters: "advfirewall firewall delete rule name=""InfinityRemote Server"""; Flags: runhidden; RunOnceId: "FwServerDel"
