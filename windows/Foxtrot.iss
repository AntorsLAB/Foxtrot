#ifndef BuildDir
  #error Define BuildDir with the complete Flutter release directory.
#endif
#ifndef OutputDir
  #error Define OutputDir for the resulting setup.
#endif

[Setup]
AppId=AntorsLAB.Foxtrot
AppName=Foxtrot
AppVersion=1.0.19
AppVerName=Foxtrot 1.0.19
AppPublisher=AntorsLAB
DefaultDirName={autopf}\AntorsLAB\Foxtrot
DefaultGroupName=Foxtrot
DisableProgramGroupPage=yes
PrivilegesRequired=admin
ArchitecturesAllowed=x64compatible
ArchitecturesInstallIn64BitMode=x64compatible
MinVersion=10.0.17763
OutputDir={#OutputDir}
OutputBaseFilename=Foxtrot-1.0.19-Windows-x64-Setup
SetupIconFile=assets\foxtrot.ico
UninstallDisplayIcon={app}\foxtrot.exe
Compression=lzma2
SolidCompression=yes
WizardStyle=modern

[Languages]
Name: "italian"; MessagesFile: "compiler:Languages\Italian.isl"

[Tasks]
Name: "desktopicon"; Description: "Crea un collegamento sul desktop"; Flags: unchecked

[Files]
Source: "{#BuildDir}\*"; DestDir: "{app}"; Flags: ignoreversion recursesubdirs createallsubdirs

[Icons]
Name: "{autoprograms}\Foxtrot"; Filename: "{app}\foxtrot.exe"
Name: "{autodesktop}\Foxtrot"; Filename: "{app}\foxtrot.exe"; Tasks: desktopicon

[Run]
Filename: "{app}\foxtrot.exe"; Description: "Avvia Foxtrot"; Flags: nowait postinstall skipifsilent
