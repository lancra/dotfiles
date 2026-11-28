#Requires -Modules powershell-yaml
using module ../software.psm1

[CmdletBinding()]
param()

$exportId = & "$env:BIN/software/get-export-id-from-path.ps1"

enum PackageTracking {
    # Represents a package tracked for initial installation and any updates.
    Full

    # Represents a package tracked for initial installation only.
    # Typically due to updates not being properly handled by winget.
    Partial

    # Represents an untracked package that is a dependency of other software.
    None
}

function New-ConfigPackage {
    [CmdletBinding()]
    param (
        [Parameter(Mandatory)]
        [string] $Id,

        [Parameter(Mandatory)]
        [string] $DisplayName,

        [Parameter(Mandatory)]
        [InstallationScope] $Scope
    )
    process {
        New-Object -TypeName PSObject -Property ([ordered]@{
            Id = $Id
            DisplayName = $DisplayName
            Scope = $Scope
            Category = 'Uncategorized'
            Tracking = [PackageTracking]::Full
        })
    }
}

$persistedPackages = & "$env:BIN/software/get-installation-definitions.ps1" -Export $exportId

$inMemoryPackages = @([InstallationScope]::Machine, [InstallationScope]::User) |
    ForEach-Object {
        $scope = $_

        # NOTE: The WinGet list command must be executed as non-elevated since it otherwise identifies some Microsoft Store
        #       applications as installed in both scopes rather than in the User scope.
        $lines = & gsudo --integrity medium pwsh -NoProfile -Command "winget list --scope $scope"
        & "$env:BIN/powershell/parse-table.ps1" -Line $lines |
            Where-Object -Property Source -NE '' |
            ForEach-Object {
                $_ |
                    Add-Member -MemberType NoteProperty -Name 'Scope' -Value $scope
                $_
            }
    } |
    Group-Object { "$($_.Id)@$($_.Source)" } |
    ForEach-Object {
        $scope = [InstallationScope]::Unset
        $_ |
            Select-Object -ExpandProperty Group |
            Select-Object -ExpandProperty Scope -Unique |
            ForEach-Object {
                $scope = $scope -bor $_
            }

        New-ConfigPackage -Id $_.Name -DisplayName $_.Group[0].Name -Scope $scope
    }

$ids = @()
$ids += $persistedPackages |
    Select-Object -ExpandProperty Id
$ids += $inMemoryPackages |
    Select-Object -ExpandProperty Id

$ids |
    Select-Object -Unique |
    ForEach-Object {
        $persistedPackage = $persistedPackages |
            Where-Object -Property Id -EQ $_
        $inMemoryPackage = $inMemoryPackages |
            Where-Object -Property Id -EQ $_

        if (-not $inMemoryPackage) {
            return
        }

        if ($persistedPackage) {
            $inMemoryPackage.DisplayName = $persistedPackage.DisplayName
            $inMemoryPackage.Category = $persistedPackage.Category
            $inMemoryPackage.Tracking = $persistedPackage.Tracking
        }

        $inMemoryPackage
    } |
    ForEach-Object {
        $id = [InstallationId]::new($_.Id, $exportId)
        $metadata = [ordered]@{
            DisplayName = $_.DisplayName
            Category = $_.Category
            Tracking = $_.Tracking
        }

        [Installation]::new($id, $metadata, $_.Scope)
    }
