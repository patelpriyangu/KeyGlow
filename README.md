# KeyGlow

A small macOS menu bar app that turns your MacBook's keyboard light on in the dark and off in the light, at a light level **you** choose.

macOS can adjust the keyboard light by itself, but it can leave the keys lit in ordinary indoor lighting and has no setting for the switch-off point. KeyGlow adds one.

## What it does

- Reads the built-in light sensor twice a second and shows the current level in lux.
- Turns the keys off when the room reaches your chosen level, and back on when it falls below 80% of it. It waits for three matching readings, so a passing shadow doesn't make the keys flicker.
- Shows the state in the menu bar: a filled key with rays when the keys are on, an outlined key when they are off.

## Requirements

- A MacBook with Apple silicon (M1 or later), a backlit keyboard and a light sensor
- macOS 14 or later

Tested only on a 14-inch MacBook Pro (M1 Pro, 2021) with macOS 27.0.1. Other models may not work.

## Install

1. Download `KeyGlow.dmg` from the [latest release](https://github.com/patelpriyangu/KeyGlow/releases/latest).
2. Open it and drag KeyGlow into Applications.
3. Open KeyGlow from Applications.

> [!WARNING]
> **macOS will show a security warning the first time you open KeyGlow.** The app isn't signed with a paid Apple Developer ID or notarised, so Apple has not checked it. If you're happy to run it, close the warning, go to **System Settings > Privacy & Security**, scroll down and click **Open Anyway**. If you'd rather not, read the code and build it yourself, as below.

## Build it yourself

You need Xcode or its Command Line Tools.

```bash
git clone https://github.com/patelpriyangu/KeyGlow.git
cd KeyGlow
./build.sh
open KeyGlow.app
```

To keep it, drag `KeyGlow.app` into your Applications folder. To make the DMG, run `./make-dmg.sh`.

## Use

Click the key icon in the menu bar.

| Control | What it does |
|---|---|
| **Control keyboard light** | Turns KeyGlow on, or hands control back to macOS |
| **Keys off at … lux or brighter** | Sets the switch-off light level |
| **Turn keys off in this light** | Sets that level from the light in the room now |
| **Brightness when on** | Sets how bright the keys are when lit |
| **Open at login** | Starts KeyGlow when you log in |

## Good to know

- KeyGlow uses CoreBrightness, a private Apple framework. A macOS update could break it, and it isn't suitable for the Mac App Store.
- While it runs, it turns off macOS's own automatic keyboard brightness. Quitting KeyGlow turns that back on. If KeyGlow is force-quit, turn it back on in System Settings > Keyboard.
- It makes no network connections and collects no data.

## Checks

```bash
./KeyGlow.app/Contents/MacOS/KeyGlow --test
```

Quit KeyGlow first. This tests the switching rule, then briefly changes the keyboard light and restores it.

## Licence

[MIT](LICENSE)
