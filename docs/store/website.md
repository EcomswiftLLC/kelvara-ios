# Kelvara website

Live at https://ecomswiftllc.github.io/kelvara/ (home, support/, privacy/, terms/, sitemap.xml, robots.txt).

- Sources: `website/build_site.py` (pages), `website/make_site_assets.py` (brand mark SVG, favicons, og image, web
  copies of the sample photos without people), `website/site.css`, `website/legal/*.md` (privacy policy and terms;
  DRAFT notice stripped on build; lawyer review open).
- Build: `python tools/make_icon.py && python website/make_site_assets.py && python website/build_site.py`
  -> `website/kelvara/`.
- Publish: clone `EcomswiftLLC/ecomswiftllc.github.io` to a temp folder OUTSIDE this repo, replace its `/kelvara/`
  folder with `website/kelvara/`, commit, push. GitHub Pages serves it within a minute or two. Touch nothing else there
  (`app-ads.txt` at the root is shared by all apps).
- Design: "neutral darkroom" tokens (graphite #111111, slate #1B1B1C, raised #262628, paper #ECEBE8, ash #A6A5A2,
  tungsten #E9B872). The Kelvin gradient (#F0A45A -> #EDE6D6 -> #8FB8E8) appears only in the brand mark and its dial.
  Type: Newsreader (display) and Hanken Grotesk (body) from Google Fonts. Dark only, on purpose.
- Honesty rules: list only shipped features; no before/after unless it is a real Kelvara export, labelled; no ratings,
  reviews or user counts; say "AI" only for Upscale, Remove noise and Colorize, which run bundled on-device models
  (Subject/Background masks are "on-device subject detection" with Apple Vision; Heal/Clone/Remove are classical
  patch-based tools). Sample photos are shown unedited and credited.
- Ads wording: banner ads only. One banner at the end of the photo library is the only ad; saving, sharing and
  exporting run as soon as they are tapped. `.github/scripts/check-ads.sh` fails CI if any other ad comes back.
- App Store URLs: support https://ecomswiftllc.github.io/kelvara/support/, privacy
  https://ecomswiftllc.github.io/kelvara/privacy/, marketing https://ecomswiftllc.github.io/kelvara/
  (the app's `AppInfo` uses the same privacy, terms and support URLs).
- When the App Store id exists, replace "Coming to the App Store" (hero, footer, FAQ, support page) with the store link.
