# Power Platform ALM

This is the source-control backend for **[Dynamics Workbench](https://github.com/messat/dynamics-workbench)**, a Blazor app for moving Power Platform solutions between Dataverse environments and source control.

The repo holds two things:

- **`solutions/`**: unpacked Power Platform solutions. Each solution is stored as readable XML instead of a zip file, so changes can be reviewed, compared and versioned.
- **`scripts/`**: the PowerShell scripts that Dynamics Workbench runs to unpack solutions into this repo and pack them back into importable zip files.

You don't normally run the scripts yourself. Dynamics Workbench calls them when you upload, browse or import a solution. They can still be run by hand (see [Running the scripts by hand](#running-the-scripts-by-hand)).

## Demo

<a href="https://www.youtube.com/watch?v=sxlTpkVnTCM"><img src="https://img.youtube.com/vi/sxlTpkVnTCM/maxresdefault.jpg" alt="Dynamics Workbench demo video" width="640"></a>

The video shows Dynamics Workbench using this repo: exporting a solution from an environment, unpacking and pushing it here, comparing versions in Solution Explorer, and importing it back into an environment.

## About this repository

This GitHub repository is a snapshot of the working repo, which lives in Azure DevOps. That's why the diagram and scripts refer to Azure DevOps branches and pull requests.

## How it works with Dynamics Workbench

```mermaid
flowchart LR
    ENV[("Dataverse<br/>environment")]

    subgraph WB["Dynamics Workbench"]
        TS["Tenant Solutions page<br/>export unmanaged zip"]
        HOME["Home page<br/>upload zip + commit message"]
        SE["Solution Explorer<br/>browse and compare versions"]
        IMP["Import dialog"]
    end

    subgraph ALM["Power Platform ALM (this repo)"]
        UNPACK["scripts/Unpack-And-Push.ps1"]
        PACK["scripts/Pack-Solution.ps1"]
        SOL[("solutions/<br/>one folder per solution")]
        SP["SolutionPackager<br/>(tools/)"]
    end

    ADO["Azure DevOps<br/>feature branch + PR into develop"]

    ENV -- "Web API export" --> TS
    TS --> HOME
    HOME -- "zip" --> UNPACK
    UNPACK -- "extract" --> SP
    SP --> SOL
    UNPACK -- "commit + push" --> ADO
    SOL -- "read files" --> SE
    SE --> IMP
    IMP -- "pick folder" --> PACK
    PACK -- "pack" --> SP
    PACK -- "zip" --> IMP
    IMP -- "Web API import" --> ENV
```

### 1. Getting a solution into source control

1. On the **Tenant Solutions** page, Dynamics Workbench lists the unmanaged solutions in the selected environment and exports one as a zip.
2. On the **Home** page you upload that zip and enter a commit message.
3. Dynamics Workbench saves the zip and runs `Unpack-And-Push.ps1` against this repo, which:
   - works out the solution name from the zip file name (version suffixes like `_1_0_0_0` are removed),
   - creates or switches to a `feature/<solution-name>` branch,
   - extracts the zip into `solutions/<solution-name>/` using SolutionPackager,
   - commits and pushes the branch,
   - opens (or updates) a pull request into `develop` with auto-complete turned on.

The script output is streamed back into the Workbench UI as it runs.

### 2. Browsing and comparing

The **Solution Explorer** page reads the folders under `solutions/` directly. You can open any component file and compare the same file across two solution versions (for example `V1DemoofApp` against `V3DemoofApp`).

### 3. Importing back into an environment

From the **Import** dialog you pick a solution folder and a target environment. Dynamics Workbench runs `Pack-Solution.ps1` to rebuild the zip from the folder, then imports it into the chosen environment through the Dataverse Web API and tracks the import job until it finishes.

## Repository structure

```text
power-platform-alm/
|-- scripts/
|   |-- Unpack-And-Push.ps1     unpack a zip into solutions/, commit, push, open a PR
|   |-- Pack-Solution.ps1       pack a folder from solutions/ back into a zip
|   |-- Install-CoreTools.ps1   install the pinned SolutionPackager version into tools/
|   `-- CoreTools-Helpers.ps1   shared helpers, including the pinned version
|-- solutions/
|   `-- <one folder per unpacked solution>
`-- tools/                      SolutionPackager (installed locally, not committed)
```

## Scripts

| Script | Called by Dynamics Workbench from | What it does |
|---|---|---|
| `Unpack-And-Push.ps1` | Home page upload (through the Workbench's `Invoke-AlmUnpack.ps1` wrapper) | Unpacks the zip into `solutions/`, commits to a feature branch, pushes and opens an Azure DevOps pull request |
| `Pack-Solution.ps1` | Solution Explorer and the Import dialog | Packs a solution folder into a Managed or Unmanaged zip, written to your `Downloads` folder |
| `Install-CoreTools.ps1` | Not called by the Workbench. Run it yourself after cloning (optional) | Downloads the pinned SolutionPackager version from nuget.org into `tools/`. Use `-Force` to reinstall |
| `CoreTools-Helpers.ps1` | Loaded by the scripts above | Holds the pinned CoreTools version, installs it automatically if it's missing, and copies SolutionPackager to a temp folder when the repo path contains `%` (works around a path bug in the CoreTools telemetry) |

## Setup

### Prerequisites

- Windows PowerShell 5.1 or later
- Git, signed in to the remote you push to
- [Azure CLI](https://learn.microsoft.com/cli/azure/install-azure-cli) with the `azure-devops` extension, only if you want pull requests created automatically (the script installs the extension if it is missing)

### 1. Clone the repo

```powershell
git clone https://github.com/messat/power-platform-alm.git
cd power-platform-alm
```

### 2. Install SolutionPackager

SolutionPackager comes from Microsoft's [Microsoft.CrmSdk.CoreTools](https://www.nuget.org/packages/Microsoft.CrmSdk.CoreTools) package. It isn't committed to the repo. Install it with:

```powershell
.\scripts\Install-CoreTools.ps1
```

This downloads the pinned version (currently 9.1.0.217) straight from nuget.org, checks it against the SHA-512 hash nuget.org publishes, and unpacks it into `tools/`. Nothing else needs installing first.

You can also skip this step. The first time Unpack or Pack runs, it installs SolutionPackager automatically if it's missing.

SolutionPackager is a .NET Framework program, so it only runs on Windows.

**Upgrading:** change `$CoreToolsVersion` and `$CoreToolsSha512` at the top of `scripts/CoreTools-Helpers.ps1`. Every machine moves to the new version the next time a script runs, and the old version folder is removed. To get the hash for a version (replace `9.1.0.217`):

```powershell
(Invoke-RestMethod (Invoke-RestMethod "https://api.nuget.org/v3/registration5-semver1/microsoft.crmsdk.coretools/9.1.0.217.json").catalogEntry).packageHash
```

### 3. Sign in for pull requests (optional)

```powershell
az login
```

You can also use `az devops login` or set the `AZURE_DEVOPS_EXT_PAT` environment variable.

### 4. Point Dynamics Workbench at this repo

From your [Dynamics Workbench](https://github.com/messat/dynamics-workbench) clone, store the full path of this repo with user-secrets:

```powershell
dotnet user-secrets set "AlmAutomation:RepositoryRoot" "C:\path\to\power-platform-alm" --project .\src\Dynamics365Workbench\Dynamics365Workbench.csproj
```

The other Workbench settings are covered in its [Setup](https://github.com/messat/dynamics-workbench#setup) section.

`UnpackScriptPath` and `PackScriptPath` already default to `scripts\Unpack-And-Push.ps1` and `scripts\Pack-Solution.ps1`, relative to that root.

## Running the scripts by hand

Run these from PowerShell in the repo root.

**Unpack a solution zip and push it:**

```powershell
.\scripts\Unpack-And-Push.ps1 -ZipPath "C:\path\to\MySolution_1_0_0_0.zip" -CommitMessage "Add MySolution"
```

Useful parameters:

| Parameter | Purpose |
|---|---|
| `-ZipPath` | Full path to the exported zip. If left out, you're asked for it |
| `-SourceRepoPath`, `-ZipFileName` | Find the zip in another app's `App_Data\Uploads` folder instead |
| `-BranchName` | Use a specific branch instead of `feature/<solution-name>` |
| `-CreatePullRequest:$false` | Skip the pull request step. Use this when the remote isn't Azure DevOps (for example GitHub) |
| `-PullRequestTargetBranch` | Target branch for the pull request (default `develop`) |

**Pack a solution folder back into a zip:**

```powershell
.\scripts\Pack-Solution.ps1
```

The script lists the folders in `solutions/`, asks which one to pack and whether it should be Managed or Unmanaged, then writes `<name>-packed.zip` to your `Downloads` folder.

## Working rules

- Only unpack **unmanaged** solutions exported from a development environment.
- Each solution gets its own `feature/<solution-name>` branch and is merged into `develop` through a pull request.
- Don't edit files under `solutions/` by hand. Change the solution in the environment, export it again and upload it through Dynamics Workbench so the history stays accurate.
