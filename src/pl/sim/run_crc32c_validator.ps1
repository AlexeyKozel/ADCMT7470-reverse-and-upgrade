param(
    [string]$VivadoBin = $env:VIVADO_BIN,
    [switch]$KeepWork
)

$ErrorActionPreference = 'Stop'

if ([string]::IsNullOrWhiteSpace($VivadoBin)) {
    $xvlogCommand = Get-Command 'xvlog.bat' -ErrorAction SilentlyContinue
    if ($null -eq $xvlogCommand) {
        throw 'Pass -VivadoBin or set VIVADO_BIN to the Vivado bin directory.'
    }
    $VivadoBin = Split-Path -Parent $xvlogCommand.Source
}

$branchRoot = Split-Path -Parent $PSScriptRoot
$rtlRoot = Join-Path $branchRoot 'rtl'
$tools = @{
    xvlog = Join-Path $VivadoBin 'xvlog.bat'
    xelab = Join-Path $VivadoBin 'xelab.bat'
    xsim  = Join-Path $VivadoBin 'xsim.bat'
}

foreach ($entry in $tools.GetEnumerator()) {
    if (-not (Test-Path -LiteralPath $entry.Value -PathType Leaf)) {
        throw "Required tool is absent: $($entry.Key) = $($entry.Value)"
    }
}

$runRoot = Join-Path ([IO.Path]::GetTempPath()) (
    'adcmt7470_plv2_crc32c_' + [guid]::NewGuid().ToString('N')
)
New-Item -ItemType Directory -Path $runRoot | Out-Null

function Invoke-LoggedTool {
    param([string]$Tool, [object[]]$Arguments, [string]$LogPath)
    $output = @(& $Tool @Arguments 2>&1)
    $toolExit = $LASTEXITCODE
    $output | Set-Content -LiteralPath $LogPath -Encoding utf8
    $output | ForEach-Object { Write-Host $_ }
    return $toolExit
}

$passed = $false

try {
    Copy-Item -LiteralPath (
        Join-Path $PSScriptRoot 'afe_descriptor_crc32c_vectors.hex'
    ) -Destination (Join-Path $runRoot 'afe_descriptor_crc32c_vectors.hex')
    Push-Location -LiteralPath $runRoot
    try {
        $sources = @(
            (Join-Path $rtlRoot 'afe_crc32c_byte_stream.sv'),
            (Join-Path $rtlRoot 'afe_descriptor_crc32c_validator.sv'),
            (Join-Path $PSScriptRoot 'tb_afe_descriptor_crc32c_validator.sv')
        )
        $xvlogExit = Invoke-LoggedTool -Tool $tools.xvlog `
            -Arguments (@('-sv') + $sources) `
            -LogPath (Join-Path $runRoot 'xvlog.log')
        if ($xvlogExit -ne 0) {
            Write-Host "RESULT descriptor_crc32c FAIL_XVLOG exit=$xvlogExit"
            exit 1
        }

        $snapshot = 'sim_descriptor_crc32c_validator'
        $xelabExit = Invoke-LoggedTool -Tool $tools.xelab `
            -Arguments @('tb_afe_descriptor_crc32c_validator', '-s', $snapshot) `
            -LogPath (Join-Path $runRoot 'xelab.log')
        if ($xelabExit -ne 0) {
            Write-Host "RESULT descriptor_crc32c FAIL_XELAB exit=$xelabExit"
            exit 1
        }

        $xsimLog = Join-Path $runRoot 'xsim.log'
        $xsimExit = Invoke-LoggedTool -Tool $tools.xsim `
            -Arguments @($snapshot, '-runall') -LogPath $xsimLog
        $xsimText = Get-Content -Raw -LiteralPath $xsimLog
        $licenseBlocked = $xsimText.Contains(
            'Could not obtain the necessary license for Simulator.'
        )
        $passSeen = [regex]::IsMatch(
            $xsimText,
            '(?m)^AFE_DESCRIPTOR_CRC32C_SIM_PASS checks=[1-9][0-9]*\s*$'
        )
        $failSeen = [regex]::IsMatch(
            $xsimText,
            '(?m)^AFE_DESCRIPTOR_CRC32C_SIM_FAIL\b'
        )

        if ($licenseBlocked) {
            Write-Host (
                "RESULT descriptor_crc32c BLOCKED_BY_LICENSE " +
                "xsim_exit=$xsimExit pass_marker=$passSeen"
            )
        } elseif (($xsimExit -ne 0) -or $failSeen -or (-not $passSeen)) {
            Write-Host (
                "RESULT descriptor_crc32c FAIL_XSIM exit=$xsimExit " +
                "pass_marker=$passSeen fail_marker=$failSeen"
            )
        } else {
            Write-Host "RESULT descriptor_crc32c PASS"
            $passed = $true
        }
    } finally {
        Pop-Location
    }
} finally {
    Write-Host "WORK_DIR=$runRoot"
    if (-not $KeepWork) {
        $resolvedRun = [IO.Path]::GetFullPath($runRoot)
        $resolvedTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        if (-not $resolvedRun.StartsWith(
            $resolvedTemp, [StringComparison]::OrdinalIgnoreCase
        )) {
            throw "Refusing to remove non-temp work directory: $resolvedRun"
        }
        Remove-Item -LiteralPath $resolvedRun -Recurse -Force
    }
}

if (-not $passed) { exit 1 }
exit 0
