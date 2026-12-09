# Pinned SolutionPackager version. When upgrading, change both values together.
# The hash is the SHA-512 that nuget.org publishes for this exact package.
$CoreToolsVersion = "9.1.0.217"
$CoreToolsSha512  = "xYQP6Fm/cZU+mD3W38bYHqK7pYR0OBZqqVvSdFl9AClu7vqOWPGg8KsFCM0GLF6g1QZaqv0EJ+itX5lmQz1ekw=="

function Get-CoreToolsFolder {
    param([Parameter(Mandatory = $true)][string]$RepoPath)

    Join-Path (Join-Path $RepoPath "tools") "microsoft.crmsdk.coretools.$CoreToolsVersion"
}

function Install-CoreTools {
    param(
        [Parameter(Mandatory = $true)][string]$RepoPath,
        [switch]$Force
    )

    $installFolder = Get-CoreToolsFolder -RepoPath $RepoPath
    $exePath = Join-Path $installFolder "content\bin\coretools\SolutionPackager.exe"

    if ((Test-Path $exePath) -and -not $Force) {
        Write-Host "SolutionPackager $CoreToolsVersion is already installed." -ForegroundColor Green
        return $exePath
    }

    $packageUrl   = "https://api.nuget.org/v3-flatcontainer/microsoft.crmsdk.coretools/$CoreToolsVersion/microsoft.crmsdk.coretools.$CoreToolsVersion.nupkg"
    $downloadPath = Join-Path ([System.IO.Path]::GetTempPath()) "microsoft.crmsdk.coretools.$CoreToolsVersion.zip"

    Write-Host "Downloading Microsoft.CrmSdk.CoreTools $CoreToolsVersion from nuget.org..." -ForegroundColor Cyan
    [Net.ServicePointManager]::SecurityProtocol = [Net.SecurityProtocolType]::Tls12
    $ProgressPreference = "SilentlyContinue"
    Invoke-WebRequest -Uri $packageUrl -OutFile $downloadPath -UseBasicParsing

    try {
        $stream = [System.IO.File]::OpenRead($downloadPath)
        try {
            $actualHash = [Convert]::ToBase64String([System.Security.Cryptography.SHA512]::Create().ComputeHash($stream))
        }
        finally {
            $stream.Dispose()
        }

        if ($actualHash -ne $CoreToolsSha512) {
            throw "Downloaded package does not match the pinned SHA-512 hash. Nothing was installed."
        }

        # Remove any other CoreTools versions so only the pinned one is ever used.
        $toolsRoot = Join-Path $RepoPath "tools"
        if (Test-Path $toolsRoot) {
            Get-ChildItem -Path $toolsRoot -Directory -Filter "microsoft.crmsdk.coretools.*" |
                Remove-Item -Recurse -Force
        }

        Expand-Archive -Path $downloadPath -DestinationPath $installFolder -Force
    }
    finally {
        Remove-Item -Path $downloadPath -Force -ErrorAction SilentlyContinue
    }

    if (!(Test-Path $exePath)) {
        throw "SolutionPackager.exe was not found after install: $exePath"
    }

    Write-Host "Installed SolutionPackager $CoreToolsVersion to $installFolder" -ForegroundColor Green
    return $exePath
}

function Get-SolutionPackagerPath {
    param([Parameter(Mandatory = $true)][string]$RepoPath)

    $exePath = Join-Path (Get-CoreToolsFolder -RepoPath $RepoPath) "content\bin\coretools\SolutionPackager.exe"

    if (!(Test-Path $exePath)) {
        Write-Host "SolutionPackager $CoreToolsVersion not found under tools. Installing it now..." -ForegroundColor Yellow
        $exePath = Install-CoreTools -RepoPath $RepoPath
    }

    return $exePath
}

function Get-RunnableSolutionPackager {
    param(
        [Parameter(Mandatory = $true)]
        [string]$ExecutablePath
    )

    if (!(Test-Path $ExecutablePath)) {
        throw "SolutionPackager.exe not found at: $ExecutablePath"
    }

    if ($ExecutablePath -notmatch "%") {
        return [PSCustomObject]@{
            ExecutablePath = $ExecutablePath
            StagingFolder  = $null
        }
    }

    $sourceFolder = Split-Path -Path $ExecutablePath -Parent
    $stagingFolder = Join-Path ([System.IO.Path]::GetTempPath()) ("PowerPlatformALM-CoreTools-" + [guid]::NewGuid().ToString("N"))

    New-Item -ItemType Directory -Path $stagingFolder -Force | Out-Null
    Copy-Item -Path (Join-Path $sourceFolder "*") -Destination $stagingFolder -Recurse -Force

    $stagedExecutablePath = Join-Path $stagingFolder (Split-Path -Path $ExecutablePath -Leaf)

    if (!(Test-Path $stagedExecutablePath)) {
        throw "Staged SolutionPackager.exe not found at: $stagedExecutablePath"
    }

    return [PSCustomObject]@{
        ExecutablePath = $stagedExecutablePath
        StagingFolder  = $stagingFolder
    }
}

function Remove-StagedSolutionPackager {
    param(
        [string]$StagingFolder
    )

    if (-not [string]::IsNullOrWhiteSpace($StagingFolder) -and (Test-Path $StagingFolder)) {
        Remove-Item -Path $StagingFolder -Recurse -Force -ErrorAction SilentlyContinue
    }
}
