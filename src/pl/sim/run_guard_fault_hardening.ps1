param(
    [string]$VivadoBin = $env:VIVADO_BIN,
    [switch]$ClassifierSelfTest
)

$ErrorActionPreference = 'Stop'

function Get-XsimClassification {
    param(
        [string[]]$Lines,
        [int]$ProcessExitCode
    )

    $text = $Lines -join "`n"
    $passCount = @($Lines | Where-Object {
        $_.TrimEnd("`r", "`n") -ceq 'AFE_GUARD_FAULT_SIM_PASS'
    }).Count
    $hasFailMarker = @($Lines | Where-Object {
        $_ -match '^AFE_GUARD_FAULT_SIM_FAIL(?:\s|$)'
    }).Count -gt 0
    $licenseBlocked = $text -match
        'Could not obtain the necessary license for Simulator|Simtcl 6-50'
    $hasToolError = $text -match '(?m)^\s*(?:ERROR:|FATAL:)'

    # Ordering is deliberate: a forged/stray PASS marker can never override
    # license failure, nonzero exit, tool error or the TB FAIL marker.
    if ($licenseBlocked) {
        return [pscustomobject]@{ Status = 'BLOCKED_BY_LICENSE'; ExitCode = 2 }
    }
    if ($ProcessExitCode -ne 0) {
        return [pscustomobject]@{ Status = 'PROCESS_EXIT_FAILURE'; ExitCode = 1 }
    }
    if ($hasToolError) {
        return [pscustomobject]@{ Status = 'TOOL_ERROR'; ExitCode = 1 }
    }
    if ($hasFailMarker) {
        return [pscustomobject]@{ Status = 'TB_FAIL_MARKER'; ExitCode = 1 }
    }
    if ($passCount -ne 1) {
        return [pscustomobject]@{ Status = 'PASS_MARKER_COUNT_INVALID'; ExitCode = 1 }
    }
    return [pscustomobject]@{ Status = 'PASS'; ExitCode = 0 }
}

if ($ClassifierSelfTest) {
    $cases = @(
        @{ Name = 'license_beats_pass'; Lines = @(
                'AFE_GUARD_FAULT_SIM_PASS',
                'Could not obtain the necessary license for Simulator.',
                'ERROR: [Simtcl 6-50] engine failed'); Code = 0;
           WantStatus = 'BLOCKED_BY_LICENSE'; WantExit = 2 },
        @{ Name = 'nonzero_beats_pass'; Lines = @('AFE_GUARD_FAULT_SIM_PASS');
           Code = 7; WantStatus = 'PROCESS_EXIT_FAILURE'; WantExit = 1 },
        @{ Name = 'error_beats_pass'; Lines = @(
                'ERROR: synthetic error', 'AFE_GUARD_FAULT_SIM_PASS');
           Code = 0; WantStatus = 'TOOL_ERROR'; WantExit = 1 },
        @{ Name = 'fail_beats_pass'; Lines = @(
                'AFE_GUARD_FAULT_SIM_FAIL errors=1',
                'AFE_GUARD_FAULT_SIM_PASS');
           Code = 0; WantStatus = 'TB_FAIL_MARKER'; WantExit = 1 },
        @{ Name = 'exact_one_pass'; Lines = @('AFE_GUARD_FAULT_SIM_PASS');
           Code = 0; WantStatus = 'PASS'; WantExit = 0 },
        @{ Name = 'duplicate_pass'; Lines = @(
                'AFE_GUARD_FAULT_SIM_PASS', 'AFE_GUARD_FAULT_SIM_PASS');
           Code = 0; WantStatus = 'PASS_MARKER_COUNT_INVALID'; WantExit = 1 },
        @{ Name = 'missing_pass'; Lines = @('ordinary simulator output');
           Code = 0; WantStatus = 'PASS_MARKER_COUNT_INVALID'; WantExit = 1 }
    )
    foreach ($case in $cases) {
        $actual = Get-XsimClassification -Lines $case.Lines `
            -ProcessExitCode $case.Code
        if ($actual.Status -cne $case.WantStatus -or
            $actual.ExitCode -ne $case.WantExit) {
            throw "Classifier self-test failed: $($case.Name) got $($actual.Status)/$($actual.ExitCode)"
        }
    }
    Write-Output 'AFE_GUARD_FAULT_CLASSIFIER_SELFTEST_PASS'
    exit 0
}

if ([string]::IsNullOrWhiteSpace($VivadoBin)) {
    $xvlogCommand = Get-Command 'xvlog.bat' -ErrorAction SilentlyContinue
    if ($null -eq $xvlogCommand) {
        throw 'Pass -VivadoBin or set VIVADO_BIN to the Vivado bin directory.'
    }
    $VivadoBin = Split-Path -Parent $xvlogCommand.Source
}

$simRoot = (Resolve-Path -LiteralPath $PSScriptRoot).Path
$rtlRoot = (Resolve-Path -LiteralPath (Join-Path $simRoot '..\rtl')).Path
$tempRoot = [IO.Path]::GetFullPath([IO.Path]::GetTempPath())
$work = Join-Path $tempRoot ('afe_guard_fault_hardening_' + [guid]::NewGuid().ToString('N'))

$xvlog = Join-Path $VivadoBin 'xvlog.bat'
$xelab = Join-Path $VivadoBin 'xelab.bat'
$xsim = Join-Path $VivadoBin 'xsim.bat'
foreach ($tool in @($xvlog, $xelab, $xsim)) {
    if (-not (Test-Path -LiteralPath $tool -PathType Leaf)) {
        throw "Missing Vivado tool: $tool"
    }
}

New-Item -ItemType Directory -Path $work | Out-Null
try {
    Push-Location $work
    try {
        $xvlogOutput = & $xvlog -sv `
            (Join-Path $rtlRoot 'afe_platform_guard.sv') `
            (Join-Path $rtlRoot 'afe_first_fault_latch.sv') `
            (Join-Path $simRoot 'tb_afe_guard_fault.sv') 2>&1
        $xvlogCode = $LASTEXITCODE
        $xvlogOutput | Set-Content -LiteralPath (Join-Path $work 'xvlog.out.txt')
        if ($xvlogCode -ne 0 -or
            (($xvlogOutput -join "`n") -match '(?m)^\s*(?:ERROR:|FATAL:)')) {
            $xvlogOutput
            Write-Output 'AFE_GUARD_FAULT_XVLOG_FAIL'
            exit 1
        }

        $xelabOutput = & $xelab tb_afe_guard_fault `
            -s afe_guard_fault_hardening_sim 2>&1
        $xelabCode = $LASTEXITCODE
        $xelabOutput | Set-Content -LiteralPath (Join-Path $work 'xelab.out.txt')
        if ($xelabCode -ne 0 -or
            (($xelabOutput -join "`n") -match '(?m)^\s*(?:ERROR:|FATAL:)')) {
            $xelabOutput
            Write-Output 'AFE_GUARD_FAULT_XELAB_FAIL'
            exit 1
        }

        $xsimOutput = & $xsim afe_guard_fault_hardening_sim -runall 2>&1
        $xsimCode = $LASTEXITCODE
        $xsimText = @($xsimOutput | ForEach-Object { [string]$_ })
        $xsimText | Set-Content -LiteralPath (Join-Path $work 'xsim.out.txt')

        $classification = Get-XsimClassification -Lines $xsimText `
            -ProcessExitCode $xsimCode
        if ($classification.Status -ceq 'PASS') {
            Write-Output 'AFE_GUARD_FAULT_DYNAMIC_PASS'
            exit 0
        }
        if ($classification.Status -ceq 'BLOCKED_BY_LICENSE') {
            Write-Output ('AFE_GUARD_FAULT_XSIM_BLOCKED_BY_LICENSE ' +
                          "xsim_exit=$xsimCode")
            exit 2
        }

        $xsimText
        Write-Output ('AFE_GUARD_FAULT_XSIM_FAIL_CLOSED ' +
                      "status=$($classification.Status) " +
                      "xsim_exit=$xsimCode")
        exit 1
    } finally {
        Pop-Location
    }
} finally {
    if (Test-Path -LiteralPath $work) {
        $resolvedWork = (Resolve-Path -LiteralPath $work).Path
        if (-not $resolvedWork.StartsWith($tempRoot,
                [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temp work directory: $resolvedWork"
        }
        Remove-Item -LiteralPath $resolvedWork -Recurse -Force
    }
}
