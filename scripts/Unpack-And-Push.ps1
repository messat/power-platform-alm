param(
    [string]$RepoPath = (Get-Location).Path,
    [Alias("FrontUiRepoPath")]
    [string]$SourceRepoPath = "",
    [string]$UploadsPath = "",
    [string]$ZipFileName = "",
    [string]$ZipPath = "",
    [string]$BranchName = "",
    [string]$CommitMessage = "",
    [switch]$CreatePullRequest,
    [string]$PullRequestTargetBranch = "develop",
    [string]$PullRequestTitle = "",
    [string]$PullRequestDescription = ""
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "CoreTools-Helpers.ps1")

function Get-NormalizedValue {
    param(
        [string]$Value
    )

    if ([string]::IsNullOrWhiteSpace($Value)) {
        return ""
    }

    return $Value.Trim().Trim('"')
}

function Resolve-SolutionZipPath {
    param(
        [string]$ExplicitZipPath,
        [string]$SourceRepoPath,
        [string]$ExplicitUploadsPath,
        [string]$ZipFileName
    )

    $explicitZipPath = Get-NormalizedValue -Value $ExplicitZipPath
    if (-not [string]::IsNullOrWhiteSpace($explicitZipPath)) {
        if (!(Test-Path $explicitZipPath)) {
            throw "Solution zip not found: $explicitZipPath"
        }

        return (Resolve-Path -Path $explicitZipPath).Path
    }

    $uploadsPath = Get-NormalizedValue -Value $ExplicitUploadsPath
    $sourceRepoPath = Get-NormalizedValue -Value $SourceRepoPath
    $zipFileName = Get-NormalizedValue -Value $ZipFileName

    if ([string]::IsNullOrWhiteSpace($uploadsPath) -and -not [string]::IsNullOrWhiteSpace($sourceRepoPath)) {
        $uploadsPath = Join-Path $sourceRepoPath "App_Data\Uploads"
    }

    if (-not [string]::IsNullOrWhiteSpace($uploadsPath)) {
        if (!(Test-Path $uploadsPath)) {
            throw "Uploads folder not found: $uploadsPath"
        }

        if (-not [string]::IsNullOrWhiteSpace($zipFileName)) {
            $candidateZipPath = Join-Path $uploadsPath $zipFileName
            if (!(Test-Path $candidateZipPath)) {
                throw "Solution zip not found in uploads folder: $candidateZipPath"
            }

            return (Resolve-Path -Path $candidateZipPath).Path
        }

        $latestZip = Get-ChildItem `
            -Path $uploadsPath `
            -Filter "*.zip" `
            -File `
            -ErrorAction SilentlyContinue |
            Sort-Object LastWriteTime -Descending |
            Select-Object -First 1 -ExpandProperty FullName

        if ($latestZip) {
            Write-Host "Using latest zip from uploads folder: $latestZip" -ForegroundColor Yellow
            return $latestZip
        }

        throw "No solution zip files were found in uploads folder: $uploadsPath"
    }

    $interactiveZipPath = (Read-Host "Enter full path to the exported solution zip").Trim('"')
    if (!(Test-Path $interactiveZipPath)) {
        throw "Solution zip not found: $interactiveZipPath"
    }

    return (Resolve-Path -Path $interactiveZipPath).Path
}

function Get-BranchRefName {
    param(
        [string]$BranchName
    )

    $normalizedBranchName = Get-NormalizedValue -Value $BranchName
    if ([string]::IsNullOrWhiteSpace($normalizedBranchName)) {
        throw "Branch name cannot be empty."
    }

    if ($normalizedBranchName -like "refs/heads/*") {
        return $normalizedBranchName
    }

    return "refs/heads/$normalizedBranchName"
}

function Get-AzureDevOpsRepositoryInfo {
    param(
        [string]$RemoteUrl
    )

    $normalizedRemoteUrl = Get-NormalizedValue -Value $RemoteUrl
    if ([string]::IsNullOrWhiteSpace($normalizedRemoteUrl)) {
        throw "Origin remote URL is empty."
    }

    $httpsMatch = [regex]::Match(
        $normalizedRemoteUrl,
        '^https://(?:[^@/]+@)?dev\.azure\.com/(?<Organization>[^/]+)/(?<Project>[^/]+)/_git/(?<Repository>.+)$'
    )

    if ($httpsMatch.Success) {
        $organizationSegment = $httpsMatch.Groups["Organization"].Value
        $projectSegment = $httpsMatch.Groups["Project"].Value
        $repositorySegment = $httpsMatch.Groups["Repository"].Value

        return [PSCustomObject]@{
            Organization    = [System.Uri]::UnescapeDataString($organizationSegment)
            Project         = [System.Uri]::UnescapeDataString($projectSegment)
            Repository      = [System.Uri]::UnescapeDataString($repositorySegment)
            OrganizationUrl = "https://dev.azure.com/$organizationSegment"
        }
    }

    $sshMatch = [regex]::Match(
        $normalizedRemoteUrl,
        '^git@ssh\.dev\.azure\.com:v3/(?<Organization>[^/]+)/(?<Project>[^/]+)/(?<Repository>.+)$'
    )

    if ($sshMatch.Success) {
        return [PSCustomObject]@{
            Organization    = $sshMatch.Groups["Organization"].Value
            Project         = $sshMatch.Groups["Project"].Value
            Repository      = $sshMatch.Groups["Repository"].Value
            OrganizationUrl = "https://dev.azure.com/$($sshMatch.Groups["Organization"].Value)"
        }
    }

    throw "Origin remote is not an Azure DevOps repository URL: $normalizedRemoteUrl"
}

function Ensure-AzureDevOpsCli {
    if (-not (Get-Command az -ErrorAction SilentlyContinue)) {
        throw "Azure CLI ('az') is required to create Azure DevOps pull requests."
    }

    az extension show --name azure-devops --only-show-errors *> $null
    if ($LASTEXITCODE -ne 0) {
        Write-Host "Installing Azure DevOps CLI extension..." -ForegroundColor Yellow
        az extension add --name azure-devops --only-show-errors

        if ($LASTEXITCODE -ne 0) {
            throw "Failed to install the Azure DevOps CLI extension. Install it manually with: az extension add -n azure-devops"
        }
    }
}

function Ensure-AzureDevOpsRepositoryAccess {
    param(
        [PSCustomObject]$RepositoryInfo
    )

    & az repos show `
        --org $RepositoryInfo.OrganizationUrl `
        --project $RepositoryInfo.Project `
        --repository $RepositoryInfo.Repository `
        --output none `
        --only-show-errors *> $null

    if ($LASTEXITCODE -ne 0) {
        throw "Azure DevOps authentication failed. Run 'az login', or 'az devops login --organization $($RepositoryInfo.OrganizationUrl)', or set the AZURE_DEVOPS_EXT_PAT environment variable before running this script again."
    }
}

function Get-AzureDevOpsPullRequestWebUrl {
    param(
        [string]$Organization,
        [string]$Project,
        [string]$Repository,
        [int]$PullRequestId
    )

    $organizationSegment = [System.Uri]::EscapeDataString($Organization)
    $projectSegment = [System.Uri]::EscapeDataString($Project)
    $repositorySegment = [System.Uri]::EscapeDataString($Repository)

    return "https://dev.azure.com/$organizationSegment/$projectSegment/_git/$repositorySegment/pullrequest/$PullRequestId"
}

function Ensure-AzureDevOpsPullRequest {
    param(
        [PSCustomObject]$RepositoryInfo,
        [string]$SourceBranch,
        [string]$TargetBranch,
        [string]$Title,
        [string]$Description
    )

    $sourceRef = Get-BranchRefName -BranchName $SourceBranch
    $targetRef = Get-BranchRefName -BranchName $TargetBranch

    if ($sourceRef -eq $targetRef) {
        throw "Source branch and target branch must be different to create a pull request."
    }

    Ensure-AzureDevOpsCli
    Ensure-AzureDevOpsRepositoryAccess -RepositoryInfo $RepositoryInfo

    Write-Host "Checking for an existing Azure DevOps pull request..." -ForegroundColor Cyan

    $existingPullRequestId = Get-NormalizedValue -Value (& az repos pr list `
        --org $RepositoryInfo.OrganizationUrl `
        --project $RepositoryInfo.Project `
        --repository $RepositoryInfo.Repository `
        --source-branch $sourceRef `
        --target-branch $targetRef `
        --status active `
        --top 1 `
        --query "[0].pullRequestId" `
        --output tsv `
        --only-show-errors)

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to query Azure DevOps pull requests."
    }

    if (-not [string]::IsNullOrWhiteSpace($existingPullRequestId)) {
        Write-Host "Updating existing pull request #$existingPullRequestId for auto-complete..." -ForegroundColor Yellow

        $updatedPullRequestJson = & az repos pr update `
            --id $existingPullRequestId `
            --org $RepositoryInfo.OrganizationUrl `
            --title $Title `
            --description $Description `
            --auto-complete true `
            --output json `
            --only-show-errors

        if ($LASTEXITCODE -ne 0) {
            throw "Failed to update Azure DevOps pull request #$existingPullRequestId."
        }

        return ($updatedPullRequestJson | ConvertFrom-Json)
    }

    Write-Host "Creating Azure DevOps pull request targeting $TargetBranch..." -ForegroundColor Cyan

    $newPullRequestJson = & az repos pr create `
        --org $RepositoryInfo.OrganizationUrl `
        --project $RepositoryInfo.Project `
        --repository $RepositoryInfo.Repository `
        --source-branch $sourceRef `
        --target-branch $targetRef `
        --title $Title `
        --description $Description `
        --auto-complete true `
        --output json `
        --only-show-errors

    if ($LASTEXITCODE -ne 0) {
        throw "Failed to create the Azure DevOps pull request."
    }

    return ($newPullRequestJson | ConvertFrom-Json)
}

$RepoPath = Get-NormalizedValue -Value $RepoPath
$SourceRepoPath = Get-NormalizedValue -Value $SourceRepoPath
$UploadsPath = Get-NormalizedValue -Value $UploadsPath
$ZipFileName = Get-NormalizedValue -Value $ZipFileName
$ZipPath = Get-NormalizedValue -Value $ZipPath
$BranchName = Get-NormalizedValue -Value $BranchName
$CommitMessage = Get-NormalizedValue -Value $CommitMessage
$PullRequestTargetBranch = Get-NormalizedValue -Value $PullRequestTargetBranch
$PullRequestTitle = Get-NormalizedValue -Value $PullRequestTitle
$PullRequestDescription = Get-NormalizedValue -Value $PullRequestDescription

$shouldCreatePullRequest = $true
if ($PSBoundParameters.ContainsKey("CreatePullRequest")) {
    $shouldCreatePullRequest = [bool]$CreatePullRequest
}

if (!(Test-Path $RepoPath)) {
    throw "Repo path not found: $RepoPath"
}

$SolutionPackagerPath = Get-SolutionPackagerPath -RepoPath $RepoPath

Write-Host "=== Power Platform Unpack and Push ===" -ForegroundColor Cyan

if (!(Test-Path $SolutionPackagerPath)) {
    throw "SolutionPackager.exe not found at: $SolutionPackagerPath"
}

$zipPath = Resolve-SolutionZipPath `
    -ExplicitZipPath $ZipPath `
    -SourceRepoPath $SourceRepoPath `
    -ExplicitUploadsPath $UploadsPath `
    -ZipFileName $ZipFileName

Write-Host "Using solution zip: $zipPath" -ForegroundColor Cyan

# Auto-generate team folder name from zip file name
$teamFolder = [System.IO.Path]::GetFileNameWithoutExtension($zipPath)

# Remove ending version like _1_0_0_0
$teamFolder = $teamFolder -replace '[_-]\d+([_-]\d+)*$', ''

if ([string]::IsNullOrWhiteSpace($teamFolder)) {
    throw "Team folder name could not be derived from the zip file name."
}

# Auto-generate branch name from zip file name if not supplied
if ([string]::IsNullOrWhiteSpace($BranchName)) {
    $zipBaseName = [System.IO.Path]::GetFileNameWithoutExtension($zipPath).ToLower()

    # Remove ending version like _1_0_0_1
    $zipBaseName = $zipBaseName -replace '[_-]\d+([_-]\d+)*$', ''

    # Replace spaces/underscores with hyphens
    $safeName = $zipBaseName -replace '[ _]+', '-'

    # Remove anything odd except letters, numbers, and hyphens
    $safeName = $safeName -replace '[^a-z0-9\-]', ''

    $BranchName = "feature/$safeName"
}

$targetFolder = Join-Path $RepoPath "solutions\$teamFolder"

if (!(Test-Path $targetFolder)) {
    New-Item -ItemType Directory -Path $targetFolder -Force | Out-Null
    Write-Host "Created folder: $targetFolder" -ForegroundColor Yellow
}

Set-Location $RepoPath

Write-Host "Checking branch: $BranchName" -ForegroundColor Cyan

$branchExists = git branch --list $BranchName
if ($branchExists) {
    git checkout $BranchName
} else {
    git checkout -b $BranchName
}

if ($LASTEXITCODE -ne 0) {
    throw "Failed to create or switch branch."
}

Write-Host "Unpacking solution..." -ForegroundColor Cyan

$solutionPackagerRuntime = Get-RunnableSolutionPackager -ExecutablePath $SolutionPackagerPath

if ($solutionPackagerRuntime.StagingFolder) {
    Write-Host "Staging SolutionPackager into a temp folder to avoid the CoreTools telemetry path bug..." -ForegroundColor Yellow
}

try {
    & $solutionPackagerRuntime.ExecutablePath `
        /action:Extract `
        /zipfile:"$zipPath" `
        /folder:"$targetFolder" `
        /packagetype:Unmanaged `
        /allowWrite:Yes

    $packagerExitCode = $LASTEXITCODE
}
finally {
    Remove-StagedSolutionPackager -StagingFolder $solutionPackagerRuntime.StagingFolder
}

# Check whether unpack output actually exists
$solutionXmlPath = Join-Path $targetFolder "solution.xml"
$customizationsXmlPath = Join-Path $targetFolder "customizations.xml"
$hasFiles = (Test-Path $solutionXmlPath) -or (Test-Path $customizationsXmlPath) -or ((Get-ChildItem $targetFolder -Recurse -File -ErrorAction SilentlyContinue | Measure-Object).Count -gt 0)

if ($packagerExitCode -ne 0) {
    if ($hasFiles) {
        Write-Host "SolutionPackager returned a non-zero exit code, but unpack output exists. Continuing..." -ForegroundColor Yellow
    }
    else {
        throw "Solution unpack failed."
    }
}

Write-Host "Running git add..." -ForegroundColor Cyan
git add .

if ($LASTEXITCODE -ne 0) {
    throw "git add failed."
}

if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
    $CommitMessage = Read-Host "Enter commit message"
    if ([string]::IsNullOrWhiteSpace($CommitMessage)) {
        $CommitMessage = "Updated unpacked Power Platform solution for $teamFolder"
    }
}

Write-Host "Committing..." -ForegroundColor Cyan
git commit -m "$CommitMessage"

if ($LASTEXITCODE -ne 0) {
    Write-Host "Nothing committed, or git commit failed." -ForegroundColor Yellow
}

Write-Host "Pushing..." -ForegroundColor Cyan

$currentBranch = Get-NormalizedValue -Value (git branch --show-current)

# Temporarily allow the upstream check to fail quietly
$previousErrorActionPreference = $ErrorActionPreference
$ErrorActionPreference = "Continue"

git rev-parse --abbrev-ref --symbolic-full-name "@{u}" *> $null
$hasUpstream = ($LASTEXITCODE -eq 0)

$ErrorActionPreference = $previousErrorActionPreference

if (-not $hasUpstream) {
    Write-Host "No upstream branch found. Setting upstream..." -ForegroundColor Yellow
    git push --set-upstream origin $currentBranch
} else {
    git push
}

if ($LASTEXITCODE -ne 0) {
    throw "git push failed."
}

$pullRequest = $null
$pullRequestWebUrl = ""

if ($shouldCreatePullRequest) {
    $originRemoteUrl = Get-NormalizedValue -Value (git remote get-url origin)
    if ($LASTEXITCODE -ne 0 -or [string]::IsNullOrWhiteSpace($originRemoteUrl)) {
        throw "Failed to resolve the origin remote URL."
    }

    $azureDevOpsRepositoryInfo = Get-AzureDevOpsRepositoryInfo -RemoteUrl $originRemoteUrl

    if ([string]::IsNullOrWhiteSpace($PullRequestTitle)) {
        $PullRequestTitle = $CommitMessage
    }

    if ([string]::IsNullOrWhiteSpace($PullRequestDescription)) {
        $PullRequestDescription = "Automated pull request created by Unpack-And-Push.ps1 after unpacking solution '$teamFolder'."
    }

    $pullRequest = Ensure-AzureDevOpsPullRequest `
        -RepositoryInfo $azureDevOpsRepositoryInfo `
        -SourceBranch $currentBranch `
        -TargetBranch $PullRequestTargetBranch `
        -Title $PullRequestTitle `
        -Description $PullRequestDescription

    $pullRequestWebUrl = Get-AzureDevOpsPullRequestWebUrl `
        -Organization $azureDevOpsRepositoryInfo.Organization `
        -Project $azureDevOpsRepositoryInfo.Project `
        -Repository $azureDevOpsRepositoryInfo.Repository `
        -PullRequestId $pullRequest.pullRequestId
}
else {
    Write-Host "Skipping pull request creation because -CreatePullRequest:`$false was supplied." -ForegroundColor Yellow
}

Write-Host "Done." -ForegroundColor Green
Write-Host "Solution unpacked to: $targetFolder" -ForegroundColor Green
Write-Host "Branch used: $currentBranch" -ForegroundColor Green

if ($pullRequest) {
    Write-Host "Pull request set to auto-complete into ${PullRequestTargetBranch}: #$($pullRequest.pullRequestId)" -ForegroundColor Green
    Write-Host "Pull request URL: $pullRequestWebUrl" -ForegroundColor Green
}