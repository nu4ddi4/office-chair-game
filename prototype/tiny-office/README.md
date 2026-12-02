# SMALL BUSINESS

작아진 직원들이 책상 위에서 일하는 1~2인 온라인 협동 프로토타입입니다. Linux 전용 서버에 접속한 뒤 혼자 근무하거나 동료와 함께 시작할 수 있습니다.

## 서버 열기

Debian 12 또는 Ubuntu 24.04급 Linux amd64에서 `TinyOffice-Linux-Server.tar.gz`의 압축을 풀고 서버 폴더로 들어갑니다. Godot 편집기는 설치할 필요가 없습니다.

```sh
tar -xzf TinyOffice-Linux-Server.tar.gz
cd TinyOffice-Linux-Server
umask 077
cp server.example.cfg server.cfg
openssl rand -hex 18
```

`server.cfg`의 `room_key`를 방금 생성한 값으로 바꿉니다. 방 키는 영문·숫자·하이픈·밑줄 16~64자이며 참가자 두 사람에게만 공유합니다. 기본 바인딩은 모든 인터페이스, 기본 포트는 UDP 30820입니다.

```sh
./tiny-office-server --headless -- --config "$PWD/server.cfg"
```

- VPS 보안 그룹과 OS 방화벽에서 UDP 30820을 엽니다. 참가자 IP를 알면 해당 IP에만 허용합니다. 가정용 공유기 뒤에서 서버를 열 경우 해당 포트를 서버 PC로 전달합니다.
- 터미널의 `TINY_OFFICE_READY`에서 포트를 확인합니다. `TINY_OFFICE_JOIN`은 참가 인원, `TINY_OFFICE_TICK`은 최근 600틱 중 가장 오래 걸린 게임 로직에서 상태 전송까지의 시간을 출력합니다. 목표는 틱당 16.67ms 이내입니다.
- `Ctrl+C`로 서버를 종료합니다. 상태는 메모리에만 있고 플레이어 연결과 함께 해제됩니다.
- 방 키에 대한 응답을 매 접속마다 확인합니다. 게임 데이터는 일반 ENet UDP라 공개망에서 보호가 필요하면 참가자끼리 쓸 수 있는 사설망 주소로 연결합니다.

## 친구 PC에서 접속

### Windows 64비트

`TinyOffice-Windows.zip`을 모두 압축 해제하고 `install-windows.cmd`를 실행합니다. 관리자 권한 없이 현재 사용자에게 설치하며, 시작 메뉴에서 **SMALL BUSINESS**를 실행할 수 있습니다. 설치 없이 플레이하려면 `TinyOffice.exe`를 바로 실행합니다. 제거하려면 `%LOCALAPPDATA%\Programs\TinyOffice` 폴더와 시작 메뉴의 **SMALL BUSINESS** 바로가기를 지웁니다.

### Debian 12 · Ubuntu 24.04 amd64

`tiny-office_0.2.0_amd64.deb`와 `install-linux.sh`를 같은 폴더에 두고 실행합니다. 설치 스크립트가 APT로 필요한 패키지를 함께 설치합니다.

```sh
sh ./install-linux.sh
```

설치 후 앱 메뉴에서 **스몰 비즈니스**를 열거나 터미널에서 `tiny-office`를 실행합니다. 설치 없이 플레이하려면 `TinyOffice-Linux.tar.gz`를 풀고 `./tiny-office`를 실행합니다.

로컬 DEB에는 GNOME 소프트웨어에서 사용하는 한국어 이름과 요약, 아이콘과 AppStream 메타데이터가 포함됩니다. 설치 후 GNOME 소프트웨어의 **설치됨**에서 **스몰 비즈니스**의 앱 정보를 열 수 있습니다.

서버와 모든 참가자는 같은 빌드를 사용합니다. 근무조 버전은 이전 서버·클라이언트와 호환되지 않습니다. 게임에서 호스트가 공유한 서버 주소, UDP 포트(기본값 `30820`)와 방 키를 입력합니다.

### 접속 정보 다시 입력하지 않기

접속을 마친 방은 클라이언트가 기억합니다.

- 다음 실행 때 가장 최근에 접속한 방의 주소·포트·방 키가 미리 채워집니다. 최근 세 곳까지 **최근 접속** 목록에 남고, 한 번 누르면 그 값으로 채워집니다. **기록 지우기**로 저장된 목록을 지울 수 있습니다.
- 친구가 `1.2.3.4:30820 방키`처럼 한 줄로 알려 주면 복사한 뒤 **한 줄 붙여넣기**를 누릅니다. 주소·포트·방 키가 한 번에 채워지며, 공백·줄바꿈·쉼표 구분과 `tinyoffice://` 같은 접두사도 같은 방식으로 읽습니다. 방 키 칸에 그 줄을 그대로 붙여 넣고 **방 입장**을 눌러도 됩니다.
- 방 키는 기본으로 가려지고 **표시**를 눌러 확인합니다.
- 서버가 승인한 접속만 기록하며, 값은 이 PC의 `user://client.cfg`(Linux는 `~/.local/share/TinyOfficePrototype/client.cfg`)에만 저장됩니다. 접속하지 못한 값은 남지 않습니다.

## 근무조 플레이

1. 대기실에서 **근무 시작**을 누릅니다. 혼자 시작하거나 두 사람이 모인 뒤 시작할 수 있습니다.
2. 파란 USB를 컴퓨터 옆 파란 표식에, 서류 묶음을 노란 트레이에 놓습니다. 두 업무는 동시에 진행할 수 있습니다.
3. 모든 업무가 끝나면 결과를 잠깐 보여 준 뒤 같은 방에서 다음 판을 시작합니다. 세 번째 판을 마치면 퇴근 화면에서 팀 업무 수와 근무 시간을 확인하고, **새 근무조 시작**으로 다시 플레이할 수 있습니다.

- WASD로 이동하고 마우스로 시점을 조작합니다. Space는 점프, V는 1·3인칭 전환, Esc는 메뉴입니다.
- 물건 가까이에서 E로 잡고 다시 E를 눌러 놓습니다. 놓는 곳은 캐릭터가 마지막으로 걸어간 방향이 아니라 바라보는 방향이며, 왼쪽 클릭으로 보고 있는 방향에 던질 수 있습니다. 떨어진 물건은 출발 위치, 플레이어는 책상 위 안전 위치로 돌아옵니다.
- 컴퓨터 위처럼 손이 닿지 않는 자리에 물건이 걸리면 2.5초 뒤 출발 위치로 돌아옵니다.
- 화면 위쪽에 잡기·놓기·업무 완료·동료 합류·이탈·추락 같은 일이 짧은 문구와 소리로 표시됩니다. 업무를 완료하면 위쪽 업무 목록에 체크가 붙고, 남은 업무 수와 동료가 무엇을 들고 있는지도 함께 나옵니다.
- 판이 끝나면 결과 화면에 다음 판까지 남은 시간이 초 단위로 표시됩니다.
- 창 초점이 바뀌어 마우스 조작이 풀리면 화면 아래 안내가 바뀌고, 한 번 클릭하면 시점 조작이 다시 켜집니다.
- 도중에 들어온 참가자는 다음 판부터 합류합니다. 동료가 방을 나가도 남은 사람이 판을 마칠 수 있습니다.

## 소스에서 빌드

이 폴더가 별도 Godot 프로젝트입니다. Godot 4.7.2 stable 및 해당 버전 내보내기 템플릿, Python 3가 필요합니다.

```sh
python3 prototype/tiny-office/build.py --godot /path/to/godot
```

`--target server`로 Linux 서버만 만들 수 있습니다. Linux에 풀어 놓은 공식 템플릿을 쓸 때는 `--templates /path/to/templates`를 지정합니다. 결과의 압축 파일과 체크섬은 `prototype/tiny-office/dist/`에 있습니다.

Windows 클라이언트만 만들려면 `--target windows`, Debian 패키지를 포함한 Linux 클라이언트를 만들려면 `--target linux --deb`를 추가합니다. `--deb`에는 `dpkg-deb`가 필요합니다. 대상 옵션 없이 `--deb`만 추가하면 모든 플랫폼 결과와 Debian 패키지를 함께 만듭니다.

## 화면·조작 회귀 검사

```sh
python3 prototype/tiny-office/tests/test_gameplay_ux.py --godot /path/to/godot
```

업무 목록·동료 상태 문구, 완료·잡기·놓기·이탈 안내와 소리, 다음 판 카운트다운, 일시정지 화면이 HUD를 가리는지, 바라보는 방향으로 놓기, 닿지 않는 물건 복구를 엔진 오류 없이 확인합니다.

## 근무조 회귀 검사

```sh
python3 prototype/tiny-office/tests/test_shift.py --godot /path/to/godot
```

루프백의 임시 ENet 서버와 실제 헤드리스 클라이언트로 1인·2인 접속, 세 판 진행, 중간 합류와 이탈, 첫 참가자가 나간 뒤 남은 참가자의 좌석 유지, 새 근무조 초기화를 확인합니다.

```sh
python3 prototype/tiny-office/tests/test_connect_history.py --godot /path/to/godot
```

헤드리스로 최근 접속 저장·복원, 목록 상한과 중복 정리, 손상된 설정 파일 무시, 한 줄 붙여넣기 해석, 방 키 표시 전환, 접속 화면이 720p 창에 들어가는지를 확인합니다.

## 표식·점프·좌석 회귀 검사

```sh
python3 prototype/tiny-office/tests/test_gameplay.py --godot /path/to/godot
```

파란·노란 표식 그림과 판정 영역이 같은지(모서리·긴 끝), 책상 가장자리에서 한 틱 늦게 누른 점프(코요테 타임)와 착지 전에 누른 점프(점프 버퍼), 참가자가 나가도 남은 사람의 좌석 번호가 바뀌지 않는지를 네트워크 없이 헤드리스로 확인합니다.
