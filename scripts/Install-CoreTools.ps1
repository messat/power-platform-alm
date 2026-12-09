<#
.SYNOPSIS
    Installs the pinned version of SolutionPackager (Microsoft.CrmSdk.CoreTools) into tools/.

.EXAMPLE
    .\scripts\Install-CoreTools.ps1

.EXAMPLE
    .\scripts\Install-CoreTools.ps1 -Force
    Deletes and reinstalls the pinned version.
#>
param(
    [string]$RepoPath = (Split-Path $PSScriptRoot -Parent),
    [switch]$Force
)

$ErrorActionPreference = "Stop"

. (Join-Path $PSScriptRoot "CoreTools-Helpers.ps1")

Install-CoreTools -RepoPath $RepoPath -Force:$Force | Out-Null
