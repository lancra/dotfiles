using module ./software.psm1

[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [InstallationId] $Id
)

$machineManifestDirectory = & "$env:BIN/env/get-or-add-machine-directory.ps1" -Data
$machineManifestPath = "$machineManifestDirectory/software/installations.csv"

$scope = Get-Content -Path $machineManifestPath |
    ConvertFrom-Csv |
    Where-Object -Property Provider -EQ $Id.Provider |
    Where-Object -Property Export -EQ $Id.Export |
    Where-Object -Property Id -EQ $Id.Value |
    Select-Object -ExpandProperty Scope

return $scope ?? [InstallationScope]::Unset
