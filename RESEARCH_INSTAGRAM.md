# Instagram public surfaces — research evidence

Date: 2026-12-26. Method: real HTTP requests (Python/urllib) from this machine,
logged-out only, no login/private/gated bypass. Header shapes copied from
`Net.swift` (page = browser navigation, api = `X-IG-App-ID: 936619743392459`,
`X-ASBD-ID: 359341`, client hints, `Sec-Fetch-*`). Requests were sequential,
~1.5 s apart, except the igdl.py before-state runs (its own parallel race).
Raw bodies were kept during the session in `/tmp/igprobe/` (ephemeral).

**Rate-limit honesty:** this machine's IP started partially throttled and got
worse during probing (~90 Instagram requests total). `api/v1` user/media
endpoints were 429/401/403 from the *first* hit; page SSR + `/api/graphql`
worked at first, then the 20-link igdl.py runs (parallel mirror race) pushed
the IP into 401/429 on most surfaces. Numbers below say which phase they came
from. Do not read "dead" as "dead for everyone" where noted — but several
surfaces are structurally gone (404 / login-redirect / HTML shell), which is
not throttling.

Test objects (all public, discovered live from profile timelines):
photo `DhV6BgVjfta` (@nasa), carousel `DgqSvVqn29N` (@nasa, 7 slides),
reel `DhTF1cXBg-z` (@instagram), profiles @instagram (pk 25025320),
@nasa (pk 528817151).

## 1. Current project logic (read first, as instructed)

Swift (`Engine.swift`, `ProfileEngine.swift`, `Net.swift`, `Extract.swift`,
`ProfileView.swift`): post race over polaris_page, graphql (harvested +
hardcoded doc_ids), embed_captioned, media_api, embed, savefrom, interapi,
indown, snapsave; og_meta last resort. Profile: SSR page (`xig_user_by_username`
+ `polaris_ordered_timeline_connection`), then always `web_profile_info`,
then topsearch → `users/<pk>/info` → `feed/user/<pk>` fallback; posts-tab
GraphQL merge + pagination; reels tab page + GraphQL. `Net.swift` converts
401/403/429 to `RouteClosed` + per-route/global cooldown — correct.
`~/workspace/igdl.py` is a superset (adds `page_json`, oEmbed surface not in
the race list, bundle harvest, DASH mux) but has a fatal error-handling bug
(§7.1).

## 2. Surface evidence table (logged-out, this IP)

| Surface | URL shape | Headers | Result | Payload |
|---|---|---|---|---|
| Home handshake | `GET /` | page | 200, 452 KB | LSD token (`"LSD",[],{"token":…}`), csrftoken/mid/ig_did cookies, 1 queryID |
| Profile page SSR | `GET /<user>/` | page (anonymous) | 200, ~850 KB | `xig_user_by_username` + timeline (see §3) |
| Profile page + `X-IG-App-ID` | same | page + app id | 200, full SSR | Net.swift comment ("app id ⇒ empty shell") did **not** reproduce on profile page |
| Reels tab page | `GET /<user>/reels/` | page | 200, 654 KB | `polaris_clips_connection` 12 edges + cursor (see §4) |
| Post/reel page SSR | `GET /p/<code>/`, `/reel/<code>/` | page | 200, 780–932 KB | full media node (§3) |
| Embed | `GET /p/<code>/embed/` | page | 200, 157 KB | double-escaped `contextJSON` (§3) |
| Embed captioned | `GET /p/<code>/embed/captioned/` | page | 200, 221 KB | same `contextJSON` |
| `?__a=1&__d=dis` | `GET /p/<code>/?__a=1&__d=dis` | api | **404 HTML** | dead |
| `?__a=1` | `GET /p/<code>/?__a=1` | api | 200 HTML shell, 605 KB | no `image_versions2`, no `xig_polaris_media`; only og tags. Dead as JSON |
| oEmbed (www) | `GET /api/v1/oembed/?url=<post>` | api | **200 JSON**, 9 KB | title, author_name/id, media_id `<pk>_<userPk>`, thumbnail_url 640×786. No video_url, no carousel |
| oEmbed (api host) | `GET api.instagram.com/oembed/?url=` | bare | 302 → `www.instagram.com/oembed/` HTML | dead (igdl.py `post_surface_oembed` uses this host) |
| `web_profile_info` | `GET /api/v1/users/web_profile_info/?username=` | api, and bare-UA retry | **429, empty body**, every attempt incl. first | throttled/dead from this IP |
| `users/<pk>/info` (www) | `GET /api/v1/users/528817151/info/` | api | 429 + redirect to `/accounts/login/` | dead logged-out here |
| `users/<pk>/info` (i.) | `GET i.instagram.com/api/v1/users/528817151/info/` | api | 403 `{"status":"fail",…}` | dead logged-out here |
| `media/<id>/info` (i.) | `GET i.instagram.com/api/v1/media/<id>/info/` | api | 200 but `{"status":"fail","message":"We're sorry…"}` | no items; Swift `media_api` route gets nothing |
| `media/<id>/info` (www) | same on www | api | 401 `require_login:true`, "Please wait a few minutes…" | dead logged-out here |
| topsearch | `GET /api/v1/fbsearch/topsearch/?query=` | api | **404 HTML** | dead (Swift restricted-account fallback path) |
| feed/user | `GET /api/v1/feed/user/<pk>/?count=12` | api | **404 HTML** | dead |
| GraphQL logged-out | `POST /api/graphql` (form: lsd, jazoest, doc_id, variables, friendly name; headers X-FB-LSD, X-CSRFToken, app id, hints) | api | **200 JSON** | post root, posts tab, reels tab all work (§5) |
| GraphQL logged-in | `POST /graphql/query` | api | **401** `require_login` | Swift `PolarisPostRootQuery` + both hardcoded reels docs hit this |
| og meta | post page `<meta property="og:…">` | page | present | og:image = poster/first slide; no og:video seen on reel page head sample |

Takeaway: the working logged-out stack today is **page SSR + `/api/graphql`
with harvested doc_ids + embed `contextJSON` + oEmbed (thumbnail only)**.
The whole `api/v1` family except oEmbed refused this IP from request one.

## 3. Payload shapes that matter

### Post page / GraphQL post root
Media node lives at `data.xig_polaris_media.if_not_gated_logged_out`
(also `gating_ruling` sibling). `collectMedia` finds it by generic recursion.
Node fields: `code`, `pk`, `id: "POLARIS_<pk>"`, `media_type` (1/2/8),
`product_type` (`feed`/`clips`/`carousel_container`/`longform`),
`__typename` (`XIGPolarisImageMedia`/`…VideoMedia`/`…CarouselMedia`),
`display_uri`, `original_width/height`, `user{username,pk,profile_pic_url,…}`,
plus owner `polaris_ordered_timeline_connection` (12 thin edges — foreign
media in the same payload; `scopedToPost` is load-bearing).

- Photo/carousel: `image_versions2.candidates[]` are **url-only** (no
  width/height), ordered largest→smallest; first candidate `stp=dst-jpg_e35`
  (full size), then `p1080x1080`, `p720x720`, … square crops last.
  `Extract.bestUrl` ties at score 0 and keeps the first — correct by order,
  fragile if order changes. Carousel children in `carousel_media[]` (7/7
  present), each with own `pk`; `carousel_media_count` is **absent** on the
  main node, present (7) only on the timeline-edge copy — page-wide regex in
  `expectedCarouselCount` still finds it.
- Reel: `video_versions[]` = `{type:101|102|103, url}` — **no width/height**,
  so `collectMedia` scores all 0 and takes type 101. `video_dash_manifest`
  (15.9 KB) carries up to 1080×1920 representations; Swift ignores DASH
  (igdl.py parses/muxes it). Poster candidates do carry width/height
  (1215×2160 max).

### Profile SSR
`xig_user_by_username` keys: `id` (Relay page id, e.g. 17841401474538262),
`pk` (528817151), `username`, `full_name`, `biography`, `is_private`,
`is_verified`, `follower_count`, `following_count`, `profile_pic_url`
(**s150x150 only**), `all_media_count: null`, `lox_highlights_connection`,
`has_any_clips`, `latest_reel_media`. **Absent:** `media_count`,
`edge_owner_to_timeline_media`, `hd_profile_pic_url_info`,
`profile_pic_url_hd`. Consequence in Swift `toProfile`: posts count falls to
timeline `count` (absent) → grid count (12) — a big account shows "12 posts"
unless `web_profile_info` answers (it doesn't here). Real total is only in
og:description ("8,692 Posts" for @instagram).

Timeline connection: `polaris_ordered_timeline_connection{edges[12],
page_info{end_cursor, has_next_page}}`, no `count`. Edge nodes are **thin**:
`code, pk, id, media_type, product_type, display_uri, caption, user` — no
`video_versions`/`image_versions2`/`carousel_media` (carousel edges carry
`carousel_media_count` only). Grid `directItems` therefore never complete;
every preview needs a post resolve. Same thin shape from posts-tab GraphQL.

### Embed `contextJSON` (currently unparsed by both codebases)
Embed HTML has no `application/json` scripts and no `__additionalDataLoaded`.
The data is a double-escaped JSON string:
`"contextJSON":"{\"context\":{…},\"gql_data\":{\"shortcode_media\":{…}}}"`.
Double-decoding yields the legacy GraphQL shape: `GraphSidecar` with
`edge_sidecar_to_children.edges[7]` (children have `display_resources` with
`config_width/height`, largest 1074×1350 first), `GraphVideo` with
**`video_url`** + `display_resources` + `product_type`, `owner.username`.
Current Swift/igdl.py extraction on embed falls back to raw mining:
carousel → 3 distinct `-15/` jpg paths (incomplete/wrong for 7 slides),
reel → 0 items (video_url has no `.mp4` suffix; poster mining blocked by the
reel guard). Parsing `contextJSON` would make embed a real authoritative
surface for photo/carousel/reel. Note `edge_sidecar_to_children.count` absent.

## 4. Pagination shapes

- Posts: connection `polaris_ordered_timeline_connection`,
  `page_info{end_cursor (opaque ~100-char), has_next_page}`, 12/page.
  Page 2 via posts-tab GraphQL `after=<end_cursor>` works (12 new codes) but
  **intermittently** returns HTTP 200 with GraphQL `field_exception` errors,
  `edges: []`, `page_info: null` (2 of first 3 attempts; retry succeeded).
  Swift `postsTabPage` treats empty as failure and `nextPage` stops — a retry
  would recover. `graphqlPost` throws only when `errors` non-empty **and**
  `data == nil`; here `data` exists with empty edges, so it silently looks
  like end-of-list.
- Reels tab page connection is now named **`polaris_clips_connection`**
  (12 edges, cursor, has_next). Swift/igdl.py look for
  `xdt_api__v1__clips__user__connection_v2` in the page — **0 occurrences** —
  so the page batch is missed. Reels nodes: `code, pk, product_type: clips,
  display_uri, play_count, comment_count`, **no `media_type`**.
  `edgesToPosts` handles that (isClip via product_type), if it ever saw them.
- Reels GraphQL: harvested doc (below) page 1 and page 2 (`after=cursor`)
  both 200, 12 codes each, `polaris_clips_connection` in response.
  Swift `reelsPage` searches response for `xdt_…_v2` then `findConnection`
  fallback — fallback would find it, but the attempts themselves 401 (below).

## 5. GraphQL doc_ids: harvested vs hardcoded

Harvested live from page HTML `"queryID"…"variables"…"queryName"` preloaders
(Engine.harvestPreloaders pattern works as-is):

| Query | Harvested doc_id | Harvested variables | Swift hardcoded | Verdict |
|---|---|---|---|---|
| PolarisLoggedOutDesktopWWWPostRootContentQuery | 40693347346977537 | `{media_id}` | 28309390568695038, 27130156389949648 | all three 200, ~318 KB, full media |
| PolarisLoggedOutDesktopWWWProfilePostsTabContentQuery | 29483846714553007 | `{first:12, username, __relay…SEOIsCrawler…:false}` | 28904005159232689 with `{id:pageId, first, after}` + friendly name suffix `_connection` | both work page 1; page 2 flaky field_exception |
| PolarisLoggedOutDesktopWWWProfileReelsTabContentQuery | 30218390884417269 | `{first:12, username}` | 7845543455542541 / 29285972954340351 on `/graphql/query`, `{data:{target_user_id…}}` | harvested on `/api/graphql` works p1+p2; hardcoded 401 |
| PolarisLoggedOutDesktopWWWProfileRootContentQuery | 27981003384861049 | `{username}` | — (unused) | not replayed; candidate profile-info surface |
| PolarisPostRootQuery (logged-in) | — | — | 28210188581965596 on `/graphql/query` | 401 require_login logged-out |

Retargeting gaps in Swift harvest replay:
- Posts-tab harvested variables are **username-based**; `postsTabPage` only
  retargets `id`, so a harvest from profile A replays against profile B
  (same stale-by-one class as the fixed PostRoot bug). It also injects
  `after`/`first` only when cursor non-nil.
- Reels harvested variables have no `data.target_user_id`; `reelsPage`
  guard-skips them, so the only working reels query is never attempted.
  Its hardcoded attempts go to `/graphql/query` (401 logged-out).
- Endpoint rule observed: `PolarisLoggedOut…` queries → `/api/graphql`;
  logged-in names → `/graphql/query` → 401 without session.

## 6. HD profile picture

- Every `profile_pic_url` / `profile_image_uri` / og:image in every saved
  body (84 occurrences) is `stp=dst-jpg_s150x150`. Downloaded: 150×150 JPEG,
  ~4–5 KB (@instagram, @nasa).
- `hd_profile_pic_url_info` / `profile_pic_url_hd`: **absent** from profile
  SSR, post-page user, embed owner. Historically they live in
  `web_profile_info` (`profile_pic_url_hd`, claimed 1080×1080) and
  `users/<pk>/info` (`hd_profile_pic_url_info{url,width:1080,height:1080}`,
  `hd_profile_pic_versions` 320/640) — both endpoints refused this IP
  (429/403), so HD could not be verified live here. Web sources still
  describe those fields (see §8); treat dimensions as unverified.
- `Models.fullSizePic` crop-stripping (`_s150x150` removed / `s1080x1080`
  substituted): CDN answers **403** — the `oh` signature covers `stp`.
  `picCandidates` therefore falls back to the 150 px original; the
  "Profile pic" download is 150×150 today. Stripping is not a viable HD path
  with signed URLs.

## 7. Before-state: 20 public links via current logic (igdl.py)

Harness: imported `~/workspace/igdl.py` as a module, one shared
`Downloader`/`Router(delay=2.0)`, `profile_first_page` for profiles,
`fetch_post_media(expect_video=…)` (the real parallel race incl. mirrors)
for posts. Success = profile edges > 0; photo/post ≥ 1 item; reel ≥ 1 video;
carousel ≥ 2 items. Run after the surface probing above, i.e. IP already
throttled; 3 s between links. **Result: 0/20.**

| # | Kind | Link | Result |
|---|---|---|---|
| 1 | profile | https://www.instagram.com/instagram/ | FAIL raw `HTTPError 429` |
| 2 | profile | https://www.instagram.com/nasa/ | FAIL raw `HTTPError 429` |
| 3 | profile | https://www.instagram.com/natgeo/ | FAIL raw `HTTPError 429` |
| 4 | profile | https://www.instagram.com/apple/ | FAIL raw `HTTPError 429` |
| 5 | profile | https://www.instagram.com/leomessi/ | FAIL raw `HTTPError 429` |
| 6 | photo | https://www.instagram.com/p/DhV6BgVjfta/ (@nasa) | FAIL raw `HTTPError 401` |
| 7 | photo | https://www.instagram.com/p/DhUoi6mj21P/ (@nasa) | FAIL raw `HTTPError 401` |
| 8 | photo | https://www.instagram.com/p/DhTSlfsv9G8/ (@nasa) | FAIL raw `HTTPError 401` |
| 9 | photo | https://www.instagram.com/p/DhTDT1dOxpT/ (@nasa) | FAIL raw `HTTPError 401` |
| 10 | photo | https://www.instagram.com/p/DhQo1NFjCwr/ (@nasa) | FAIL raw `HTTPError 401` |
| 11 | reel | https://www.instagram.com/reel/DhTF1cXBg-z/ (@instagram) | FAIL raw `HTTPError 401` |
| 12 | reel | https://www.instagram.com/reel/DhQ29Qit7Zu/ (@instagram) | FAIL raw `HTTPError 401` |
| 13 | reel | https://www.instagram.com/reel/DhXkmilv2MU/ (@nasa) | FAIL raw `HTTPError 401` |
| 14 | reel | https://www.instagram.com/reel/DhV5dIqT0eC/ (@nasa) | FAIL raw `HTTPError 401` |
| 15 | reel | https://www.instagram.com/reel/DhUFHRIBttP/ (@nasa) | FAIL raw `HTTPError 401` |
| 16 | carousel | https://www.instagram.com/p/DgqSvVqn29N/ (@nasa) | FAIL raw `HTTPError 401` |
| 17 | carousel | https://www.instagram.com/p/DhOfe18DDlr/ (@nasa) | FAIL raw `HTTPError 401` |
| 18 | carousel | https://www.instagram.com/p/DhGd-I6Dw11/ (@nasa) | FAIL raw `HTTPError 401` |
| 19 | post (p2) | https://www.instagram.com/p/DhDfBOmjwUS/ (@nasa) | FAIL raw `HTTPError 500` |
| 20 | post (p2) | https://www.instagram.com/p/DhBKaFJpZRz/ (@nasa) | FAIL raw `HTTPError 401` |

Why 0/20 despite working surfaces — router stats from the same run:
`profile_page ok=5`, `embed ok=3`, `embed_captioned ok=2`, `page_json ok=2`,
`polaris_page ok=1`, `graphql ok=1`. Surfaces **did** return useful media;
every operation still died because a sibling surface's error escaped:

1. **igdl.py `Router.fetch` bug:** `HTTPError` is re-raised inside the retry
   loop; the conversion to `RouteClosed` + cooldown sits after the loop
   under `try: pass` (dead code). Callers catch `RouteClosed`/`IgdlError`
   only, so any 401/403/429/500 from any surface (web_profile_info,
   media_api, a mirror…) kills the whole profile load / post race, and no
   cooldown is ever recorded. Swift `Net.swift` does not have this bug.
2. An earlier partial run (12 links, fresher IP) scored 1/12: single photo
   `DhV6BgVjfta` returned **3 picture items** via `embed_captioned` (foreign/
   duplicate mining — the §3 embed fallback), everything else raw HTTPError.

So the before-state from this machine is: extraction surfaces largely work,
error isolation doesn't (igdl.py), and the IP throttles fast under the
parallel 11-surface race (mirrors savefrom/indown failed 8/5 times).

## 8. yt-dlp / Instaloader current approaches (web, unverified locally)

From public docs/issues/PRs read 2026-12-26 (claims, not re-verified here):

- **yt-dlp** mid-2026 Instagram rework: homepage session (cookies + LSD,
  incl. `__eqmc` variant), optional `i.instagram.com/api/v1/web/get_ruling_for_content/`
  warm-up, Polaris GraphQL `PolarisLoggedOutDesktopWWWPostRootContentQuery`
  doc_id `27130156389949648` (one of the two already hardcoded in Swift —
  verified working above), fallback to permalink HTML
  `xig_polaris_media.if_not_gated_logged_out`. Client hints
  (`sec-ch-ua*`, `Sec-Fetch-*`) reported mandatory for GraphQL JSON vs HTML
  shell. `X-IG-App-ID` default `936619743392459`, overridable via extractor arg.
- **Instaloader**: profile resolution moved to `web_profile_info` +
  `users/<id>/info` with the www app id after GraphQL profile doc_ids were
  retired (400s); anonymous use widely reported 429 on first
  `web_profile_info` request, cloud/VPN IPs stricter; doc_ids rotate every
  few weeks and retired ids answer throttle-shaped 401 `require_login`.
  Rate controller defaults ~75 "other" + 200 GraphQL-type requests / 11 min.
- Multiple 2026 write-ups converge on: harvest doc_ids from route HTML at
  runtime (not JS bundles), SSR page as the reliable fallback, embed page
  resolving reels/photos/carousels logged-out, `?__a=1&__d=dis` dead (404 —
  matches §2).

## 9. Implications (no code changed in this task)

1. Fix igdl.py `Router.fetch` error conversion (Swift already correct) —
   single biggest before-state failure.
2. Parse embed `contextJSON` (double-decode → `gql_data.shortcode_media`);
   makes embed authoritative for reel video_url + full carousel.
3. Reels tab: accept `polaris_clips_connection`; replay harvested
   username-based reels/posts queries (retarget `username`), on
   `/api/graphql`; drop/park `/graphql/query` attempts when logged out.
4. Pagination: retry once on GraphQL `field_exception` with empty edges
   instead of treating as end-of-list.
5. Posts count: parse og:description or accept unknown; SSR has no total.
6. HD pic: no logged-out HD source verified; stop expecting `fullSizePic`
   stripping to work (403). HD depends on `web_profile_info`/`users/info`
   answering (session or unthrottled IP) — label 150 px honestly meanwhile.
7. Reduce race fan-out / mirror calls under throttling; oEmbed (www) is a
   cheap thumbnail/author surface, api-host oEmbed is dead.
8. Candidate ranking: photo candidates url-only ordered desc; video_versions
   type-only (101 first) — consider DASH manifest for true best reel quality.
