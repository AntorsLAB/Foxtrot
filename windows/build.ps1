param(
    [string]$ProjectDirectory = (Join-Path $PSScriptRoot 'build-project'),
    [string]$OutputDirectory = (Join-Path $PSScriptRoot 'dist'),
    [string]$InstallerCompiler = '',
    [switch]$SkipInstaller
)
$ErrorActionPreference = 'Stop'
if ($env:OS -ne 'Windows_NT') { throw 'Eseguire questo script su Windows.' }
if (-not [Environment]::Is64BitOperatingSystem -or
    $env:PROCESSOR_ARCHITECTURE -eq 'ARM64' -or
    $env:PROCESSOR_ARCHITEW6432 -eq 'ARM64') {
    throw 'Questa versione si compila su Windows x64 (Intel/AMD), non ARM.'
}
$flutter = Get-Command flutter -ErrorAction SilentlyContinue
if (-not $flutter) {
    throw 'Flutter non trovato nel PATH. Vedi README.txt e flutter doctor -v.'
}
foreach ($tool in @('rustup', 'cargo')) {
    if (-not (Get-Command $tool -ErrorAction SilentlyContinue)) {
        throw "$tool non trovato. Installa Rust da https://rustup.rs e riapri PowerShell."
    }
}
function Invoke-Flutter {
    & $flutter.Source @args
    if ($LASTEXITCODE -ne 0) { throw "Flutter non riuscito: $($args -join ' ')" }
}
$project = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($ProjectDirectory)
$dist = $ExecutionContext.SessionState.Path.GetUnresolvedProviderPathFromPSPath($OutputDirectory)
if ($project -eq $dist -or $dist.StartsWith($project + '\', [StringComparison]::OrdinalIgnoreCase)) {
    throw 'La cartella di distribuzione deve essere esterna alla cartella di compilazione.'
}
if (Test-Path -LiteralPath $project) {
    # Never overwrite an unrelated project. Use a new folder for a fresh build.
    throw "Cartella di compilazione gia esistente: $project. Rinominala o scegli un nuovo -ProjectDirectory."
}
if (Test-Path -LiteralPath $dist) {
    throw "Cartella distribuzione gia esistente: $dist. Scegli un nuovo -OutputDirectory."
}

Invoke-Flutter --version
Invoke-Flutter create --platforms=windows --project-name=foxtrot --org=com.antorslab --no-pub $project
Push-Location -LiteralPath $project
try {
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'pubspec.yaml') -Destination 'pubspec.yaml'
    Copy-Item -Path (Join-Path $PSScriptRoot 'lib\*.dart') -Destination 'lib' -Force
    if (Test-Path -LiteralPath 'test\widget_test.dart') { Remove-Item -LiteralPath 'test\widget_test.dart' }
    if (-not (Test-Path -LiteralPath 'test')) { New-Item -ItemType Directory -Path 'test' | Out-Null }
    Copy-Item -Path (Join-Path $PSScriptRoot 'test\*.dart') -Destination 'test' -Force
    Copy-Item -LiteralPath (Join-Path $PSScriptRoot 'assets\foxtrot.ico') -Destination 'windows\runner\resources\app_icon.ico' -Force

    # Update Windows file metadata, keeping the generated runner and CMake intact.
    $rc = Join-Path $project 'windows\runner\Runner.rc'
    $content = [IO.File]::ReadAllText($rc)
    $content = $content.Replace('com.antorslab', 'AntorsLAB')
    $content = $content.Replace('"foxtrot"','"Foxtrot"')
    $content = $content.Replace('"Foxtrot.exe"','"foxtrot.exe"')
    [IO.File]::WriteAllText($rc, $content, [Text.UTF8Encoding]::new($false))
    # Keep the application title correct even if the optional geometry plugin fails.
    $native = Join-Path $project 'windows\runner\main.cpp'
    $cpp = [IO.File]::ReadAllText($native).Replace('L"foxtrot"', 'L"Foxtrot"')
    [IO.File]::WriteAllText($native, $cpp, [Text.UTF8Encoding]::new($false))

    # Forward hardware skip commands that arrive as Win32 application
    # commands rather than Flutter key events. No global keyboard hooks.
    $windowCpp = Join-Path $project 'windows\runner\flutter_window.cpp'
    $windowCode = [IO.File]::ReadAllText($windowCpp)
    $handlerAnchor = '// Give Flutter, including plugins, an opportunity to handle window messages.'
    if ([regex]::Matches($windowCode,[regex]::Escape($handlerAnchor)).Count -ne 1) {
        throw 'Runner Windows inatteso: impossibile installare il ponte per i tasti multimediali.'
    }
    $includes = @'
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <memory>
#include <string>

'@
    $hook = @'
if (flutter_controller_ && flutter_controller_->engine() &&
      message == WM_APPCOMMAND) {
    const int command = GET_APPCOMMAND_LPARAM(lparam);
    const char* action = nullptr;
    if (command == APPCOMMAND_MEDIA_NEXTTRACK) action = "next";
    if (command == APPCOMMAND_MEDIA_PREVIOUSTRACK) action = "previous";
    if (action) {
      flutter::MethodChannel<flutter::EncodableValue> channel(
          flutter_controller_->engine()->messenger(),
          "antorslab.foxtrot/windows-keys",
          &flutter::StandardMethodCodec::GetInstance());
      channel.InvokeMethod("skip", std::make_unique<flutter::EncodableValue>(
          std::string(action)));
      return TRUE;
    }
  }

'@
    $windowCode = $includes + "`n" + $windowCode.Replace($handlerAnchor, $hook + "`n  " + $handlerAnchor)
    [IO.File]::WriteAllText($windowCpp,$windowCode,[Text.UTF8Encoding]::new($false))

    # In a freshly generated project flutter_lints is not retained by pubspec.
    # Remove the generated analysis_options include to avoid referencing an absent package.
    [IO.File]::WriteAllText((Join-Path $project 'analysis_options.yaml'), "analyzer:`n  exclude:`n    - build/**`n    - vendor/**`n")
    Invoke-Flutter pub get
    # Windows MediaPlayer may register its own SMTC session. Foxtrot must be
    # the only session responsible for advancing its Dart-side queue.
    # Work on a private copy only, never modify the shared Pub cache.
    $packageConfig = Get-Item -LiteralPath '.dart_tool\package_config.json'
    $config = Get-Content -LiteralPath $packageConfig.FullName -Raw | ConvertFrom-Json
    $audio = @($config.packages | Where-Object { $_.name -eq 'just_audio_windows' })
    if ($audio.Count -ne 1) { throw 'Dipendenza just_audio_windows non trovata.' }
    $baseUri = [Uri]::new($packageConfig.FullName)
    $sourceUri = [Uri]::new($baseUri, [string]$audio[0].rootUri)
    if (-not $sourceUri.IsFile) { throw 'Percorso plugin audio non locale.' }
    $source = $sourceUri.LocalPath
    $audioSpec = [IO.File]::ReadAllText((Join-Path $source 'pubspec.yaml'))
    if ($audioSpec -notmatch '(?m)^version:\s*0\.2\.4\s*$') { throw 'Versione plugin audio inattesa.' }
    $header = Join-Path $source 'windows\player.hpp'
    $code = [IO.File]::ReadAllText($header)
    $disabledPattern = 'mediaPlayer\.CommandManager\(\)\.IsEnabled\(false\)\s*;'
    if ($code -notmatch $disabledPattern) {
        $anchor = '(?m)^([ \t]*id[ \t]*=[ \t]*idx[ \t]*;)[ \t]*\r?$'
        if ([regex]::Matches($code,$anchor).Count -ne 1) {
            throw 'Sorgente plugin audio inattesa: impossibile applicare in sicurezza la correzione SMTC.'
        }
        $vendor = Join-Path $project 'vendor'
        New-Item -ItemType Directory -Path $vendor | Out-Null
        $local = Join-Path $vendor 'just_audio_windows'
        Copy-Item -LiteralPath $source -Destination $local -Recurse -Force
        $patched = [regex]::Replace($code,$anchor,'$1' + "`n    mediaPlayer.CommandManager().IsEnabled(false);")
        [IO.File]::WriteAllText((Join-Path $local 'windows\player.hpp'),$patched,[Text.UTF8Encoding]::new($false))
        [IO.File]::WriteAllText((Join-Path $project 'pubspec_overrides.yaml'),"dependency_overrides:`n  just_audio_windows:`n    path: vendor/just_audio_windows`n")
        Invoke-Flutter pub get
        Write-Host 'SMTC: sessione automatica del motore audio disattivata nella copia locale.'
    } else {
        Write-Host 'SMTC: sessione automatica del motore audio gia disattivata dal plugin.'
    }
    Invoke-Flutter analyze --no-fatal-infos
    Invoke-Flutter test
    $buildArgs = @('build', 'windows', '--release')
    if ($env:FOXTROT_RELEASE_REPO) {
        if ($env:FOXTROT_RELEASE_REPO -notmatch '^[A-Za-z0-9][A-Za-z0-9-]{0,38}/[A-Za-z0-9_.-]{1,100}$' -or
            $env:FOXTROT_RELEASE_REPO.EndsWith('/.') -or $env:FOXTROT_RELEASE_REPO.EndsWith('/..')) {
            throw 'FOXTROT_RELEASE_REPO non valido: usa owner/repository.'
        }
        $buildArgs += "--dart-define=FOXTROT_RELEASE_REPO=$env:FOXTROT_RELEASE_REPO"
    }
    if ($env:FOXTROT_DONATION_EMAIL) { $buildArgs += "--dart-define=FOXTROT_DONATION_EMAIL=$env:FOXTROT_DONATION_EMAIL" }
    Invoke-Flutter @buildArgs
    $lock = Join-Path $project 'pubspec.lock'
    if (-not (Test-Path -LiteralPath $lock)) { throw 'pubspec.lock mancante.' }
    $release = Join-Path $project 'build\windows\x64\runner\Release'
    foreach ($required in @('foxtrot.exe', 'flutter_windows.dll', 'data\app.so', 'data\flutter_assets')) {
        if (-not (Test-Path -LiteralPath (Join-Path $release $required))) {
            throw "File di runtime mancante: $required"
        }
    }
    New-Item -ItemType Directory -Path $dist | Out-Null
    $portable = Join-Path $dist 'Foxtrot-1.0.19-Windows-x64'
    Copy-Item -LiteralPath $release -Destination $portable -Recurse
    Copy-Item -LiteralPath $lock -Destination (Join-Path $dist 'pubspec.lock')
    Compress-Archive -LiteralPath $portable -DestinationPath "$portable.zip"
    Write-Host "Versione portatile: $portable"
    Write-Host "Archivio: $portable.zip"

    if (-not $SkipInstaller) {
        if (-not $InstallerCompiler) {
            $cmd = Get-Command ISCC.exe -ErrorAction SilentlyContinue
            if ($cmd) { $InstallerCompiler = $cmd.Source }
            else {
                $candidates = @(
                    (Join-Path ${env:ProgramFiles(x86)} 'Inno Setup 6\ISCC.exe'),
                    (Join-Path $env:LOCALAPPDATA 'Programs\Inno Setup 6\ISCC.exe')
                )
                $InstallerCompiler = $candidates | Where-Object { Test-Path -LiteralPath $_ } | Select-Object -First 1
            }
        }
        if ($InstallerCompiler) {
            & $InstallerCompiler "/DBuildDir=$portable" "/DOutputDir=$dist" (Join-Path $PSScriptRoot 'Foxtrot.iss')
            if ($LASTEXITCODE -ne 0) {
                Write-Warning 'Creazione installer non riuscita; la versione portatile rimane disponibile.'
            } else {
                Write-Host "Installer: $(Join-Path $dist 'Foxtrot-1.0.19-Windows-x64-Setup.exe')"
            }
        } else {
            Write-Host 'Inno Setup 6 non presente: creata solo la versione portatile.'
        }
    }
} finally {
    Pop-Location
}
