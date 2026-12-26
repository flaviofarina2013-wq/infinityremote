param(
    [string]$Ffmpeg = '',
    [switch]$KeepBuild
)

$ErrorActionPreference = 'Stop'

$scriptDir = Split-Path -Parent $MyInvocation.MyCommand.Path
$runnerDir = (Resolve-Path (Join-Path $scriptDir '..\runner')).Path
$testDir = $scriptDir
$buildDir = Join-Path $env:TEMP 'InfinityRemoteNativeTests'
if (Test-Path $buildDir) {
    Remove-Item -Recurse -Force $buildDir
}
New-Item -ItemType Directory -Path $buildDir | Out-Null

function Find-VsDevCmd {
    $vswhere = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\Installer\vswhere.exe'
    if (Test-Path $vswhere) {
        $install = & $vswhere -latest -products '*' -requires Microsoft.VisualStudio.Component.VC.Tools.x86.x64 -property installationPath
        if ($install) {
            $candidate = Join-Path $install.Trim() 'Common7\Tools\VsDevCmd.bat'
            if (Test-Path $candidate) { return $candidate }
        }
    }
    $fallback = Join-Path ${env:ProgramFiles(x86)} 'Microsoft Visual Studio\2022\BuildTools\Common7\Tools\VsDevCmd.bat'
    if (Test-Path $fallback) { return $fallback }
    throw 'Visual Studio con gli strumenti C++ non trovato.'
}

if (-not $Ffmpeg) {
    $cmd = Get-Command ffmpeg -ErrorAction SilentlyContinue
    if ($cmd) { $Ffmpeg = $cmd.Source }
}
if (-not $Ffmpeg) {
    $winget = Join-Path $env:LOCALAPPDATA 'Microsoft\WinGet\Packages'
    if (Test-Path $winget) {
        $found = Get-ChildItem -Path $winget -Recurse -Filter ffmpeg.exe -ErrorAction SilentlyContinue | Select-Object -First 1
        if ($found) { $Ffmpeg = $found.FullName }
    }
}
if (-not $Ffmpeg -or -not (Test-Path $Ffmpeg)) {
    Write-Error 'ffmpeg non trovato. Passare il percorso con -Ffmpeg "C:\percorso\ffmpeg.exe".'
    exit 2
}

$vsDevCmd = Find-VsDevCmd
$buildScript = Join-Path $buildDir 'build.cmd'
$lines = @(
    '@echo off'
    "call `"$vsDevCmd`" -arch=x64 >nul"
    'if errorlevel 1 exit /b 1'
    "cd /d `"$buildDir`""
    "cl /nologo /std:c++17 /EHsc /W4 /I `"$runnerDir`" `"$testDir\video_queue_test.cpp`" /Fe:video_queue_test.exe"
    'if errorlevel 1 exit /b 1'
    "cl /nologo /std:c++17 /EHsc /W4 /I `"$runnerDir`" `"$testDir\video_decoder_test.cpp`" /Fe:video_decoder_test.exe"
    'if errorlevel 1 exit /b 1'
)
# Prove della pipeline GPU: usano gli stessi sorgenti dell'app.
$gpuSources = 'gpu_video_processor.cpp', 'mf_video_encoder.cpp', 'mf_video_decoder.cpp', 'gpu_video_view.cpp' |
    ForEach-Object { "`"$runnerDir\$_`"" }
$gpuLibs = 'd3d11 dxgi mfplat mfuuid mf ole32 oleaut32 strmiids winmm user32 gdi32'.Split(' ') |
    ForEach-Object { "$_.lib" }
$gpuTests = 'stream_logic_test', 'gpu_codec_test', 'gpu_view_test'
foreach ($test in $gpuTests) {
    $lines += "cl /nologo /MP /std:c++17 /EHsc /W4 /utf-8 /DNOMINMAX /I `"$runnerDir`" `"$testDir\$test.cpp`" $gpuSources /Fe:$test.exe /link $gpuLibs"
    $lines += 'if errorlevel 1 exit /b 1'
}
$lines += "cl /nologo /std:c++17 /EHsc /W4 /utf-8 /DNOMINMAX /I `"$runnerDir`" `"$testDir\session_tools_test.cpp`" `"$runnerDir\privacy_shield.cpp`" `"$runnerDir\whiteboard.cpp`" `"$runnerDir\system_info.cpp`" /Fe:session_tools_test.exe /link user32.lib gdi32.lib advapi32.lib ole32.lib shell32.lib iphlpapi.lib ws2_32.lib powrprof.lib psapi.lib"
$lines += 'if errorlevel 1 exit /b 1'
# La pipeline completa con ogni codec: le serve ffmpeg.
$lines += "cl /nologo /MP /std:c++17 /EHsc /W4 /utf-8 /DNOMINMAX /D_CRT_SECURE_NO_WARNINGS /I `"$runnerDir`" `"$testDir\codec_pipeline_test.cpp`" `"$runnerDir\video_pipeline.cpp`" $gpuSources /Fe:codec_pipeline_test.exe /link $gpuLibs"
$lines += 'if errorlevel 1 exit /b 1'
Set-Content -Path $buildScript -Value $lines -Encoding ASCII

$compile = Start-Process -FilePath 'cmd.exe' -ArgumentList @('/c', "`"$buildScript`"") -NoNewWindow -PassThru
# Non usare -Wait: attende anche i processi figli, e la telemetria di MSVC
# (vctip.exe) resta aperta per minuti dopo la fine della compilazione.
$null = $compile.Handle
$compile.WaitForExit()
if ($compile.ExitCode -ne 0) {
    Write-Error "Compilazione prove native fallita (EXIT $($compile.ExitCode))."
    exit 1
}

try {
    & (Join-Path $buildDir 'video_queue_test.exe')
    $queueExit = $LASTEXITCODE
    if ($queueExit -ne 0) {
        Write-Error "video_queue_test fallito (EXIT $queueExit)."
        exit 1
    }
    & (Join-Path $buildDir 'video_decoder_test.exe') $Ffmpeg
    $decoderExit = $LASTEXITCODE
    if ($decoderExit -ne 0) {
        Write-Error "video_decoder_test fallito (EXIT $decoderExit)."
        exit 1
    }
    foreach ($test in $gpuTests + 'session_tools_test') {
        & (Join-Path $buildDir "$test.exe")
        if ($LASTEXITCODE -ne 0) {
            Write-Error "$test fallito (EXIT $LASTEXITCODE)."
            exit 1
        }
    }
    & (Join-Path $buildDir 'codec_pipeline_test.exe') $Ffmpeg
    if ($LASTEXITCODE -ne 0) {
        Write-Error "codec_pipeline_test fallito (EXIT $LASTEXITCODE)."
        exit 1
    }
    Write-Output 'Prove native superate.'
    exit 0
}
finally {
    if (-not $KeepBuild) {
        Remove-Item -Recurse -Force $buildDir -ErrorAction SilentlyContinue
    }
}
