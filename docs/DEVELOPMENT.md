# 짜임

외부 의존성은 [yeoul](https://github.com/midagedev/yeoul) 하나. `TukCore` 는 화면 없이 시험할 수 있는 것, `Tuk` 은 나머지.

| 파일 | 맡은 일 |
|---|---|
| `Panel.swift` | 열고 닫기, 키보드, 내용 고르기. `Night` 는 화면 전체를 흐리고 어둡게 덮는 창 |
| `Hud.swift` | 움직임, 마우스, 손쉬운 사용. 그림이 있는 창 `stage` |
| `Scene.swift` | 글과 선을 세 장(다이얼, 목록, 계기판)에 그린다. 바뀔 때만 |
| `Beam.swift` | 셰이더: 번짐, 휨, 색수차, 주사선, 찢긴 줄, 여닫는 장면 |
| `Shell.swift` | 터미널. 환경 변수는 물려받지 않는다 |
| `Touch.swift` | 트랙패드 울림. 공개되지 않은 MultitouchSupport 를 쓰고, 없으면 AppKit 으로 돌아간다 |
| `Commands.swift` | 팔레트의 명령, ⌘K 의 동작, 맞는 것이 없을 때의 웹과 터미널 |
| `Windows.swift` | 창 탭. 켠 사람에게만 있다. 목록은 열 때 한 번, 그림은 보이는 것만 한 장씩 뜨고 닫으면 버린다 |
| `Setup.swift` | 단축키와 처음 켰을 때의 안내(⌘,) |
| `Apps.swift`, `Places.swift`, `Clipboard.swift` | 앱과 사용량, battle 세션과 ego 탭, 클립보드 |

- 입력 칸은 보이지 않는 `NSTextField` 라 한글 조합은 시스템이 맡고, 글자는 장면이 그린다.
- 입력 창(`Panel`)과 그림 창(`stage`)이 따로다. 닫으면 입력 창은 바로 사라져 초점과 누름을 돌려주고, 그림만 0.2초 남아 꺼진다.
- 터미널 뷰는 보이지 않은 채 입력만 받고, 그 화면을 텍스처로 옮겨 브라운관으로 비춘다. 누른 자리는 `Scene.tube` 가 셰이더의 `glass` 와 같은 식으로 되짚는다. 한쪽을 고치면 다른 쪽도 고친다.
- 쓸기의 셈은 `TukCore/Swipe.swift` 에 있다. `TUK_SWIPE=가로,세로,관성`(점)이 이벤트를 만들어 창에 직접 주고, 고른 줄과 울림의 횟수를 적는다.
- 울림은 손가락이 닿아 있을 때만 낸다. 0.06초를 띄우고 1초에 열두 번까지. 자동 시험으로는 느껴지는지 알 수 없으니, 세기를 바꾸면 손으로 확인한다.
- 가만히 있을 때는 초당 15번, 움직일 때만 화면 속도로 돈다. 닫히면 멈추고 텍스처를 버린다.
- 다이얼: 굵은 고리 = 전체 CPU, 가는 고리 = 메모리, 토막 난 고리 = 앱들이 메모리를 나눠 쓰는 몫(흰 칸이 고른 앱), 바깥 막대 = 최근 CPU.
- 세션은 `battle ls --json` 으로 읽고 `battle://session/번호` 로 간다. ego 탭은 AppleScript.
- 네트워크는 `en*` 장치만 센다. VPN 까지 더하면 같은 것을 두 번 센다.

# 창을 띄우지 않고 보기

    TUK_SHOT=/tmp/a.png TUK_DATA=$(mktemp -d) TUK_PASTEBOARD=test build/Tuk.app/Contents/MacOS/Tuk

화면 밖에서 그려 PNG 로 남긴다. 쓰는 사람의 입력, 클립보드, 기록을 건드리지 않는다.

| 변수 | |
|---|---|
| `TUK_MODE=apps\|places\|clips\|terminal` | 탭. `setup` 은 설정 |
| `TUK_QUERY`, `TUK_ROW`, `TUK_SAY` | 친 말, 고를 줄, 알림 |
| `TUK_BACK=light\|dark\|그림` | 뒤에 깔 바탕 |
| `TUK_ALONE=1`, `TUK_APPS=이름,이름` | battle·ego 가 없고 Spotlight 이 ⌘Space 를 쥔 새 Mac 인 척, 보일 앱만 |
| `TUK_TYPE`, `TUK_SHELL=plain`, `TUK_PICK=x,y` | 터미널에 칠 글, 설정 없는 셸, 두 번 누를 자리 |
| `TUK_HOLD=초`, `TUK_TURN=1`, `TUK_LINK=1` | 띄워 둘 시간, 쉬지 않고 돌리기, 실제 화면 주기로 돌리기 |
| `TUK_FILM=폴더`, `TUK_END=run` | 여는 데서 닫는 데까지 한 장씩, 고르며 닫기 |

# 내기

`VERSION` 을 올리고 커밋한 다음 `tools/release.sh --notarize PROFILE`. 만들고, 살펴보고, 공증까지 받은 뒤 올리는 명령을 말해 준다. zip 이름은 늘
`Tuk-arm64.zip` 이어야 한다. README 가 최신 릴리스의 이 이름을 가리킨다.
