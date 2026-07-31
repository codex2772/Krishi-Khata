# Bundled UI font — Noto Sans + Noto Sans Devanagari

**Status: bundled and active.** The eight static TTFs in this directory are
committed to the repo, declared in the `fonts:` block of `pubspec.yaml`, and
selected by the design system via `AppFonts.primary = 'Noto Sans'`
(`lib/ui/theme/app_typography.dart`). Nothing here needs activating.

Hindi is a launch language, so the app ships a font with first-class Devanagari.
**Noto Sans** (Latin/numerals) + **Noto Sans Devanagari** (Hindi) are both under
the SIL Open Font License 1.1, so they can be redistributed inside the app.

## What is here

```
NotoSans-Regular.ttf              NotoSansDevanagari-Regular.ttf
NotoSans-Medium.ttf     (w500)    NotoSansDevanagari-Medium.ttf     (w500)
NotoSans-SemiBold.ttf   (w600)    NotoSansDevanagari-SemiBold.ttf   (w600)
NotoSans-Bold.ttf       (w700)    NotoSansDevanagari-Bold.ttf       (w700)
```

Sources (OFL): <https://fonts.google.com/noto/specimen/Noto+Sans> and
<https://fonts.google.com/noto/specimen/Noto+Sans+Devanagari>.

## Verified

`test/hindi_theme_smoke_test.dart` renders Inventory, Khata list, Customer
statement + Record payment, and Billing under the `hi` locale with the real
theme, asserting no overflow. Those tests exercise these files.

**Not verified:** how the faces hint and rasterise at Windows DPI on a real
laptop — the app has never been compiled for Windows (docs/STATUS.md §2).

## Replacing or adding a face

Keep the filenames above (they are referenced literally by `pubspec.yaml`), drop
the new TTFs in, and run `flutter pub get`. To add a language with a different
script, add its Noto face here plus a `family:` entry, then extend
`AppFonts.fallback` in `lib/ui/theme/app_typography.dart`.
