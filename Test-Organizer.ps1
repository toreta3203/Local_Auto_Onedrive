#requires -Version 5.1
$ErrorActionPreference = 'Stop'
$root = Join-Path ([IO.Path]::GetTempPath()) ("organizer-test-" + [guid]::NewGuid().ToString('N'))
$inbox = Join-Path $root '00_Inbox'
$run = @{Root=$root;RulesPath="$PSScriptRoot\rules.example.json";WaitingDays=0}
$scriptFile = "$PSScriptRoot\Organizer.ps1"
function Check($Condition,$Label) { if (!$Condition) { throw "FAIL $Label" }; "OK $Label" }
try {
    [void][IO.Directory]::CreateDirectory("$inbox\folder")
    [void][IO.Directory]::CreateDirectory("$root\02_기술문서\Linux")
    foreach ($name in 'EXM_서버 교체_검수.txt','예시기관_작업계획서.txt','예시기관_정기점검.txt','예시기관_장애보고서.txt','예시기관_샘플기업.txt','Linux.txt','Linux_2.txt','x.tmp','CVE-123.rpm','summary.txt','HPE.txt','folder\inside.txt') {
        [IO.File]::WriteAllText("$inbox\$name",$name)
    }
    [IO.File]::WriteAllText("$inbox\EXM.txt",'password=example-fake')
    [IO.File]::WriteAllText("$root\02_기술문서\Linux\Linux.txt",'old')
    [IO.File]::WriteAllText("$root\02_기술문서\Linux\Linux_2.txt",'Linux_2.txt')
    [IO.File]::WriteAllText("$inbox\HPE_copy.txt",'HPE.txt')
    $plan = @(& $scriptFile @run)
    Check ($plan.Count -eq 12 -and !(Test-Path "$root\98_Logs") -and !(Test-Path "$root\01_고객사")) 'preview and exclusions'
    Check (@($plan | Where-Object Action -eq Duplicate).Count -eq 2) 'duplicates'
    Check (@($plan | Where-Object Action -eq Conflict).Count -eq 1) 'collision'
    $result = @(& $scriptFile @run -Apply | Where-Object Action -eq Moved)
    Check ($result.Count -eq 9) 'move count'
    foreach ($path in '01_고객사\예시기관\프로젝트\2026_서버교체\06_납품및검수\EXM_서버 교체_검수.txt','99_미분류\민감정보 검토\EXM.txt','99_미분류\검토 필요\예시기관_샘플기업.txt','99_미분류\검토 필요\summary.txt','01_고객사\예시기관\작업 계획서\예시기관_작업계획서.txt','01_고객사\예시기관\유지보수\예시기관_정기점검.txt','01_고객사\예시기관\장애처리보고서\예시기관_장애보고서.txt','05_설치파일\CVE_Patch\CVE-123.rpm') {
        Check ([IO.File]::Exists("$root\$path")) $path
    }
    $log = $result[0].Journal
    Check (@(& $scriptFile -Root $root -Undo $log).Count -eq 9) 'undo preview'
    [IO.File]::AppendAllText("$root\$($result[0].To)",'changed')
    [IO.File]::WriteAllText("$root\$($result[1].From)",'new')
    Check (@(& $scriptFile -Root $root -Undo $log -Apply -WarningAction SilentlyContinue).Count -eq 7) 'safe undo'
    Check ([IO.File]::ReadAllText("$root\02_기술문서\Linux\Linux.txt") -eq 'old') 'no overwrite'
} finally {
    if ((Split-Path -Leaf $root) -match '^organizer-test-[0-9a-f]{32}$' -and
        [IO.Path]::GetDirectoryName($root) -eq [IO.Path]::GetTempPath().TrimEnd('\') -and (Test-Path -LiteralPath $root)) {
        Remove-Item -LiteralPath $root -Force -Recurse
    }
}
