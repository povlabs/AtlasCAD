# Test helper for tests/pipeline.cmake: runs tools/export.cmake while holding the
# destination open without delete sharing, so that replacing it must fail.
# The content is not modified. Exits with the exit code of the export.
param(
    [Parameter(Mandatory = $true)][string]$Destination,
    [Parameter(Mandatory = $true)][string]$CMake,
    [Parameter(Mandatory = $true)][string]$Program,
    [Parameter(Mandatory = $true)][string]$Script
)

$ErrorActionPreference = 'Stop'
$held = [IO.File]::Open($Destination, 'Open', 'Read', 'Read')
try {
    # Native stderr must not become a terminating PowerShell error.
    $ErrorActionPreference = 'Continue'
    & $CMake "-DPROGRAM=$Program" "-DOUTPUT=$Destination" -P $Script
    exit $LASTEXITCODE
} finally {
    $held.Close()
}
