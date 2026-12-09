# One-click installer for MoneyPrinterTurbo on Windows.
#
# Run it from a clone:          double-click install.bat, or: powershell -ExecutionPolicy Bypass -File install.ps1
# Or without cloning first:     powershell -ExecutionPolicy Bypass -c "irm https://raw.githubusercontent.com/RobinHegg/MoneyPrinterTurbo/main/install.ps1 | iex"
#
# It installs uv (if missing), Python 3.11 and the locked dependencies,
# creates config.toml, adds Desktop and Start menu shortcuts and starts the WebUI.
# FFmpeg comes with the imageio-ffmpeg dependency, so no system FFmpeg is needed.
#
# Parameters (also settable as environment variables):
#   -InstallDir PATH   Where to put the project when not run from a clone (MPT_INSTALL_DIR, default %USERPROFILE%\MoneyPrinterTurbo)
#   -Branch NAME       Branch to download (MPT_BRANCH, default main)
#   -Repo URL          Git repository to download (MPT_REPO)
#   -NoStart           Install only; do not start the WebUI (MPT_NO_START=1)

param(
    [string]$InstallDir = $(if ($env:MPT_INSTALL_DIR) { $env:MPT_INSTALL_DIR } else { Join-Path $env:USERPROFILE 'MoneyPrinterTurbo' }),
    [string]$Branch = $(if ($env:MPT_BRANCH) { $env:MPT_BRANCH } else { 'main' }),
    [string]$Repo = $(if ($env:MPT_REPO) { $env:MPT_REPO } else { 'https://github.com/RobinHegg/MoneyPrinterTurbo' }),
    [switch]$NoStart = ($env:MPT_NO_START -eq '1')
)

$ErrorActionPreference = 'Stop'
$ProgressPreference = 'SilentlyContinue'
[Net.ServicePointManager]::SecurityProtocol = [Net.ServicePointManager]::SecurityProtocol -bor [Net.SecurityProtocolType]::Tls12
$PythonVersion = '3.11'

function Info($msg) { Write-Host "==> $msg" -ForegroundColor Cyan }
function Warn($msg) { Write-Host "Warning: $msg" -ForegroundColor Yellow }
function Fail($msg) { Write-Host "Error: $msg" -ForegroundColor Red; exit 1 }
function Have($name) { [bool](Get-Command $name -ErrorAction SilentlyContinue) }
function Test-Project($dir) { $dir -and (Test-Path (Join-Path $dir 'pyproject.toml')) -and (Test-Path (Join-Path $dir 'webui\Main.py')) }
function Invoke-Native {
    param([string]$Exe, [string[]]$Arguments)
    & $Exe @Arguments
    if ($LASTEXITCODE -ne 0) { throw "$Exe $($Arguments -join ' ') failed with exit code $LASTEXITCODE" }
}

# 1. Find or fetch the project.
$ScriptDir = if ($PSScriptRoot) { $PSScriptRoot } else { $null }
if (Test-Project $ScriptDir) {
    $ProjectDir = $ScriptDir
    Info "Using the project in $ProjectDir"
} elseif (Test-Project $InstallDir) {
    $ProjectDir = $InstallDir
    Info "Found an existing install in $ProjectDir"
    if ((Test-Path (Join-Path $ProjectDir '.git')) -and (Have git)) {
        Info 'Updating it with git pull'
        & git -C $ProjectDir pull --ff-only
        if ($LASTEXITCODE -ne 0) { Warn 'git pull failed; continuing with the files already there.' }
    }
} else {
    $ProjectDir = $InstallDir
    if ((Test-Path $ProjectDir) -and (Get-ChildItem -Force $ProjectDir | Select-Object -First 1)) {
        Fail "$ProjectDir exists and is not a MoneyPrinterTurbo folder. Choose another one with -InstallDir."
    }
    Info "Downloading MoneyPrinterTurbo ($Branch) to $ProjectDir"
    if (Have git) {
        Invoke-Native git @('clone', '--depth', '1', '--branch', $Branch, $Repo, $ProjectDir)
    } else {
        $zip = Join-Path $env:TEMP "mpt-$([guid]::NewGuid()).zip"
        $unpack = Join-Path $env:TEMP "mpt-$([guid]::NewGuid())"
        Invoke-WebRequest -UseBasicParsing -Uri "$Repo/archive/refs/heads/$Branch.zip" -OutFile $zip
        Expand-Archive -Path $zip -DestinationPath $unpack
        $inner = Get-ChildItem $unpack | Select-Object -First 1
        New-Item -ItemType Directory -Force -Path $ProjectDir | Out-Null
        Get-ChildItem -Force $inner.FullName | Move-Item -Destination $ProjectDir
        Remove-Item -Recurse -Force $zip, $unpack
    }
}

$ProjectDir = (Resolve-Path $ProjectDir).Path
if ($ProjectDir -match '[^\x21-\x7E]') {
    Warn "The path '$ProjectDir' contains spaces or non-ASCII characters. Some video tools fail on such paths; if generation fails, install to a plain path such as C:\MoneyPrinterTurbo with -InstallDir."
}
Set-Location $ProjectDir

# 2. Install uv.
$uvDirs = @((Join-Path $env:USERPROFILE '.local\bin'), (Join-Path $env:USERPROFILE '.cargo\bin'))
if (-not (Have uv)) {
    foreach ($d in $uvDirs) { if (Test-Path (Join-Path $d 'uv.exe')) { $env:Path = "$d;$env:Path"; break } }
}
if (-not (Have uv)) {
    Info 'Installing uv (Python package manager)'
    Invoke-RestMethod https://astral.sh/uv/install.ps1 | Invoke-Expression
    $env:Path = ($uvDirs -join ';') + ";$env:Path"
    if (-not (Have uv)) { Fail 'uv was installed but cannot be found. Open a new PowerShell window and run this installer again.' }
}
Info "Using $(& uv --version)"

# 3. Python and dependencies.
Info "Installing Python $PythonVersion"
Invoke-Native uv @('python', 'install', $PythonVersion)

Info 'Installing dependencies (this can take a few minutes the first time)'
try {
    Invoke-Native uv @('sync', '--frozen', '--python', $PythonVersion)
} catch {
    Warn 'Locked install failed; retrying without the lock file.'
    Invoke-Native uv @('sync', '--python', $PythonVersion)
}

# 4. Configuration.
if (-not (Test-Path 'config.toml') -and (Test-Path 'config.example.toml')) {
    Copy-Item 'config.example.toml' 'config.toml'
    Info 'Created config.toml. Add your API keys in the WebUI under Basic Settings.'
}

# 5. Shortcuts.
$webui = Join-Path $ProjectDir 'webui.bat'
$icon = Join-Path $ProjectDir 'desktop\branding\icon.ico'
try {
    $shell = New-Object -ComObject WScript.Shell
    $places = @([Environment]::GetFolderPath('Desktop'), [Environment]::GetFolderPath('Programs'))
    foreach ($place in $places) {
        if (-not $place -or -not (Test-Path $place)) { continue }
        $lnk = $shell.CreateShortcut((Join-Path $place 'MoneyPrinterTurbo.lnk'))
        $lnk.TargetPath = $webui
        $lnk.WorkingDirectory = $ProjectDir
        if (Test-Path $icon) { $lnk.IconLocation = $icon }
        $lnk.Description = 'Start the MoneyPrinterTurbo WebUI'
        $lnk.Save()
    }
    Info 'Added MoneyPrinterTurbo shortcuts to the Desktop and Start menu'
} catch {
    Warn "Could not create shortcuts: $($_.Exception.Message)"
}

Write-Host ''
Info "MoneyPrinterTurbo is installed in $ProjectDir"
Write-Host '    Start the WebUI any time from the MoneyPrinterTurbo shortcut,'
Write-Host "    or run: `"$webui`""
Write-Host ''

if ($NoStart) { exit 0 }

Info 'Starting the WebUI (close this window or press Ctrl+C to stop)'
& cmd.exe /c "`"$webui`""
