[CmdletBinding()]
param(
    [Parameter(Mandatory, ValueFromPipeline)]
    [string] $Command
)

if (-not (Get-Command -Name 'gsudo' -ErrorAction SilentlyContinue)) {
    $message = "$($PSStyle.Foreground.BrightRed)The gsudo executable is required. " +
        "Install it on Windows using ``winget install --exact --id 'gerardog.gsudo'``.$($PSStyle.Reset)"
    Write-Output $message
    exit 1
}

& gsudo --integrity medium pwsh -NoProfile -Command $Command
