# Sample photo credits (Kelvara)

The seven editor JPEG sample photos in `Sources/Resources/Samples/` are real, unedited photographs from Pexels, retrieved
2026-11-25. The app lists the
credits in Settings > Sample photo credits.

Source and licence
- **Pexels** (https://www.pexels.com), Pexels License (https://www.pexels.com/license/): free to use, including
  commercially, no attribution required, modification allowed. Downloaded from images.pexels.com at 2400 px wide, long
  side then capped at 2400 px and recompressed as JPEG quality 85.

| File | What it is | Credit | Source page | Licence | Pixels | Bytes |
|---|---|---|---|---|---|---|
| kingfisher.jpg | Original | Siegfried Poepperl, Pexels | https://www.pexels.com/photo/close-up-shot-of-a-kingfisher-14810091/ | Pexels License | 2400x1589 | 298749 |
| lake-autumn.jpg | Original | Gio Spigo, Pexels | https://www.pexels.com/photo/scenic-autumn-view-of-tovel-lake-in-trentino-41238366/ | Pexels License | 2400x1600 | 732187 |
| historic-building.jpg | Original | Dmitry Alexandrovich, Pexels | https://www.pexels.com/photo/photo-of-a-historic-building-8327163/ | Pexels License | 1898x2400 | 794697 |
| street-sign.jpg | Original | Diogo Miranda, Pexels | https://www.pexels.com/photo/street-sign-pole-26974689/ | Pexels License | 1600x2400 | 249271 |
| tabby-cat.jpg | Original | Samuel Sweet, Pexels | https://www.pexels.com/photo/a-close-up-shot-of-a-cat-6145891/ | Pexels License | 2400x2125 | 711558 |
| portrait-woman.jpg | Original | Pedro H. Novais, Pexels | https://www.pexels.com/photo/portrait-of-woman-with-braided-hair-outdoors-38866875/ | Pexels License | 2400x1600 | 373594 |
| portrait-man.jpg | Original | Noorain Saleem, Pexels | https://www.pexels.com/photo/an-elderly-bearded-man-smiling-11905784/ | Pexels License | 1600x2400 | 802054 |

## RAW sample

`lake-autumn-raw.dng` is a LinearRaw DNG made by Ecom Swift LLC from `lake-autumn.jpg` above (scaled to 1500x1000,
converted to linear light, 9000520 bytes) with `tools/make_test_dng.py`. It is listed in the app as "RAW sample (DNG)", so
the RAW tools can be tried without a camera. Credit and licence are those of the source photo (Gio Spigo, Pexels License).

## Enhance samples

Three more files show what the Enhance tools do (retrieved 2026-11-25).

| File | What it is | Credit | Source page | Licence | Pixels | Bytes |
|---|---|---|---|---|---|---|
| old-portrait-1859.jpg | Original | Horatio Ross (about 1859), via The Metropolitan Museum of Art, object 288085 | https://www.metmuseum.org/art/collection/search/288085 | Public domain (CC0), The Met Open Access | 1636x2093 | 600595 |
| tabby-cat-noisy.jpg | Degraded copy of tabby-cat.jpg: scaled to 1600 px, exposure x0.8, Gaussian luminance noise (sigma 14) and colour noise (sigma 7) | Samuel Sweet, Pexels (copy made by Ecom Swift LLC) | https://www.pexels.com/photo/a-close-up-shot-of-a-cat-6145891/ | Pexels License | 1600x1417 | 859371 |
| portrait-woman-lowres.jpg | Degraded copy of portrait-woman.jpg: downscaled to 800 px, 1.2 px Gaussian blur, JPEG quality 55 | Pedro H. Novais, Pexels (copy made by Ecom Swift LLC) | https://www.pexels.com/photo/portrait-of-woman-with-braided-hair-outdoors-38866875/ | Pexels License | 800x533 | 31681 |

The on-device models are listed with their licences in `Sources/Resources/Licenses.json`, which the app shows in
Settings > Open-source licenses.

## Caveats
- People: `portrait-woman.jpg` and `portrait-man.jpg` show identifiable adults. The Pexels License allows commercial
  use but Pexels gives **no model-release information**. Use them in the app's sample gallery and in neutral editing
  demonstrations only; do not imply the person endorses Kelvara, and do not put them in paid ads. For that reason the
  website shows only the five photos without people. No minors appear in any sample.
- `portrait-man.jpg` has blurred passers-by in the background (not identifiable).
- `street-sign.jpg` shows generic street names ("Bank St", "West Main St"), no brand marks.
- Store screenshots or web pages that show an edited sample must show a real edit made in Kelvara, labelled as such;
  never a mock result.
