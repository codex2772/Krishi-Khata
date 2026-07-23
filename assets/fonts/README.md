# Bundled UI font — Noto Sans + Noto Sans Devanagari

Hindi is a launch language, so the app should ship a font with first-class
Devanagari. **Noto Sans** (Latin/numerals) + **Noto Sans Devanagari** (Hindi)
is the recommended pair — both are open source (SIL Open Font License 1.1),
so they can be redistributed inside the app.

The design system is already wired for this pairing; only the binaries and one
line of config are missing (the font files are **not** committed because no
redistributable copy was available on the build machine offline).

## Activate in three steps

1. **Add the `.ttf` files here** (`assets/fonts/`). Download the static TTFs
   from Google Fonts and keep these exact filenames (they match the `pubspec`
   block below):

   ```
   NotoSans-Regular.ttf
   NotoSans-Medium.ttf
   NotoSans-SemiBold.ttf
   NotoSans-Bold.ttf
   NotoSansDevanagari-Regular.ttf
   NotoSansDevanagari-Medium.ttf
   NotoSansDevanagari-SemiBold.ttf
   NotoSansDevanagari-Bold.ttf
   ```

   Sources (OFL): <https://fonts.google.com/noto/specimen/Noto+Sans> and
   <https://fonts.google.com/noto/specimen/Noto+Sans+Devanagari>.

2. **Uncomment the `fonts:` block** in `pubspec.yaml` (see the marked section
   under `flutter:`).

3. **Point the theme at it** — in `lib/ui/theme/app_typography.dart` set:

   ```dart
   static const String? primary = 'Noto Sans';
   ```

   Then `flutter pub get`. Nothing else changes: the type scale, weights,
   tabular figures and Devanagari line-heights are already in place.

## Until then

`AppFonts.primary` is `null`, so Latin/numerals use the platform default and
Devanagari resolves through `AppFonts.fallback` (Nirmala UI on the Windows
target, Kohinoor/Sangam on macOS, Noto on Linux). Tabular figures and the
Hindi-safe line-heights are active regardless of which face is used.
