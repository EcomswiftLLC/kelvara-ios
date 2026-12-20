# Sample photo credits (Kelvara)

The sample photos in `Sources/Resources/Samples/` are real, unedited photographs. The app lists the credits in
Settings > Sample photo credits, and the website repeats them.

## Licences
- **Pexels** (https://www.pexels.com), Pexels License (https://www.pexels.com/license/): free to use, including
  commercially, modification allowed, no attribution required (given anyway). Retrieved 2026-11-25 from images.pexels.com
  at 2400 px wide, long side capped at 2400 px, recompressed as JPEG quality 85.
- **The Metropolitan Museum of Art Open Access** (https://www.metmuseum.org/about-the-met/policies-and-documents/open-access):
  public domain (CC0), free to use without conditions. Retrieved 2026-12-17 through the museum's public collection API.

## Editor samples

| File | Credit | Source page | Licence |
|---|---|---|---|
| kingfisher.jpg | Siegfried Poepperl, Pexels | https://www.pexels.com/photo/close-up-shot-of-a-kingfisher-14810091/ | Pexels License |
| lake-autumn.jpg | Gio Spigo, Pexels | https://www.pexels.com/photo/scenic-autumn-view-of-tovel-lake-in-trentino-41238366/ | Pexels License |
| historic-building.jpg | Dmitry Alexandrovich, Pexels | https://www.pexels.com/photo/photo-of-a-historic-building-8327163/ | Pexels License |
| street-sign.jpg | Diogo Miranda, Pexels | https://www.pexels.com/photo/street-sign-pole-26974689/ | Pexels License |
| tabby-cat.jpg | Samuel Sweet, Pexels | https://www.pexels.com/photo/a-close-up-shot-of-a-cat-6145891/ | Pexels License |
| portrait-man.jpg | Nadar (Gaspard-Felix Tournachon), "Theophile Gautier", about 1856, salted paper print from glass negative. The Metropolitan Museum of Art, Gilman Collection, object 285631. Cropped to the picture area (mount removed) and scaled to 2400 px | https://www.metmuseum.org/art/collection/search/285631 | Public domain (CC0) |
| portrait-woman.jpg | Julia Margaret Cameron, "Julia Jackson", 1867, albumen silver print from glass negative. The Metropolitan Museum of Art, object 267426. Cropped to the picture area and scaled to 2400 px | https://www.metmuseum.org/art/collection/search/267426 | Public domain (CC0) |

Both portraits are 19th-century photographs of people who died long ago; they show the person's face for the tools that
need one (ID photo, retouch, background removal).

## RAW sample

`lake-autumn-raw.dng` is a LinearRaw DNG made by Ecom Swift LLC from `lake-autumn.jpg` (scaled to 1500x1000, converted to
linear light) with `tools/make_test_dng.py`. It is listed in the app as "RAW sample (DNG)". Credit and licence are those
of the source photo (Gio Spigo, Pexels License).

## Enhance samples

| File | What it is | Credit | Source page | Licence |
|---|---|---|---|---|
| old-portrait-1859.jpg | Original | Horatio Ross (about 1859), The Metropolitan Museum of Art, object 288085 | https://www.metmuseum.org/art/collection/search/288085 | Public domain (CC0) |
| tabby-cat-noisy.jpg | Copy of tabby-cat.jpg scaled to 1600 px with exposure x0.8 and added noise | Samuel Sweet, Pexels (copy made by Ecom Swift LLC) | https://www.pexels.com/photo/a-close-up-shot-of-a-cat-6145891/ | Pexels License |
| portrait-woman-lowres.jpg | Copy of portrait-woman.jpg downscaled to 800 px, 1.2 px Gaussian blur, JPEG quality 55 | Julia Margaret Cameron, The Metropolitan Museum of Art (copy made by Ecom Swift LLC) | https://www.metmuseum.org/art/collection/search/267426 | Public domain (CC0) |

The on-device models are listed with their licences in `Sources/Resources/Licenses.json`, which the app shows in
Settings > Open-source licenses.

## Use of the samples
Store screenshots and web pages that show an edited sample show a real edit made in Kelvara, labelled as such. The store
pictures and the website use only the photographs without people, except the public domain museum portraits shown in the Enhance screenshot.
