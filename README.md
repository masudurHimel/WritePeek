<p align="center">
  <img src="docs/images/icon.png" width="128" alt="WritePeek icon: a white pen nib on red">
</p>

<h1 align="center">WritePeek</h1>

<p align="center">
  Select text in a Mac app, press <b>Polish</b> or <b>Rephrase</b>, and put the better version back in its place.<br>
  Free and open source. Uses your own Claude Code sign-in. macOS 14 or later.
</p>

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/result-dark.png">
    <img src="docs/images/result-light.png" width="528" alt="Selected text in a message, with the WritePeek window below it showing the polished version and the buttons Replace, Copy and Try again">
  </picture>
</p>

Fixing a sentence with an AI assistant usually means copying it, switching to another window, pasting, asking, copying the answer and going back. WritePeek does it where you are writing.

<p align="center">
  <a href="docs/videos/how-it-works.mp4"><img src="docs/videos/how-it-works.gif" width="800" alt="Animation: a message is typed in a chat app and selected, the hotkey Shift Command C brings the buttons, Polish is pressed, WritePeek shows Thinking and then the polished text, and Replace puts it back in the message"></a><br>
  <sub>Click the animation to open the full video.</sub>
</p>

- **No API key.** It runs the `claude` command that is already on your Mac, with your own sign-in.
- **Out of the way.** One menu bar icon, no Dock icon. The buttons appear only when you press the hotkey.
- **Your choice of apps.** Every app is off until you turn it on.
- **Your rules.** Edit the instructions behind Polish and Rephrase, and pick Haiku, Sonnet or Opus.
- **Native.** Swift and SwiftUI, light and dark mode, no third-party code.

**On this page:** [Set up](#set-up) · [Use it](#use-it) · [Settings](#settings) · [Update](#update) · [Privacy and safety](#privacy-and-safety) · [How it works](#how-it-works) · [Troubleshooting](#troubleshooting) · [Development](#development)

## Set up

<p align="center">
  <a href="docs/videos/setup.mp4"><img src="docs/videos/setup.gif" width="800" alt="Animation: WritePeek is installed in two ways, first as a download and then built from source in Terminal. It is added under System and App Protection Override with Chat set to Always, and turned on in the chat app with the hotkey"></a><br>
  <sub>Both ways to install, on macOS 27.3, with the screens simplified. Click to open the full video.</sub>
</p>

### 1. Get Claude Code

Install [Claude Code](https://claude.com/claude-code) and sign in. This should print an answer:

```bash
claude -p "Say hello"
```

### 2. Install WritePeek

Download it or build it yourself. You get the same app either way.

#### Download

For macOS 14 or later, on Apple silicon and Intel.

1. Get **WritePeek.zip** from the [latest release](https://github.com/masudurHimel/WritePeek/releases/latest) and double-click it to unzip it.
2. Move **WritePeek** to your **Applications** folder and open it.
3. macOS blocks it the first time. Press **Done**.
4. Open **System Settings → Privacy & Security**, scroll down to **Security** and press **Open Anyway**. The button is there for about an hour after you tried to open the app.
5. Confirm that you want to open it, with your Mac password if macOS asks for it.

> [!NOTE]
> macOS blocks it because the app isn't [notarized](https://support.apple.com/en-us/102445): Apple hasn't checked it, which takes a paid developer account. GitHub builds each download from the code in this repository. If you would rather not make an exception for it, build it yourself.

#### Build from source

You need the Xcode Command Line Tools (`xcode-select --install`). Nothing else is downloaded.

```bash
git clone https://github.com/masudurHimel/WritePeek.git
cd WritePeek
bash Scripts/make-app.sh --install
```

This builds the app, copies it to `/Applications` and opens it. macOS doesn't block it, because it was made on your own Mac.

### 3. Let it into the apps you write in

WritePeek needs macOS's permission to read the selected text and paste the new one. It opens its **Permissions** screen until it has it.

**macOS 27.3 and later**

1. Open **System Settings → Privacy & Security → System & App Protection Override**.
2. Press **+** and add WritePeek.
3. Press **Choose Apps**, add each app you write in, and set it to **Always**.

> [!TIP]
> You don't need **Override System Protections**. It covers every app at once, but it also lets WritePeek control your whole Mac and reach all your data. With **Choose Apps**, macOS keeps WritePeek out of everything else.

**Earlier versions of macOS**

Open **System Settings → Privacy & Security → Accessibility** and turn on WritePeek.

### 4. Turn it on in those apps

Select some text in the app and press <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd>. The first time, WritePeek asks:

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/notice-dark.png">
    <img src="docs/images/notice-light.png" width="528" alt="A notice below the selected text: WritePeek is off in Messages, with the button Turn on">
  </picture>
</p>

Press **Turn on**. You can also do this under **Settings → Apps**.

## Use it

**1. Select text and press <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd>.** The buttons appear just below it. To get them each time you select text, without the hotkey, choose **Always** under **Settings → General**.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/buttons-dark.png">
    <img src="docs/images/buttons-light.png" width="528" alt="Selected text with the buttons Polish and Rephrase below it">
  </picture>
</p>

**2. Press Polish or Rephrase.** Polish corrects and tightens your text. Rephrase says the same thing in different words. Both keep the language you wrote in.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/thinking-dark.png">
    <img src="docs/images/thinking-light.png" width="528" alt="The WritePeek window while it waits for the answer, with the title Thinking">
  </picture>
</p>

**3. Choose what to do with the result.**

| Button | What happens |
| --- | --- |
| **Replace** | The new text takes the place of the selected text, and the window closes. <kbd>⌘</kbd> <kbd>Z</kbd> in the app brings the old text back |
| **Copy** | The new text goes to the clipboard, and the window closes |
| **Try again** | You get another version, worded differently |

Text that can't be edited, such as a web page, has no **Replace**.

### Keys

| Key | Action |
| --- | --- |
| <kbd>⇧</kbd> <kbd>⌘</kbd> <kbd>C</kbd> | Show the buttons for the selected text. You can change it in Settings |
| <kbd>P</kbd> or <kbd>R</kbd> | Polish or Rephrase, while the buttons are up |
| <kbd>Return</kbd> | Replace |
| <kbd>Esc</kbd> | Close |

If you chose **Always** and the buttons came up by themselves, press the hotkey once before <kbd>P</kbd>, <kbd>R</kbd> or <kbd>Esc</kbd>. Until then, your keys still go to the app you are writing in.

### The menu bar icon

Click the pen to pause WritePeek, turn it on or off in the app in front, open Settings, or quit. When a check has found a new version, the menu also has a link to it.

## Settings

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-general-dark.png">
    <img src="docs/images/settings-general-light.png" width="560" alt="General settings: when to show the buttons, hotkey, Claude model, what happens after a press, and pause">
  </picture>
</p>

| Setting | Choices |
| --- | --- |
| Show the buttons | Only when you press the hotkey (the default), or each time you select text |
| Hotkey | Any letter or number with at least two of ⌘ ⇧ ⌥ ⌃ |
| Claude model | Haiku (the default, and the fastest), Sonnet or Opus |
| After I press a button | Show the result first, or replace the text right away |
| Pause WritePeek | No buttons until you turn it off |

**Apps** lists what is installed, and everything starts switched off. **Writing** holds the instructions for each button, and **Reset** brings back the original ones. **Updates** has a **Check now** button and a switch to check once a day, which is off until you turn it on.

<p align="center">
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-apps-dark.png">
    <img src="docs/images/settings-apps-light.png" width="400" alt="Apps settings: a switch for each app, with Mail, Messages and Notes on">
  </picture>
  &nbsp;
  <picture>
    <source media="(prefers-color-scheme: dark)" srcset="docs/images/settings-writing-dark.png">
    <img src="docs/images/settings-writing-light.png" width="400" alt="Writing settings: editable instructions for Polish and Rephrase">
  </picture>
</p>

## Update

Open **Settings → Updates** and press **Check now**, or turn on **Check once a day**. When there is a new version, it is also in the menu of the pen icon. WritePeek doesn't install it for you:

1. Press **Get the update**, then download **WritePeek.zip** from the page that opens and double-click it to unzip it.
2. Quit WritePeek from its menu bar icon.
3. Move the new **WritePeek** to your **Applications** folder, choose **Replace**, and open it.
4. macOS blocks it, as it did the first time. Press **Done**, then **Open Anyway** under **System Settings → Privacy & Security**.
5. Remove WritePeek from the macOS permission list and add it again, as in [step 3 of the setup](#3-let-it-into-the-apps-you-write-in).

Your settings stay as they were.

If you built it from source, run this in the `WritePeek` folder instead, then do step 5:

```bash
git pull
bash Scripts/make-app.sh --install
```

> [!NOTE]
> Steps 4 and 5 come back with every update because WritePeek has no Apple developer signature, so macOS treats each new version as a new app.

## Privacy and safety

**Your text goes to Claude only after you press Polish or Rephrase.** Selecting text sends nothing.

- **What is sent:** the selected text and your instructions, through your own Claude Code account. **Try again** also sends up to three versions you have already seen. Anthropic handles it under the terms of your account.
- **What is kept:** nothing. WritePeek doesn't store your text or write it to a log, and it tells Claude Code not to save the session.
- **WritePeek makes no network calls of its own, except to check for updates.** Everything else goes through the `claude` command that it runs on your Mac. The command starts when the buttons appear, but gets no text until you press one. There are no analytics, no accounts and no WritePeek server.
- **The update check is yours to start.** It runs when you press **Check now**, or once a day if you turn that on. It asks GitHub for the address of the latest release and sends nothing about you or your text, though GitHub sees your IP address, as with any visit. Nothing is downloaded or installed: the button opens the release page in your browser. All of that code is in [Updates.swift](Sources/WritePeek/Updates.swift).
- **Password fields are skipped.** While one is active, WritePeek reads nothing and pastes nothing.
- **Selected text is never treated as an instruction.** It is marked as data to rewrite, and Claude runs without tools, so it can't open files or run commands.
- **It checks before pasting.** If the selection has changed or another app is in front, it leaves your text alone and offers **Copy** instead.
- **Your clipboard comes back.** WritePeek borrows it to paste, then restores what was there.

## How it works

```mermaid
sequenceDiagram
    actor You
    participant App as The app you write in
    participant WP as WritePeek
    participant CC as claude command
    You->>App: Select text
    You->>WP: Press the hotkey
    WP->>App: Read the selection
    WP-->>You: Polish and Rephrase buttons
    WP->>CC: Start it early, with nothing sent
    You->>WP: Press Polish
    WP->>CC: Selected text and your instructions
    CC-->>WP: The new text, as it is written
    WP-->>You: Result window
    You->>WP: Press Replace
    WP->>App: Check that the selection is unchanged
    WP->>App: Paste, then restore the clipboard
```

- **Reading** uses the macOS Accessibility API. If an app doesn't share its text that way, the hotkey copies the selection and puts the clipboard back.
- **Claude** starts while the buttons are on screen, so a press doesn't wait for it to launch. On the Mac it was built on, a short sentence with Haiku took about a second. Each answer uses a new process, so nothing carries over from one text to the next.
- **Pasting** uses the app's own Copy and Paste menu items, and falls back to key presses sent to that app alone.

## Troubleshooting

| What you see | What to do |
| --- | --- |
| macOS says WritePeek was not opened | Press **Done**, then **Open Anyway** under **System Settings → Privacy & Security**. See [Download](#download) |
| No buttons | Press the hotkey. WritePeek then says what is wrong: paused, off in this app, or blocked by macOS |
| "macOS isn't letting WritePeek into …" | Press **Allow**, then set that app to **Always** under **Choose Apps** |
| It stopped working after an update | Remove WritePeek from the macOS permission list and add it again. See [Update](#update) |
| "Select some text first" | The app didn't hand over its selection. Select the text again and press the hotkey |
| Nothing comes back from Claude | Open **Settings → Permissions** and press **Test** next to Claude. It shows the error |
| Another app uses the same hotkey | Choose other keys under **Settings → General** |

**Limits:** about 2,000 words at a time. WritePeek needs an internet connection, and it doesn't open by itself after a restart; add it under **System Settings → General → Login Items** if you want that.

**What has been tried:** Replace has been used for real in Discord on macOS 27.3. Other apps, full-screen spaces and second displays need more testing, and [reports are welcome](https://github.com/masudurHimel/WritePeek/issues/new).

## Development

```bash
swift test                            # unit tests
bash Scripts/make-app.sh              # build build/WritePeek.app
bash Scripts/make-app.sh --install    # also install and open it
bash Scripts/make-app.sh --universal  # for Apple silicon and Intel; needs Xcode
bash Scripts/make-screenshots.sh      # redraw the pictures on this page
```

<details>
<summary>If the build says <code>SwiftUIMacros</code> was not found</summary>

The macOS 27.3 SDK needs a part that comes only with Xcode. `make-app.sh` uses the 26.5 SDK instead when it is installed. For the tests, name it yourself:

```bash
SDKROOT=/Library/Developer/CommandLineTools/SDKs/MacOSX26.5.sdk swift test
```

Without that SDK, install Xcode.

</details>

<details>
<summary>Publishing a new version</summary>

Change the number in `VERSION` and merge to `master`. GitHub Actions then runs the tests, builds the app for Apple silicon and Intel, and publishes `WritePeek.zip` on the [Releases page](https://github.com/masudurHimel/WritePeek/releases). A merge that leaves `VERSION` alone publishes nothing new. On a pull request it only builds and checks the app, and keeps the zip with that run.

</details>

<details>
<summary>Checking the whole flow on a real Mac</summary>

This opens a sample in TextEdit, and in Chrome if it is installed, and goes through the flow with real clicks and keys:

```bash
open -n /Applications/WritePeek.app --args --selftest
```

Quit WritePeek first, and leave the mouse and keyboard alone for about a minute. The result is in `~/Library/Application Support/WritePeek/selftest.txt`. On macOS 27.3 and later this check needs **Override System Protections**, because it sends clicks and keys to the whole system. Remove that permission afterwards.

To time a rewrite without the interface:

```bash
echo "your text" | /Applications/WritePeek.app/Contents/MacOS/WritePeek --rewrite polish --warm
```

</details>

<details>
<summary>Project layout</summary>

```
Sources/WritePeek/
  main.swift            Start-up and the Settings window
  Coordinator.swift     The flow: selection, buttons, result, replace
  Listening.swift       The hotkey, and noticing selections
  TextAccess.swift      Reading and pasting in other apps
  ClaudeRunner.swift    Running the claude command
  Rewriting.swift       What is sent to Claude, and reading its answer
  FloatingPanel.swift   The buttons and the result window
  SettingsView.swift    The Settings screens
  AppSettings.swift     What is remembered
  MenuBar.swift         The menu bar icon and its menu
  Updates.swift         The update check, the only network code
  SelfTest.swift        The real-Mac check and the pictures
Resources/              App info, icon and the Polish instructions
Scripts/                Build, icon and pictures
Tests/                  Unit tests
.github/workflows/      Builds the app and publishes the download
```

</details>

## The Peek family

- [StatPeek](https://github.com/masudurHimel/StatPeek): CPU, memory, battery and network speed
- [ClipPeek](https://github.com/masudurHimel/ClipPeek): clipboard history
- [DayPeek](https://github.com/masudurHimel/DayPeek): today's reminders
- [MonthPeek](https://github.com/masudurHimel/monthpeek): calendar

## License

[MIT](LICENSE)
