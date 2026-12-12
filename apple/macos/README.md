# Varamozhi Keyboard (വരമൊഴി) for MacBook (macOS)

A 100% offline native macOS `InputMethodKit` input method implementing phonetic Malayalam typing (Mozhi 2), matching the Windows Varamozhi Keyboard.

## Features

- Universal binary (`arm64` Apple Silicon + `x86_64` Intel, macOS 12.0+).
- Built-in compiled Mozhi 2 ruleset (`0xc24b76fa578b906e`), zero network calls.
- `Ctrl + Space` or `F12` toggles Malayalam / English mode.
- Repositioned-cursor vowel attachment (placing the cursor after `സ` in `സനിൽ` and typing `u` produces `സുനിൽ`).
- Menu bar actions: **Malayalam typing**, **Typing guide**.

## Installing on macOS

1. Download and run `VaramozhiKeyboard-macOS.pkg` (or unzip `VaramozhiKeyboard-macOS.zip` and double-click `Install Varamozhi Keyboard.command`).
2. Open **System Settings -> Keyboard -> Text Input -> Input Sources -> Edit -> +**.
3. Search for **Malayalam**, select **Varamozhi Keyboard**, and click **Add**.
4. Log out and back in once if it does not appear immediately.
