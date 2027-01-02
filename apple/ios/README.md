# Varamozhi Keyboard (വരമൊഴി) for iPhone & iPad

A 100% offline bilingual Malayalam and English iOS Custom Keyboard Extension implementing phonetic Malayalam typing (Mozhi 2), 300k-word bilingual glide decoding, and built-in offline Malayalam handwriting with zero network access (`RequestsOpenAccess = false`).

Current version: 2.0.2 (build 18).

## Features

- **Bilingual Malayalam & English without switching keyboards**:
  - Three camera-inspired priority modes (`Auto`, `Mozhi`, `Malayalam`), app/field-aware Latin-first composing in search/URL/email/numeric fields, English spell correction and multi-candidate suggestions, Manglish-to-Malayalam natural transliteration, mid-word English editing, and selection script flip.
  - Clean staggered QWERTY home row (`:` on long-press of `,`, `-` on long-press of `.`, and both on `1#൧`), wider Space bar alongside `,`, `?`, `.`, optional dedicated number row, and one-tap return to the alpha pane after picking punctuation.
  - 300k-word zero-copy `mmap` bilingual glide decoder (`mozhi_glide_model.bin`, `mozhi_translit_model.bin`, `swipe_reader.bin`, English lexicons and bigrams) with live look-ahead, acronyms, sandhi joins (`കേരളം` + `il` -> `കേരളത്തിൽ`), and 100% on-device learning stored inside the keyboard extension's own sandbox.
- **Suggest bar, folded picker & dynamic Akshara Equalizer**:
  - Single-row Suggest bar with uniform horizontal baseline and uniform font size across Malayalam and Latin candidates, contextual personalized emojis, and right-aligned Undo when no pulldown arrow is shown.
  - Full-height expanded Suggest list with inline section headers (`Replace`, `Continue`, `Next`), `▸` prefix folding with matching mosaic colors, and top-right unified `Undo` and `←` controls.
  - Long-press any candidate or prefix chip to open the live Akshara Equalizer, with dynamic column re-scoring, swap/sandhi/space indicators, and blank slots for deletion.
- **Built-in offline Malayalam handwriting**:
  - Drag up from Space to open the on-device 331-class CNN handwriting pad (`mozhi_handwriting_model.bin` + 5-gram char LM) with adaptive stroke fading, candidate strip, and local handwriting adaptation. Works 100% offline with `RequestsOpenAccess = false`.
  - For voice dictation, use iOS's built-in system dictation button (Apple restricts microphone APIs inside keyboard extensions).
- **Rich customization & discoverability**:
  - Five-tab Customize panel (touch and hold `1#൧`): `Style` (12 themes / 24 light and dark palettes, 4 keycap shapes, gradient presets and layered backgrounds, shadows, bold, key opacity), `Size` (height, gaps, bottom space, Show number row, Suggest bar, Switcher key), `Color` (11 customizable color slots with custom theme naming and live candidate preview), `Font` (10 Malayalam fonts including Sulekha, Sulekha 2022, Sulekha 1971, Gayathri, Anek, Noto Sans/Serif Malayalam, Bailey, RIT Ezhuthu, Nupuram; plus 4 Latin fonts including Gelasio, Inconsolata, Noto Sans, Georgia), and `Glide` (draggable glide sign, priority mode, auto-accept, learn typing, show tips, offline `VM1-...` config code share/import, and learned-word management).
  - 17-lesson animated idle tips layer on the keyboard (`Show tips`) and matching interactive 17-lesson walkthrough reel in the companion app.
  - Four symbol panes (three when the number row is shown) covering all 118 Unicode 17.0 Malayalam block characters, plus a 3x4 numpad and sticky 4x9 Malayalam long-press picker.

## Installing on iPhone & iPad

1. **Sideload `.ipa` (AltStore / SideStore / Sideloadly)**:
   Download `VaramozhiKeyboard-iOS.ipa` and install it onto your iPhone or iPad with your Apple ID.
2. **Or build in Xcode**:
   Download `VaramozhiKeyboard-iOS-Xcode.zip`, open `VaramozhiKeyboard.xcodeproj`, select your Apple ID under Signing & Capabilities on both `VaramozhiKeyboardApp` and `VaramozhiKeyboardExtension`, and click Run.
3. **Enable the keyboard**:
   Open **Settings -> General -> Keyboard -> Keyboards -> Add New Keyboard… -> Varamozhi Keyboard**. Leave **Allow Full Access** off; every typing, glide, learning, and handwriting feature runs 100% offline.

## Fonts

Bundled under the SIL Open Font License 1.1 (license texts live in `Shared/Resources/Fonts/`): Sulekha, Sulekha 2022, Sulekha 1971, Gayathri, Anek Malayalam, Noto Sans Malayalam, Noto Serif Malayalam, Bailey, RIT Ezhuthu, Nupuram, Inconsolata, Gelasio, and Noto Sans. Georgia uses the built-in iOS system font.
