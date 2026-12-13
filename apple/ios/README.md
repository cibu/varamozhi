# Varamozhi Keyboard (വരമൊഴി) for iPhone & iPad

A 100% offline iOS Custom Keyboard Extension implementing phonetic Malayalam typing (Mozhi 2) with zero network access (`RequestsOpenAccess = false`).

## Features

- **Same layout & typing behavior as Android Varamozhi Keyboard**:
  - Compact QWERTY layout with `്`, `:`, `-`, `,`, `?`, `.` right on the alpha pane.
  - Glide typing that builds Malayalam the way the language does: whole words, words with endings, or pieces of a word, with sandhi applied when a stroke continues the word before it (`കേരളം` + `il` gives `കേരളത്തിൽ`).
  - Flick a key straight up for its Shift form (`t↑` gives `ട്`).
  - Settings inside the keyboard (touch and hold `#1൧`): three themes, four keycap shapes, four fonts, bold, and left- or right-handed layout.
  - Sticky in-place 4x9 long-press picker shaded by phonetic distance from top-left to bottom-right, with pinned `◌്`, `◌േ`, `◌ോ` and bottom-right `×`.
  - Four symbol panes (`#1൧` -> `%₹൧` -> `൰൳൘` -> `൹ൠ◌഼`) covering all 118 Unicode 17.0 Malayalam block characters.
  - Repositioned-cursor vowel attachment (placing the cursor after `സ` in `സനിൽ` and typing `u` produces `സുനിൽ`).
  - Horizontal spacebar drag for cursor positioning.

## Installing on iPhone

1. **Sideload `.ipa` (AltStore / SideStore / Sideloadly)**:
   Download `VaramozhiKeyboard-iOS.ipa` and install it onto your iPhone with your free Apple ID.
2. **Or build in Xcode**:
   Download `VaramozhiKeyboard-iOS-Xcode.zip`, open `VaramozhiKeyboard.xcodeproj`, select your Apple ID under Signing & Capabilities on both `VaramozhiKeyboardApp` and `VaramozhiKeyboardExtension`, and click Run.
3. **Enable the keyboard**:
   Open **Settings -> General -> Keyboard -> Keyboards -> Add New Keyboard… -> Varamozhi Keyboard**.

## Bundled fonts

Manjari and Chilanka (Swathanthra Malayalam Computing) are bundled under the SIL Open Font License 1.1; the license texts are in `Shared/Resources/Fonts/`.
