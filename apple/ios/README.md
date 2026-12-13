# Varamozhi Keyboard (വരമൊഴി) for iPhone & iPad

A 100% offline iOS Custom Keyboard Extension implementing phonetic Malayalam typing (Mozhi 2) with zero network access (`RequestsOpenAccess = false`).

## Features

- **Same layout & typing behavior as Android Varamozhi Keyboard**:
  - Compact QWERTY layout with `്`, `:`, `-`, `,`, `?`, `.` right on the alpha pane.
  - Glide typing that builds Malayalam the way the language does: whole words, words with endings, pieces of a word with sandhi (`കേരളം` + `il` gives `കേരളത്തിൽ`), and everyday romanizations (such as `x` for ക്സ്/ക്ഷ്, `g` for ജ്, `c` for ക്/സ്, `z` for സ്, `dh` for ദ). Live glide letters appear in a high-contrast bar across the space-bar row (iOS keyboard extensions cannot draw outside their own bounds).
  - Flick a key straight up for its Shift form (`t↑` gives `ട്`).
  - Four-tab settings panel inside the keyboard (touch and hold `1#൧`) with a live preview of the keys underneath: Style (three themes, four keycap shapes, regular/bold, reset all), Size (key height, row gap, bottom space with per-slider reset), Color (separate keycap and background colors for light and dark mode from a 10x9 grid with automatic high-contrast text), and Font (five Malayalam fonts and three Latin fonts chosen independently).
  - Sticky in-place 4x9 long-press picker shaded by phonetic distance from top-left to bottom-right, with pinned `◌േ`, `◌ോ` and bottom-right `×`.
  - Four symbol panes (`1#൧` -> `%₹൧` -> `൰൳൘` -> `൹ൠ◌഼`) covering all 118 Unicode 17.0 Malayalam block characters.
  - Repositioned-cursor vowel attachment (placing the cursor after `സ` in `സനിൽ` and typing `u` produces `സുനിൽ`).
  - Horizontal spacebar drag for cursor positioning.

## Installing on iPhone

1. **Sideload `.ipa` (AltStore / SideStore / Sideloadly)**:
   Download `VaramozhiKeyboard-iOS.ipa` and install it onto your iPhone with your free Apple ID.
2. **Or build in Xcode**:
   Download `VaramozhiKeyboard-iOS-Xcode.zip`, open `VaramozhiKeyboard.xcodeproj`, select your Apple ID under Signing & Capabilities on both `VaramozhiKeyboardApp` and `VaramozhiKeyboardExtension`, and click Run.
3. **Enable the keyboard**:
   Open **Settings -> General -> Keyboard -> Keyboards -> Add New Keyboard… -> Varamozhi Keyboard**.

## Fonts

Bundled under the SIL Open Font License 1.1 (license texts live in `Shared/Resources/Fonts/`): Sulekha, Gayathri, Manjari, Noto Sans Malayalam, Noto Serif Malayalam, Inconsolata, and Noto Sans. Georgia uses the built-in iOS system font.
