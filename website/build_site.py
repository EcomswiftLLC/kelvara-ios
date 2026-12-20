"""Builds the static Kelvara site into website/kelvara/ (served at https://ecomswiftllc.github.io/kelvara/).

  python tools/make_icon.py              # app icon (the site assets are made from it)
  python website/make_site_assets.py     # mark, favicons, og image, web copies of the sample photos
  python website/build_site.py           # pages

Pages: index.html, support/, privacy/, terms/, sitemap.xml, robots.txt.
Privacy and terms are generated from website/legal/*.md (the DRAFT-NOTICE block is stripped).
Honesty rules: describe only features the app ships; no before/after images unless they are real exports from the
app; no ratings, reviews or user counts; the sample photos are shown unedited and credited.
Publishing: copy website/kelvara/ to /kelvara/ in the EcomswiftLLC/ecomswiftllc.github.io repo (docs/store/website.md).
"""
import html
import json
import math
import re
import shutil
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
OUT = ROOT / "website" / "kelvara"
LEGAL = ROOT / "website" / "legal"

BASE = "https://ecomswiftllc.github.io/kelvara/"
UPDATED = "2026-12-18"
SITE_NAME = "Kelvara: RAW Photo Studio"
SUPPORT_EMAIL = "support@ecomswiftllc.com"
FONTS = ('<link rel="preconnect" href="https://fonts.googleapis.com"><link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>'
         '<link rel="stylesheet" href="https://fonts.googleapis.com/css2?family=Hanken+Grotesk:wght@400;500;600'
         '&family=Newsreader:opsz,wght@6..72,400;6..72,500&display=swap">')

LOCK = ('<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><rect x="2.5" y="7" width="11" height="7.5" rx="2" '
        'fill="none" stroke="currentColor" stroke-width="1.5"/><path d="M5 7V5a3 3 0 0 1 6 0v2" fill="none" stroke="currentColor" stroke-width="1.5"/></svg>')
LAYERS = ('<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><path d="M8 2 14 5.2 8 8.4 2 5.2Z M2 8.2 8 11.4 14 8.2 M2 11 8 14.2 14 11" '
          'fill="none" stroke="currentColor" stroke-width="1.4" stroke-linejoin="round"/></svg>')
DEVICE = ('<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true"><rect x="3.5" y="1.5" width="9" height="13" rx="2" fill="none" '
          'stroke="currentColor" stroke-width="1.4"/><path d="M7 12.2h2" stroke="currentColor" stroke-width="1.4" stroke-linecap="round"/></svg>')


# ----------------------------------------------------------------------------- shell
def head(title, description, path, root="", extra=""):
    t, d = html.escape(title), html.escape(description)
    return f"""<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width, initial-scale=1, viewport-fit=cover">
<title>{t}</title>
<meta name="description" content="{d}">
<link rel="canonical" href="{BASE + path}">
<meta name="theme-color" content="#111111">
<link rel="icon" href="{root}assets/favicon.svg" type="image/svg+xml">
<link rel="icon" href="{root}assets/favicon-32.png" type="image/png" sizes="32x32">
<link rel="apple-touch-icon" href="{root}assets/apple-touch-icon.png">
<meta property="og:type" content="website">
<meta property="og:site_name" content="{html.escape(SITE_NAME)}">
<meta property="og:title" content="{t}">
<meta property="og:description" content="{d}">
<meta property="og:url" content="{BASE + path}">
<meta property="og:image" content="{BASE}assets/og-image.png">
<meta property="og:image:width" content="1200">
<meta property="og:image:height" content="630">
<meta property="og:image:alt" content="The Kelvara app icon, a ring shaded from warm to daylight blue, next to the name Kelvara and a lake photo">
<meta name="twitter:card" content="summary_large_image">
<meta name="twitter:image" content="{BASE}assets/og-image.png">
{FONTS}
<link rel="stylesheet" href="{root}assets/site.css">
{extra}</head>
<body>
<a class="skip" href="#main">Skip to content</a>
"""


def header(root, current=""):
    home = root or "./"

    def a(href, text, key, cls=""):
        cur = ' aria-current="page"' if key == current else ""
        c = f' class="{cls}"' if cls else ""
        return f'<a href="{href}"{cur}{c}>{text}</a>'
    return f"""<header class="site-header">
  <div class="wrap">
    <a class="brand" href="{home}"><img src="{root}assets/kelvara-mark.svg" alt="" width="30" height="30">Kelvara</a>
    <nav class="nav" aria-label="Main">
      {a(home + '#panels', 'Tools', 'tools')}
      {a(home + '#private', 'Privacy', 'p')}
      {a(home + '#free', 'Free with ads', 'f', 'opt')}
      {a(root + 'support/', 'Support', 'support')}
    </nav>
  </div>
</header>
"""


def footer(root):
    home = root or "./"
    return f"""<footer class="site-footer">
  <div class="wrap">
    <div>
      <h2>Kelvara: RAW Photo Studio</h2>
      <p>A free RAW photo editor and photo toolbox for iPhone and iPad. Photos are edited on your device and never uploaded.</p>
    </div>
    <nav aria-label="Footer">
      <h2>Pages</h2>
      <ul>
        <li><a href="{home}">Home</a></li>
        <li><a href="{root}support/">Support</a></li>
        <li><a href="{root}privacy/">Privacy policy</a></li>
        <li><a href="{root}terms/">Terms of use</a></li>
      </ul>
    </nav>
    <div>
      <h2>Ecom Swift LLC</h2>
      <p>30 N Gould St #37906<br>Sheridan, WY 82801<br>United States</p>
      <p><a href="mailto:{SUPPORT_EMAIL}">{SUPPORT_EMAIL}</a></p>
    </div>
    <p class="legalline">&copy; 2026 Ecom Swift LLC. Apple, iPhone, iPad, ProRAW and the App Store are trademarks of Apple Inc. Kelvara is not affiliated with Apple or Google. Sample photos by Pexels photographers, used under the Pexels License, and public domain museum photographs (The Metropolitan Museum of Art Open Access).</p>
  </div>
</footer>
</body>
</html>
"""


def dial_svg():
    """Temperature scale drawn around the brand mark: fine ticks, three Kelvin readings on the gradient's axis."""
    ticks = []
    for i in range(72):
        a = i * 5
        th = math.radians(a)
        major = i % 9 == 0
        r0, r1 = (44.6, 47.6) if major else (45.6, 47.0)
        op = .55 if major else .28
        ticks.append(f'<line x1="{50 + r0 * math.cos(th):.2f}" y1="{50 + r0 * math.sin(th):.2f}" x2="{50 + r1 * math.cos(th):.2f}" '
                     f'y2="{50 + r1 * math.sin(th):.2f}" stroke="#ECEBE8" stroke-opacity="{op}" stroke-width=".35"/>')
    labels = []
    for deg, text, col in ((135, "3200 K", "#F0A45A"), (225, "5500 K", "#EDE6D6"), (315, "7500 K", "#8FB8E8")):
        th = math.radians(deg)
        x1, y1 = 50 + 44.0 * math.cos(th), 50 + 44.0 * math.sin(th)
        x2, y2 = 50 + 48.2 * math.cos(th), 50 + 48.2 * math.sin(th)
        labels.append(f'<line x1="{x1:.2f}" y1="{y1:.2f}" x2="{x2:.2f}" y2="{y2:.2f}" stroke="{col}" stroke-width=".7" stroke-linecap="round"/>')
        tx, ty = 50 + 52.5 * math.cos(th), 50 + 52.5 * math.sin(th)
        labels.append(f'<text x="{tx:.2f}" y="{ty + 1.2:.2f}" text-anchor="middle">{text}</text>')
    return (f'<svg class="scale" viewBox="0 0 100 100" aria-hidden="true">{"".join(ticks)}{"".join(labels)}</svg>')


# ----------------------------------------------------------------------------- home
FAQ = [
    ("Is Kelvara free?",
     "<p>Yes. There is no account and no watermark. Ads from Google AdMob pay for the app: one banner may appear at the end of the photo library. It is the only ad, and exporting never waits for it.</p>"),
    ("Which RAW files can it open?",
     "<p>Kelvara develops RAW files with Apple's own RAW decoder, so it opens Apple ProRAW, DNG and the camera RAW formats that iOS and iPadOS support on your device. It also edits HEIC, JPEG, PNG and TIFF photos.</p>"),
    ("Are my photos uploaded?",
     "<p>No. Every adjustment, mask and export runs on your iPhone or iPad. There is no account and no server that receives your pictures, and the ad network never receives your photos.</p>"),
    ("Does editing change my original photo?",
     "<p>No. Kelvara copies the photo into its own storage and keeps your edits as settings next to it. The original is never changed, and you can step back through the full history or save named versions.</p>"),
    ("Does Remove use AI?",
     "<p>No. Heal, Clone and Remove are classical retouching tools: they copy the best matching patch from a nearby part of your own photo. Subject and Background masks use Apple's Vision framework for on-device subject detection.</p>"),
    ("Which tools use AI models?",
     "<p>Upscale, Remove noise and Colorize run small open-source models that are built into the app (Real-ESRGAN and DDColor) and need iOS 17 or later. They estimate detail and color, so check the result. Portrait enhancement uses the upscale model where it can. Background removal uses Apple's Vision framework. Nothing is sent to a server.</p>"),
]

PANELS = [
    ("RAW", "Development with Apple's Core Image RAW decoder: exposure, white balance from the as-shot values, the camera's lens profile when iOS supports the lens, and decoder noise reduction."),
    ("Light", "Exposure, contrast, highlights, shadows, whites, blacks, texture, clarity and dehaze, with an Auto tone starting point."),
    ("Color", "Temperature and tint, vibrance and saturation."),
    ("Curves", "Tone curves for RGB and for the red, green and blue channels, with curve shapes to start from."),
    ("Mixer", "Hue, saturation and luminance for eight colors."),
    ("Grading", "Color wheels for shadows, midtones and highlights, with blending and balance."),
    ("Masks", "Brush, linear and radial gradients, Subject and Background from on-device subject detection, and Sky. Each mask has its own exposure, contrast, highlights, shadows, temperature, tint, saturation, clarity and sharpness, with invert, amount and brush refine."),
    ("Retouch", "Heal, Clone and Remove, which copy the best matching nearby patch, plus skin smoothing inside detected faces."),
    ("Detail", "Sharpening amount and radius, luminance and color noise reduction."),
    ("Lens", "Distortion, chromatic aberration and vignetting corrections."),
    ("Effects", "Vignette, grain and texture overlays (warm leak, cool leak, dust, paper and glow) with blend modes."),
    ("Crop", "Aspect ratios, rotate, flip and straighten."),
]

TOOLS = [
    ("Enhance", "Upscale 2, 4 or 8 times, unblur slightly soft photos, remove noise, enhance faces, colorize black-and-white photos and repair old prints. One photo with a before and after, or up to 30 at once."),
    ("Remove background", "Lift the subject onto a clear, colored, blurred or black-and-white background."),
    ("Text, stickers and blur", "Words, stickers, drawings and frames, or blur and pixelate a detail you do not want seen."),
    ("Collage", "Two to nine photos in one layout."),
    ("ID photo", "Passport and visa sizes on a plain background, as one photo or a print sheet. Photo rules differ by country, and Kelvara does not check a photo against them."),
    ("Watermark", "Your name or logo on up to 20 photos at once."),
    ("Resize", "Exact pixels, percent or social sizes."),
    ("Compress", "Smaller files, by quality or by target size."),
    ("Convert", "JPG, PNG, HEIC or TIFF, or photos into one PDF."),
    ("Photo details", "See where and how a photo was taken, and save a copy without location and identifying details."),
]

SAMPLES = [
    ("kingfisher", "Kingfisher", "Siegfried Poepperl", "A kingfisher on a branch, photographed close up"),
    ("historic-building", "Historic building", "Dmitry Alexandrovich", "The ornate facade of a historic building"),
    ("street-sign", "Street sign", "Diogo Miranda", "A street sign on a pole against the sky"),
    ("tabby-cat", "Tabby cat", "Samuel Sweet", "A close-up of a tabby cat"),
]


def jsonld():
    app = {"@context": "https://schema.org", "@type": "SoftwareApplication", "name": SITE_NAME, "alternateName": "Kelvara",
           "url": BASE, "applicationCategory": "PhotographyApplication", "operatingSystem": "iOS 16.0 or later",
           "description": "A free RAW photo editor and photo toolbox for iPhone and iPad: RAW, ProRAW and DNG development, curves, "
                          "color grading, masks, upscaling, background removal, collages, ID photos, resizing and converting, "
                          "all on the device.",
           "image": BASE + "assets/icon-512.png", "offers": {"@type": "Offer", "price": "0", "priceCurrency": "USD"},
           "publisher": {"@type": "Organization", "name": "Ecom Swift LLC"}}
    plain = lambda s: html.unescape(re.sub(r"<[^>]+>", "", s))
    faq = {"@context": "https://schema.org", "@type": "FAQPage",
           "mainEntity": [{"@type": "Question", "name": q, "acceptedAnswer": {"@type": "Answer", "text": plain(a)}} for q, a in FAQ]}
    return "".join(f'<script type="application/ld+json">{json.dumps(x)}</script>\n' for x in (app, faq))


def build_index():
    title = "Kelvara: RAW Photo Studio | Edit, enhance and finish photos on iPhone and iPad"
    desc = ("Kelvara is a free RAW photo editor and photo toolbox for iPhone and iPad: develop RAW, enhance, remove "
            "backgrounds, make collages and ID photos, resize and convert. Photos never leave your device.")
    panels = "\n".join(f'          <div><dt>{html.escape(n)}</dt><dd>{html.escape(d)}</dd></div>' for n, d in PANELS)
    tools = "\n".join(f'          <div><dt>{html.escape(n)}</dt><dd>{html.escape(d)}</dd></div>' for n, d in TOOLS)
    samples = "\n".join(
        f'        <li><figure><img src="assets/photos/{f}.jpg" alt="{html.escape(alt)}" loading="lazy" decoding="async" width="1280" height="1600">'
        f'<figcaption><strong>{html.escape(t)}</strong>Photo by {html.escape(by)}, Pexels</figcaption></figure></li>'
        for f, t, by, alt in SAMPLES)
    faq = "\n".join(f'        <details><summary>{html.escape(q)}</summary><div class="answer">{a}</div></details>' for q, a in FAQ)
    body = head(title, desc, "", "", jsonld()) + header("", "") + f"""
<main id="main">
  <section class="hero" aria-labelledby="h1">
    <div class="wrap">
      <div>
        <h1 id="h1">Develop, repair and finish your photos on iPhone and iPad.</h1>
        <p class="lede">A RAW editor with curves, masks and color grading, plus upscaling, background removal, collages, ID photos and file tools. Free, with no account.</p>
        <ul class="facts">
          <li>{LOCK}Edited on your device, never uploaded</li>
          <li>{LAYERS}Non-destructive, with full history</li>
          <li>{DEVICE}iOS 16 and iPadOS 16 or later</li>
        </ul>
        <div class="hero-actions"><a class="textlink" href="#panels">See all the tools</a></div>
      </div>
      <div class="dial">
        {dial_svg()}
        <img class="mark" src="assets/kelvara-mark.svg" alt="" width="344" height="344">
      </div>
    </div>
  </section>

  <section class="plate-section" aria-label="Sample photo">
    <div class="wrap">
      <figure class="plate">
        <img src="assets/photos/lake-autumn.jpg" alt="Lake Tovel in Trentino in autumn, with forested mountains reflected in still water" width="1600" height="1067" fetchpriority="high">
        <figcaption>One of the sample photos included in Kelvara, shown here unedited. Lake Tovel, Trentino, by Gio Spigo on Pexels.</figcaption>
      </figure>
    </div>
  </section>

  <section class="section" id="raw" aria-labelledby="h-raw">
    <div class="wrap">
      <h2 id="h-raw">From the sensor, on your device</h2>
      <div class="section-body">
        <p>Kelvara reads RAW, Apple ProRAW and DNG files with Apple's Core Image RAW decoder. You set exposure and white balance at the decoder, start from the camera's as-shot values, apply the lens profile when iOS supports your lens, and choose how much noise reduction the decoder applies.</p>
        <p>HEIC, JPEG, PNG and TIFF photos get every other tool in the app.</p>
        <ul class="plain">
          <li>Your original file is never changed. Edits are stored as settings beside a private copy.</li>
          <li>Undo and redo through the full history, or save named versions to compare.</li>
          <li>A histogram with clipping warnings, a split before and after view, and touch and hold to see the original.</li>
        </ul>
      </div>
    </div>
  </section>

  <section class="section" id="panels" aria-labelledby="h-panels">
    <div class="wrap">
      <h2 id="h-panels">The editor</h2>
      <div class="section-body">
        <dl class="panels">
{panels}
        </dl>
      </div>
    </div>
  </section>

  <section class="section band" id="tools" aria-labelledby="h-tools">
    <div class="wrap">
      <h2 id="h-tools">Tools for everything around the edit</h2>
      <div class="section-body">
        <p>Each tool takes a photo from your library, from Files or straight from Kelvara, and ends the same way: save to Photos, share, save to Files or keep it in Kelvara.</p>
        <dl class="panels">
{tools}
        </dl>
      </div>
    </div>
  </section>

  <section class="section" id="looks" aria-labelledby="h-looks">
    <div class="wrap">
      <h2 id="h-looks">Looks, presets and LUTs</h2>
      <div class="section-body">
        <p>Kelvara includes 24 original looks in six families: Clean, Warm, Cool, Moody, Film-inspired and Black and white. Each one is our own recipe, not a copy of a film stock or another app.</p>
        <ul class="plain">
          <li>Save your own presets from any edit.</li>
          <li>Import 3D LUTs in the .cube format, and export your color adjustments as a .cube LUT.</li>
          <li>Copy an edit and paste it onto one photo, or onto many at once from the library.</li>
        </ul>
      </div>
    </div>
  </section>

  <section class="section" id="export" aria-labelledby="h-export">
    <div class="wrap">
      <h2 id="h-export">Export the way you need it</h2>
      <div class="section-body">
        <p>Export JPEG or HEIC with the quality you choose, or 16-bit PNG and TIFF. Keep the full size or set the long edge to 4096, 2048 or 1080 pixels, in sRGB or Display P3. Camera EXIF data stays with the file, and you can remove the location. Save to Photos, save to Files or share, one photo or a whole batch.</p>
      </div>
    </div>
  </section>

  <section class="section" id="ipad" aria-labelledby="h-ipad">
    <div class="wrap">
      <h2 id="h-ipad">Made for iPad too</h2>
      <div class="section-body">
        <p>On iPad, the library sits in a sidebar and the editor's tools in an inspector beside your photo. With a keyboard attached:</p>
        <table class="keys">
          <caption class="small" style="text-align:left;caption-side:bottom;padding-top:12px">Shortcuts in the editor on iPad with a hardware keyboard.</caption>
          <tbody>
            <tr><th scope="row"><kbd>&#8984;</kbd> <kbd>Z</kbd></th><td>Undo</td></tr>
            <tr><th scope="row"><kbd>&#8679;</kbd> <kbd>&#8984;</kbd> <kbd>Z</kbd></th><td>Redo</td></tr>
            <tr><th scope="row"><kbd>&#8984;</kbd> <kbd>E</kbd></th><td>Export</td></tr>
            <tr><th scope="row"><kbd>&#8984;</kbd> <kbd>J</kbd></th><td>Show or hide clipping warnings</td></tr>
            <tr><th scope="row"><kbd>&#8984;\\</kbd></th><td>Show before and after</td></tr>
          </tbody>
        </table>
      </div>
    </div>
  </section>

  <section class="section band" aria-labelledby="h-samples">
    <div class="wrap">
      <h2 id="h-samples">Try it with sample photos</h2>
      <div class="section-body">
        <p>Kelvara includes sample photos, so you can try the editor and the tools before you import your own. Four of them are below, unedited.</p>
      </div>
    </div>
    <div class="wrap wrap-block" style="padding-bottom:72px">
      <ul class="samples">
{samples}
      </ul>
      <p class="small" style="margin-top:20px">Sample photos from Pexels, used under the <a href="https://www.pexels.com/license/" rel="noopener">Pexels License</a>. Three portraits in the app are public domain photographs from <a href="https://www.metmuseum.org/about-the-met/policies-and-documents/open-access" rel="noopener">The Metropolitan Museum of Art Open Access</a> (CC0): Nadar, Th&eacute;ophile Gautier, about 1856, Julia Margaret Cameron, Julia Jackson, 1867, and Horatio Ross, a portrait of about 1859. Full credits are also in the app's Settings.</p>
    </div>
  </section>

  <section class="section" id="private" aria-labelledby="h-private">
    <div class="wrap">
      <h2 id="h-private">Your photos stay on your device</h2>
      <div class="section-body">
        <p>There is no account and no server that receives your pictures. Kelvara has no analytics of its own.</p>
        <ul class="plain">
          <li>You pick photos with the iOS photo picker or Files, so Kelvara sees only what you choose.</li>
          <li>Imported photos are copied into the app's own private storage. Deleting them in Kelvara never touches your Photos library.</li>
          <li>Saving to Photos uses add-only permission, which cannot read your library.</li>
          <li>Subject, Background and face detection run on your device with Apple's Vision framework, and the upscale, noise and colorize models run on your device too.</li>
        </ul>
        <p>The only outside service is the ad network, and it never receives your photos. The <a href="privacy/">privacy policy</a> explains what it collects.</p>
      </div>
    </div>
  </section>

  <section class="section band" id="free" aria-labelledby="h-free">
    <div class="wrap">
      <h2 id="h-free">Free, paid for by ads</h2>
      <div class="section-body">
        <p>Ads from Google AdMob pay for Kelvara.</p>
        <div class="split">
          <div>
            <h3>Where you see ads</h3>
            <ul class="plain">
              <li>One banner may appear at the end of the photo library.</li>
              <li>That banner is the only ad. The editor and the tools never show one.</li>
            </ul>
          </div>
          <div>
            <h3>Saving and sharing</h3>
            <ul class="plain">
              <li>Save to Photos, Save to Files and Share run as soon as you tap them.</li>
              <li>A batch export runs the same way.</li>
            </ul>
          </div>
        </div>
        <p>Where the law requires it, the app shows Google's consent form. iOS may also ask whether the app may track you. You can say no and still use everything.</p>
      </div>
    </div>
  </section>

  <section class="section" id="faq" aria-labelledby="h-faq">
    <div class="wrap">
      <h2 id="h-faq">Questions</h2>
      <div class="section-body">
{faq}
        <p class="small" style="margin-top:20px">More answers on the <a href="support/">support page</a>.</p>
      </div>
    </div>
  </section>
</main>
""" + footer("")
    (OUT / "index.html").write_text(body, encoding="utf-8")


# ----------------------------------------------------------------------------- support
SUPPORT = [
    ("Where are the tools?",
     "<p>On iPhone, open the Tools tab. On iPad, choose All tools in the sidebar. A photo in the library can also go straight to Enhance, Remove background, or Text, stickers and blur from its ... button or the editor's More menu.</p>"),
    ("Why don't I see Upscale, Remove noise or Colorize?",
     "<p>Those three tools run models built for iOS 17 and later, so on iOS 16 they are not shown. The other tools work as usual.</p>"),
    ("Remove background found no subject",
     "<p>Use a photo with a person or object clearly in front of its background. On iOS 16 only people are detected.</p>"),
    ("Which RAW files does Kelvara support?",
     "<p>Kelvara uses Apple's Core Image RAW decoder, so it supports Apple ProRAW, DNG and the camera RAW formats that your version of iOS or iPadOS supports. If a RAW file does not open, update iOS, or convert the file to DNG on a computer. Lens profiles are applied only when iOS supports that lens.</p><p>HEIC, JPEG, PNG and TIFF photos open too, with every tool except the RAW development settings.</p>"),
    ("Where are my photos and edits stored?",
     "<p>When you import a photo, Kelvara copies it into the app's own private storage on your device. Your edits, history, versions and masks are saved next to that copy. Your original in Photos or Files is never changed, and nothing is uploaded. Presets and imported LUTs are stored in the same place.</p>"),
    ("How do I export, and why is there an ad?",
     "<ol><li>In the editor, open Export, or press &#8984;E on iPad with a keyboard.</li><li>Choose the format, quality, size and color space, and whether to keep the location.</li><li>Choose Save to Photos, Save to Files or Share.</li></ol><p>Ads pay for Kelvara: one banner may appear at the end of the photo library, and it is the only ad. Exports run as soon as you tap them.</p>"),
    ("Which keyboard shortcuts work on iPad?",
     "<ul><li>&#8984;Z: undo</li><li>&#8679;&#8984;Z: redo</li><li>&#8984;E: export</li><li>&#8984;J: show or hide clipping warnings</li><li>&#8984;\\ (Command-backslash): show before and after</li></ul>"),
    ("How do I apply one edit to many photos?",
     "<p>In the editor, copy the edit. In the library, select the photos you want and paste. Subject, Sky and Background masks are made from each photo, so paste those inside the photo. You can also save the edit as a preset and apply it from Looks.</p>"),
    ("How do I import a LUT?",
     "<p>Kelvara imports 3D LUTs in the .cube format from Files. Only import LUTs you have the right to use and that come from a source you trust. You can also export your own color adjustments as a .cube LUT.</p>"),
    ("How do I delete my data?",
     "<p>Delete a photo in the library to remove the copy and its edits from Kelvara; this never deletes anything from your Photos library. Deleting the app removes everything it stores. Kelvara has no account, so there is nothing to delete on our side.</p>"),
    ("How do I change my ad or tracking choice?",
     "<p>Open Settings in the app and use Ad privacy choices. It opens the choices where they are required, and otherwise says they are not required in your region. You can change tracking at any time in iOS Settings under Privacy &amp; Security, then Tracking.</p>"),
    ("I saw an ad that seems wrong",
     "<p>In the app, open Settings and tap Report an ad. It starts an email to us with the subject filled in, and if your device cannot send email it shows our address with a Copy address button. You can also write to us with roughly when you saw it and what it showed. A screenshot helps. We block ad categories and advertisers through Google AdMob where we can.</p>"),
]


def build_support():
    title = "Support | Kelvara: RAW Photo Studio"
    desc = "Get help with Kelvara: the tools, RAW support, where your photos are stored, exports and ads, iPad shortcuts and how to contact us."
    faq = "\n".join(f'          <details><summary>{html.escape(q)}</summary><div class="answer">{a}</div></details>' for q, a in SUPPORT)
    body = head(title, desc, "support/", "../") + header("../", "support") + f"""
<main id="main">
  <div class="page">
    <div class="wrap">
      <div class="doc">
        <h1>Support</h1>
        <p>Email us and a person will read your message and reply.</p>
        <p class="contact-line"><a href="mailto:{SUPPORT_EMAIL}">{SUPPORT_EMAIL}</a></p>
        <p>For a faster answer, include your iPhone or iPad model, your iOS version, the camera that made the file, and what happened. Please do not attach private photos unless we ask for one.</p>
        <h2>Common questions</h2>
        <div>
{faq}
        </div>
        <h2>Company</h2>
        <p>Ecom Swift LLC<br>30 N Gould St #37906<br>Sheridan, WY 82801<br>United States</p>
        <p>Read the <a href="../privacy/">privacy policy</a> and the <a href="../terms/">terms of use</a>.</p>
      </div>
    </div>
  </div>
</main>
""" + footer("../")
    (OUT / "support").mkdir(exist_ok=True)
    (OUT / "support" / "index.html").write_text(body, encoding="utf-8")


# ----------------------------------------------------------------------------- legal (markdown -> html)
URL_RE = re.compile(r"(https?://[^\s<)]+)")
MAIL_RE = re.compile(r"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})")


def inline(text):
    t = html.escape(text, quote=False)
    t = re.sub(r"\*\*(.+?)\*\*", r"<strong>\1</strong>", t)

    def url(m):
        u, trail = m.group(1), ""
        while u and u[-1] in ".,;":
            trail, u = u[-1] + trail, u[:-1]
        return f'<a href="{u}" rel="noopener">{u}</a>{trail}'
    t = URL_RE.sub(url, t)
    parts = re.split(r"(<a .*?</a>)", t)
    return "".join(p if p.startswith("<a ") else MAIL_RE.sub(r'<a href="mailto:\1">\1</a>', p) for p in parts)


def md_to_html(md):
    md = re.sub(r"<!-- DRAFT-NOTICE-START -->.*?<!-- DRAFT-NOTICE-END -->", "", md, flags=re.S)
    out, para, items = [], [], []
    title, meta_open, seen_h2 = "", False, False

    def flush():
        nonlocal para, items
        if para:
            out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>")
            para = []
        if items:
            out.append("<ul>" + "".join(f"<li>{inline(i)}</li>" for i in items) + "</ul>")
            items = []
    for raw in md.splitlines():
        line = raw.rstrip()
        if line.startswith("# "):
            flush()
            title = line[2:].strip()
            out.append(f"<h1>{html.escape(title)}</h1>")
        elif line.startswith("## "):
            flush()
            if meta_open:
                out.append("</div>"); meta_open = False
            seen_h2 = True
            out.append(f"<h2>{inline(line[3:].strip())}</h2>")
        elif line.startswith("- "):
            if para:
                out.append("<p>" + "<br>".join(inline(p) for p in para) + "</p>"); para = []
            items.append(line[2:].strip())
        elif not line.strip():
            flush()
        elif line.startswith("**") and title and not seen_h2:
            if not meta_open:
                out.append('<div class="meta">'); meta_open = True
            out.append("<p>" + inline(line) + "</p>")
        else:
            if meta_open:
                out.append("</div>"); meta_open = False
            para.append(line.strip())
    flush()
    if meta_open:
        out.append("</div>")
    return title, "\n".join(out)


def build_legal(src, folder, page, desc):
    _, content = md_to_html((LEGAL / src).read_text(encoding="utf-8"))
    body = head(f"{page} | {SITE_NAME}", desc, folder + "/", "../") + header("../") + f"""
<main id="main">
  <div class="page">
    <div class="wrap">
      <article class="doc">
{content}
      </article>
    </div>
  </div>
</main>
""" + footer("../")
    (OUT / folder).mkdir(exist_ok=True)
    (OUT / folder / "index.html").write_text(body, encoding="utf-8")


def build_misc():
    urls = ["", "support/", "privacy/", "terms/"]
    xml = ['<?xml version="1.0" encoding="UTF-8"?>', '<urlset xmlns="http://www.sitemaps.org/schemas/sitemap/0.9">']
    xml += [f"  <url><loc>{BASE}{u}</loc><lastmod>{UPDATED}</lastmod></url>" for u in urls]
    xml.append("</urlset>")
    (OUT / "sitemap.xml").write_text("\n".join(xml) + "\n", encoding="utf-8")
    (OUT / "robots.txt").write_text(f"User-agent: *\nAllow: /\n\nSitemap: {BASE}sitemap.xml\n", encoding="utf-8")


def main():
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "assets").mkdir(exist_ok=True)
    shutil.copy(ROOT / "website" / "site.css", OUT / "assets" / "site.css")
    build_index()
    build_support()
    build_legal("privacy-policy.md", "privacy", "Privacy Policy",
                "How Kelvara handles information: photos are edited on your device and never uploaded, there is no account, and ads come from Google AdMob with your consent where required.")
    build_legal("terms-of-use.md", "terms", "Terms of Use",
                "The terms for using Kelvara: RAW Photo Studio, a free photo editor supported by ads.")
    build_misc()
    print("site built in", OUT)


if __name__ == "__main__":
    main()
