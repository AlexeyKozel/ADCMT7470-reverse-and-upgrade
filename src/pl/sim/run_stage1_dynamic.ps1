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

$tests = @(
    @{
        name = 'submission_slot'
        top = 'tb_afe_submission_slot'
        snapshot = 'sim_submission_slot'
        sources = @(
            (Join-Path $rtlRoot 'afe_submission_slot.sv'),
            (Join-Path $PSScriptRoot 'tb_afe_submission_slot.sv')
        )
        passPattern = '(?m)^AFE_SUBMISSION_SLOT_SIM_PASS\b'
        failPattern = '(?m)^AFE_SUBMISSION_SLOT_SIM_FAIL\b'
    },
    @{
        name = 'protocol_raw_ring'
        top = 'tb_afe_protocol_raw_ring'
        snapshot = 'sim_protocol_raw_ring'
        sources = @(
            (Join-Path $rtlRoot 'afe_protocol_raw_ring.sv'),
            (Join-Path $PSScriptRoot 'tb_afe_protocol_raw_ring.sv')
        )
        passPattern = '(?m)^PASS afe_protocol_raw_ring\b'
        failPattern = '(?m)^FAIL afe_protocol_raw_ring\b'
    }
)

$runRoot = Join-Path ([IO.Path]::GetTempPath()) (
    'adcmt7470_plv2_stage1_' + [guid]::NewGuid().ToString('N')
)
New-Item -ItemType Directory -Path $runRoot | Out-Null

function Invoke-LoggedTool {
    param(
        [string]$Tool,
        [object[]]$Arguments,
        [string]$LogPath
    )

    $output = @(& $Tool @Arguments 2>&1)
    $toolExit = $LASTEXITCODE
    $output | Set-Content -LiteralPath $LogPath -Encoding utf8
    $output | ForEach-Object { Write-Host $_ }
    return $toolExit
}

$allPassed = $true

try {
    foreach ($test in $tests) {
        $testRoot = Join-Path $runRoot $test.name
        New-Item -ItemType Directory -Path $testRoot | Out-Null
        Push-Location -LiteralPath $testRoot
        try {
            Write-Host "=== $($test.name): xvlog ==="
            $xvlogExit = Invoke-LoggedTool `
                -Tool $tools.xvlog `
                -Arguments (@('-sv') + $test.sources) `
                -LogPath (Join-Path $testRoot 'xvlog.log')
            if ($xvlogExit -ne 0) {
                Write-Host "RESULT $($test.name) FAIL_XVLOG exit=$xvlogExit"
                $allPassed = $false
                continue
            }

            Write-Host "=== $($test.name): xelab ==="
            $xelabExit = Invoke-LoggedTool `
                -Tool $tools.xelab `
                -Arguments @($test.top, '-s', $test.snapshot) `
                -LogPath (Join-Path $testRoot 'xelab.log')
            if ($xelabExit -ne 0) {
                Write-Host "RESULT $($test.name) FAIL_XELAB exit=$xelabExit"
                $allPassed = $false
                continue
            }

            Write-Host "=== $($test.name): xsim ==="
            $xsimLog = Join-Path $testRoot 'xsim.log'
            $xsimExit = Invoke-LoggedTool `
                -Tool $tools.xsim `
                -Arguments @($test.snapshot, '-runall') `
                -LogPath $xsimLog
            $xsimText = Get-Content -Raw -LiteralPath $xsimLog
            $licenseBlocked = $xsimText.Contains(
                'Could not obtain the necessary license for Simulator.'
            )
            $passSeen = [regex]::IsMatch($xsimText, $test.passPattern)
            $failSeen = [regex]::IsMatch($xsimText, $test.failPattern)

            if ($licenseBlocked) {
                Write-Host (
                    "RESULT $($test.name) BLOCKED_BY_LICENSE " +
                    "xsim_exit=$xsimExit pass_marker=$passSeen"
                )
                $allPassed = $false
            } elseif (($xsimExit -ne 0) -or $failSeen -or (-not $passSeen)) {
                Write-Host (
                    "RESULT $($test.name) FAIL_XSIM " +
                    "exit=$xsimExit pass_marker=$passSeen fail_marker=$failSeen"
                )
                $allPassed = $false
            } else {
                Write-Host "RESULT $($test.name) PASS"
            }
        } finally {
            Pop-Location
        }
    }
} finally {
    Write-Host "WORK_DIR=$runRoot"
    if (-not $KeepWork) {
        $resolvedRun = [IO.Path]::GetFullPath($runRoot)
        $resolvedTemp = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
        if (-not $resolvedRun.StartsWith(
                $resolvedTemp,
                [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temp work directory: $resolvedRun"
        }
        Remove-Item -LiteralPath $resolvedRun -Recurse -Force
    }
}

if (-not $allPassed) {
    exit 1
}

exit 0
