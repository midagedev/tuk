# tuk

앱 전환, 세션·탭 바로 가기, 클립보드 기록, 터미널을 한 창에 둔 개인용 macOS 런처. 외부 의존성은 [yeoul](https://github.com/midagedev/yeoul) 하나.

    ./build.sh && open build/Tuk.app
    swift test

- ⌘Space 앱 전환(떠 있는 앱 → 최근에 쓴 앱, ⌘1–9 로 바로), ⌥V 클립보드, ⇥ 둘 사이 전환
- 터미널: ⌘Space 다음 ⌘T, 나갈 때 ⌃⇥. 창을 닫아도 셸은 돌지만 tuk 을 끝내면 함께 끝난다. 환경 변수는 물려받지 않는다.
- 화면: 왼쪽 다이얼 가운데가 입력이고, 목록은 다이얼을 따라 돈다(↑↓, 휠). 다이얼은 굵은 고리 = 전체 CPU, 가는 고리 = 전체 메모리, 토막 난 고리 = 떠 있는 앱들이 메모리를 나눠 쓰는 몫(흰 칸이 고른 앱), 바깥 막대 = 최근 CPU.
- 앱 탭 오른쪽 계기판: CPU(추이, 코어마다), 메모리(앱·고정·압축·스왑), GPU, 네트워크, 디스크, 배터리·발열·켠 지. 2초마다 재고 2분을 보여 준다(`Vitals`). 네트워크는 en* 장치만 센다.
- 열면 화면 전체가 흐리고 어두워진다(`Night`). 어두운 곳을 누르거나 esc 로 닫는다.
- 알림: 목록 위에 답을 기다리는 세션이나 코어 하나 반 넘게 계속 쓰는 앱을 하나만 보인다.
- 그리는 차례: `Scene.swift` 가 글과 선을 두 장에 그리고(바뀔 때만), `Beam.swift` 의 셰이더가 번짐·휨·색수차·주사선·찢긴 줄을 입힌다. `Hud.swift` 는 움직임과 마우스. 입력 칸은 보이지 않는 `NSTextField` 라 한글 조합은 시스템이 맡는다. 가만히 있을 때는 초당 15번, 닫히면 멈추고 텍스처를 버린다. ‘동작 줄이기’에서는 움직이지 않는다.
- 글꼴(`Fonts/`, OFL): 영문·숫자 Chakra Petch, 한글 Orbit. Orbit 에 없는 드문 글자는 시스템 글꼴로 나온다.
- 기록: `~/Library/Application Support/dev.midagedev.tuk/clipboard.sqlite` (암호화하지 않음, 최대 1000개·이미지 합계 300MB)
- 떠 있는 앱 옆에 최근 2분의 CPU(코어 하나 = 100%)와 메모리 추이. 헬퍼 프로세스까지 합친 값
- battle 세션과 ego 탭으로 바로 가기: 앱 이름처럼 치거나 ⇥ 로 전체 목록. 세션은 `battle ls --json` 으로 읽고 `battle://session/번호` 로 간다. 탭은 AppleScript(자동화 권한)
- 앱 목록에서 ⌘Q 로 고른 앱 종료
- 자동 붙여넣기에만 손쉬운 사용 권한이 필요하다. 없으면 복사까지만 한다.
- 화면 밖에서 모양 확인: `TUK_SHOT=/tmp/a.png TUK_MODE=clips TUK_DATA=<임시 폴더> TUK_PASTEBOARD=test build/Tuk.app/Contents/MacOS/Tuk`. 뒤에 깔 바탕 `TUK_BACK=light|dark|그림`, 고를 줄 `TUK_ROW=4`, 알림 `TUK_SAY=말`, 띄워 둘 시간 `TUK_HOLD=초`, 쉬지 않고 돌리기 `TUK_TURN=1`
