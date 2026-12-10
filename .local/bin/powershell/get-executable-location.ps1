<#
.SYNOPSIS
Determines the file path for a file that can be executed by PowerShell.

.DESCRIPTION
Finds PowerShell commands matching the provided name that are aliases,
applications, or scripts. For any matching results, the Definition property
value is output.

.PARAMETER Name
The name of the executable to find.
#>
[CmdletBinding()]
[OutputType([string[]])]
param(
    [Parameter(Mandatory, ValueFromPipeline)]
    [string] $Name
)

Get-Command -Name $Name -Type Alias, Application, ExternalScript -ErrorAction SilentlyContinue |
    ForEach-Object {
        Resolve-Path -Path $_.Definition |
            Select-Object -ExpandProperty Path
    }
