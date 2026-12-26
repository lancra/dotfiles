function TabExpansion2 {
    [CmdletBinding(DefaultParameterSetName = 'ScriptInputSet')]
    param(
        [Parameter(ParameterSetName = 'ScriptInputSet', Mandatory = $true, Position = 0)]
        [string] $inputScript,

        [Parameter(ParameterSetName = 'ScriptInputSet', Position = 1)]
        [int] $cursorColumn = $inputScript.Length,

        [Parameter(ParameterSetName = 'AstInputSet', Mandatory = $true, Position = 0)]
        [System.Management.Automation.Language.Ast] $ast,

        [Parameter(ParameterSetName = 'AstInputSet', Mandatory = $true, Position = 1)]
        [System.Management.Automation.Language.Token[]] $tokens,

        [Parameter(ParameterSetName = 'AstInputSet', Mandatory = $true, Position = 2)]
        [System.Management.Automation.Language.IScriptPosition] $positionOfCursor,

        [Parameter(ParameterSetName = 'ScriptInputSet', Position = 2)]
        [Parameter(ParameterSetName = 'AstInputSet', Position = 3)]
        [Hashtable] $options = $null
    )

    $environmentVariablePattern = '\$env:([A-Za-z0-9_]+)'
    if ($PSCmdlet.ParameterSetName -eq 'ScriptInputSet' -and $inputScript -match $environmentVariablePattern) {
        $variableName = $Matches[0]
        $variableValue = [System.Environment]::GetEnvironmentVariable($Matches[1])

        if ($variableValue -and [System.IO.Directory]::Exists($variableValue)) {
            $tokenIndex = $inputScript.IndexOf($variableName)
            $lengthDelta = $variableValue.Length - $variableName.Length

            # Expand $env:VAR to its real path so CompleteInput can resolve files and script parameters
            $expandedScript = $inputScript.Remove($tokenIndex, $variableName.Length).Insert($tokenIndex, $variableValue)
            $expandedCursor = $cursorColumn -gt $tokenIndex ? $cursorColumn + $lengthDelta : $cursorColumn

            $completionResult = [System.Management.Automation.CommandCompletion]::CompleteInput(
                $expandedScript,
                $expandedCursor,
                $options
            )

            if ($completionResult.CompletionMatches.Count -gt 0) {
                $isCompletingAfterPath = $completionResult.ReplacementIndex -gt ($tokenIndex + $variableValue.Length)

                if ($isCompletingAfterPath) {
                    # Shift the replacement window back to align with the unexpanded prompt
                    $completionResult.ReplacementIndex -= $lengthDelta
                    return $completionResult
                }

                # Completing the path itself: shrink replacement span back to the original token length
                $completionResult.ReplacementLength -= $lengthDelta

                # Match the expanded root path regardless of slash direction or surrounding quotes
                $escapedRoot = [regex]::Escape($variableValue.TrimEnd('\', '/')) -replace '(\\\\|/)', '[\\/]'
                $pathPrefixPattern = "^(?<quote>['`"]?)$escapedRoot(?<relative>.*)\k<quote>$"

                for ($i = 0; $i -lt $completionResult.CompletionMatches.Count; $i++) {
                    $match = $completionResult.CompletionMatches[$i]
                    if ($match.CompletionText -notmatch $pathPrefixPattern) {
                        continue
                    }

                    $isQuoted = $Matches['quote'].Length -gt 0
                    $relativePath = $Matches['relative'] -replace '\\', '/'
                    $completionResultType = $match.ResultType

                    if ($completionResultType -eq [System.Management.Automation.CompletionResultType]::ProviderContainer) {
                        if (-not $relativePath.EndsWith('/')) {
                            $relativePath += '/'
                        }

                        # Downgrade to ProviderItem so PSReadLine does not append a trailing '\' on Windows
                        $completionResultType = [System.Management.Automation.CompletionResultType]::ProviderItem
                    }

                    # Always use double quotes when quoting so PowerShell still expands $env:VAR
                    $newText = $isQuoted ? "`"$variableName$relativePath`"" : "$variableName$relativePath"

                    $completionResult.CompletionMatches[$i] = [System.Management.Automation.CompletionResult]::new(
                        $newText,
                        $match.ListItemText,
                        $completionResultType,
                        $match.ToolTip
                    )
                }

                return $completionResult
            }
        }
    }

    $completionResult = if ($PSCmdlet.ParameterSetName -eq 'ScriptInputSet') {
        [System.Management.Automation.CommandCompletion]::CompleteInput($inputScript, $cursorColumn, $options)
    } else {
        [System.Management.Automation.CommandCompletion]::CompleteInput($ast, $tokens, $positionOfCursor, $options)
    }

    # Append '/' immediately when completing the name of a directory-valued environment variable
    for ($i = 0; $i -lt $completionResult.CompletionMatches.Count; $i++) {
        $match = $completionResult.CompletionMatches[$i]
        if (
            $match.ResultType -eq [System.Management.Automation.CompletionResultType]::Variable -and
            $match.CompletionText -match "^$environmentVariablePattern`$"
        ) {
            $variableValue = [System.Environment]::GetEnvironmentVariable($Matches[1])
            if ($variableValue -and [System.IO.Directory]::Exists($variableValue)) {
                $completionResult.CompletionMatches[$i] = [System.Management.Automation.CompletionResult]::new(
                    "$($match.CompletionText)/",
                    $match.ListItemText,
                    $match.ResultType,
                    $match.ToolTip
                )
            }
        }
    }

    return $completionResult
}
