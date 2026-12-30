# tuk

앱 전환, 세션·탭 바로 가기, 클립보드 기록, 터미널을 한 창에 둔 개인용 macOS 런처. 외부 의존성은 [yeoul](https://github.com/midagedev/yeoul) 하나.

    ./build.sh && open build/Tuk.app
    swift test

- ⌘Space 앱 전환(떠 있는 앱 → 최근에 쓴 앱, ⌘1–9 로 바로), ⌥V 클립보드, ⇥ 둘 사이 전환
- 터미널: ⌘Space 다음 ⌘T, 나갈 때 ⌃⇥. 창을 닫아도 셸은 돌지만 tuk 을 끝내면 함께 끝난다. 환경 변수는 물려받지 않는다.
- 다람쥐: 창 위에 앉아 지금 상태를 알린다. 기다리는 세션이 있으면 손을 흔들고, 코어 하나 반 넘게 계속 쓰는 앱이 있으면 땀을 흘리고, 0–5시에는 존다. ‘동작 줄이기’를 켜면 멈춘다. 그림은 `Squirrel.swift` 에 코드로 있다.
- 기록: `~/Library/Application Support/dev.midagedev.tuk/clipboard.sqlite` (암호화하지 않음, 최대 1000개·이미지 합계 300MB)
- 떠 있는 앱 옆에 최근 2분의 CPU(코어 하나 = 100%)와 메모리 추이. 헬퍼 프로세스까지 합친 값
- battle 세션과 ego 탭으로 바로 가기: 앱 이름처럼 치거나 ⇥ 로 전체 목록. 세션은 `battle ls --json` 으로 읽고 `battle://session/번호` 로 간다. 탭은 AppleScript(자동화 권한)
- 앱 목록에서 ⌘Q 로 고른 앱 종료
- 자동 붙여넣기에만 손쉬운 사용 권한이 필요하다. 없으면 복사까지만 한다.
- 창을 띄우지 않고 모양 확인(`TUK_DARK=1` 어둡게, `TUK_SAY=말` 말풍선): `TUK_SHOT=/tmp/a.png TUK_MODE=clips TUK_DATA=<임시 폴더> TUK_PASTEBOARD=test build/Tuk.app/Contents/MacOS/Tuk`
