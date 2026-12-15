$MinimumRuleMatchScore = 30       # 이 점수 미만은 규칙 일치로 인정하지 않음
$RuleMatchTieMargin = 10          # 1, 2위 점수 차이가 이 값 미만이면 오분류 방지를 위해 미분류
$StrongShortKeywords = @('KVM','HPE','SAN','DNS','NTP','NIC','RPM','YUM','PVE','XFS','LVM','OEL','DNF','QEMU')
$StrongShortKeywordBonus = 10     # 짧지만 식별력이 높은 전문 키워드 보정 점수
$ExcludedFileNamePatterns = @('~$*','*.tmp','*.temp','*.part','*.crdownload','*.download','*.lnk')

$WorkPlanRules = @(
    @{ Name='WORK_PLAN'; Keywords=@('작업계획서','작업 계획서','작업계획','작업 계획') }
)

$IncidentReportRules = @(
    @{ Name='INCIDENT_REPORT'; Keywords=@('장애처리보고서','장애 처리 보고서','장애조치보고서','장애 조치 보고서','장애보고서','장애 보고서') }
)

$SensitivePatterns = @(
    @{ Name='SECRET_ASSIGNMENT'; Pattern='(?i)\b(password|passwd|secret|api[_-]?key|private[_-]?key)\b\s*[:=]\s*["'']?[^\s"'']{8,}' },
    @{ Name='PEM_PRIVATE_KEY'; Pattern='-----BEGIN (RSA |EC |OPENSSH )?PRIVATE KEY-----' },
    @{ Name='OPENAI_STYLE_KEY'; Pattern='(?i)\bsk-[A-Za-z0-9_-]{20,}\b' },
    @{ Name='AWS_ACCESS_KEY'; Pattern='\bAKIA[0-9A-Z]{16}\b' }
)
function Test-ExcludedFile([System.IO.FileInfo]$File) {
    foreach ($pattern in $ExcludedFileNamePatterns) { if ($File.Name -like $pattern) { return $true } }
    return $false
}


function Test-FileLocked([System.IO.FileInfo]$File) {
    $stream = $null
    try {
        $stream = [IO.File]::Open($File.FullName,[IO.FileMode]::Open,[IO.FileAccess]::Read,[IO.FileShare]::None)
        return $false
    }
    catch [System.IO.IOException] {
        return $true
    }
    finally {
        if ($null -ne $stream) { $stream.Dispose() }
    }
}
function Find-RuleMatch {
    param(
        [string]$Text,
        [array]$Rules,
        [switch]$NormalizeSeparators,
        [switch]$IncludeBelowMinimum,
        [switch]$AcceptAnyMatch
    )

    $comparisonText = if ($NormalizeSeparators) { $Text -replace '[\s_-]+','' } else { $Text }
    $candidates = @()
    foreach ($rule in $Rules) {
        $score = 0
        $matchedKeywords = @()
        foreach ($keyword in $rule.Keywords) {
            $keywordText = [string]$keyword
            if ([string]::IsNullOrWhiteSpace($keywordText)) { continue }
            if ($NormalizeSeparators -and $keywordText -match '^[a-zA-Z0-9]{1,4}$') {
                $comparisonKeyword = $keywordText
                $isMatch = $Text -match "(?i)(?<![A-Z0-9])$keywordText(?![A-Z0-9])"
            }
            elseif ($NormalizeSeparators) {
                $comparisonKeyword = $keywordText -replace '[\s_-]+',''
                $isMatch = $comparisonText.IndexOf($comparisonKeyword,[System.StringComparison]::OrdinalIgnoreCase) -ge 0
            }
            elseif ($keywordText -match '^[\x00-\x7F]+$') {
                $escapedKeyword = [regex]::Escape($keywordText)
                $isMatch = [regex]::IsMatch($Text,"(?i)(?<![A-Z0-9])$escapedKeyword(?![A-Z])")
            }
            else {
                $isMatch = $Text.IndexOf($keywordText,[System.StringComparison]::OrdinalIgnoreCase) -ge 0
            }

            if ($isMatch) {
                # 기본 점수 + 키워드 길이 보너스. 여러 키워드가 맞으면 점수를 누적합니다.
                $effectiveKeyword = if ($NormalizeSeparators) { $comparisonKeyword } else { $keywordText -replace '[\s_-]+','' }
                $keywordScore = 20 + [Math]::Min(30,($effectiveKeyword.Length * 2))
                if ($StrongShortKeywords -contains $keywordText) {
                    $keywordScore += $StrongShortKeywordBonus
                }
                if ($comparisonText.Equals($(if ($NormalizeSeparators) { $comparisonKeyword } else { $keywordText }),[System.StringComparison]::OrdinalIgnoreCase)) {
                    $keywordScore += 30
                }
                $score += $keywordScore
                $matchedKeywords += $keywordText
            }
        }
        if ($score -gt 0) {
            $candidates += [pscustomobject]@{
                Name=[string]$rule.Name
                Keyword=($matchedKeywords -join ',')
                MatchedKeywords=$matchedKeywords
                Score=[int]$score
                RunnerUpScore=0
                IsAmbiguous=$false
                MeetsMinimum=$false
            }
        }
    }

    $ranked = @($candidates | Group-Object Name | ForEach-Object {
        $_.Group | Sort-Object Score -Descending | Select-Object -First 1
    } | Sort-Object -Property @{Expression='Score';Descending=$true},@{Expression='Name';Descending=$false})
    if ($ranked.Count -eq 0) { return $null }
    if ($ranked.Count -gt 1) {
        $ranked[0].RunnerUpScore = [int]$ranked[1].Score
        $ranked[0].IsAmbiguous = (($ranked[0].Score - $ranked[1].Score) -lt $RuleMatchTieMargin)
    }
    $ranked[0].MeetsMinimum = ($AcceptAnyMatch -or $ranked[0].Score -ge $MinimumRuleMatchScore)
    if (-not $ranked[0].MeetsMinimum -and -not $IncludeBelowMinimum) { return $null }
    return $ranked[0]
}

function Test-SensitiveContent([string]$Text) {
    foreach ($entry in $SensitivePatterns) {
        if ($Text -match [string]$entry.Pattern) { return [string]$entry.Name }
    }
    return $null
}
