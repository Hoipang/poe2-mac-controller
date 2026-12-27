<p align="center"><img src="assets/logo.png" width="180" alt="PoE2 Mac Controller"></p>

<h1 align="center">PoE2 Mac Controller</h1>

<p align="center">
  <b>Native controller support for Path of Exile 2 on macOS</b><br>
  Xbox, PlayStation, Switch Pro and more, through Steam Input, with rumble.
</p>

<p align="center">
  <a href="https://github.com/Hoipang/poe2-mac-controller/releases/latest"><img alt="Download" src="https://img.shields.io/github/v/release/Hoipang/poe2-mac-controller?label=download&color=e2be6a"></a>
  <img alt="macOS 13+" src="https://img.shields.io/badge/macOS-13%2B-282829">
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-282829">
  <a href="LICENSE"><img alt="MIT license" src="https://img.shields.io/badge/license-MIT-282829"></a>
</p>

<p align="center">
  <a href="#english">English</a> ·
  <a href="#简体中文">简体中文</a> ·
  <a href="#繁體中文">繁體中文</a> ·
  <a href="#日本語">日本語</a> ·
  <a href="#한국어">한국어</a> ·
  <a href="#русский">Русский</a> ·
  <a href="#español">Español</a> ·
  <a href="#português">Português</a> ·
  <a href="#deutsch">Deutsch</a> ·
  <a href="#français">Français</a>
</p>

---

The Mac version of Path of Exile 2 ships without working controller support: plug in a controller and nothing
happens. **PoE2 Mac Controller** turns on the game's own controller mode, the same one Windows and console players
have. It's not keyboard or mouse emulation:

- 🎮 **Real controller mode:** the game's controller UI, targeting, button prompts and menus.
- 📳 **Rumble:** hits, skills, menus and the low-life heartbeat, played from the game's own haptic effects as on
  Windows.
- 👥 **Local co-op:** up to 4 controllers on one Mac, one per player.
- 🕹️ **Any controller Steam supports:** Xbox, PlayStation (DualSense, DualShock 4), Switch Pro, Steam Controller,
  Steam Deck and generic pads, with Steam's button remapping.
- ⚙️ **"Controller" in Options → Input:** plus the game's controller and vibration settings.
- 🧹 **Clean install:** no game file is changed; uninstall restores everything.
- 🤝 **Works with [PoE2 Mac Boost](https://github.com/Hoipang/poe2-mac-boost)**, which raises the frame rate by about 90% in
  town. Install either or both, in any order: they share Steam's launch option.

> [!TIP]
> **Want more FPS?** [**PoE2 Mac Boost**](https://github.com/Hoipang/poe2-mac-boost), from the same author, boosts
> Path of Exile 2's frame rate on Mac: on an M3 Max, town goes from **46.8 to 88.3 fps** on average (1% low 29.8 → 58.8)
> and maps from 65.1 to 101.0, with less stutter. It installs next to this tool in either order: the two share
> Steam's launch option.

> [!WARNING]
> **Unofficial, and against the game's rules.** Grinding Gear Games' Terms of Use forbid modifying the game client,
> and this tool runs code inside it. It doesn't automate anything, read game data for an advantage, or touch network
> traffic. It only fills in the controller pieces the Mac version is missing. Still, **use it at your own risk**.
> This project isn't affiliated with or endorsed by Grinding Gear Games.

## Requirements

- A Mac with Apple Silicon (M1 or newer), macOS 13 or newer
- Path of Exile 2 from **Steam**
- A controller, connected to the Mac by USB or Bluetooth

## Install

1. **[Download the latest release](https://github.com/Hoipang/poe2-mac-controller/releases/latest)**
   (`PoE2-Mac-Controller-x.y.z.dmg`), open it, and drag **PoE2 Mac Controller** to **Applications**.
2. **Open it.** The app isn't notarized by Apple, so macOS refuses the first time. Click **Done**, then go to
   **System Settings → Privacy & Security**, scroll down, click **Open Anyway** and confirm.
3. **Click Install.** If Steam is open, the app asks to quit it once, because Steam only reads its settings at start.
4. **Start Path of Exile 2 from Steam** and press any button on your controller.

That's it. When the game updates, open the app: it shows whether the new game version is supported.

<details>
<summary>What does Install change?</summary>

It copies the library to `~/Library/Application Support/poe2-mac-controller` and sets two Steam settings for
Path of Exile 2 only: a launch option, and Steam Input on. It edits nothing else in Steam (it checks before
writing) and keeps a backup. No game file is touched, so Steam's *Verify integrity of game files* never undoes it.

With PoE2 Mac Boost installed too, the two share the launch option:
either app's launcher loads both, so whichever was installed first keeps it.

To set it up by hand instead:
- *Steam → Path of Exile 2 → Properties → General → Launch Options:*
  `"/Users/<you>/Library/Application Support/poe2-mac-controller/launch.sh" %command%`
  (or PoE2 Mac Boost's launcher, if it's already there)
- *Steam → Path of Exile 2 → Properties → Controller:* **Enable Steam Input**

</details>

## Using it

- **Switching modes:** press a controller button and the game switches to controller mode. Touch the mouse or
  keyboard and it switches back. You can also pick **Controller** in *Options → Input → Input Method*.
- **Buttons:** remap anything in *Steam → Path of Exile 2 → Properties → Controller*. On Nintendo controllers the
  on-screen letters match the letters printed on your controller (Steam's default). On PlayStation controllers, pressing
  the touchpad is the game's Touch Pad button (Back on Xbox), as the game's own button prompts name it.
- **Open Steam's Controller Configurator only while the game is running.** Steam learns this tool's layout,
  **PoE2 Mac gamepad**, when the game starts. With the game closed, the Configurator doesn't know it and offers other
  layouts; picking one there replaces this tool's layout, and the controller then does nothing in game. If that
  happens, the app shows it and offers **Use This Tool's Layout**.
- **Rumble:** follows the game's own vibration settings, in *Options → Input*.
- **Settings:** in the app, click **Settings** (or press ⌘,) to open them in the window: controller support (the master
  switch), rumble, the area panel fix and the input-method icon in the options menu. The ⓘ next to each says what it
  does. Changes apply the next time the game starts.

## Uninstall

Open the app and click **Uninstall**. It removes the library and puts both Steam settings back exactly as they were.
If PoE2 Mac Boost is still installed, the launch option goes to Boost's launcher instead, so Boost keeps working.
Then delete the app.

## Troubleshooting

| Problem | Fix |
|---|---|
| "This game version isn't supported yet" | The game was updated in a way that needs a new release. The game still runs normally, just without controller support. Watch this repository for an update. |
| The controller does nothing | Check that Steam sees it (*Steam → Settings → Controller*), and that Steam Input is on for Path of Exile 2. Open the app: all four lines should be checked. |
| The controller is detected but buttons do nothing in game | Steam is using another controller layout for Path of Exile 2 (for example one picked in the Controller Configurator while the game was closed, or one made earlier for keyboard and mouse mapping). Open the app: if it says **Steam has its own layout saved for Path of Exile 2**, click **Use This Tool's Layout**. Otherwise, start the game, then in Steam right-click Path of Exile 2 → *Properties → Controller* → **Controller Configurator**, and check that the layout in use is **PoE2 Mac gamepad**. |
| Install worked but the game ignores the controller, and there's no log | Update the app: version 0.1.1 and older could write Steam's settings to the wrong place when Steam keeps more than one account folder (such as `anonymous`). |
| Steam says "Failed to start process for this game: OS Error 0" | Update both apps: open the app and click **Update** (PoE2 Mac Boost too, if you have it). On macOS 27, versions 0.1.4 and older start the game through a script that Steam runs under Rosetta, which macOS 27 doesn't install by default. 0.1.5 starts it natively, no Rosetta needed. Can't update right now? Run `softwareupdate --install-rosetta --agree-to-license` in Terminal. |
| The app says Steam isn't set up | Quit Steam completely (*Steam → Quit Steam*), then click Install again. |
| No rumble | Check the game's vibration settings in *Options → Input*, and that your controller's rumble works in Steam's controller test. |
| Anything else | Click **Show Log** in the app and attach the log to an [issue](https://github.com/Hoipang/poe2-mac-controller/issues). It contains no account details, but your Mac username appears in file paths. |

## How it works

The Mac client already contains the game's complete controller code, but a few Mac-only gaps switch it off: there's
no controller backend, two checks reject controller mode, the rumble object is never created, and one menu crashes in
controller mode. This tool fills in exactly those gaps, so the game's own controller code runs. Controllers are read
through Steam Input. The details, and why it's built the way it is: **[docs/how-it-works.md](docs/how-it-works.md)**.

## Languages

### English
**PoE2 Mac Controller**: controller and gamepad support for **Path of Exile 2 on Mac** (macOS, Apple Silicon, Steam).
Use an Xbox, PlayStation (DualSense, DualShock 4), Switch Pro or Steam controller in PoE2 on macOS, with rumble.

### 简体中文
**PoE2 Mac Controller**：让 **流放之路2（Path of Exile 2）Mac 版** 支持手柄。适用于 macOS（Apple Silicon）Steam 版，
通过 Steam Input 支持 Xbox、PlayStation（DualSense、DualShock 4）、Switch Pro 等手柄，并支持震动反馈。
不是键鼠映射，而是开启游戏自带的手柄模式。

### 繁體中文
**PoE2 Mac Controller**：讓 **流亡黯道2（Path of Exile 2）Mac 版** 支援手把／控制器。適用於 macOS（Apple Silicon）
Steam 版，透過 Steam Input 支援 Xbox、PlayStation（DualSense、DualShock 4）、Switch Pro 等控制器，並支援震動。
不是鍵鼠映射，而是啟用遊戲內建的手把模式。

### 日本語
**PoE2 Mac Controller**：**Path of Exile 2（パス・オブ・エグザイル2）Mac 版** でコントローラー（ゲームパッド）を
使えるようにするツールです。macOS（Apple Silicon）の Steam 版に対応し、Steam Input 経由で Xbox、PlayStation
（DualSense、DualShock 4）、Switch Pro コントローラーなどが振動付きで使えます。キーボード・マウスの割り当てではなく、
ゲーム本来のコントローラーモードを有効にします。

### 한국어
**PoE2 Mac Controller**: **패스 오브 엑자일 2(Path of Exile 2) Mac 버전**에서 컨트롤러(게임패드)를 쓸 수 있게
해 주는 도구입니다. macOS(Apple Silicon) Steam 버전용이며, Steam Input을 통해 Xbox, PlayStation(DualSense,
DualShock 4), Switch Pro 컨트롤러 등을 진동과 함께 지원합니다. 키보드·마우스 매핑이 아니라 게임 자체의
컨트롤러 모드를 켭니다.

### Русский
**PoE2 Mac Controller**: поддержка геймпада и контроллера для **Path of Exile 2 на Mac** (macOS, Apple Silicon,
Steam). Xbox, PlayStation (DualSense, DualShock 4), Switch Pro и другие контроллеры через Steam Input, с вибрацией.
Это не эмуляция клавиатуры и мыши: включается собственный режим контроллера игры.

### Español
**PoE2 Mac Controller**: soporte de mando para **Path of Exile 2 en Mac** (macOS, Apple Silicon, Steam). Usa un
mando de Xbox, PlayStation (DualSense, DualShock 4) o Switch Pro mediante Steam Input, con vibración. No emula
teclado ni ratón: activa el modo de mando propio del juego.

### Português
**PoE2 Mac Controller**: suporte a controle para **Path of Exile 2 no Mac** (macOS, Apple Silicon, Steam). Use um
controle de Xbox, PlayStation (DualSense, DualShock 4) ou Switch Pro pelo Steam Input, com vibração. Não emula
teclado e mouse: ativa o modo de controle do próprio jogo.

### Deutsch
**PoE2 Mac Controller**: Controller- und Gamepad-Unterstützung für **Path of Exile 2 auf dem Mac** (macOS, Apple
Silicon, Steam). Xbox-, PlayStation- (DualSense, DualShock 4) und Switch-Pro-Controller über Steam Input, mit
Vibration. Keine Tastatur- oder Maus-Emulation: Der eigene Controller-Modus des Spiels wird aktiviert.

### Français
**PoE2 Mac Controller** : prise en charge des manettes pour **Path of Exile 2 sur Mac** (macOS, Apple Silicon,
Steam). Manettes Xbox, PlayStation (DualSense, DualShock 4) et Switch Pro via Steam Input, avec vibrations. Pas
d'émulation clavier-souris : le mode manette natif du jeu est activé.

## License

[MIT](LICENSE). Path of Exile is a trademark of Grinding Gear Games; Steam of Valve; Mac and macOS of Apple; Xbox of
Microsoft; PlayStation and DualSense of Sony Interactive Entertainment; Switch of Nintendo. They're named only to
describe compatibility.
