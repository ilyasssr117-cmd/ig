import Foundation

/// Profile surfaces: SSR user + ordered timeline, web_profile_info,
/// posts-tab pagination, reels tab, profile picture, stories,
/// highlights. Ported from profile.dart.

struct LoadedProfile {
    var info: ProfileInfo
    var posts: [GridPost]
    var cursor: String
    var hasNext: Bool
}

extension Engine {
    private func userFromBlobs(_ blobs: [Any], _ username: String) -> [String: Any]? {
        var merged: [String: Any]?
        for blob in blobs {
            for data in embeddedQueryData(blob) + [blob] {
                guard let map = jDict(data),
                      let candidate = jDict(map["xig_user_by_username"])
                else { continue }
                let name = jStr(candidate["username"]).lowercased()
                if !name.isEmpty && name != username.lowercased() { continue }
                if candidate["pk"] != nil || candidate["id"] != nil {
                    var next = merged ?? [:]
                    for (k, v) in candidate { next[k] = v }
                    merged = next
                }
            }
        }
        return merged
    }

    private func findUser(_ node: Any?, _ username: String) -> [String: Any]? {
        if let map = jDict(node) {
            if jStr(map["username"]).lowercased() == username.lowercased()
                && (map["id"] != nil || map["pk"] != nil) {
                return map
            }
            for v in map.values {
                if let found = findUser(v, username) { return found }
            }
        } else if let list = jArr(node) {
            for v in list {
                if let found = findUser(v, username) { return found }
            }
        }
        return nil
    }

    private func namedConnection(_ tree: Any?, _ key: String) -> [String: Any]? {
        if let map = jDict(tree) {
            if let value = jDict(map[key]), jArr(value["edges"]) != nil {
                return value
            }
            for child in map.values {
                if let found = namedConnection(child, key) { return found }
            }
        } else if let list = jArr(tree) {
            for child in list {
                if let found = namedConnection(child, key) { return found }
            }
        }
        return nil
    }

    private func findConnection(_ node: Any?) -> [String: Any]? {
        var candidates: [(Int, Int, [String: Any])] = []
        func walk(_ current: Any?) {
            if let map = jDict(current) {
                if let edges = jArr(map["edges"]), !edges.isEmpty {
                    var child = jDict(edges.first).flatMap { jDict($0["node"]) } ?? [:]
                    if let media = jDict(child["media"]) { child = media }
                    if child["code"] != nil || child["shortcode"] != nil {
                        let pageInfo = jDict(map["page_info"])
                        let hasCursor = pageInfo?["end_cursor"] != nil
                        candidates.append((hasCursor ? 1 : 0, edges.count, map))
                    }
                }
                for v in map.values { walk(v) }
            } else if let list = jArr(current) {
                for v in list { walk(v) }
            }
        }
        walk(node)
        candidates.sort {
            $0.0 != $1.0 ? $0.0 > $1.0 : $0.1 > $1.1
        }
        return candidates.first?.2
    }

    private func toProfile(_ user: [String: Any], _ username: String) -> ProfileInfo {
        let hd = jDict(user["hd_profile_pic_url_info"])
        // Every profile-picture candidate Instagram offers, with
        // actual dimensions where reported. Largest wins; URLs
        // are never edited.
        var picCandidates: [(url: String, width: Int, height: Int)] = []
        if let hd {
            picCandidates.append((jStr(hd["url"]),
                                  safeInt(hd["width"]), safeInt(hd["height"])))
        }
        for version in jArr(user["hd_profile_pic_versions"]) ?? [] {
            if let v = jDict(version) {
                picCandidates.append((jStr(v["url"]),
                                      safeInt(v["width"]), safeInt(v["height"])))
            }
        }
        picCandidates.append((jStr(user["profile_pic_url_hd"]), 0, 0))
        picCandidates.append((jStr(user["profile_pic_url"]), 0, 0))
        let bestPic = largestProfilePic(picCandidates)
        func countOf(_ edgeKey: String, _ flatKey: String) -> Int {
            // Flat counts are totals. The timeline edge "count"
            // can be just the first page size (12), which is how
            // a 47-post profile showed 12.
            let flat = safeInt(user[flatKey])
            if flat > 0 { return flat }
            if let edge = jDict(user[edgeKey]), edge["count"] != nil {
                return safeInt(edge["count"])
            }
            return 0
        }
        return ProfileInfo(
            username: username,
            fullName: jStr(user["full_name"]),
            picUrl: jStr(user["profile_pic_url"]),
            picUrlHd: bestPic?.url ?? "",
            picWidth: bestPic?.width ?? 0,
            picHeight: bestPic?.height ?? 0,
            picUrls: picCandidates.map { $0.url }.filter { !$0.isEmpty },
            posts: countOf("edge_owner_to_timeline_media", "media_count"),
            followers: countOf("edge_followed_by", "follower_count"),
            following: countOf("edge_follow", "following_count"),
            isPrivate: (user["is_private"] as? Bool) == true,
            isVerified: (user["is_verified"] as? Bool) == true,
            userId: {
                let a = jStr(user["pk"])
                return a.isEmpty ? jStr(user["id"]) : a
            }(),
            pageId: jStr(user["id"]),
            bio: jStr(user["biography"]))
    }

    private func edgesToPosts(_ connection: [String: Any]?) -> [GridPost] {
        guard let edges = jArr(connection?["edges"]) else { return [] }
        var posts: [GridPost] = []
        var positionByCode: [String: Int] = [:]
        for edge in edges {
            guard let edgeMap = jDict(edge) else { continue }
            var node = jDict(edgeMap["node"]) ?? [:]
            if let media = jDict(node["media"]) {
                node = media
                // Clip connections wrap items in "media" and may omit the type.
                if node["media_type"] == nil && node["is_video"] == nil
                    && node["carousel_media"] == nil && node["video_versions"] != nil {
                    node["is_video"] = true
                }
            }
            let code = {
                let a = jStr(node["code"])
                return a.isEmpty ? jStr(node["shortcode"]) : a
            }()
            if !validShortcode(code) { continue }
            let mediaType = safeInt(node["media_type"])
            let isCarousel = mediaType == 8 || jArr(node["carousel_media"]) != nil
            // Classification must be proved by the node itself.
            // The clips connection can include feed videos, so neither
            // `reels == true` nor media_type == 2 is enough to call it a Reel.
            let productType = jStr(node["product_type"])
            let isClip = !isCarousel && mediaType != 1
                && (productType == "clips" || productType == "igtv"
                    || (node["_reel"] as? Bool) == true)
            let isVideo = isClip || mediaType == 2
                || (node["is_video"] as? Bool) == true
            var direct: [MediaItem] = []
            var seen = Set<String>()
            collectMedia(node, into: &direct, seen: &seen,
                         route: "profile_grid",
                         hint: isClip ? .reels : .posts)
            // A poster-only node must not count as resolved media.
            let usable = scopedToPost(direct, shortcode: code)
                .filter { isCarousel || $0.isVideo == isVideo }
            let thumb = {
                let a = jStr(node["display_uri"])
                if !a.isEmpty { return a }
                let b = jStr(node["display_url"])
                if !b.isEmpty { return b }
                return usable.first?.thumbUrl ?? ""
            }()
            let post = GridPost(
                shortcode: code,
                isVideo: isVideo,
                isClip: isClip,
                isCarousel: isCarousel,
                thumbUrl: thumb,
                takenAt: safeInt(node["taken_at_timestamp"] ?? node["taken_at"]),
                directItems: usable)
            if let existing = positionByCode[code] {
                posts[existing] = posts[existing].merging(post)
            } else {
                positionByCode[code] = posts.count
                posts.append(post)
            }
        }
        return posts
    }

    /// Fill every missing field of [base] from [other]. Profile
    /// data arrives split across SSR and web_profile_info; taking
    /// the first source whole is how posts showed 0 and the
    /// avatar went missing.
    private func mergeProfile(_ base: ProfileInfo?,
                              _ other: ProfileInfo?) -> ProfileInfo? {
        guard let other else { return base }
        guard var merged = base else { return other }
        if merged.fullName.isEmpty { merged.fullName = other.fullName }
        if merged.picUrl.isEmpty { merged.picUrl = other.picUrl }
        // Largest actual picture wins across surfaces; first
        // non-empty was how a 150px SSR avatar beat a 1080px one.
        let mergedArea = merged.picWidth * merged.picHeight
        let otherArea = other.picWidth * other.picHeight
        if otherArea > mergedArea
            || (merged.picUrlHd.isEmpty && !other.picUrlHd.isEmpty) {
            merged.picUrlHd = other.picUrlHd
            merged.picWidth = other.picWidth
            merged.picHeight = other.picHeight
        }
        for url in other.picUrls + [other.picUrlHd, other.picUrl]
        where !url.isEmpty && !merged.picUrls.contains(url) {
            merged.picUrls.append(url)
        }
        merged.picUrls.sort {
            let a = picSizeFromUrl($0), b = picSizeFromUrl($1)
            return a.width * a.height > b.width * b.height
        }
        merged.posts = max(merged.posts, other.posts)
        merged.followers = max(merged.followers, other.followers)
        merged.following = max(merged.following, other.following)
        if merged.userId.isEmpty { merged.userId = other.userId }
        if merged.pageId.isEmpty { merged.pageId = other.pageId }
        if merged.bio.isEmpty { merged.bio = other.bio }
        merged.isVerified = merged.isVerified || other.isVerified
        return merged
    }

    /// Load profile info + first grid page. On total failure,
    /// drop the anonymous jar/cooldowns and retry once — a
    /// poisoned cookie jar fails every profile the same way.
    func loadProfile(_ username: String) async throws -> LoadedProfile {
        do {
            return try await loadProfileOnce(username)
        } catch {
            router.resetAnonymous()
            return try await loadProfileOnce(username)
        }
    }

    private func loadProfileOnce(_ username: String) async throws -> LoadedProfile {
        var info: ProfileInfo?
        var timeline: [String: Any]?

        // Profile page (SSR): user + ordered timeline connection.
        if let page = try? await router.fetch(
            "profile_page", "https://www.instagram.com/\(username)/",
            kind: "page", anonymous: true) {
            harvestPreloaders(page)
            let blobs = extractJsonBlobs(page)
            if let ssr = userFromBlobs(blobs, username) {
                info = mergeProfile(info, toProfile(ssr, username))
                if let ordered = jDict(ssr["polaris_ordered_timeline_connection"]),
                   jArr(ordered["edges"]) != nil {
                    timeline = ordered
                }
            }
            for blob in blobs {
                if let user = findUser(blob, username) {
                    info = mergeProfile(info, toProfile(user, username))
                }
                let connection =
                    namedConnection(blob, "polaris_ordered_timeline_connection")
                    ?? findConnection(blob)
                if let connection,
                   (jArr(connection["edges"])?.count ?? 0)
                    > (jArr(timeline?["edges"])?.count ?? 0) {
                    timeline = connection
                }
            }
            router.mark("profile_page", info != nil)
        }

        // web_profile_info (dying, but cheap when it answers).
        // Fetched whenever anything is missing, then merged.
        let timelineEdges = jArr(timeline?["edges"])?.count ?? 0
        let timelineHasNext =
            (jDict(timeline?["page_info"])?["has_next_page"] as? Bool) == true
        // A posts count equal to the first page while more pages
        // exist is the page size, not the total: ask the other
        // surface for the real media_count.
        let countIsPageSize = timelineHasNext
            && (info?.posts ?? 0) <= timelineEdges
        // Always merge it when it answers: the SSR count can be
        // feed-only (66 shown for a 214-post account whose rest
        // are reels), and media_count here is the real total.
        _ = countIsPageSize
        if true {
            let encoded = username.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics.union(
                    CharacterSet(charactersIn: "-._~"))) ?? username
            if let raw = try? await router.fetch(
                "web_profile_info",
                "https://www.instagram.com/api/v1/users/web_profile_info/?username=\(encoded)",
                anonymous: true),
               let data = raw.data(using: .utf8),
               let parsed = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any],
               let user = jDict(jDict(parsed["data"])?["user"]) {
                info = mergeProfile(info, toProfile(user, username))
                if timeline == nil,
                   let tl = jDict(user["edge_owner_to_timeline_media"]),
                   jArr(tl["edges"]) != nil {
                    timeline = tl
                }
                router.mark("web_profile_info", true)
            } else {
                router.mark("web_profile_info", false)
            }
        }

        // Anonymous SSR empty (restricted): try the page with
        // the selected account's session before the API routes.
        if info == nil,
           let page = try? await router.fetch(
            "profile_page_acc", "https://www.instagram.com/\(username)/",
            kind: "page") {
            harvestPreloaders(page)
            let blobs = extractJsonBlobs(page)
            if let ssr = userFromBlobs(blobs, username) {
                info = mergeProfile(info, toProfile(ssr, username))
                if timeline == nil,
                   let ordered = jDict(ssr["polaris_ordered_timeline_connection"]),
                   jArr(ordered["edges"]) != nil {
                    timeline = ordered
                }
            }
            for blob in blobs {
                if let user = findUser(blob, username) {
                    info = mergeProfile(info, toProfile(user, username))
                }
                if timeline == nil {
                    timeline = namedConnection(
                        blob, "polaris_ordered_timeline_connection")
                        ?? findConnection(blob)
                }
            }
        }

        // Restricted/age-gated accounts: the page answers 200
        // with no user blob and web_profile_info 404s, even
        // logged in. Resolve via topsearch -> users/<pk>/info,
        // timeline via feed/user/<pk> (session cookies ride
        // along when an account is selected).
        if info == nil {
            let encoded = username.addingPercentEncoding(
                withAllowedCharacters: .alphanumerics.union(
                    CharacterSet(charactersIn: "-._~"))) ?? username
            var pk = ""
            if let raw = try? await router.fetch(
                "topsearch",
                "https://www.instagram.com/api/v1/fbsearch/topsearch/?query=\(encoded)"),
               let data = raw.data(using: .utf8),
               let parsed = (try? JSONSerialization.jsonObject(with: data))
                as? [String: Any] {
                for entry in jArr(parsed["users"]) ?? [] {
                    let user = jDict(jDict(entry)?["user"]) ?? [:]
                    if jStr(user["username"]).lowercased()
                        == username.lowercased() {
                        pk = jStr(user["pk"])
                        if pk.isEmpty { pk = jStr(user["id"]) }
                        info = mergeProfile(info, toProfile(user, username))
                        break
                    }
                }
            }
            if !pk.isEmpty {
                if let raw = try? await router.fetch(
                    "user_info",
                    "https://www.instagram.com/api/v1/users/\(pk)/info/"),
                   let data = raw.data(using: .utf8),
                   let parsed = (try? JSONSerialization.jsonObject(with: data))
                    as? [String: Any],
                   let user = jDict(parsed["user"]) {
                    info = mergeProfile(info, toProfile(user, username))
                }
                if timeline == nil,
                   let raw = try? await router.fetch(
                    "user_feed",
                    "https://www.instagram.com/api/v1/feed/user/\(pk)/?count=12"),
                   let data = raw.data(using: .utf8),
                   let parsed = (try? JSONSerialization.jsonObject(with: data))
                    as? [String: Any],
                   let items = jArr(parsed["items"]), !items.isEmpty {
                    timeline = [
                        "edges": items.map { ["node": $0] },
                        "page_info": [
                            "has_next_page":
                                (parsed["more_available"] as? Bool) == true,
                            "end_cursor": jStr(parsed["next_max_id"]),
                        ],
                    ]
                }
            }
        }

        // Avatar still small/unknown: users/<pk>/info carries
        // hd_profile_pic_url_info at full size for public accounts.
        if let current = info, !current.userId.isEmpty,
           max(current.picWidth, current.picHeight) < 720,
           let raw = try? await router.fetch(
            "user_info",
            "https://www.instagram.com/api/v1/users/\(current.userId)/info/"),
           let data = raw.data(using: .utf8),
           let parsed = (try? JSONSerialization.jsonObject(with: data))
            as? [String: Any],
           let user = jDict(parsed["user"]) {
            info = mergeProfile(info, toProfile(user, username))
        }

        guard var profile = info else {
            let kind: IgdlErrorKind = router.rateLimited ? .rateLimited
                : router.lastStatus == 404 ? .notFound
                : router.lastStatus == 401 || router.lastStatus == 403
                    ? .gated : .responseChanged
            throw IgdlError(
                IgdlError.userMessage(kind, subject: "@\(username)"),
                kind: kind)
        }
        // Posts count from the timeline connection itself.
        if let count = timeline?["count"] {
            profile.posts = max(profile.posts, safeInt(count))
        }
        // SSR has no media_count; og:description carries the
        // real total ("8,692 Posts, ...") on the profile page.
        if profile.posts <= 12,
           let page = try? await router.fetch(
            "profile_page", "https://www.instagram.com/\(username)/",
            kind: "page", anonymous: true),
           let m = page.firstRegexMatch(
            "property=\"og:description\"\\s+content=\"([0-9][0-9,.KM]*) Posts"),
           let raw = page.group(m, 1) {
            let cleaned = raw.replacingOccurrences(of: ",", with: "")
            if let n = Int(cleaned) {
                profile.posts = max(profile.posts, n)
            }
        }

        var posts = edgesToPosts(timeline)
        var pageInfo = jDict(timeline?["page_info"])
        var cursor = pageInfo.map { jStr($0["end_cursor"]) } ?? ""
        var hasNext = (pageInfo?["has_next_page"] as? Bool) == true

        // Always merge the posts-tab first page: the SSR timeline
        // can lag behind (newest post missing while its direct
        // link opens fine). Merge by shortcode, newest first.
        if !profile.pageId.isEmpty {
            let replay = await postsTabPage(profile, cursor: nil)
            let replayPosts = edgesToPosts(replay)
            if !replayPosts.isEmpty {
                posts = uniqueGridPosts(posts + replayPosts)
                let replayInfo = jDict(replay?["page_info"])
                let replayCursor = replayInfo.map {
                    jStr($0["end_cursor"])
                } ?? ""
                if !replayCursor.isEmpty {
                    cursor = replayCursor
                    hasNext = (replayInfo?["has_next_page"] as? Bool)
                        ?? hasNext
                }
            }
        }
        posts.sort { $0.takenAt > $1.takenAt }

        // Never show 0 posts over a non-empty grid.
        if profile.posts == 0 {
            profile.posts = posts.count
        }
        return LoadedProfile(info: profile, posts: posts,
                             cursor: cursor, hasNext: hasNext)
    }

    private func postsTabPage(_ info: ProfileInfo,
                              cursor: String?) async -> [String: Any]? {
        var attempts: [(String, String, [String: Any])] = []
        if !info.pageId.isEmpty {
            attempts.append((
                "PolarisLoggedOutDesktopWWWProfilePostsTabContentQuery_connection",
                "28904005159232689",
                ["id": info.pageId, "first": 12,
                 "after": cursor ?? NSNull(),
                 "__relay_internal__pv__PolarisSEOIsCrawlerrelayprovider": false]))
        }
        for (name, value) in harvestedSnapshot()
        where name.contains("ProfilePostsTab") {
            var variables = value.1
            // Harvested variables are username-based today;
            // replaying another profile's harvest is stale-by-one.
            if variables["id"] != nil { variables["id"] = info.pageId }
            if variables["username"] != nil {
                variables["username"] = info.username
            }
            variables["after"] = cursor ?? NSNull()
            variables["first"] = 12
            attempts.insert((name, value.0, variables), at: 0)
        }
        for (name, docId, variables) in attempts {
            guard let data = try? await graphqlPost(
                "posts_tab", "/api/graphql", docId, name, variables,
                referer: "https://www.instagram.com/\(info.username)/")
            else { continue }
            let payload: Any = data["data"] ?? data
            let found =
                namedConnection(payload, "polaris_ordered_timeline_connection")
                ?? findConnection(payload)
            if let found, !(jArr(found["edges"]) ?? []).isEmpty {
                let next = jDict(found["page_info"]).map { jStr($0["end_cursor"]) } ?? ""
                if cursor == nil || next != cursor { return found }
            }
            // HTTP 200 + field_exception + empty edges is a
            // known flake, not end-of-list: one retry.
            if let retry = try? await graphqlPost(
                "posts_tab", "/api/graphql", docId, name, variables,
                referer: "https://www.instagram.com/\(info.username)/") {
                let payload: Any = retry["data"] ?? retry
                let found =
                    namedConnection(payload, "polaris_ordered_timeline_connection")
                    ?? findConnection(payload)
                if let found, !(jArr(found["edges"]) ?? []).isEmpty {
                    return found
                }
            }
        }
        return nil
    }

    /// Next grid page. Returns empty posts when pagination stalls.
    func nextPage(_ info: ProfileInfo, cursor: String)
        async -> (posts: [GridPost], cursor: String, hasNext: Bool) {
        let connection = await postsTabPage(info, cursor: cursor)
        let posts = edgesToPosts(connection)
        let pageInfo = jDict(connection?["page_info"])
        return (posts,
                pageInfo.map { jStr($0["end_cursor"]) } ?? "",
                (pageInfo?["has_next_page"] as? Bool) == true && !posts.isEmpty)
    }

    /// Every video in the Reels tab (used by bulk download).
    func loadReels(_ info: ProfileInfo, maxPages: Int = 100) async -> [GridPost] {
        var posts: [GridPost] = []
        var cursor = ""
        var consecutiveFailures = 0
        for _ in 0..<maxPages {
            let page = await reelsPage(info, cursor: cursor,
                                       seen: Set(posts.map { $0.shortcode }))
            let before = posts.count
            posts = uniqueGridPosts(posts + page.posts)
            if page.failed && posts.count == before {
                consecutiveFailures += 1
                if consecutiveFailures >= 2 { break }
                continue
            }
            consecutiveFailures = 0
            if !page.hasNext { break }
            if page.cursor == cursor && posts.count == before { break }
            cursor = page.cursor
        }
        return posts
    }

    /// One "More" step: keeps requesting until about a screenful of new
    /// videos arrives, the list ends, or a small request budget is spent.
    func reelsPage(_ info: ProfileInfo, cursor start: String, seen: Set<String>)
        async -> (posts: [GridPost], cursor: String, hasNext: Bool, failed: Bool) {
        var posts: [GridPost] = []
        var known = seen
        var cursor = start
        var hasNext = true
        var failed = false

        func absorb(_ connection: [String: Any]?) {
            for post in edgesToPosts(connection)
            where (post.isClip || post.isVideo)
                && known.insert(post.shortcode).inserted {
                posts.append(post)
            }
        }

        // The page HTML carries the first batch AND its cursor.
        // Discarding page_info made bulk stop at ~12 and every
        // "More videos" tap re-walk page 1.
        if start.isEmpty, let page = try? await router.fetch(
            "reels_tab", "https://www.instagram.com/\(info.username)/reels/",
            kind: "page") {
            harvestPreloaders(page)
            for blob in extractJsonBlobs(page) {
                if let found = namedConnection(
                    blob, "polaris_clips_connection") {
                    absorb(found)
                    let pageInfo = jDict(found["page_info"])
                    let next = pageInfo.map { jStr($0["end_cursor"]) } ?? ""
                    if !next.isEmpty {
                        cursor = next
                        hasNext = (pageInfo?["has_next_page"] as? Bool) ?? true
                    }
                    break
                }
            }
        }

        var requests = 0
        while hasNext && posts.count < 24 && requests < 8 {
            requests += 1
            var found: [String: Any]?
            // Logged-out reels query (verified 2026-12-26):
            // username-based on /api/graphql. The old
            // target_user_id docs on /graphql/query answer 401
            // logged out and poisoned the route cooldown.
            var attempts: [(String, String, [String: Any])] = [
                ("PolarisLoggedOutDesktopWWWProfileReelsTabContentQuery",
                 "30218390884417269",
                 ["after": (cursor.isEmpty) ? NSNull() : cursor,
                  "first": 12, "username": info.username]),
            ]
            for (name, value) in harvestedSnapshot()
            where name.contains("ProfileReelsTab") {
                var variables = value.1
                if variables["username"] != nil {
                    variables["username"] = info.username
                }
                if var data = variables["data"] as? [String: Any],
                   data["target_user_id"] != nil {
                    data["target_user_id"] = info.userId
                    variables["data"] = data
                }
                if variables["id"] != nil { variables["id"] = info.userId }
                variables["after"] = (cursor.isEmpty)
                    ? NSNull() as Any : cursor
                variables["first"] = 12
                attempts.insert((name, value.0, variables), at: 0)
            }
            for (name, docId, variables) in attempts {
                let endpoint = name.contains("LoggedOut")
                    ? "/api/graphql" : "/graphql/query"
                guard let data = try? await graphqlPost(
                    "reels_tab", endpoint, docId, name, variables,
                    referer: "https://www.instagram.com/\(info.username)/reels/")
                else { continue }
                let payload: Any = data["data"] ?? data
                let candidate = namedConnection(
                    payload, "polaris_clips_connection")
                    ?? findConnection(payload)
                // An empty connection is a failed doc_id, not the
                // end of the list: try the next attempt.
                if let candidate,
                   !(jArr(candidate["edges"]) ?? []).isEmpty {
                    found = candidate
                    break
                }
            }
            guard let found else { failed = true; break }
            let before = posts.count
            absorb(found)
            _ = before
            let pageInfo = jDict(found["page_info"])
            let next = pageInfo.map { jStr($0["end_cursor"]) } ?? ""
            hasNext = (pageInfo?["has_next_page"] as? Bool) ?? !next.isEmpty
            if next.isEmpty || next == cursor { hasNext = false; break }
            cursor = next
        }
        return (posts, cursor, hasNext, failed)
    }

    // MARK: - Picture / stories / highlights

    /// Current public stories. Empty means none/expired/login-walled.
    func stories(_ username: String) async -> [MediaItem] {
        if let page = try? await router.fetch(
            "stories", "https://www.instagram.com/stories/\(username)/",
            kind: "page") {
            harvestPreloaders(page)
            let items = itemsFromHtml(page, route: "stories", hint: .stories)
            if !items.isEmpty {
                return uniqueMediaItems(items.map {
                    $0.with(username: username, category: .stories)
                })
            }
        }
        let items = (try? await indown(
            "https://www.instagram.com/stories/\(username)/", vt: "story")) ?? []
        return uniqueMediaItems(items.map {
            $0.with(username: username, category: .stories)
        })
    }

    func highlightIds(_ username: String) async -> [String] {
        guard let page = try? await router.fetch(
            "profile_page", "https://www.instagram.com/\(username)/", kind: "page")
        else { return [] }
        harvestPreloaders(page)
        var ids: [String] = []
        for pattern in ["\"highlight_reel_id\"\\s*:\\s*\"(\\d+)\"",
                        "highlight:(\\d+)",
                        "/stories/highlights/(\\d+)/"] {
            for m in page.regexMatches(pattern) {
                guard let id = page.group(m, 1) else { continue }
                if id.count >= 10 && !ids.contains(id) { ids.append(id) }
            }
        }
        return ids
    }

    func highlight(_ highlightId: String, username: String = "") async -> [MediaItem] {
        var items: [MediaItem] = []
        var seen = Set<String>()
        if let page = try? await router.fetch(
            "highlights",
            "https://www.instagram.com/stories/highlights/\(highlightId)/",
            kind: "page") {
            harvestPreloaders(page)
            for blob in extractJsonBlobs(page) {
                collectMedia(blob, into: &items, seen: &seen,
                             route: "highlights", hint: .stories)
            }
            if items.isEmpty {
                for (name, value) in harvestedSnapshot()
                where name.contains("HighlightsLoggedOut") {
                    if let data = try? await graphqlPost(
                        "highlights", "/api/graphql", value.0, name, value.1) {
                        collectMedia(data["data"] ?? data, into: &items,
                                     seen: &seen, route: "highlights",
                                     hint: .stories)
                    }
                    break
                }
            }
        }
        return uniqueMediaItems(items.map {
            $0.with(username: username, category: .stories)
        })
    }
}
