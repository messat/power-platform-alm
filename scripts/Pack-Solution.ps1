param(
    [string]$RepoPath = (Split-Path $PSScriptRoot -Parent)
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "CoreTools-Helpers.ps1")

Write-Host "=== Power Platform Pack Solution ===" -ForegroundColor Cyan
Write-Host "Repo path: $RepoPath" -ForegroundColor Yellow

$solutionsPath = Join-Path $RepoPath "solutions"

if (!(Test-Path $solutionsPath)) {
    throw "Solutions folder not found: $solutionsPath"
}

$SolutionPackagerPath = Get-SolutionPackagerPath -RepoPath $RepoPath

Write-Host "SolutionPackager found at: $SolutionPackagerPath" -ForegroundColor Yellow

$solutionFolders = Get-ChildItem -Path $solutionsPath -Directory | Sort-Object Name

if (-not $solutionFolders -or $solutionFolders.Count -eq 0) {
    throw "No solution folders found under: $solutionsPath"
}

Write-Host ""
Write-Host "Available solution folders:" -ForegroundColor Cyan

for ($i = 0; $i -lt $solutionFolders.Count; $i++) {
    Write-Host "$($i + 1). $($solutionFolders[$i].Name)"
}

Write-Host ""
$choice = Read-Host "Enter the number of the solution folder to pack"

if (-not [int]::TryParse($choice, [ref]$null)) {
    throw "Invalid selection. Please enter a number."
}

$choiceIndex = [int]$choice - 1

if ($choiceIndex -lt 0 -or $choiceIndex -ge $solutionFolders.Count) {
    throw "Selection out of range."
}

$selectedFolder = $solutionFolders[$choiceIndex]
$selectedFolderPath = $selectedFolder.FullName
$solutionName = $selectedFolder.Name

$downloadsPath = [Environment]::GetFolderPath("UserProfile")
$downloadsPath = Join-Path $downloadsPath "Downloads"

$defaultZipName = "$solutionName-packed.zip"
$outputZipPath = Join-Path $downloadsPath $defaultZipName

Write-Host ""
Write-Host "Selected solution: $solutionName" -ForegroundColor Green
Write-Host "Source folder: $selectedFolderPath" -ForegroundColor Green
Write-Host "Output zip: $outputZipPath" -ForegroundColor Green

$packageType = Read-Host "Enter package type (Managed/Unmanaged). Press Enter for Unmanaged"
if ([string]::IsNullOrWhiteSpace($packageType)) {
    $packageType = "Unmanaged"
}

if ($packageType -ne "Managed" -and $packageType -ne "Unmanaged") {
    throw "Package type must be Managed or Unmanaged."
}

Write-Host ""
Write-Host "Packing solution..." -ForegroundColor Cyan

# Remove any old zip first so we know this run created a fresh one
if (Test-Path $outputZipPath) {
    Remove-Item $outputZipPath -Force
}

$solutionPackagerRuntime = Get-RunnableSolutionPackager -ExecutablePath $SolutionPackagerPath

if ($solutionPackagerRuntime.StagingFolder) {
    Write-Host "Staging SolutionPackager into a temp folder to avoid the CoreTools telemetry path bug..." -ForegroundColor Yellow
}

try {
    & $solutionPackagerRuntime.ExecutablePath `
        /action:Pack `
        /folder:"$selectedFolderPath" `
        /zipfile:"$outputZipPath" `
        /packagetype:$packageType

    $packagerExitCode = $LASTEXITCODE
}
finally {
    Remove-StagedSolutionPackager -StagingFolder $solutionPackagerRuntime.StagingFolder
}

# Check whether the zip was actually created
$zipCreated = Test-Path $outputZipPath
$zipHasContent = $false

if ($zipCreated) {
    $zipFile = Get-Item $outputZipPath
    $zipHasContent = $zipFile.Length -gt 0
}

if ($packagerExitCode -ne 0) {
    if ($zipCreated -and $zipHasContent) {
        Write-Host "SolutionPackager returned a non-zero exit code, but the zip was created successfully. Continuing..." -ForegroundColor Yellow
    }
    else {
        throw "Solution pack failed."
    }
}

Write-Host ""
Write-Host "Done." -ForegroundColor Green
Write-Host "Packed solution created at: $outputZipPath" -ForegroundColor Green