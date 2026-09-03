param(
    [string]$VivadoBin = $env:VIVADO_BIN,
    [switch]$ClassifierSelfTest
)

$ErrorActionPreference = 'Stop'

function Get-SimulationClassification {
    param([string[]]$Lines, [int]$ProcessExitCode)
    $text = $Lines -join "`n"
    $passCount = @($Lines | Where-Object {
        $_.TrimEnd("`r", "`n") -ceq 'AFE_REQUEST_CONFIDENCE_SIM_PASS'
    }).Count
    $hasFail = @($Lines | Where-Object {
        $_ -match '^AFE_REQUEST_CONFIDENCE_SIM_FAIL(?:\s|$)'
    }).Count -gt 0
    $licenseBlocked = $text -match
        'Could not obtain the necessary license for Simulator|Simtcl 6-50'
    $toolError = $text -match '(?m)^\s*(?:ERROR:|FATAL:)'

    if ($licenseBlocked) {
        return [pscustomobject]@{ Status = 'BLOCKED_BY_LICENSE'; ExitCode = 2 }
    }
    if ($ProcessExitCode -ne 0) {
        return [pscustomobject]@{ Status = 'PROCESS_EXIT_FAILURE'; ExitCode = 1 }
    }
    if ($toolError) {
        return [pscustomobject]@{ Status = 'TOOL_ERROR'; ExitCode = 1 }
    }
    if ($hasFail) {
        return [pscustomobject]@{ Status = 'TB_FAIL_MARKER'; ExitCode = 1 }
    }
    if ($passCount -ne 1) {
        return [pscustomobject]@{ Status = 'PASS_MARKER_COUNT_INVALID'; ExitCode = 1 }
    }
    return [pscustomobject]@{ Status = 'PASS'; ExitCode = 0 }
}

if ($ClassifierSelfTest) {
    $cases = @(
        @{ Lines = @('AFE_REQUEST_CONFIDENCE_SIM_PASS'); Code = 0;
           Status = 'PASS'; Exit = 0 },
        @{ Lines = @('AFE_REQUEST_CONFIDENCE_SIM_PASS',
                     'AFE_REQUEST_CONFIDENCE_SIM_PASS'); Code = 0;
           Status = 'PASS_MARKER_COUNT_INVALID'; Exit = 1 },
        @{ Lines = @('AFE_REQUEST_CONFIDENCE_SIM_FAIL errors=1',
                     'AFE_REQUEST_CONFIDENCE_SIM_PASS'); Code = 0;
           Status = 'TB_FAIL_MARKER'; Exit = 1 },
        @{ Lines = @('ERROR: synthetic',
                     'AFE_REQUEST_CONFIDENCE_SIM_PASS'); Code = 0;
           Status = 'TOOL_ERROR'; Exit = 1 },
        @{ Lines = @('AFE_REQUEST_CONFIDENCE_SIM_PASS'); Code = 9;
           Status = 'PROCESS_EXIT_FAILURE'; Exit = 1 },
        @{ Lines = @('AFE_REQUEST_CONFIDENCE_SIM_PASS',
                     'Could not obtain the necessary license for Simulator.');
           Code = 0; Status = 'BLOCKED_BY_LICENSE'; Exit = 2 },
        @{ Lines = @('ordinary output'); Code = 0;
           Status = 'PASS_MARKER_COUNT_INVALID'; Exit = 1 }
    )
    foreach ($case in $cases) {
        $actual = Get-SimulationClassification -Lines $case.Lines `
            -ProcessExitCode $case.Code
        if ($actual.Status -cne $case.Status -or
            $actual.ExitCode -ne $case.Exit) {
            throw "Classifier self-test mismatch: $($actual.Status)/$($actual.ExitCode)"
        }
    }
    Write-Output 'AFE_REQUEST_CONFIDENCE_CLASSIFIER_SELFTEST_PASS'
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
$work = Join-Path $tempRoot `
    ('afe_request_confidence_' + [guid]::NewGuid().ToString('N'))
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
            (Join-Path $rtlRoot 'afe_request_confidence_gate.sv') `
            (Join-Path $simRoot 'tb_afe_request_confidence_gate.sv') 2>&1
        $xvlogCode = $LASTEXITCODE
        if ($xvlogCode -ne 0 -or
            (($xvlogOutput -join "`n") -match '(?m)^\s*(?:ERROR:|FATAL:)')) {
            $xvlogOutput
            Write-Output 'AFE_REQUEST_CONFIDENCE_XVLOG_FAIL'
            exit 1
        }

        $badDigestOutput = & $xelab `
            tb_afe_request_confidence_gate_bad_digest_width `
            -s afe_request_confidence_bad_digest_width 2>&1
        $badDigestCode = $LASTEXITCODE
        $badDigestText = $badDigestOutput -join "`n"
        if ($badDigestCode -eq 0 -or
            $badDigestText -notmatch
                'DIGEST_WIDTH_MUST_BE_256__ELABORATION_ERROR') {
            $badDigestOutput
            Write-Output `
                'AFE_REQUEST_CONFIDENCE_BAD_DIGEST_WIDTH_NOT_REJECTED'
            exit 1
        }
        Write-Output `
            'AFE_REQUEST_CONFIDENCE_BAD_DIGEST_WIDTH_ELAB_REJECT_PASS'

        $badNonceOutput = & $xelab `
            tb_afe_request_confidence_gate_bad_nonce_width `
            -s afe_request_confidence_bad_nonce_width 2>&1
        $badNonceCode = $LASTEXITCODE
        $badNonceText = $badNonceOutput -join "`n"
        if ($badNonceCode -eq 0 -or
            $badNonceText -notmatch
                'SESSION_NONCE_WIDTH_MUST_BE_128__ELABORATION_ERROR') {
            $badNonceOutput
            Write-Output `
                'AFE_REQUEST_CONFIDENCE_BAD_NONCE_WIDTH_NOT_REJECTED'
            exit 1
        }
        Write-Output `
            'AFE_REQUEST_CONFIDENCE_BAD_NONCE_WIDTH_ELAB_REJECT_PASS'

        $badAbiOutput = & $xelab `
            tb_afe_request_confidence_gate_bad_abi_width `
            -s afe_request_confidence_bad_abi_width 2>&1
        $badAbiCode = $LASTEXITCODE
        $badAbiText = $badAbiOutput -join "`n"
        if ($badAbiCode -eq 0 -or
            $badAbiText -notmatch
                'ABI_V2_CRITICAL_WIDTHS__ELABORATION_ERROR') {
            $badAbiOutput
            Write-Output 'AFE_REQUEST_CONFIDENCE_BAD_ABI_WIDTH_NOT_REJECTED'
            exit 1
        }
        Write-Output `
            'AFE_REQUEST_CONFIDENCE_BAD_ABI_WIDTH_ELAB_REJECT_PASS'

        $xelabOutput = & $xelab tb_afe_request_confidence_gate `
            -s afe_request_confidence_sim 2>&1
        $xelabCode = $LASTEXITCODE
        if ($xelabCode -ne 0 -or
            (($xelabOutput -join "`n") -match '(?m)^\s*(?:ERROR:|FATAL:)')) {
            $xelabOutput
            Write-Output 'AFE_REQUEST_CONFIDENCE_XELAB_FAIL'
            exit 1
        }

        $xsimOutput = & $xsim afe_request_confidence_sim -runall 2>&1
        $xsimCode = $LASTEXITCODE
        $xsimText = @($xsimOutput | ForEach-Object { [string]$_ })
        $classification = Get-SimulationClassification -Lines $xsimText `
            -ProcessExitCode $xsimCode

        if ($classification.Status -ceq 'PASS') {
            Write-Output 'AFE_REQUEST_CONFIDENCE_DYNAMIC_PASS'
            exit 0
        }
        if ($classification.Status -ceq 'BLOCKED_BY_LICENSE') {
            Write-Output ('AFE_REQUEST_CONFIDENCE_XSIM_BLOCKED_BY_LICENSE ' +
                          "xsim_exit=$xsimCode")
            exit 2
        }
        $xsimText
        Write-Output ('AFE_REQUEST_CONFIDENCE_XSIM_FAIL_CLOSED ' +
                      "status=$($classification.Status) " +
                      "xsim_exit=$xsimCode")
        exit 1
    } finally {
        Pop-Location
    }
} finally {
    if (Test-Path -LiteralPath $work) {
        $resolvedWork = (Resolve-Path -LiteralPath $work).Path
        if (-not $resolvedWork.StartsWith(
                $tempRoot, [StringComparison]::OrdinalIgnoreCase)) {
            throw "Refusing to remove non-temp work directory: $resolvedWork"
        }
        Remove-Item -LiteralPath $resolvedWork -Recurse -Force
    }
}
