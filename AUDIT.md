# IGDL code audit — 2026-12-26

Scope read only (no code edited): `IGDL/Engine.swift`, `IGDL/ProfileEngine.swift`,
`IGDL/Net.swift`, `IGDL/Extract.swift`, `IGDL/ProfileView.swift`, `IGDL/Models.swift`,
`Tests/CoreRegression.swift`, `scripts/run_core_regressions.sh`.
Line numbers are as read on 2026-12-26. No live Instagram requests were made;
failure causes below are code-provable paths, not live-verified claims.

## 0. Executive summary — the five defects that matter most

1. **Public reel, `expectVideo == true`: the og:video last resort is unreachable.**
   `Engine.swift:636` runs `ogMeta` only when `usable(all).isEmpty && !expectVideo`,
   yet `ogMeta` (`Engine.swift:515-533`) is the one surface that specifically parses
   `og:video` from `/reel/<code>/`. A reel opened from the grid
   (`ProfileView.swift:482-517` passes `expectVideo: post.isVideo`) or any caller
   that knows it is a video therefore loses its cheapest fallback exactly when
   every other surface returned only a poster / nothing.
2. **More videos: the SSR first batch's cursor is thrown away.**
   `ProfileEngine.swift:507-518` absorbs the `/reels/` page connection but never
   reads its `page_info`. If SSR yields ≥12 videos the GraphQL loop
   (`ProfileEngine.swift:521`, `posts.count < 12`) never runs, so the call returns
   `cursor == ""`, `hasNext == true`. Consequences: (a) bulk `loadReels`
   (`ProfileEngine.swift:482`, `page.cursor == cursor`) breaks after the first
   batch — bulk videos silently capped at ~12; (b) every UI "More videos" tap
   re-fetches SSR + GraphQL page 1 (all duplicates, filtered by `seen`) and burns
   the 4-request budget re-walking from the start.
3. **Avatar quality is first-non-empty-wins, never best-wins.**
   `mergeProfile` (`ProfileEngine.swift:201-203`) only fills empty fields, so a
   small SSR `profile_pic_url` / `hd_profile_pic_url_info` blocks a larger one
   from `web_profile_info` / `users/<pk>/info`. `toProfile`
   (`ProfileEngine.swift:92-127`) discards the `width`/`height` that
   `hd_profile_pic_url_info` carries, and `fullSizePic` (`Models.swift:189-198`)
   only strips three crop spellings. Result: blurry avatar + blurry "Profile pic"
   preview (`ProfileView.swift:563-575` builds a single item from `bestPic` only,
   no candidate fallback).
4. **No error taxonomy reaches the user.** Two error types exist
   (`IgdlError(message: String)`, `Models.swift:347-350`;
   `RouteClosed(route:status:)`, `Models.swift:353-356`), but `resolvePost`
   swallows every surface error and returns empty items
   (`Engine.swift:590-609`), and `ProfileView` discards the thrown error entirely
   (`ProfileView.swift:412` always "Could not open @…"). Private / not-found /
   age-gated / rate-limited / offline / parse-empty are indistinguishable.
5. **Cooldowns can lock out a working public reel for 10 minutes.**
   Any 401/403 or login redirect cools that route for 600 s
   (`Net.swift:231-261`); a 429 cools **all** Instagram routes
   (`Net.swift:238-241`, clamped 30–900 s). `resetAnonymous`
   (`Net.swift:65-70`) does **not** clear `globalCooldownUntil`, so the profile
   retry-once (`ProfileEngine.swift:217-224`) re-fails instantly under a 429.
   There is no retry/backoff anywhere else.

---

## 1. Current source order / timeouts / retries

### 1.0 Shared transport (`Net.swift`)

- One `URLSession`, `timeoutIntervalForRequest = 15 s`,
  `timeoutIntervalForResource = 30 s` (`Net.swift:41-49`). No per-surface
  timeout override exists anywhere; every fetch inherits 15/30 s.
- No retry, no backoff, no jitter in `Router.fetch` (`Net.swift:165-268`).
  The only retries in the codebase are: profile load once after
  `resetAnonymous()` (`ProfileEngine.swift:217-224`), sequential GraphQL
  doc-id attempts (below), and the user tapping "More" again.
- Cooldowns: 401/403 → route cooled 600 s; login redirect → route cooled 600 s;
  429 → route + global Instagram cooldown `min(max(Retry-After ?? 120, 30), 900)` s
  (`Net.swift:231-261`). A cooling fetch throws `RouteClosed(route, 429)`
  immediately (`Net.swift:178-180`) — synthesised 429, indistinguishable from a
  real one downstream.
- `Router.order` (`Net.swift:95-101`) filters per-route-cooled routes and sorts
  by `ok*2 - fail`, but post resolution launches **all** surviving surfaces in
  parallel, so the sort is cosmetic; only the cooldown filter matters. It does
  **not** filter on `globalCooldownUntil` — Instagram surfaces are launched and
  fail instantly inside `fetch`, while mirror (non-Instagram) surfaces still run
  because `cooling(route, instagram:)` only applies the global cooldown to
  Instagram hosts (`Net.swift:77-81`, `177-180`). That part is correct.
- Response body is fully downloaded before the 8 MB cap is checked
  (`Net.swift:263-266`); an oversized page throws and yields no partial parse.
- Cookies: account session cookies win over the anonymous jar unless the caller
  passes `anonymous: true` (`Net.swift:184-204`). Only profile SSR and
  `web_profile_info` pass `anonymous: true`; **all post/reel surfaces and the
  reels-tab page run with the selected account's cookies when one is saved**,
  even though the comment at `Net.swift:187-189` notes logged-in HTML breaks
  the SSR parser.

### 1.1 Post / reel (`Engine.resolvePost`, `Engine.swift:551-648`)

All nine surfaces race in parallel (`Engine.swift:561-575`); there is no
sequential fallback order. Listed order is launch order only:

| # | Route | What it does | Sequential sub-attempts |
|---|-------|--------------|--------------------------|
| 1 | `polaris_page` | GET `/p/<code>/`, then `/reel/<code>/` only if first returned empty items (`Engine.swift:160-177`) | 2 pages, but a **throw** on `/p/` (401/403/429/login) aborts before `/reel/` is tried |
| 2 | `graphql` | Harvested `*PostRoot*` queries retargeted to this shortcode, then 3 hardcoded doc_ids (`28309390568695038`, `27130156389949648` on `/api/graphql`; `28210188581965596` on `/graphql/query`) (`Engine.swift:179-234`) | Harvested (dictionary order — nondeterministic) + 3, sequential, deduped by signature; stops early only on 429 |
| 3 | `embed_captioned` | GET `/p/<code>/embed/captioned/` (`Engine.swift:236-245`) | 1 |
| 4 | `media_api` | GET `i.instagram.com/api/v1/media/<mediaId>/info/` (`Engine.swift:247-259`) | 1 |
| 5 | `embed` | GET `/p/<code>/embed/` | 1 |
| 6 | `savefrom` | Warm-up GET (errors ignored) + POST, both to savefrom.net, target URL is `/p/<code>/` (`Engine.swift:261-308`) | 2 |
| 7 | `interapi` | GET `api.interapi.dev`, target `/p/<code>/` (`Engine.swift:310-347`) | 1 |
| 8 | `indown` | POST `indown.net/api/ajaxSearch`, target `/p/<code>/`, `vt` defaults to `"reel"` (`Engine.swift:366-401`) | 1 |
| 9 | `snapsave` | POST `snapsave.app/action.php`, target `/p/<code>/` (`Engine.swift:459-513`) | 1 |

Then, only if the merged result is empty **and** `!expectVideo`:
`og_meta` GET `/reel/<code>/`, parse `og:video` else `og:image`
(`Engine.swift:515-533`, `636-641`).

Race termination (`RaceState.absorb`, `Engine.swift:726-760`):

- Overall deadline **28 s** (`Engine.swift:583-587`); after it, whatever merged
  so far is returned. Surface tasks are **not cancelled** — they keep running,
  marking router stats, harvesting preloaders and setting cooldowns after the
  caller already got an (empty/partial) answer.
- An authoritative surface (`polaris_page`, `graphql`, `media_api`, `savefrom`,
  `interapi`, `indown`, `snapsave` — `Engine.swift:536-539`; embeds are not
  authoritative) that makes `usableCount >= expected` starts a **1.8 s grace**
  timer, then finishes (`Engine.swift:740-758`). Note the comment at
  `Engine.swift:541-544` still says "~3s grace"; the code is 1.8 s.
- `graceStarted` is one-shot: if `expected` grows during the grace window
  (carousel count discovered late via `context.noteExpected`,
  `Engine.swift:165`, `243`) and the check at grace-end fails, no later
  authoritative answer can start a new grace — the race then waits for **all**
  pending surfaces or the full 28 s. Slow mirrors therefore stall an
  already-complete carousel.
- `expected` is 1 when `expectVideo`, else `max(minItems, carousel count seen)`
  (`Engine.swift:578-580`, `625-627`). For a reel opened with
  `expectVideo == false` (bare `/p/` link), a single poster picture from an
  authoritative mirror counts as complete and can end the race before the
  video-bearing surface answers (mitigated only if some surface proves
  `category == .reels`, which makes `uniqueMediaItems` drop the poster —
  `Models.swift:262-280`).

Per-surface worst case vs the 28 s deadline: `graphql` is up to
(harvested + 3) sequential POSTs, each preceded by `ensureSession()`;
`polaris_page` 2 sequential pages; `savefrom` 2 sequential requests. At the
15 s request timeout, any of these chains can exceed 28 s, so the race can
finish empty while a surface that would have succeeded is still in flight.
There is no per-surface budget (e.g. "graphql gets 8 s total").

Session (`Engine.swift:82-158`): `ensureSession` fetches the homepage once to
harvest `lsd`; if `lsd` is non-empty it returns immediately **forever** — a
stale/rotated `lsd` is never refreshed, so every GraphQL attempt then fails
with GraphQL errors until app restart. If the handshake yields no `lsd`,
`graphqlPost` throws `"Instagram session could not be initialized. Try again."`
on **every** attempt (`Engine.swift:118-120`), and each caller retries the
handshake (homepage fetch) per attempt because `handshakeTask` is cleared
after each try (`Engine.swift:92-107`).

### 1.2 Profile (`ProfileEngine.loadProfileOnce`, `ProfileEngine.swift:226-423`)

Strictly sequential, no overall deadline. Worst case is the sum of every step
at 15 s each, then the whole thing once more via the retry in `loadProfile`
(`ProfileEngine.swift:217-224`) — which retries on **any** error, including
not-found/private, doubling request pressure, and does not clear the global
429 cooldown or the stale `lsd`/harvested queries.

1. `profile_page` — GET `/<username>/`, `anonymous: true`; parse SSR user +
   `polaris_ordered_timeline_connection` (`ProfileEngine.swift:231-257`).
2. `web_profile_info` — GET `/api/v1/users/web_profile_info/?username=…`,
   `anonymous: true`, **always** fetched and merged
   (`ProfileEngine.swift:259-295`). The `countIsPageSize` computation
   (`ProfileEngine.swift:261-272`) is dead code (`_ = countIsPageSize;
   if true {`). So even a complete SSR profile pays a second request and a
   second chance to hit a 429 that cools Instagram globally.
3. Only if `info == nil`: `profile_page_acc` — GET `/<username>/` again with
   account cookies (`ProfileEngine.swift:299-323`).
4. Only if still `info == nil`: `topsearch` → exact-username match →
   `users/<pk>/info/` → `feed/user/<pk>/?count=12` (feed only if timeline
   still nil) (`ProfileEngine.swift:330-380`).
5. If `info == nil` after all: throw
   `IgdlError("Could not open @<username>. (HTTP \(router.lastStatus))")`
   (`ProfileEngine.swift:382-385`). `lastStatus` is the last fetch **globally**
   (`Net.swift:229`), so it can be a 200 from a mirror or an unrelated surface.
6. Posts-tab replay: if `pageId` non-empty, always fetch posts-tab page 1 and
   merge by shortcode; its cursor **replaces** the SSR cursor
   (`ProfileEngine.swift:396-414`). See §3 for the cursor-mixing hazard.

### 1.3 More posts (`nextPage` / `postsTabPage`, `ProfileEngine.swift:425-472`)

- Attempts: hardcoded doc `28904005159232689`
  (`PolarisLoggedOutDesktopWWWProfilePostsTabContentQuery_connection`,
  `/api/graphql`) **first**, then harvested `*ProfilePostsTab*` queries in
  dictionary order (`ProfileEngine.swift:427-445`). Opposite priority to the
  reels tab, where harvested (live) doc_ids go first.
- An attempt is accepted only if it returns a connection with non-empty edges
  and (`cursor == nil` or `next_cursor != cursor`)
  (`ProfileEngine.swift:455-458`). Otherwise the next attempt is tried; all
  failing returns `nil`.
- `nextPage` returns `hasNext = page_info.has_next_page && !posts.isEmpty`
  (`ProfileEngine.swift:464-472`) — a page whose edges all fail
  `validShortcode`/dedup ends pagination even if the server says more exist.
- UI (`ProfileView.swift:418-437`): empty posts + empty cursor = "failed, keep
  old cursor, toast, More stays". Any other answer replaces cursor/hasNext,
  including `hasNext == false` from the rule above — More disappears.
- Bulk (`ProfileView.swift:643-660`) loops `nextPage` until `hasNext` false or
  empty page; no page cap, no stall detection beyond empty.

### 1.4 More videos (`reelsPage` / `loadReels`, `ProfileEngine.swift:474-575`)

One "More videos" tap = one `reelsPage` call (`ProfileView.swift:443-471`),
which internally loops until **12 new videos**, **4 GraphQL page requests**,
end of list, or failure (`ProfileEngine.swift:521`):

1. If `start` cursor is empty: GET `/<username>/reels/` (account cookies, not
   anonymous), absorb first `xdt_api__v1__clips__user__connection_v2` found
   (`ProfileEngine.swift:507-518`). **Cursor/hasNext from this connection are
   discarded** (defect #2).
2. GraphQL pages, attempts per page in order: harvested `*ProfileReelsTab*`
   (each inserted at index 0, so reverse dictionary order), then hardcoded
   `7845543455542541`, then `29285972954340351`, all POST `/graphql/query`,
   `page_size: 12`, `include_feed_video: true`
   (`ProfileEngine.swift:524-564`). First attempt returning **any** connection
   (even empty edges) wins; remaining doc_ids are not tried
   (`ProfileEngine.swift:560-563`).
3. `absorb` keeps only `isClip || isVideo` posts whose shortcode is not in
   `seen` (`ProfileEngine.swift:498-504`).
4. Stop conditions: `posts.count >= 12`, `requests >= 4`, all attempts nil
   (`failed = true`), `next_cursor` empty or equal to current cursor
   (`hasNext = false`), `userId` empty (`hasNext = false`,
   `ProfileEngine.swift:565-574`).

Bulk videos: `loadReels` calls `reelsPage` up to 40 times
(`ProfileEngine.swift:475-486`) — up to ~160 GraphQL requests with no delay —
but breaks immediately in the SSR-≥12 case (cursor `"" == ""`), and also
breaks on the first `failed` page with no retry.

### 1.5 Stories / highlights (for completeness)

Stories: GET `/stories/<username>/`, else indown (`ProfileEngine.swift:580-597`).
Highlights: profile page regex for IDs, then highlight page, then **first**
harvested `HighlightsLoggedOut` query only (`break` after one attempt,
`ProfileEngine.swift:628-639`). Both return empty on any failure; no error
distinguishes "none" from "login-walled".

---

## 2. Why a public reel can fail

Ordered by likelihood for a genuinely public reel. All are code paths, not
speculation about Instagram internals.

1. **og:video fallback disabled for known videos** — `Engine.swift:636`
   (`!expectVideo`). Grid/preview callers pass `expectVideo: post.isVideo`
   (`ProfileView.swift:500-503`, `539-541`, `688-690`), so the exact case that
   needs a video gets no og fallback. Fix is one condition (see §6.1).
2. **`/p/` throw blocks `/reel/`** — `polarisPage` (`Engine.swift:162-176`)
   propagates a throw from the `/p/` fetch; the `/reel/` path is only reached
   when `/p/` returns 200 with no items. A 401/403/login-redirect on `/p/`
   (common logged-out) therefore never tries the canonical reel URL. Same
   shape in mirrors: savefrom/interapi/indown/snapsave all submit
   `/p/<code>/`, never `/reel/<code>/` (`Engine.swift:262`, `311`, `571`,
   `462`), and embed only tries `/p/<code>/embed/…` (`Engine.swift:239-241`).
3. **Cooldown lockout** — one 401/403/login-redirect cools `polaris_page` /
   `embed` / `graphql` / `media_api` for 600 s each (`Net.swift:231-261`);
   one 429 cools every Instagram route for 30–900 s and `resetAnonymous`
   doesn't clear it (`Net.swift:65-70`). During lockout only the four mirrors
   can answer, and they are the least reliable surfaces. Note `media_api`
   (i.instagram.com, anonymous) is expected to 401 often, permanently cooling
   itself.
4. **Stale `lsd` / dead doc_ids** — `lsd` harvested once, never refreshed
   (`Engine.swift:82-88`); hardcoded doc_ids rotate
   (`Engine.swift:204-217`, `ProfileEngine.swift:431`, `526`, `533`). GraphQL
   then returns errors (`Engine.swift:149-154`, caught and skipped,
   `Engine.swift:227-232`) or HTML (`Engine.swift:145` returns `[:]` silently).
   Harvested queries help only if a page fetch recently succeeded and the
   query name contains `PostRoot` with retargetable variables
   (`Engine.swift:189-202`).
5. **Account cookies on post surfaces** — polaris/embed/graphql/media_api run
   with the saved account's session (`Net.swift:190-204`); logged-in HTML is
   known (per `Net.swift:187-189`) to break the SSR parser, and a stale
   session turns public content into login redirects → 600 s cooldowns.
   Profile SSR correctly forces anonymous; post surfaces don't.
6. **Extraction strictness discards the only video** —
   - `collectMedia` on a video node with no `video_url`/`video_versions`
     returns nothing and does not recurse (`Extract.swift:174-197`):
     poster-only nodes yield zero items (by design, prevents poster-as-post,
     but means a surface that withholds the URL contributes nothing).
   - `itemsFromHtml` with a target shortcode disables raw-mp4 mining
     (`Extract.swift:359-370`) and, for reel-evidence pages, disables both
     jpg fallbacks (`Extract.swift:372`, `400`). Correct for purity, but
     removes the last-resort scrape.
   - `scopedToPost` (`Models.swift:252-257`): if any item proves the target
     shortcode, all empty-shortcode items are dropped — a proven poster
     picture + an unprovenanced video URL = video dropped, then
     `usable()`/`dropPoster` filter to videos only (`Engine.swift:612-624`,
     `770-791`) = empty result.
   - Mirror results must be on `fbcdn.net`/`cdninstagram.com`
     (`Extract.swift:516-519`); proxy/CDN-rewrite URLs from mirrors are
     dropped silently (only snapinsta's `photo.php` prefix is unwrapped,
     `Engine.swift:473-479`).
7. **Race deadline / grace** — 28 s deadline with 15 s request timeouts and
   sequential sub-attempts (§1.1); one-shot grace can also end the race at
   1.8 s on a complete-but-wrong authoritative answer, or never re-arm and
   stall to 28 s. Tasks aren't cancelled, so a late success is discarded but
   its cooldowns/stats still land.
8. **Empty is not an error** — `resolvePost` returns `items: []` for every
   failure mode except invalid shortcode (`Engine.swift:554-556`). Callers
   `try?` it (`ProfileView.swift:500`, `539`, `688`), so the user sees an
   empty preview / "Nothing saved" with no reason and no retry affordance.
   The `gated` flag (`ResolveResult.gated`, `Models.swift:358-362`) is only
   set from polaris page text containing `ruling`/`gated`
   (`Engine.swift:168-172`) and is not consumed in `ProfileView` at all.

## 3. More videos pagination: stops, duplicates, no-photos accounts

### Where it stops early

- **SSR cursor discarded** (§0.2): `loadReels` bulk stops after first batch;
  UI re-walks from page 1 each tap, wasting the 4-request budget on
  duplicates. With 12/page, tap 2 spends requests on SSR + GraphQL p1 (dups)
  + p2 (new) — works, but each subsequent tap after a `failed`/partial page
  can spend all 4 requests re-fetching already-seen pages and add **zero**
  visible videos while `hasNext` stays true.
- **Empty-connection wins**: reels attempts accept any non-nil connection
  (`ProfileEngine.swift:560-563`), unlike posts-tab which requires non-empty
  edges (`ProfileEngine.swift:455`). A dead doc_id returning an empty
  connection with `has_next_page: false` ends pagination instead of falling
  through to the next doc_id. `findConnection` fallback
  (`ProfileEngine.swift:67-90`) can also bind to a suggested/neighbour
  connection (any edges whose first node has `code`/`shortcode`), whose
  cursor then paginates the wrong list.
- **Filtered page = end**: `absorb` drops non-video edges; a page of
  feed photos (possible despite `include_feed_video`) or all-duplicates
  contributes 0 toward the 12, and after 4 such requests the tap returns
  with `hasNext == true` and no visible change — user perceives "More does
  nothing". No progress/stall signal is returned.
- **`failed` handling**: all attempts nil → `failed = true`, cursor unchanged,
  `hasNext` left at its previous value (initially `true`)
  (`ProfileEngine.swift:565`, `569-574`). UI toasts only if zero posts were
  added (`ProfileView.swift:456-458`); partial progress + failure is silent.
  `loadReels` treats one failed page as end-of-list (`ProfileEngine.swift:482`).
- **`userId` empty** (SSR user without `pk`, only Relay `id`): GraphQL loop
  never runs, `hasNext = false` (`ProfileEngine.swift:521`, `573`) — More
  videos disappears after the SSR batch even for a huge reels tab.
  `toProfile` sets `userId` from `pk` else `id` and `pageId` from `id`
  (`ProfileEngine.swift:121-125`), so this bites when the merged user dict
  has neither, or when `id` is a Relay id that `target_user_id` rejects
  (then every attempt fails → `failed`).
- **Posts-tab analogue**: `nextPage` forces `hasNext = false` on an
  empty-after-filtering page (`ProfileEngine.swift:471`); cursor mixing —
  SSR timeline cursor vs posts-tab cursor are different connections, but
  `loadProfileOnce` overwrites one with the other
  (`ProfileEngine.swift:393-394`, `404-412`), and if the replay is empty the
  SSR cursor is later fed to the posts-tab query
  (`ProfileView.swift:423`), which can stall/empty and (per UI rule) keep
  retrying the same cursor forever.

### Duplicates

- Visible duplicates are well prevented: `edgesToPosts` dedups within a
  connection (`ProfileEngine.swift:183-188`), `absorb` dedups against `seen`
  (`ProfileEngine.swift:500-501`), UI merges with `uniqueGridPosts`
  (`ProfileView.swift:452`, `Models.swift:306-318`), grid identity is the
  shortcode (`Models.swift:213`).
- **Invisible duplicates waste the budget**: `seen` passed from the UI is
  only `(reels ?? [])` shortcodes (`ProfileView.swift:449`), not the timeline
  clips already shown via `grid`'s merge (`ProfileView.swift:35-44`). So
  `reelsPage` counts already-visible timeline clips toward its 12, and a
  "More videos" tap can add 0 new cells. Same in `loadReels`
  (`ProfileEngine.swift:480`).
- Re-walk duplicates from the discarded SSR cursor (above) are filtered but
  burn requests and can trigger 429s, which then cool everything (§2.3).

### Account with no photos (reels-only)

- Posts tab: timeline/posts-tab contain only clips; `grid` for `.posts`
  filters `isClip` and any shortcode present in `reels`
  (`ProfileView.swift:38-41`), so Posts shows "Nothing here"
  (`ProfileView.swift:136-139`) even though the account has content. There
  is no auto-switch to Videos, and no "no photos — see Videos" hint.
- Worse, `hasNext` (posts) can still be true, so a "More" button sits under
  the empty Posts grid (`ProfileView.swift:159-165`); tapping it paginates
  the timeline fetching more clips that are filtered out of Posts — apparent
  no-op, real request cost. (It does incidentally feed `grid`'s reels merge
  only via `posts.filter(\.isClip)` once Videos is opened.)
- Feed videos without `product_type == clips/igtv`/`_reel` evidence are
  `isVideo && !isClip` (`ProfileEngine.swift:154-159`): they stay in Posts,
  and in the reels tab they appear only because `absorb` accepts `isVideo`
  and the UI keeps the whole `reels` array (`ProfileView.swift:42-43`) —
  but bulk reclassification to the Reels folder only uses `isClip`
  (`ProfileView.swift:463-470`, `666-673`), so such videos download into
  Posts. Classification is evidence-based by design; the audit point is the
  UI gives no signal which bucket a video landed in or why.
- Bulk "Pictures" mode on a reels-only account: `acceptsPost` returns true
  for carousels, false for videos (`Models.swift:341-344`); targets end up
  empty and the toast is "Nothing new" (`ProfileView.swift:717-718`) —
  indistinguishable from "already downloaded everything".

## 4. Profile picture selection and why it's blurry

Selection chain today:

1. `toProfile` (`ProfileEngine.swift:92-127`): `picUrlHd` =
   `hd_profile_pic_url_info.url` else `profile_pic_url_hd`;
   `picUrl` = `profile_pic_url`. The `width`/`height` in
   `hd_profile_pic_url_info` are ignored; no other candidate fields
   (e.g. `profile_pic_url_info`, version lists) are read.
2. `mergeProfile` (`ProfileEngine.swift:197-212`): first non-empty wins per
   field. Load order is SSR → web_profile_info → account SSR → topsearch →
   user_info (§1.2), so the **earliest** source's avatar sticks even if a
   later source has a larger one. Nothing compares sizes.
3. Display: `picCandidates` = `[fullSizePic(picUrlHd), picUrlHd,
   fullSizePic(picUrl), picUrl]` deduped (`Models.swift:176-183`); card uses
   `RemoteImage(candidates:maxPixel: 600)` in an 84 pt circle
   (`ProfileView.swift:200-201`) — 600 px is enough for 84 pt @3x, so the
   card itself is not downsample-limited; if it's blurry, the **source URL**
   is small.
4. "Profile pic" preview/download: `openPhoto` builds **one** item,
   `url: fullSizePic(bestPic)`, `thumbUrl: bestPic`
   (`ProfileView.swift:563-575`). No candidate fallback: if the stripped URL
   404s or returns the small rendition, the preview shows the small
   `bestPic` poster — blurry full-screen. `bestPic` is just
   `picUrlHd ?? picUrl` (`Models.swift:172`).

Why blurry, concretely:

- `profile_pic_url` is typically a 150×150 rendition and
  `profile_pic_url_hd` / `hd_profile_pic_url_info.url` is commonly 320×320
  (the code's own comment names `s320x320`, `Models.swift:186-188`). 320 px
  stretched over a full-screen preview is blurry; even the card at 84 pt
  wants 252 px, so 150 px sources blur there too.
- `fullSizePic` (`Models.swift:189-198`) strips only `/s<N>x<N>/`,
  `_s<N>x<N>`, and `/c<...>/`. It does not handle other crop spellings
  (e.g. `stp=dst-jpg_s320x320` is covered by the `_s…` rule, but
  `s320x320` without surrounding slash/underscore, `p320x320`, or size
  params in other positions survive), and stripping can also produce a URL
  the CDN rejects — acknowledged in comments (`ProfileEngine.swift:105-107`,
  `Models.swift:174-175`) — in which case display falls back to the small
  original and `openPhoto` has no fallback at all.
- Because merge is first-non-empty, an SSR 150 px `profile_pic_url` plus an
  SSR 320 px HD URL permanently shadow a larger `users/<pk>/info` avatar;
  and `load()` refuses to re-fetch the same username
  (`ProfileView.swift:385-390`), so the user can't even force a refresh.

## 5. Error-message taxonomy today

### Internal types

- `IgdlError(message: String)` (`Models.swift:347-350`) — free-form string,
  no code, no category, not `LocalizedError`.
- `RouteClosed(route: String, status: Int)` (`Models.swift:353-356`) —
  401/403/429/login-redirect/cooldown. Route names are internal surface
  names (`polaris_page`, `posts_tab`, …) that must never be shown (and
  currently aren't, because everything is swallowed).

### Messages produced

| Where | Message | Notes |
|---|---|---|
| `Net.swift:175` | `<route>: bad url` | programmer error, surfaced as user error |
| `Net.swift:221,225` | `<route>: network error` | **all** `URLError`s collapsed: offline, DNS, TLS, timeout identical |
| `Net.swift:179` | `RouteClosed(429)` | synthesised for cooldown; same as real 429 |
| `Net.swift:247` | `RouteClosed(401/403/429)` | real status, route cooled |
| `Net.swift:251` | `<route>: HTTP <status>` | other ≥400 (404, 410, 500…) |
| `Net.swift:260` | `RouteClosed(401)` | login redirect |
| `Net.swift:265` | `<route>: response too large` | >8 MB |
| `Engine.swift:119` | `Instagram session could not be initialized. Try again.` | no lsd |
| `Engine.swift:153` | `<route>: GraphQL errors: <msgs>` | first 3 messages joined |
| `Engine.swift:405,412,429` | `snapsave: unknown response` | decoder shape changed |
| `Engine.swift:445` | `snapsave: <alert text>` | third-party text verbatim |
| `Engine.swift:450` | `snapsave: no download section` | |
| `Engine.swift:555` | `Invalid link.` | bad shortcode — the only user-actionable one |
| `ProfileEngine.swift:383-384` | `Could not open @<user>. (HTTP <lastStatus>)` | `lastStatus` may be unrelated/stale (§1.2) |

### What the user actually sees (`ProfileView.swift`)

`Enter a username` (377), `Could not open @<user>` (412 — thrown error
discarded, status/private/not-found/429 all identical), `Nothing here`
(137), `Could not load more. Try again.` (428), `Could not load videos. Try
again.` (457, only when zero added), `No highlights` (602),
`Saved <n> to Library` / `Nothing saved` (557-558, 615-616),
`No stories` (637-638), `Nothing new` (717-718). Preview/bulk resolve
failures are `try?`-swallowed (500, 539, 688) → empty preview / skipped item,
counted nowhere. Partial carousel (`items.count < expected`) is never
reported; `ResolveResult.expected/gated` are unused by `ProfileView`.

Missing distinctions the user needs: not found vs private vs age/region
gated vs rate-limited (with wait time) vs offline/timeout vs
"Instagram changed something" (parse-empty) vs partial result. None exist.

### Tests

`scripts/run_core_regressions.sh` compiles only `Models.swift` +
`Extract.swift` + `Tests/CoreRegression.swift` with host `swiftc`. Coverage
is extraction/dedup/classification/link-parsing — good as far as it goes —
but there are **zero** tests for: race termination/grace, cooldowns,
`ogMeta` gating, profile merge/avatar choice, `fullSizePic`, posts/reels
pagination cursors, `reelsPage` stop conditions, or error mapping.
`Engine`/`ProfileEngine`/`Net`/`ProfileView` are not even compiled by the
script, so regressions there are invisible to it.

## 6. Concrete fix plan (per issue, file/line)

No code was changed in this audit. Suggested order = impact/effort.

### 6.1 Public reel fails (§2)
1. `Engine.swift:636`: drop `&& !expectVideo`; run `ogMeta` whenever
   `usable(all)` has no video (for `expectVideo`) or is empty. If
   `og:image` returns for an expected video, discard the picture in
   `usable()` (already filtered) — keep only `og:video`.
2. `Engine.swift:160-177` (`polarisPage`): catch per-path; try `/reel/`
   first when `hint == .reels || expectVideo`, and never let a `/p/` throw
   skip `/reel/`. Same for mirrors (`Engine.swift:262,311,462,571`): submit
   `/reel/<code>/` when hint is reels (indown already defaults `vt: "reel"`).
3. `Net.swift:184-204` + callers: pass `anonymous: true` for
   polaris/embed/og_meta (page surfaces), keep account cookies only where
   they demonstrably help (media_api, graphql). On login-redirect with
   account cookies, retry that surface anonymous once before cooling it.
4. `Engine.swift:82-88`: refresh `lsd` when GraphQL returns auth/session
   errors — clear `lsd`, re-handshake once, retry the attempt. Add a
   timestamp; re-harvest if older than e.g. 30 min.
5. `Net.swift:231-261`: shorten 401/403 cooldown to 120 s and make it
   per-(route, identity); keep 429 global but expose remaining wait.
   `Net.swift:65-70`: `resetAnonymous` should also clear per-route
   cooldowns it already clears — document that global 429 intentionally
   survives, and have `loadProfile` (`ProfileEngine.swift:217-224`) skip
   the immediate retry when `router.rateLimited` is true.
6. Race (`Engine.swift:583-609`, `726-760`): cancel surface tasks on
   finish (task group / stored handles); re-arm grace when `expected`
   grows; per-surface soft budgets (graphql chain ≤10 s, polaris ≤8 s)
   inside the 28 s deadline. Count only usable items in `usableCount`
   (apply `expectVideo`/poster rules in `absorb`, not just at the end).

### 6.2 More videos (§3)
1. `ProfileEngine.swift:507-518`: read `page_info` from the SSR connection;
   set `cursor`/`hasNext` from it before the GraphQL loop. This alone fixes
   bulk truncation (`loadReels`, `ProfileEngine.swift:482`) and the
   re-walk waste.
2. `ProfileEngine.swift:560-563`: require non-empty edges (like posts-tab,
   `ProfileEngine.swift:455`) before accepting a reels attempt; else try
   next doc_id. Prefer the named connection; use `findConnection` only if
   its edges' owner matches `info.userId`/username.
3. `ProfileView.swift:449` / `ProfileEngine.swift:480`: seed `seen` with
   timeline clip shortcodes too, so the 12-new budget counts visible-new.
4. Return a progress enum from `reelsPage` (`.added(n)`, `.exhausted`,
   `.failed(retryable)`, `.stalled`) instead of `(posts,cursor,hasNext,
   failed)`; UI toasts on stalled/failed even with partial progress, and
   `loadReels` retries a failed page once with backoff instead of ending.
5. `ProfileEngine.swift:464-472`: `hasNext` from server `has_next_page`
   regardless of filtered-empty page; track consecutive empty pages in the
   caller and stop after 2. Tag cursors with their source connection
   (SSR vs posts-tab) and never feed one to the other
   (`ProfileEngine.swift:393-412`).
6. No-photos UX (`ProfileView.swift:35-44,136-165`): if Posts grid is empty
   but clips exist, auto-select Videos (or show "No photos — N videos"
   button); hide posts "More" when the visible Posts grid is empty and all
   fetched posts are clips. Bulk Pictures with zero targets: toast
   "No pictures on this account" instead of "Nothing new".

### 6.3 Avatar (§4)
1. `ProfileEngine.swift:92-127`: capture `hd_profile_pic_url_info.width/
   height`; store candidate list with sizes in `ProfileInfo`
   (`Models.swift:155-184`).
2. `ProfileEngine.swift:197-212`: merge by **largest known size**, not
   first-non-empty; if sizes unknown, prefer `users/<pk>/info` >
   `web_profile_info` > SSR ordering explicitly.
3. `Models.swift:189-198`: extend `fullSizePic` to strip `p<N>x<N>`,
   bare `s<N>x<N>` in query/`stp`, and `_nc_cat`-style size params — with
   regression fixtures per spelling; verify stripped URL actually returns
   a larger image before preferring it (HEAD/range check in the image
   loader, fall back through `picCandidates`).
4. `ProfileView.swift:563-575`: `openPhoto` should carry the full
   `picCandidates` chain into the preview/download (try full-size, fall
   back to HD original, then pic) instead of a single stripped URL.
5. `ProfileView.swift:385-390`: allow pull-to-refresh / re-search of the
   same username to force reload (currently a silent no-op).

### 6.4 Errors (§5)
1. Introduce a typed error in `Models.swift` (replace/augment
   `IgdlError`/`RouteClosed`): `.invalidLink`, `.notFound`, `.privateAccount`,
   `.gated`, `.rateLimited(until:)`, `.offline`, `.timeout`,
   `.sessionExpired`, `.parseEmpty(route:)`, `.partial(got:expected:)`,
   `.http(status)`. Map `URLError` codes in `Net.swift:219-222` instead of
   collapsing; keep route names internal, add a user-message mapping at
   the view layer.
2. `Engine.resolvePost`: return/throw the typed reason when items are
   empty (aggregate surface outcomes: all-429 → rate-limited; gated flag →
   gated; all parse-empty → parse-empty). Consume `expected/gated` in
   `ProfileView` (partial carousel warning).
3. `ProfileView.swift:412,428,457,557,602,637,717`: show the mapped
   message incl. rate-limit wait; distinguish "none" from "couldn't load"
   for stories/highlights; count skipped/failed items in bulk and report
   `Saved n, m failed`.
4. `ProfileEngine.swift:383-384`: report the profile surfaces' own last
   status, not global `router.lastStatus`.

### 6.5 Tests
1. Extend `scripts/run_core_regressions.sh` (or add a second script) to
   compile `Net.swift`/`Engine.swift`/`ProfileEngine.swift` against a stub
   `AccountStore`/transport so race, cooldown, pagination and merge logic
   are testable off-device. That requires a transport seam in `Router`
   (inject `URLSession` protocol) — the one structural change worth doing.
2. Fixtures to add: SSR reels connection with cursor (bulk >12), empty
   GraphQL connection falling through to next doc_id, avatar merge
   largest-wins + `fullSizePic` spellings, `ogMeta` reached when
   `expectVideo`, `/p/` 403 → `/reel/` success, 429 global cooldown +
   `resetAnonymous` behaviour, reels-only account grid state.
