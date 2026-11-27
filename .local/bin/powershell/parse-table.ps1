[CmdletBinding()]
param(
    [Parameter(Mandatory)]
    [string[]] $Line
)

$headerLine = @($Line)[0]
$separatorLine = @($Line)[1]

$number = 1
$headers = $headerLine.Split(' ', [System.StringSplitOptions]::RemoveEmptyEntries) |
    ForEach-Object {
        $column = [pscustomobject]@{
            Number = $number
            Name = $_
            StartColumnIndex = $headerLine.IndexOf($_)
        }

        $number++
        $column
    }

for ($i = 0; $i -lt $headers.Length; $i++) {
    $endIndex = $i -ne $headers.Length - 1 ? $headers[$i + 1].StartColumnIndex - 1 : $separatorLine.Length - 1
    $headers[$i] |
        Add-Member -MemberType NoteProperty -Name EndColumnIndex -Value $endIndex
}

$Line |
    Select-Object -Skip 2 |
    ForEach-Object {
        $recordLine = $_
        $record = [pscustomobject]@{}

        $headers |
            ForEach-Object {
                $value = ''
                if ($recordLine.Length -gt $_.StartColumnIndex) {
                    $valueLength = $_.EndColumnIndex -le $recordLine.Length - 1 `
                        ? $_.EndColumnIndex - $_.StartColumnIndex + 1 `
                        : $recordLine.Length - $_.StartColumnIndex
                    $value = $recordLine.Substring($_.StartColumnIndex, $valueLength).Trim()
                }

                $record |
                    Add-Member -MemberType NoteProperty -Name $_.Name -Value $value
            }

        $record
    }
