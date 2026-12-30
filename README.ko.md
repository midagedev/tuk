# tuk

**90년대 SF 애니메이션에서 튀어나온 듯한 macOS 런처.** 앱을 바꾸고, 복사한 것을 찾고, 터미널을 열고, 지금 Mac 이 무엇으로 바쁜지 봅니다.
[English](README.md)

![tuk 이 바탕 화면 위에 열리고, 목록이 다이얼을 따라 돌고, 클립보드로 갔다가 옛 화면이 꺼지듯 접힌다](docs/pictures/film.webp)

**[Mac 용 내려받기](https://github.com/midagedev/tuk/releases/latest/download/Tuk-arm64.zip)** · Apple silicon, macOS 15 이상 · 서명과 공증을 받았습니다

압축을 풀고 엽니다. 처음 켜면 할 일을 안내합니다. 응용 프로그램 폴더로 옮기기, 단축키 바꾸기, 로그인할 때 시작하기를 그 자리에서 합니다.

또는 Homebrew 로 받습니다. 최신 Homebrew 는 개인 tap 을 먼저 신뢰한다고 알려 주어야 합니다.

```sh
brew tap midagedev/tap
brew trust --cask midagedev/tap/tuk   # 이 명령이 없는 예전 Homebrew 면 건너뜁니다
brew install --cask midagedev/tap/tuk
```

## 단축키

| | |
|---|---|
| <kbd>⌘Space</kbd> | 열기. Spotlight 이 이 키를 쓰고 있으면 <kbd>⌥Space</kbd> |
| <kbd>⌥V</kbd> | 클립보드 |
| 두 손가락으로 위아래 | 다이얼 돌리기. 한 줄마다 트랙패드가 톡 울립니다. 가운데를 누르면 열립니다 |
| 두 손가락으로 옆으로 | 옆 탭 |
| <kbd>⌘K</kbd> | 고른 앱이나 기록에 할 수 있는 일: 숨기기, Finder 에서 보기, 한 줄로 복사 등 |
| <kbd>></kbd> | 명령만 찾기: 화면 잠그기, 다크 모드, 폴더, 시스템 설정의 각 화면 |
| 앱에서 <kbd>→</kbd> | 그 앱의 창들(창 탭을 켰을 때) |
| <kbd>⌘,</kbd> | 설정: 위의 두 키 바꾸기, 로그인할 때 시작, 자동 붙여넣기 |
| <kbd>↩</kbd>, <kbd>⌘1</kbd>–<kbd>⌘9</kbd> | 앱으로 가기, 또는 기록을 다시 복사하기 |
| <kbd>⇥</kbd>, <kbd>⌃⇥</kbd> | 다음 탭. 터미널에서는 <kbd>⌃⇥</kbd> 만 |
| <kbd>⌘T</kbd> | 터미널 |
| <kbd>⌘Q</kbd> | tuk 이 아니라 고른 앱을 종료 |
| <kbd>esc</kbd> | 닫기 |

<kbd>⌘Space</kbd> 로 열려면 *시스템 설정 → 키보드 → 키보드 단축키 → Spotlight* 에서 *Spotlight 검색 보기* 를 끕니다. 끄고 나면 tuk 이
알아서 옮겨 갑니다.

### 창 탭 (켜야 생깁니다)

<kbd>⌘,</kbd> 에서 *창 탭* 을 켜면 열린 창들을 그림으로 펼쳐 놓고 고릅니다. macOS 는 화면 기록 권한이 있어야 창의 그림을 주기 때문에 처음에는 꺼져
있습니다. 그 탭을 볼 때만 창마다 작은 그림을 한 장씩 뜨고, 닫으면 버립니다. 녹화하거나 저장하거나 보내지 않습니다.

## 하는 일

- **이름을 치세요.** 오타(`safrai`), 머리글자(`vsc`), 초성, 영문 앱의 한글 이름, 한/영을 잘못 둔 입력까지 알아듣습니다. 셈과 단위(`128*1.1`, `34평`)는
  다이얼 가운데에 바로 답이 나오고, 맞는 것이 없으면 웹이나 터미널로 보냅니다.
- **앱.** 떠 있는 앱이 먼저, 그다음 최근에 쓴 앱. 줄마다 최근의 CPU 와 메모리를 헬퍼까지 합쳐 보여 줍니다.
- **Mac 의 상태.** 코어마다의 CPU, 메모리, GPU, 네트워크, 디스크, 배터리, 발열이 앱 옆에 있습니다.
- **클립보드.** 글, 그림, 파일을 1,000개까지. 손쉬운 사용 권한을 주면 붙여넣기까지, 없으면 복사까지 합니다.
- **터미널.** 로그인 셸 하나. [여울](https://github.com/midagedev/yeoul)로 그립니다. 창을 닫아도 계속 돌고, 옛 브라운관처럼 휜 유리와
  주사선 너머로 보입니다.

![휜 유리 너머로 보이는 tuk 의 터미널](docs/pictures/terminal.webp)

- **[battle](https://github.com/midagedev/battle) 세션.** battle 이 깔려 있을 때만 탭이 생깁니다.
- **ego lite 탭.** 그 브라우저가 떠 있고 허락하면 앱과 함께 이름으로 찾습니다.

움직임은 기다리게 하지 않습니다. 첫 장면부터 칠 수 있고, 닫으면 그림이 꺼지는 동안 키보드는 이미 원래 앱에 돌아가 있습니다. 시스템 설정의
*동작 줄이기* 를 켜면 모두 멈춥니다.

## 알아 둘 것

- 복사한 것은 `~/Library/Application Support/dev.midagedev.tuk/clipboard.sqlite` 에 **암호화하지 않고** 남깁니다. 암호 관리자가 감추라고
  표시한 것은 남기지 않습니다. 메뉴에서 모두 지울 수 있습니다.
- 네트워크를 쓰지 않고 아무것도 보내지 않습니다. 새 판도 스스로 찾지 않습니다. GitHub 의 *Watch → Releases* 로 알 수 있습니다.
- 지우려면 *로그인할 때 시작* 을 끄고, 종료하고, 앱과 위 폴더를 지웁니다.

## 만들기

```sh
git clone https://github.com/midagedev/tuk && cd tuk
./build.sh && open build/Tuk.app
swift test
```

Xcode 16 이상이 필요합니다. 짜임과 창을 띄우지 않고 보는 법은 [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

[MIT](LICENSE). 글꼴은 [Chakra Petch](Fonts/OFL-chakrapetch.txt) 와 [Orbit](Fonts/OFL-orbit.txt), SIL Open Font License.
