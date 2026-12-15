# Varamozhi Keyboard (വരമൊഴി) for iPhone & iPad

A 100% offline iOS Custom Keyboard Extension implementing phonetic Malayalam typing (Mozhi 2) with zero network access (`RequestsOpenAccess = false`).

Current version: 1.9.0 (build 15).

## Features

- **Same layout & typing behavior as Android Varamozhi Keyboard**:
  - Compact QWERTY layout with `:`, `-`, `,`, `?`, `.` right on the alpha pane. The `q` key types the virama, as the backtick does, and shows `്` small at its corner; Shift or a flick up gives `ഖ്`.
  - A tap counts on the keycap and a little beyond it (15% of the cap's height on every side, never past the middle of the gap to the next key), so a touch between two keys types nothing. A glide can still start between two keys.
  - Glide typing powered by a 4,096-piece subword 3-gram language model that builds Malayalam the way the language does: whole words, words with endings, pieces of a word with sandhi (`കേരളം` + `il` gives `കേരളത്തിൽ`), and everyday romanizations (such as `x` for ക്സ്/ക്ഷ്, `g` for ജ്, `c` for ക്/സ്, `z` for സ്, `dh` for ദ). Confident strokes auto-accept directly; tapping Backspace right after undoes the word and opens the full candidate pane. A glide may start on any letter, `q` included.
  - The letters glided so far appear in a bar that you can drag directly on the keyboard and size from 60% to 160%, shrinking text smoothly to fit without ellipses. The bar also shows the capital of a flicked key, and fades out when the finger lifts.
  - The key beside `×` in the glide suggestions shows what a tap switches to: a tie for words that continue the text before the cursor, a space bar for new words.
  - The keyboard learns words, word pairs, subwords/morphemes, and consonant clusters on this phone so glide suggestions adapt to how you write. Learned data stays in the keyboard's own storage (`learned_words.tsv` in the extension's container); learning can be switched off (visibly grayed out) and cleared on the Glide tab of the settings.
  - Flick a key straight up for its Shift form (`t↑` gives `ട്`).
  - Five-tab settings panel inside the keyboard (touch and hold `1#൧`) with a clearly labeled live preview (`Preview only (not the active keyboard)`) showing two shaded Malayalam candidate/long-press rows above the keys: Style (three themes, four keycap shapes, System/Light/Dark appearance, Bold toggle, Reset), Size (key height, row gap, bottom space with per-slider reset, and an outline of where a tap counts for each key), Color (separate keycap and background colors for light and dark mode from a 10x9 grid with automatic high-contrast text), Font (five Malayalam fonts and three Latin fonts chosen independently), and Glide (direct on-screen dragging of the floating glide bar, size slider, Auto place, Auto-accept toggle, Learn typing toggle, and Forget).
  - Sticky in-place 4x9 long-press picker shaded by phonetic distance from top-left to bottom-right, with pinned `◌േ`, `◌ോ` and bottom-right `×`.
  - Four symbol panes (`1#൧` -> `%₹൧` -> `൰൳൘` -> `൹ൠ◌഼`) covering all 118 Unicode 17.0 Malayalam block characters.
  - Repositioned-cursor vowel attachment (placing the cursor after `സ` in `സനിൽ` and typing `u` produces `സുനിൽ`).
  - Horizontal spacebar drag for cursor positioning.
- **Container app**: one page with the name set in Sulekha, an update status that checks `version.json` when the app opens (the keyboard itself never goes online), an animated walkthrough card writing `എൻ്റെ കേരളത്തിൽ സുഖം ആണ്` across all major gestures, the set-up steps, a field to try the keyboard in, a cheat sheet of what to type (`malayaaLam`, `kari` and `karri`, `avan` and `` avan` ``, the four forms of `kra`, `1#` and `na#`, `\English`, `:heart`), and the gestures of the keys.

## Installing on iPhone

1. **Sideload `.ipa` (AltStore / SideStore / Sideloadly)**:
   Download `VaramozhiKeyboard-iOS.ipa` and install it onto your iPhone with your free Apple ID.
2. **Or build in Xcode**:
   Download `VaramozhiKeyboard-iOS-Xcode.zip`, open `VaramozhiKeyboard.xcodeproj`, select your Apple ID under Signing & Capabilities on both `VaramozhiKeyboardApp` and `VaramozhiKeyboardExtension`, and click Run.
3. **Enable the keyboard**:
   Open **Settings -> General -> Keyboard -> Keyboards -> Add New Keyboard… -> Varamozhi Keyboard**.

## Fonts

Bundled under the SIL Open Font License 1.1 (license texts live in `Shared/Resources/Fonts/`): Sulekha, Gayathri, Manjari, Noto Sans Malayalam, Noto Serif Malayalam, Inconsolata, and Noto Sans. Georgia uses the built-in iOS system font.
