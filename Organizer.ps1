#requires -Version 5.1
[CmdletBinding()]
param(
    [string]$Root = $env:OneDriveCommercial,
    [string]$RulesPath,
    [ValidateRange(0,3650)][int]$WaitingDays = 7,
    [switch]$Apply,
    [string]$Undo
)
Set-StrictMode -Version Latest
$ErrorActionPreference = 'Stop'
. "$PSScriptRoot\Rules.ps1"
if (!$Root) { throw 'Specify -Root' }
$base = (Get-Item -LiteralPath $Root -Force).FullName.TrimEnd('\')
$month = Get-Date -Format yyyy-MM
$journal = "98_Logs\$month\$([guid]::NewGuid().ToString('N')).jsonl"

function Assert-Leaf([string]$Name) {
    if (!$Name.Trim() -or $Name -match '[\\/:*?"<>|\x00-\x1f]|[. ]$|^(CON|PRN|AUX|NUL|COM\d|LPT\d)(\.|$)') {
        throw "Invalid folder or file name: $Name"
    }
}

function Get-SafePath([string]$Relative) {
    $path = $base
    foreach ($part in $Relative.Split('\')) {
        Assert-Leaf $part
        $path = Join-Path $path $part
        if (Test-Path -LiteralPath $path) {
            $entry = Get-Item -LiteralPath $path -Force
            if ($entry.LinkType -in 'SymbolicLink','Junction') { throw "Linked path: $path" }
        }
    }
    return $path
}

function Get-Route($File) {
    $name = $File.BaseName
    if ($name -match '비밀번호|패스워드|민감정보|password|secret|api[_ -]?key' -or $File.Extension -in '.pem','.key','.pfx','.p12') {
        return '99_미분류\민감정보 검토'
    }
    if ($File.Extension -in '.txt','.ini','.conf','.log','.json','.csv','.md','.ps1','.sh','.yaml','.yml','.env' -and $File.Length -le 2MB) {
        if (Test-SensitiveContent ([IO.File]::ReadAllText($File.FullName))) { return '99_미분류\민감정보 검토' }
    }
    $customer = Find-RuleMatch $name $config.CustomerRules -NormalizeSeparators -AcceptAnyMatch
    if ($customer -and $customer.RunnerUpScore) { return '99_미분류\검토 필요' }
    if ($customer) {
        $prefix = "01_고객사\$($customer.Name)"
        if ($config.PSObject.Properties['ProjectRules']) {
            $projects = @($config.ProjectRules | Where-Object { $_.Customer -eq $customer.Name })
            $project = Find-RuleMatch $name $projects -NormalizeSeparators -AcceptAnyMatch
            if ($project -and $project.RunnerUpScore) { return '99_미분류\검토 필요' }
            if ($project) {
                $stage = switch -Regex ($name) {
                    '계획' { '02_작업계획'; break }
                    '구성' { '03_구성정보'; break }
                    '증적|사진' { '05_증적사진'; break }
                    '납품|검수' { '06_납품및검수'; break }
                    '설치|구축' { '04_설치및구축'; break }
                    '완료' { '07_완료보고'; break }
                    '견적|제안' { '01_제안및견적'; break }
                    default { '99_기타' }
                }
                return "$prefix\프로젝트\$($project.Name)\$stage"
            }
        }
        if (Find-RuleMatch $name $WorkPlanRules -AcceptAnyMatch) { return "$prefix\작업 계획서" }
        if (Find-RuleMatch $name $IncidentReportRules -AcceptAnyMatch) { return "$prefix\장애처리보고서" }
        if (Find-RuleMatch $name $config.MaintenanceRules -AcceptAnyMatch) { return "$prefix\유지보수" }
        return "$prefix\기타 문서"
    }
    if ($File.Extension -eq '.iso') { return '05_설치파일\ISO' }
    if ($File.Extension -in '.rpm','.zip','.tar','.gz','.exe','.msi') {
        if ($name -match 'CVE[-_ ]|RHSA[-_ ]') { return '05_설치파일\CVE_Patch' }
        if ($File.Extension -eq '.rpm') { return '05_설치파일\RPM' }
        if ($File.Extension -in '.exe','.msi') { return '05_설치파일\Utility' }
    }
    $tech = Find-RuleMatch $name $config.TechnologyRules
    if ($tech -and !$tech.IsAmbiguous) { return "02_기술문서\$($tech.Name)" }
    return '99_미분류\검토 필요'
}

function Write-Move($From,$To,$Hash) {
    $source = Get-SafePath $From
    $target = Get-SafePath $To
    if ($Apply) {
        $log = Get-SafePath $journal
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($log))
        [void][IO.Directory]::CreateDirectory([IO.Path]::GetDirectoryName($target))
        if ((Get-FileHash -LiteralPath $source -Algorithm SHA256).Hash -ne $Hash) { throw 'Source changed' }
        $record = [ordered]@{From=$From;To=$To;Hash=$Hash;State='Pending'}
        [IO.File]::AppendAllText($log, (ConvertTo-Json $record -Compress) + [Environment]::NewLine)
        [IO.File]::Move($source,$target)
        $record.State = 'Moved'
        [IO.File]::AppendAllText($log, (ConvertTo-Json $record -Compress) + [Environment]::NewLine)
    }
    [pscustomobject]@{Action=$(if ($Apply) {'Moved'} else {'Preview'});From=$From;To=$To;Journal=$(if ($Apply) {$journal})}
}

if ($Undo) {
    if ($Undo -notmatch '^98_Logs\\\d{4}-\d{2}\\[a-f0-9]{32}\.jsonl$') { throw 'Invalid journal' }
    foreach ($line in [IO.File]::ReadAllLines((Get-SafePath $Undo))) {
        $row = $line | ConvertFrom-Json
        if ($row.State -ne 'Moved') { continue }
        if ($row.From -notmatch '^00_Inbox\\[^\\]+$' -or $row.To -notmatch '^(01_고객사|02_기술문서|05_설치파일|99_미분류)\\' -or
            [IO.Path]::GetFileName($row.From) -ne [IO.Path]::GetFileName($row.To)) { throw 'Invalid move' }
        $current = Get-SafePath $row.To
        if ((Test-Path -LiteralPath (Get-SafePath $row.From)) -or ![IO.File]::Exists($current) -or
            (Get-FileHash -LiteralPath $current -Algorithm SHA256).Hash -ne $row.Hash) {
            Write-Warning "Restore skipped: $($row.To)"
            continue
        }
        Write-Move $row.To $row.From $row.Hash
    }
    return
}

if (!$RulesPath) { $RulesPath = Join-Path $base 'Powershell\OneDrive_Organizer_Rules.json' }
$config = Get-Content -LiteralPath $RulesPath -Raw -Encoding UTF8 | ConvertFrom-Json
foreach ($group in 'CustomerRules','TechnologyRules','MaintenanceRules','ProjectRules') {
    if ($group -eq 'ProjectRules' -and !$config.PSObject.Properties[$group]) { continue }
    if (!@($config.$group).Count) { throw "Empty $group" }
    foreach ($rule in $config.$group) {
        Assert-Leaf $rule.Name
        if (!$rule.Keywords -or @($rule.Keywords | Where-Object { !($_ -replace '[\s_-]','') }).Count) { throw "Invalid keywords in $group" }
    }
}

$cutoff = (Get-Date).AddDays(-$WaitingDays)
$seen = @{}
foreach ($file in Get-ChildItem -LiteralPath (Get-SafePath '00_Inbox') -File | Sort-Object Name) {
    if ((Test-ExcludedFile $file) -or $file.LastWriteTime -gt $cutoff -or
        $file.LinkType -in 'SymbolicLink','Junction' -or ([int]$file.Attributes -band 0x441000) -or (Test-FileLocked $file)) { continue }
    $from = "00_Inbox\$($file.Name)"
    $hash = (Get-FileHash -LiteralPath $file.FullName -Algorithm SHA256).Hash
    $to = "$(Get-Route $file)\$($file.Name)"
    $dest = Get-SafePath $to
    $action = $null
    if (Test-Path -LiteralPath $dest) {
        $action = 'Conflict'
        if ([IO.File]::Exists($dest) -and !([int][IO.File]::GetAttributes($dest) -band 0x441000) -and
            (Get-FileHash -LiteralPath $dest -Algorithm SHA256).Hash -eq $hash) {
            $action = 'Duplicate'
            $seen[$hash] = $to
        }
    } elseif ($seen.ContainsKey($hash)) {
        $action = 'Duplicate'
        $to = $seen[$hash]
    }
    if ($action) {
        [pscustomobject]@{Action=$action;From=$from;To=$to;Journal=$null}
        continue
    }
    $seen[$hash] = $to
    Write-Move $from $to $hash
}
