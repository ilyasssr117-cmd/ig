# Instagram downloader sites — HTTP-only research

Date: 2026-12-26 (tests run ~12:17–12:31 UTC). Public content only, no login,
no private/gated bypass. Plain HTTP via Python `requests`/curl from this VM's
egress IP — **no live browser**, so Turnstile/reCAPTCHA/Cloudflare-challenge
sites fail here even if they work for a human in a browser. Sequential small
requests; a site that returned 429 (SSSgram) was not retried further.

## Test links (same for every site where the site accepts a post URL)

| Kind | URL |
|---|---|
| Photo (single) | https://www.instagram.com/p/DhZwQNxmEMz/ |
| Reel | https://www.instagram.com/reel/DNYnWffuEUi/ (@nasaearth) |
| Carousel | https://www.instagram.com/p/Cet8cFQrmZs/ (given) |
| Story attempt | https://www.instagram.com/stories/nasaearth/ |
| Profile attempt | https://www.instagram.com/nasaearth/ |

## How "matches the requested post" was verified

Instagram CDN URLs don't contain the shortcode, so match = **identical CDN
file paths returned by independent sites** for the same input, plus actually
downloading/probing one file of each kind:

- Photo: `958331735_18661148188029518_5225208745975662719_n.jpg` — returned by
  indown, snapsave, downloadgram. Downloaded: **1440×1770 JPEG**, 269,912 B.
- Reel: `AQPB2bCJgpKJs4Qpkp2hrUXtwcNTcW_cCi5S6j4Z_xg9NavSl5XhZTmR3RlcZoImjmY0e-LXELeGxYuj3bjOXlRNx8juJJxw34pLqZo.mp4`
  + cover `532408873_30832314213082122_6721181188563255189_n.jpg` — same three
  sites. ffprobe: **h264 720×1280**.
- Carousel: exactly **6** images, same 6 paths from indown, snapsave and
  downloadgram: `656486824_…_7142924579941781666_n.jpg`,
  `655508725_…_9027053358411667964_n.jpg`, `651415940_…_240185946206685994_n.jpg`,
  `651174625_…_8259918230949559888_n.jpg`, `658872626_…_7176562754559591537_n.jpg`,
  `651820435_…_6927875602538633729_n.jpg`. Item 1 downloaded: **1440×1801 JPEG**.
  (So the given carousel has 6 items; all three working sites are complete.)
- IG's own `/embed/` page was tried as ground truth: 200 but a JS shell with
  no media URLs logged-out — useless HTTP-only.

Max resolution below = largest variant the site offered (indown labels it,
e.g. `1770x1440`; the `efg` tag says `FEED.xpidr.1440…`, reel
`xpv_progressive…CLIPS…720`). Downloadgram/snapsave return the full-size
(`stp=dst-jpg_e35_tt6`, no `p<w>x<h>` crop) URL directly.

## Headline findings for the current Engine.swift routes

1. **interapi is dead as coded**: `GET api.interapi.dev/api/v1/instagram?url=…`
   now returns **401** `{"detail":"API key required. Pass ?api=YOUR_KEY …"}`.
   No key was used (none available); route needs a key or removal.
2. **snapsave works but Engine's parser no longer matches**: response is still
   the obfuscated payload `snapsaveDecode` handles, but the decoded HTML now
   links only to `https://d.rapidcdn.app/thumb?token=<JWT>` /
   `/v2?token=<JWT>&dl=1` — no raw CDN URL and no `snapinsta.app/photo.php`
   link, so `snapsave()`'s `isCdnUrl` filter drops everything → returns `[]`.
   Fix: decode the JWT payload (it contains `{"url": "<cdn url>", …}`, same
   trick `jwtMediaUrl` already does for indown) or use the rapidcdn URL as-is.
   Also slow: 12–29 s per request in these tests.
3. **savefrom**: `POST en1.savefrom.net/savefrom.php` (Engine's exact form)
   → **403 Cloudflare "Attention Required!"** from this IP, all 3 tests,
   ~0.05 s. May work from a residential/phone IP; unverifiable here.
4. **indown works exactly as coded** (see below), including profile mode.

## Results table

Legend: ✅ media returned & path-verified · ❌ failed HTTP-only · ⏱ typical time.
"Carousel" = distinct media items for the carousel test (6 = complete).

| Site | Method / endpoint (as observed) | Token / gate | Photo | Reel | Carousel | Max res | Match? |
|---|---|---|---|---|---|---|---|
| **indown.net** | `POST indown.net/api/ajaxSearch` form `q,vt(post/reel/story),t=media,lang=en,v=v2`, XHR headers. JSON `{status:"ok",data:"<html>"}`; download hrefs are `…?token=<JWT>` whose payload holds the CDN URL | none | ✅ 200, 2.7 s, 1 img, size variants 150→1770×1440 | ✅ 200, 3.7 s, 1 mp4 + cover | ✅ 200, 3.2 s, **6/6**, each 1800×1440 max | 1440w photo / 720p reel | ✅ paths = snapsave+downloadgram |
| **downloadgram.org** | `POST api.downloadgram.org/media` form `url,v=3,lang=en`. Returns JS-escaped HTML; links `cdn.downloadgram.org/?token=<JWT>` (payload `{filename,url}`) | none | ✅ 200, 1.3 s (9.7 s cold), 1 img full-size | ✅ 200, 0.4–0.8 s, 1 mp4 + poster | ✅ 200, 0.6–1.0 s, **6/6** full-size | 1440w / 720p (verified by download) | ✅ identical paths |
| **snapsave.app** | `POST snapsave.app/action.php?lang=en` form `url`. Obfuscated JS payload → HTML with `d.rapidcdn.app/{thumb,v2}?token=<JWT>` | none (hostname check in payload) | ✅ 200, 21 s, 1 img | ✅ 200, 12 s, 1 mp4 + cover | ✅ 200, 29 s, **6/6** | full-size (1440w / 720p) | ✅ identical paths |
| savefrom.net | `POST en1.savefrom.net/savefrom.php` (Engine form) | Cloudflare | ❌ 403 CF challenge, 0.05 s | ❌ 403 | ❌ 403 | — | — |
| interapi.dev | `GET api.interapi.dev/api/v1/instagram?url=` | **API key now required** | ❌ 401 | ❌ 401 (0.2 s) | ❌ 401 | — | — |
| SnapInsta (.app) | `snapinsta.app/action.php` (assumed family endpoint) | host unreachable | ❌ connection closed (curl 52) | ❌ | ❌ | — | — |
| SnapInsta (.to) | homepage | Cloudflare | ❌ 403 "Just a moment…" | — | — | — | — |
| SnapInsta (.ai) | `POST snapinsta.ai/` form `url,action=post,lang,token` + Turnstile | Turnstile | ❌ conn. error / homepage re-served, no media | ❌ 200 no media | ❌ 200 no media | — | — |
| SnapInsta (.lc) | `POST snapinsta.lc/` form `q` (JS in `/theme/js/media.*.js`) | JS flow | ❌ 30 s read timeout | ❌ 30 s timeout | ❌ 200 homepage, no media | — | — |
| SaveIG (saveig.app) | homepage | host unreachable | ❌ connection closed (curl 52), ~2 s | — | — | — | — |
| iGram (igram.world) | homepage → redirects `/blocked` | IP/geo block page (2,096 B) | ❌ blocked | — | — | — | — |
| iGram (igram.io) | homepage | host unreachable | ❌ connection closed (curl 52) | — | — | — | — |
| FastDL (fastdl.app) | `POST api-wh.fastdl.app/api/convert` JSON `{target_url}` + **signed body** (lazy JS chunk) ; `/api/captcha`, `/api/cf`, Turnstile in bundle | request signing + captcha flow | ❌ 200 `{"info":-1,…"invalid_request":true}` unsigned, 0.6–9.4 s | ❌ same | ❌ same | — | — |
| SSSGram (sssgram.com) | `GET api.sssgram.com/st-tik/ins/dl?url=&sessionid=sssgram_<rand10>_<ts_ms>` (from its react-script.js; profile: `/dlprofile`) | sessionid only, but rate-limited | ❌ **429** `{"code":429,"message":"request too many"}` 1.9 s — stopped | ❌ 429 | ❌ 429 | — | — |
| SSSInstagram | homepage → `/blocked` "This service is permanently unavailable" | dead/blocked | ❌ | — | — | — | — |
| Inflact (inflact.com) | `POST inflact.com/downloader/api/downloader/post/` JSON `{url}` + page CSRF (endpoints for stories/highlights/reels/profile also in page) | client token / subscription | ❌ 403 `{"status":"error","message":"Invalid client token…","isAuthorized":false}` | ❌ 403 | ❌ 403 | — | — |
| Toolzu (toolzu.com) | `POST toolzu.com/downloader/instagram/` form `_csrf, InstagramDownloaderForm[search]` + Turnstile sitekey in form | Turnstile | ❌ conn. error once; then 200 homepage re-served, no media (2.3 s / 0.2 s) | ❌ no media | ❌ no media | — | — |
| StorySaver (.net) | `POST storysaver.net/storyProcesstcf.php` form `text_username, rpt=<Turnstile token>`; highlights `POST /highlightProcess.php` `sid=` | Turnstile (`rpt`) | n/a (username tool) | n/a | n/a | — | story attempt below |
| SaveClip (saveclip.app) | homepage | Cloudflare | ❌ 403 "Just a moment…" | — | — | — | — |
| Cobalt (cobalt.tools) | `POST api.cobalt.tools/` JSON `{url}`, `Accept: application/json` | **auth JWT required** on official instance | ❌ 400 `error.api.auth.jwt.missing` | ❌ 400 (0.5 s) | ❌ 400 | — | — |
| AnonyIG (anonyig.com) | Same codebase as FastDL: `POST api-wh.anonyig.com/api/convert` `{target_url}` + signing, Turnstile | signing + captcha | ❌ 30 s read timeout unsigned | ❌ timeout | ❌ timeout | — | — |
| StoriesIG (.info) | homepage → `/blocked` | IP/geo block | ❌ blocked | — | — | — | — |
| Imginn (imginn.com) | `GET imginn.com/p/<code>/`, `/search/?q=`, `/<user>/`; JS API `/api/…` | Cloudflare on post pages | ❌ 403 CF / conn. broken | — | ❌ 403 CF | — | — |
| InstaVido (instavido.com) | `POST instavido.com/instagram-photo-downloader` form `instavidosigkey` + `cf-turnstile-response`; `/api/instamotor/{recognize,jobs}` | Turnstile + sigkey | ❌ conn. error / 200 page, no media | — | ❌ 200 no media | — | — |
| InstaDP (instadp.com) | homepage | JS challenge ("One moment, please…") | ❌ no HTTP-only path found | — | — | — | — |
| SaveVid (savevid.net) | homepage | Cloudflare | ❌ 403 "Just a moment…" | — | — | — | — |
| SaveInsta (.app) | homepage | host unreachable | ❌ connection closed (curl 52) | — | — | — | — |
| ReelsSave (reelssave.app) | homepage | host unreachable | ❌ connection closed | — | — | — | — |
| SnapDownloader (.com) | `/tools/instagram-reels-downloader` | — | ❌ 404 | — | — | — | — |
| Picuki (.com) | homepage | conn. broken | ❌ | — | — | — | — |

24 site names attempted (≥15 required). Only **3 returned media HTTP-only**:
indown, downloadgram.org, snapsave — and they agree path-for-path.

Notes on unreachable hosts (snapinsta.app, saveig.app, igram.io,
saveinsta.app, downloadgram.com): both `requests` and curl get the connection
closed with no response (curl exit 52) from this egress — consistent with
those domains being dead/parked or blocking this IP range. Web search
(2026-12-26) also reports the original SnapInsta domain was ordered
transferred to Instagram in Mar 2025 and today's SnapInsta-named sites are
unrelated operators — treat the brand as fragmented.

## Story / highlight / profile picture attempts

| Site | Attempt | Result |
|---|---|---|
| indown | `q=https://www.instagram.com/stories/nasaearth/&vt=story` | 200 in 0.5 s: `{"status":"ok","mess":"Error: Video is private. Please use the tool Instagram Private Downloader ."}` — no media. (Either no active story at test time or story-by-username unsupported; cannot distinguish HTTP-only. Engine's ProfileEngine uses exactly this call.) |
| indown | `q=https://www.instagram.com/nasaearth/&vt=profile` | ✅ 200, 1.3 s, 760,866 B: "Download Avatar" + post grid — **61 distinct media (49 img / 12 video)**. Profile pic + posts in one call. |
| indown | same URL `vt=highlight` | Identical profile response (61 media) — `vt` ignored for profile URLs; **not** a verified highlight fetch. No highlight URL was available to test. |
| downloadgram.org | story URL and profile URL | ❌ 404 `{"error":"Not Found","message":"No response from Instagram media service"}` both — post/reel/carousel only. |
| StorySaver | `POST /storyProcesstcf.php` `text_username=nasaearth, rpt=""` | ❌ Turnstile token required (response is the Turnstile bootstrap JS); HTTP-only unsupported. Highlight endpoint exists (`/highlightProcess.php`, `sid=`) but same gate presumed — not tested with a real `sid`. |
| SSSGram | profile endpoint exists (`/st-tik/ins/dlprofile`) | Not tested: site already 429'd; stopped per rate-limit rule. |
| Inflact | `/downloader/api/downloader/{stories,highlights,profile}/` exist in page | ❌ same 403 invalid-client-token as post endpoint. |
| FastDL/AnonyIG | bundle has Highlights/Stories/Profile components | ❌ signing+captcha gate applies before any of it. |

## Raw evidence summary (verbatim snippets)

- interapi: `401 {"detail":"API key required. Pass ?api=YOUR_KEY in query string or X-API-Key header. Get a key at interapi.dev/dashboard"}`
- cobalt: `400 {"status":"error","error":{"code":"error.api.auth.jwt.missing"}}`
- sssgram: `429 {"code":429,"message":"request too many"}` (first request)
- inflact: `403 {"status":"error","message":"Invalid client token. Please reload the page.","isAuthorized":false,"isSubscribed":false,…}`
- fastdl unsigned: `200 {"info":-1,"code":"window.parent.sf.result.showEmptyResult({\"html\":\"Something went wrong…\",\"invalid_request\":true,…\"source_url\":\"https://www.instagram.com/p/DhZwQNxmEMz/\"}…)"}`
  (savefrom-style `sf.result` payload — FastDL's worker hub appears to be a
  savefrom-family backend; signing chunk is lazy-loaded, not reversed here.)
- savefrom: `403` Cloudflare "Attention Required!" page, all 3 posts.
- indown photo labels: `1770x1440, 1080x1080, 750x750, 720x720, 640x640,
  480x480, 320x320, 240x240, 150x150`; carousel: 6× (`1800x1440` + same ladder).
- Downloaded-file verification: photo JPEG 1440×1770 (269,912 B), carousel
  item 1 JPEG 1440×1801 (307,290 B), reel h264 720×1280 (ffprobe).
- Times are single-run wall times from this VM; cold vs warm varied a lot
  (downloadgram photo 9.7 s cold → 1.3 s; snapsave 12–29 s consistently slow).

## Recommended sources, ranked by observed HTTP-only success

1. **downloadgram.org** — fastest working (0.4–1.3 s warm), no token/captcha,
   complete carousel (6/6), full-size URLs inside JWT payload
   (`api.downloadgram.org/media`, form `url,v=3,lang=en`; response is
   JS-escaped HTML — unescape, then JWT-decode `token=` like indown).
   Post/reel/carousel only (story/profile 404).
2. **indown.net** — already in Engine and works as coded; 2.7–3.7 s,
   complete carousel, size ladder, **plus profile/avatar mode** (61 media).
   Story-by-username failed in this test. Keep as primary for profile,
   co-primary for posts.
3. **snapsave.app** — works and complete, but 12–29 s and Engine's parser
   must be updated for `d.rapidcdn.app` JWT links. Good last-resort fallback.
4. **SSSgram API** (`api.sssgram.com/st-tik/ins/dl`) — cleanest API shape
   (plain GET, self-generated `sessionid`, profile variant exists) but 429'd
   on first request from this IP; worth one retry from the phone/residential
   IP before adopting. Unverified for media.
5. **FastDL / AnonyIG worker hub** (`api-wh.*.app/api/convert`) — rich
   (stories/highlights/profile in bundle) but requires reversing the signed
   -body chunk and a captcha flow; only pursue if 1–3 die.
6. **Cobalt** — only with a self-hosted instance or API key; official
   instance requires auth JWT. Not a drop-in.

Drop/fix in Engine: **interapi** (401 without key), **snapsave parser**
(rapidcdn JWT), **savefrom** unverifiable behind Cloudflare from here —
keep only if it demonstrably works from the device.

## Caveats

- One egress IP, one run per cell (some repeated for parsing). Cloudflare/
  Turnstile/blocked results may differ from a phone on residential IP;
  conversely SSSgram's 429 may be IP-reputation, not a global limit.
- "No media" for Turnstile sites means HTTP-only failure, not that the site
  is broken in a browser.
- Story test is inconclusive (no known-live story URL); highlight fetch was
  not genuinely tested anywhere (no highlight URL available).
- Resolution "max" is what these sites expose for these posts (1440w photo,
  720p reel = Instagram's public renditions), verified by downloading.
