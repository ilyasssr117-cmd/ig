# IGDL extraction reliability — report (2026-12-26)

Evidence: RESEARCH_INSTAGRAM.md, RESEARCH_DOWNLOADERS.md, AUDIT.md.
Public content only; no login/private/gated bypass. Design unchanged.

## What works / what was broken (live evidence)
- Working logged-out: page SSR, /api/graphql harvested doc_ids, embed
  contextJSON, oEmbed (thumbnail only). api/v1 family (web_profile_info,
  users/<pk>/info, media/<id>/info, topsearch, feed/user) refused this
  IP (429/403/404) — kept as opportunistic surfaces, never required.
- Reels tab connection renamed: polaris_clips_connection (was
  xdt_api__v1__clips__user__connection_v2, 0 occurrences) + SSR cursor
  was discarded. Hardcoded reels docs on /graphql/query answer 401
  logged out; verified logged-out doc 30218390884417269 {username}
  on /api/graphql (pages 1+2).
- Embed contextJSON was unparsed: carousel incomplete, reel 0 items.
- og:video fallback never ran for known videos (!expectVideo gate).
- interapi now requires API key (401) — removed. snapsave links are
  now rapidcdn JWTs — parser dropped everything. savefrom Cloudflare
  403 from this IP (may work residential). 24 downloader sites tested;
  only indown, downloadgram, snapsave returned complete media.
- Profile SSR pic is s150x150 only; hd fields absent there and in
  embed. Crop-stripping signed URLs returns 403 — removed entirely.

## Fixes
1. Reel: /reel/ first when hinted, both paths tried on error, og
   fallback for videos, mirrors submit /reel/ URL, logged-in GraphQL
   attempt only with an account, LSD cleared on GraphQL errors,
   one limited official-surface retry, failure reason in result.
2. More videos: polaris_clips_connection, SSR cursor kept, logged-out
   username GraphQL, empty connection tries next doc, budget 8 req /
   24 per tap, bulk continues to hasNext (100 pages, 2-failure stop),
   failure keeps button+cursor, videos-only account lands on Videos.
3. HD profile pic: candidates from hd_profile_pic_url_info (with
   width/height), hd_profile_pic_versions, profile_pic_url_hd,
   profile_pic_url; largest actual area wins across surfaces;
   users/<pk>/info upgrade attempt when <720px; URLs never edited;
   small original remains fallback. NOTE: HD endpoints refused this
   IP, so >150px could not be verified live here; on-device with a
   normal IP web_profile_info/user_info may answer.
4. Mirrors kept (4): indown, downloadgram (new), snapsave (JWT fix),
   savefrom. Official surfaces head-start 700ms before mirrors.
   Source order by Laplace-smoothed observed success rate.
   Per-request timeouts (10-15s), cooldowns unchanged.
5. Errors: IgdlErrorKind private/notFound/rateLimited/gated/
   responseChanged/noInternet; URLError mapped, 404 mapped,
   profile toast shows the specific message.
6. Embed contextJSON decoded; posts-tab harvest retargets username
   and retries field_exception once; og:description post count.

## Tests
- scripts/run_core_regressions.sh: swiftc not available in this
  environment (exit 127) — NOT run. New tests added for HD pic
  selection, unedited URLs, fixture shape, error taxonomy.
  Build not verified; needs CI/device.
- 20 public links before: 0/20 (igdl.py logic, throttled IP; surfaces
  returned media but sibling errors escaped). After (fixed mirror
  logic replicated in Python, same links): 15/15 posts/reels/
  carousels OK (carousel 7/7), 0/5 profiles — profile SSR now
  returns a login shell from this throttled IP (200, no
  xig_user_by_username), an IP limit, not a parser result.
  Swift app itself not run here.

## Not solved
- HD avatar >150px unverified live (endpoints refused this IP).
- Story/highlight mirrors: indown story returned private-error,
  others Turnstile-gated; existing indown story path kept.
- DASH 1080p reel representations ignored (progressive 720p used).
