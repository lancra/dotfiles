<#
.SYNOPSIS
Manage Entity Framework Core migrations.

.DESCRIPTION
Provides a streamlined interface for the dotnet-ef global tool. Most executions
can be initiated by providing a single action, with others requiring an
additional name.

.PARAMETER Action
The action to execute.

.PARAMETER Name
The name of the migration.

.PARAMETER Path
The repository path.

.PARAMETER Project
The project containing the database migrations.

.PARAMETER StartupProject
The project used for migrations at run-time.

.PARAMETER BuildConfiguration
The configuration to use when executing a build.

.PARAMETER ConnectionVariable
The environment variable containing the database connection string.

.PARAMETER BundleDirectory
The artifacts relative path to the directory containing the bundle.

.PARAMETER IncludeBuild
Executes an application build prior to running the command.
#>
[CmdletBinding()]
param(
    [Parameter(Position = 0)]
    [ArgumentCompleter({
        $wordToComplete = $args[2]
        'add', 'apply', 'bundle', 'changes', 'context', 'help', 'list', 'remove', 'script' |
            Where-Object { $_ -like "$wordToComplete*" }
    })]
    [string] $Action,

    [Parameter(Position = 1)]
    [string] $Name,

    [Parameter()]
    [string] $Path = $PWD,

    [Parameter()]
    [string] $Project = 'src/Database',

    [Parameter()]
    [string] $StartupProject = 'tools/Migrator',

    [Parameter()]
    [string] $BuildConfiguration = 'Release',

    [Parameter()]
    [string] $ConnectionVariable = 'DATABASE_CONNECTION',

    [Parameter()]
    [string] $BundleDirectory = 'artifacts/database',

    [switch] $IncludeBuild
)

Set-StrictMode -Version Latest

function Show-ScriptMessage {
    [CmdletBinding(DefaultParameterSetName = 'Standard')]
    param(
        [Parameter(Mandatory)]
        [string] $Message,

        [Parameter(ParameterSetName = 'Warning')]
        [switch] $Warning,

        [Parameter(ParameterSetName = 'Critical')]
        [switch] $Critical
    )
    process {
        $textStyle = switch ($PSCmdlet.ParameterSetName) {
            'Warning' { $PSStyle.Foreground.BrightYellow }
            'Critical' { $PSStyle.Foreground.BrightRed }
            default { $PSStyle.Reset }
        }

        Write-Host ($textStyle + $Message + $PSStyle.Reset)
    }
}

$rootPath = (git -C $Path rev-parse --show-toplevel 2> $null) ?? $Path

$argumentsFileName = 'ef.args'
$configurationArgumentsPath = Join-Path -Path $rootPath -ChildPath '.config' -AdditionalChildPath $argumentsFileName
$rootArgumentsPath = Join-Path -Path $rootPath -ChildPath ".$argumentsFileName"
$argumentsFile = (Get-Item -Path $configurationArgumentsPath -ErrorAction SilentlyContinue) `
    ?? (Get-Item -Path $rootArgumentsPath -ErrorAction SilentlyContinue)
$arguments = $null -ne $argumentsFile ? (& $env:BIN/parse-key-values.ps1 -Path $argumentsFile.FullName) : @{}

$parameterDefinitionProperties = @(
    @{ Name = 'Name'; Expression = { $_.name }},
    @{ Name = 'Description'; Expression = { $_.description.Text }},
    @{ Name = 'DefaultValue'; Expression = { $_.defaultValue }},
    @{ Name = 'DirectoryValue'; Expression = { $arguments[$_.name] }},
    @{ Name = 'BoundValue'; Expression = { $PSBoundParameters[$_.name] } }
)
$parameterDefinitions = Get-Help -Name $MyInvocation.MyCommand.Source -Detailed |
    Select-Object -ExpandProperty 'parameters' |
    Select-Object -ExpandProperty 'parameter' |
    Select-Object -Property $parameterDefinitionProperties

$arguments.GetEnumerator() |
    ForEach-Object {
        $matchingParameterDefinition = $parameterDefinitions |
            Where-Object -Property Name -EQ $_.Key
        if (-not $matchingParameterDefinition) {
            $argumentsRelativePath = Resolve-Path -Path $argumentsFile -Relative -RelativeBasePath $rootPath
            $message = "The $($_.Key) argument in '$argumentsRelativePath' has no matching parameter and will be ignored."
            Show-ScriptMessage -Message $message -Warning
            return
        }

        if ($null -eq $matchingParameterDefinition.BoundValue -and
            $null -ne $matchingParameterDefinition.DirectoryValue) {
            Set-Variable -Name $_.Key -Value $matchingParameterDefinition.DirectoryValue -Scope Script
        }
    }

$projectPath = Join-Path -Path $rootPath -ChildPath $Project
$startupPath = -not [string]::IsNullOrEmpty($StartupProject) ? (Join-Path -Path $rootPath -ChildPath $StartupProject) : $null
$connection = [System.Environment]::GetEnvironmentVariable($ConnectionVariable)

function New-DotnetToolScript {
    [CmdletBinding()]
    [OutputType([scriptblock])]
    param(
        [Parameter(Mandatory)]
        [string] $Command,

        [Parameter()]
        [string] $Argument,

        [Parameter()]
        [string[]] $Option = @()
    )
    process {
        $toolCommand = "dotnet ef $Command"
        if ($Argument) {
            $toolCommand += " $Argument"
        }

        $segments = @(
            $toolCommand,
            "--configuration '$BuildConfiguration'",
            "--project '$projectPath'"
        )

        if ($startupPath) {
            $segments += "--startup-project '$startupPath'"
        }

        if (-not $IncludeBuild) {
            $segments += '--no-build'
        }

        $segments += $Option
        [scriptblock]::Create($segments -join ' ')
    }
}

function Invoke-DotnetTool {
    [CmdletBinding()]
    param(
        [Parameter(Mandatory)]
        [string[]] $Command,

        [Parameter()]
        [string[]] $Argument = @(),

        [Parameter()]
        [string[]] $Option = @()
    )
    process {
        $dotnetArguments = [System.Collections.Generic.List[string]]::new()
        $dotnetArguments.Add('ef')
        $dotnetArguments.AddRange($Command)
        $dotnetArguments.AddRange($Argument)

        $dotnetArguments.AddRange([string[]]@('--configuration', $BuildConfiguration))
        $dotnetArguments.AddRange([string[]]@('--project', $projectPath))

        if ($startupPath) {
            $dotnetArguments.AddRange([string[]]@('--startup-project', $startupPath))
        }

        if (-not $IncludeBuild) {
            $dotnetArguments.Add('--no-build')
        }

        $dotnetArguments.AddRange($Option)

        Write-Verbose "Executing ``dotnet $dotnetArguments``"
        & dotnet @dotnetArguments
        exit $LASTEXITCODE
    }
}

$invalidKeyMessageFormat = "The provided '{0}' action is not supported."

function Show-ScriptHelp {
    [CmdletBinding()]
    param(
        [Parameter()]
        [string] $HelpAction
    )
    begin {
        $boldFormat = "$($PSStyle.Bold){0}$($PSStyle.BoldOff)"
        $underlineFormat = "$($PSStyle.Underline){0}$($PSStyle.UnderlineOff)"
    }
    process {
        $messageBuilder = [System.Text.StringBuilder]::new()

        if (-not $HelpAction) {
            $keyPaddingLength = ($parameterDefinitions |
                Select-Object -ExpandProperty Name |
                Measure-Object -Property Length -Maximum |
                Select-Object -ExpandProperty Maximum) + 1
            [void]$messageBuilder.AppendLine($underlineFormat -f 'ACTIONS')
            $actions.GetEnumerator() |
                ForEach-Object {
                    $actionKey = $boldFormat -f ($_.Key.PadRight($keyPaddingLength, ' '))
                    [void]$messageBuilder.AppendLine("  $actionKey $($_.Value.Description)")
                }

            [void]$messageBuilder.AppendLine()
            [void]$messageBuilder.AppendLine($underlineFormat -f 'PARAMETERS')
            $parameterDefinitions |
                ForEach-Object {
                    $parameterName = $boldFormat -f ($_.Name.PadRight($keyPaddingLength, ' '))
                    [void]$messageBuilder.AppendLine("  $parameterName $($_.Description)")
                }
        } else {
            $selectedHelpAction = $actions.GetEnumerator() |
                Where-Object -Property Key -EQ $HelpAction |
                Select-Object -ExpandProperty Value
            if (-not $selectedHelpAction) {
                Show-ScriptMessage -Message ($invalidKeyMessageFormat -f $HelpAction) -Critical
                return
            }

            [void]$messageBuilder.AppendLine($underlineFormat -f $HelpAction)
            $messageLines = [ordered]@{
                Description = $selectedHelpAction['Description']
            }

            if ($selectedHelpAction.ContainsKey('NameUsage')) {
                $messageLines['Name Usage'] = $selectedHelpAction['NameUsage']
                $messageLines['Name Required'] = $selectedHelpAction['NameRequired']
            }

            if ($selectedHelpAction.ContainsKey('ConnectionUsage')) {
                $messageLines['Connection Usage'] = $selectedHelpAction['ConnectionUsage']
                $messageLines['Connection Required'] = $selectedHelpAction['ConnectionRequired']
            }

            $keyPaddingLength = ($messageLines.GetEnumerator() |
                Select-Object -ExpandProperty Key |
                Measure-Object -Property Length -Maximum |
                Select-Object -ExpandProperty Maximum) + 1
            $messageLines.GetEnumerator() |
                ForEach-Object {
                    $keyDisplay = $boldFormat -f $_.Key
                    $keyPadding = ''.PadRight($keyPaddingLength - $_.Key.Length, ' ')
                    [void]$messageBuilder.AppendLine("  $keyDisplay$keyPadding $($_.Value)")
                }
        }

        Show-ScriptMessage -Message $messageBuilder.ToString()
    }
}

$actions = [ordered]@{
    add = @{
        Description = 'Adds a new migration.'
        NameRequired = $true
        NameUsage = 'The name of the migration to add.'
        ConnectionRequired = $false
        Invocation = {
            Invoke-DotnetTool -Command 'migrations', 'add' -Argument $Name
        }
    }
    apply = @{
        Description = 'Applies migrations to the database directly.'
        NameRequired = $false
        NameUsage = 'The name of the migration to apply.'
        ConnectionRequired = $true
        ConnectionUsage = 'The database connection to apply migrations to.'
        Invocation = {
            $dotnetToolArguments = @{
                Command = 'database', 'update'
            }

            if ($Name) {
                $dotnetToolArguments.Argument = $Name
            }

            if ($connection) {
                $dotnetToolArguments.Option = '--connection', $connection
            }

            Invoke-DotnetTool @dotnetToolArguments
        }
    }
    bundle = @{
        Description = 'Executes the bundle to apply migrations to the database.'
        NameRequired = $false
        NameUsage = 'The name of the migration to apply.'
        ConnectionRequired = $true
        ConnectionUsage = 'The database connection to apply migrations to.'
        Invocation = {
            $bundleDirectoryPath = [System.IO.Path]::GetFullPath($BundleDirectory, $rootPath)
            $bundleExecutable = "efbundle$($IsWindows ? '.exe' : '')"
            $bundlePath = Join-Path -Path $bundleDirectoryPath -ChildPath $bundleExecutable

            if (-not (Test-Path -Path $bundlePath -PathType Leaf)) {
                Show-ScriptMessage -Message "The migration bundle was not found at '$bundlePath'." -Critical
                exit 1
            }

            $bundleArguments = [System.Collections.Generic.List[string]]::new()

            if ($connection) {
                $bundleArguments.AddRange([string[]]@('--connection', $connection))
            }

            if ($Name) {
                $bundleArguments.Add($Name)
            }

            Write-Verbose "Executing ``$bundlePath $bundleArguments``"
            & $bundlePath @bundleArguments
            exit $LASTEXITCODE
        }
    }
    changes = @{
        Description = 'Checks for model changes not represented in a migration.'
        NameRequired = $false
        ConnectionRequired = $false
        Invocation = {
            Invoke-DotnetTool -Command 'migrations', 'has-pending-model-changes'
        }
    }
    context = @{
        Description = 'Displays information about the application database context.'
        NameRequired = $false
        ConnectionRequired = $false
        Invocation = {
            Invoke-DotnetTool -Command 'dbcontext', 'info'
        }
    }
    help = @{
        Description = 'Displays help messages for the script or for an action.'
        NameRequired = $false
        NameUsage = 'The action to view help for.'
        ConnectionRequired = $false
        Invocation = {
            Show-ScriptHelp -HelpAction $Name

            $exitCode = $Action ? 0 : 2
            exit $exitCode
        }
    }
    list = @{
        Description = 'Lists available migrations.'
        NameRequired = $false
        ConnectionRequired = $false
        ConnectionUsage = 'The database connection to list migrations from.'
        Invocation = {
            $dotnetToolArguments = @{
                Command = 'migrations', 'list'
            }

            if ($connection) {
                $dotnetToolArguments.Option = '--connection', $connection
            }

            Invoke-DotnetTool @dotnetToolArguments
        }
    }
    remove = @{
        Description = 'Removes the latest migration.'
        NameRequired = $false
        ConnectionRequired = $false
        Invocation = {
            Invoke-DotnetTool -Command 'migrations', 'remove'
        }
    }
    script = @{
        Description = 'Generates a script to apply migrations to the database.'
        NameRequired = $false
        NameUsage = 'The name of the latest migration to apply or a range of migrations in the format "<FROM>..<TO>".'
        ConnectionRequired = $false
        Invocation = {
            $dotnetToolArguments = @{
                Command = 'migrations', 'script'
                Option = '--idempotent'
            }

            if ($Name) {
                $rangeParts = $Name -split '\.\.', 2
                $dotnetToolArguments.Argument = if ($rangeParts.Count -eq 1) {
                    @('0', $rangeParts[0])
                } else {
                    $fromRangePart = $rangeParts[0] ? $rangeParts[0] : '0'
                    $rangeParts[1] ? @($fromRangePart, $rangeParts[1]) : @($fromRangePart)
                }
            }

            Invoke-DotnetTool @dotnetToolArguments
        }
    }
}

$actionKey = $Action ? $Action : 'help'
if (-not $actions.Contains($actionKey)) {
    Show-ScriptMessage -Message ($invalidKeyMessageFormat -f $Action) -Critical
    exit 1
}

$selectedAction = $actions[$actionKey]

$nameParameterDefinition = $parameterDefinitions |
    Where-Object -Property Name -EQ 'Name'
if ($selectedAction.NameRequired -and -not $Name) {
    Show-ScriptMessage -Message "Name is required for the $actionKey action." -Critical
    exit 1
} elseif ($nameParameterDefinition.BoundValue -and -not $selectedAction['NameUsage']) {
    Show-ScriptMessage -Message "Name is not used for the $actionKey action. The provided value '$Name' will be ignored." -Warning
}

$connectionVariableParameterDefinition = $parameterDefinitions |
    Where-Object -Property Name -EQ 'ConnectionVariable'
$connectionVariableParameterBound = $null -ne $connectionVariableParameterDefinition.BoundValue
$connectionVariableParameterProvided = $connectionVariableParameterBound -or
    $null -ne $connectionVariableParameterDefinition.DirectoryValue
$connectionEmptyMessageSuffix = "but the '$ConnectionVariable' environment variable does not have a value set"
if ($selectedAction.ConnectionRequired -and -not $connection) {
    $baseMessage = "ConnectionVariable is required for the $actionKey action"
    $message = -not $ConnectionVariable `
        ? "$baseMessage." `
        : "$baseMessage $connectionEmptyMessageSuffix."
    Show-ScriptMessage -Message $message -Critical
    exit 1
} elseif ($connectionVariableParameterProvided -and -not $connection -and $null -ne $selectedAction['ConnectionUsage']) {
    Show-ScriptMessage -Message "ConnectionVariable provided $connectionEmptyMessageSuffix." -Warning
} elseif ($connectionVariableParameterBound -and -not $selectedAction['ConnectionUsage']) {
    $message = "ConnectionVariable is not used for the $Action action. The provided value '$ConnectionVariable' will be ignored."
    Show-ScriptMessage -Message $message -Warning
}

& $selectedAction.Invocation
