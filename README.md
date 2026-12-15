# Local_Auto_Onedrive

Windows PowerShell 5.1 및 Windows용 PowerShell 7에서 기존 분류 규칙을 이용하는 로컬 실행판입니다. 기존 예약 작업과 동시에 실행하지 마세요. 별도 설치, 예약 등록, AI 호출, Notion 전송, 기존 고객사 폴더 재배치는 수행하지 않습니다.

## 준비

동기화가 정상인 PC에서 저장소 폴더를 열고 다음 명령을 실행합니다. 기본 루트는 OneDriveCommercial 환경 변수입니다. 다른 위치는 -Root 로 명시합니다. 루트 아래 00_Inbox와 Powershell\OneDrive_Organizer_Rules.json이 필요합니다. 규칙 파일을 읽지 못하면 작업이 중단됩니다.

~~~powershell
.\Test-Organizer.ps1
.\Organizer.ps1 | Format-Table -Wrap
~~~

예시 규칙은 rules.example.json에 있습니다. CustomerRules의 Name은 표준 폴더명이고 Keywords에 약칭과 표기 변형을 함께 넣습니다. 기존 스크립트에만 하드코딩했던 보정 규칙은 로컬 JSON에 추가하세요. TechnologyRules와 MaintenanceRules도 필수입니다. 선택 항목 ProjectRules의 Customer는 고객사 표준명과 일치해야 합니다. 기존 JSON을 편집하기 전 별도 보관하고, 필요하면 -RulesPath로 로컬 사본을 지정하세요. 실제 규칙과 로그는 Git에 올리지 마세요.

## 적용 및 복구

기본 실행은 미리보기입니다. 적용 시점에 다시 분류하므로 파일이나 규칙이 바뀌면 다시 확인하세요.

~~~powershell
$result = .\Organizer.ps1 -Apply
$result | Format-List
$log = $result | Where-Object Action -eq Moved | Select-Object -First 1 -ExpandProperty Journal
if ($log) { .\Organizer.ps1 -Undo $log }
# 복구 미리보기 확인 후 원래 이동 작업의 상대 로그 경로 사용
# .\Organizer.ps1 -Undo $log -Apply
~~~

- 마지막 수정 후 7일이 지난 00_Inbox 직속 파일만 처리합니다. -WaitingDays로 조정합니다. 하위 폴더, 숨김 파일, 잠긴 파일, 온라인 전용 파일과 임시 파일은 그대로 둡니다.
- 민감정보 의심 → 고객사 및 프로젝트 → 설치 파일 → 기술문서 → 검토 필요 순으로 분류합니다. 고객사나 프로젝트가 여러 개 일치하면 검토 대상으로 보냅니다. 민감정보 검사는 파일명과 일부 2MB 이하 텍스트의 패턴에 한정됩니다. 검토 폴더도 OneDrive에 동기화되며 접근 권한은 변경되지 않습니다.
- Duplicate는 이번 검사에서 앞서 분류한 파일 또는 같은 목적지에 있는 파일과 SHA-256이 같습니다. Conflict는 경로가 겹칩니다. 둘 다 원본을 남깁니다. 전체 드라이브의 중복 검색은 수행하지 않습니다.
- 월별 98_Logs 폴더에 이동 전 Pending과 성공 후 Moved를 기록합니다. 파일명과 상대 경로가 포함되므로 공유 범위를 확인하세요. 중단으로 Pending만 남은 건은 양쪽 위치를 확인하세요. 복구는 신뢰할 수 있는 원래 실행 로그의 Moved 항목 중 해시가 같고 원래 자리가 빈 파일만 처리합니다. 생성된 빈 폴더는 유지합니다. 복구 실행 로그는 재실행용이 아닙니다.
