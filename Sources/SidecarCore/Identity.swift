import Foundation

public enum IdentityResolver {

    /// Page title is everything before the first `" | "` in the window title.
    public static func pageTitle(fromWindowTitle windowTitle: String?) -> String? {
        guard let windowTitle else { return nil }
        let parts = windowTitle.components(separatedBy: " | ")
        let title = parts.first?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty ? nil : title
    }

    static func titlesMatch(_ a: String, _ b: String) -> Bool {
        BlockStore.normalizeTitle(a) == BlockStore.normalizeTitle(b)
    }

    /// Resolves `@Today`, `@Yesterday`, `@Tomorrow` (used by Notion for relative
    /// date-mention page titles) to `YYYY-MM-DD` in the given calendar/date.
    public static func relativeDateISO(fromTitle title: String,
                                       now: Date = Date(),
                                       calendar: Calendar = .current) -> String? {
        let key = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let offsetDays: Int
        switch key {
        case "@today": offsetDays = 0
        case "@yesterday": offsetDays = -1
        case "@tomorrow": offsetDays = 1
        default: return nil
        }
        guard let target = calendar.date(byAdding: .day, value: offsetDays, to: now) else { return nil }
        let comps = calendar.dateComponents([.year, .month, .day], from: target)
        guard let y = comps.year, let m = comps.month, let d = comps.day else { return nil }
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    public static func resolve(windowTitle: String?,
                               windowURL: String? = nil,
                               virtual: VirtualState?,
                               store: BlockStore,
                               overridePageID: String? = nil,
                               now: Date = Date()) -> Identity {
        var warnings: [String] = []
        let title = pageTitle(fromWindowTitle: windowTitle)
        let activeTabURL = virtual?.activeTab.flatMap { VirtualState.parseURL($0.url) }
        let matchedTab = title.flatMap { virtual?.matchingTab(forTitle: $0) }
        let matchedTabURL = matchedTab.flatMap { VirtualState.parseURL($0.url) }
        let urlPageID = matchedTabURL?.pageID ?? activeTabURL?.pageID
        let urlBlockID = windowURL.flatMap(VirtualState.blockID(fromURL:))
            ?? matchedTabURL?.blockID
            ?? activeTabURL?.blockID

        if virtual == nil && windowURL == nil {
            warnings.append("virtual-state.json unavailable")
        }
        if windowTitle == nil && windowURL == nil {
            warnings.append("AX window title unavailable")
        }

        // 0. Explicit override wins, but still verify it exists in the cache.
        if let overridePageID {
            let normalized = VirtualState.normalizePageID(overridePageID) ?? overridePageID
            let cachedTitle = store.pageTitle(normalized)
            let collID = store.collectionID(forBlockID: normalized)
            if cachedTitle == nil && collID == nil {
                warnings.append("page \(normalized) not found in notion.db")
            }
            return Identity(pageID: normalized,
                            title: cachedTitle ?? collID.flatMap { store.collectionName($0) } ?? title,
                            spaceID: virtual?.spaceID,
                            userID: virtual?.userID,
                            windowTitle: windowTitle,
                            source: "override",
                            confidence: (cachedTitle == nil && collID == nil) ? "low" : "high",
                            warnings: warnings,
                            collectionID: collID,
                            urlBlockID: urlBlockID)
        }

        // 1. Real-time AXWebArea URL: zero-lag authoritative page/database/peek ID.
        if let windowURL, let parsed = VirtualState.parseURL(windowURL), let axPageID = parsed.pageID {
            if let peekID = parsed.peekPageID {
                let cachedTitle = store.pageTitle(peekID)
                let collID = store.collectionID(forBlockID: peekID)
                if cachedTitle == nil && collID == nil {
                    warnings.append("peek page \(peekID) not yet in notion.db")
                }
                return Identity(pageID: peekID,
                                title: cachedTitle ?? collID.flatMap { store.collectionName($0) } ?? title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "ax-url-peek",
                                confidence: "high", warnings: warnings,
                                collectionID: collID,
                                urlBlockID: parsed.blockID)
            }
            if let collID = store.collectionID(forBlockID: axPageID) {
                warnings.append("database view; only viewport and selection are available")
                return Identity(pageID: axPageID,
                                title: title ?? store.collectionName(collID),
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "ax-url-collection",
                                confidence: "high", warnings: warnings,
                                collectionID: collID,
                                urlBlockID: parsed.blockID)
            }
            let cachedTitle = store.pageTitle(axPageID)
            if cachedTitle == nil {
                warnings.append("page \(axPageID) not yet in notion.db; ID from AX URL")
            }
            return Identity(pageID: axPageID,
                            title: title ?? cachedTitle,
                            spaceID: virtual?.spaceID, userID: virtual?.userID,
                            windowTitle: windowTitle, source: "ax-url",
                            confidence: "high", warnings: warnings,
                            urlBlockID: parsed.blockID)
        }

        // 2. AX title → notion.db page index (with URL disambiguation for duplicates).
        if let title {
            let candidates = store.findPages(title: title)

            if candidates.count == 1 {
                return Identity(pageID: candidates[0], title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-title",
                                confidence: "high", warnings: warnings,
                                urlBlockID: urlBlockID)
            }

            if candidates.count > 1 {
                if let urlPageID, candidates.contains(urlPageID) {
                    warnings.append("duplicate page titles; URL disambiguated")
                    return Identity(pageID: urlPageID, title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "db-title+url",
                                    confidence: "high", warnings: warnings,
                                    urlBlockID: urlBlockID)
                }
                warnings.append("duplicate page titles; picked first")
                return Identity(pageID: candidates[0], title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-title",
                                confidence: "medium", warnings: warnings,
                                urlBlockID: urlBlockID)
            }

            // 3. Database (collection) lookup: preserve both collectionID and
            // its collection_view_page block ID so MCP can fetch/query directly.
            let collections = store.findCollections(title: title)
            if !collections.isEmpty {
                let chosen: String
                if collections.count == 1 {
                    chosen = collections[0]
                } else if let urlPageID,
                          let match = collections.first(where: { store.collectionViewPageID(forCollectionID: $0) == urlPageID }) {
                    chosen = match
                } else if let withPage = collections.first(where: { store.collectionViewPageID(forCollectionID: $0) != nil }) {
                    chosen = withPage
                    warnings.append("duplicate database names; picked full-page database")
                } else {
                    chosen = collections[0]
                    warnings.append("duplicate database names; picked first")
                }
                let dbPageID = store.collectionViewPageID(forCollectionID: chosen)
                warnings.append("database view; only viewport and selection are available")
                return Identity(pageID: dbPageID, title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-collection",
                                confidence: collections.count == 1 ? "high" : "medium",
                                warnings: warnings,
                                collectionID: chosen,
                                urlBlockID: urlBlockID)
            }

            // 4. Virtual state tab matching by tab.title: handles dynamic date
            // titles (@Yesterday/@Today/@Tuesday), renamed pages, and newly
            // created pages not yet flushed to notion.db.
            if let matchedTabURL, let tabPageID = matchedTabURL.pageID {
                let collID = store.collectionID(forBlockID: tabPageID)
                if collID != nil {
                    warnings.append("database view; only viewport and selection are available")
                }
                return Identity(pageID: tabPageID, title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "virtual-state-tab",
                                confidence: "high", warnings: warnings,
                                collectionID: collID,
                                urlBlockID: matchedTabURL.blockID)
            }

            // 5. Relative date fallback (@Today/@Yesterday/@Tomorrow → YYYY-MM-DD)
            // for when neither AX URL nor virtual-state has caught up yet.
            if let isoDate = relativeDateISO(fromTitle: title, now: now) {
                let dateCandidates = store.findPages(title: isoDate)
                if dateCandidates.count == 1 {
                    return Identity(pageID: dateCandidates[0], title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "db-relative-date",
                                    confidence: "high", warnings: warnings,
                                    urlBlockID: urlBlockID)
                }
                if dateCandidates.count > 1, let urlPageID, dateCandidates.contains(urlPageID) {
                    return Identity(pageID: urlPageID, title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "db-relative-date+url",
                                    confidence: "high", warnings: warnings,
                                    urlBlockID: urlBlockID)
                }
            }

            // 6. Active tab cached-title cross-check.
            if let activeID = activeTabURL?.pageID {
                if let cached = store.pageTitle(activeID),
                   Self.titlesMatch(cached, title) {
                    warnings.append("title not in notion.db; active tab confirmed by title")
                    return Identity(pageID: activeID, title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "virtual-state",
                                    confidence: "medium", warnings: warnings,
                                    urlBlockID: activeTabURL?.blockID)
                }
                if let cached = store.pageTitle(activeID) {
                    warnings.append("active tab shows '\(cached)', not this window; ignored")
                } else {
                    warnings.append("active tab page is not in notion.db; ignored")
                }
            }

            return Identity(pageID: nil, title: title,
                            spaceID: virtual?.spaceID, userID: virtual?.userID,
                            windowTitle: windowTitle, source: "ax-title-only",
                            confidence: "low", warnings: warnings)
        }

        // 7. No AX title: last resort, active tab URL.
        if let activeID = activeTabURL?.pageID {
            let cachedTitle = store.pageTitle(activeID)
            let collID = store.collectionID(forBlockID: activeID)
            warnings.append("no window title; using active tab URL")
            return Identity(pageID: activeID,
                            title: cachedTitle ?? collID.flatMap { store.collectionName($0) },
                            spaceID: virtual?.spaceID, userID: virtual?.userID,
                            windowTitle: windowTitle, source: "virtual-state",
                            confidence: "low", warnings: warnings,
                            collectionID: collID,
                            urlBlockID: activeTabURL?.blockID)
        }

        warnings.append("could not resolve page")
        return Identity(spaceID: virtual?.spaceID, userID: virtual?.userID,
                        windowTitle: windowTitle, source: "none",
                        confidence: "low", warnings: warnings)
    }
}
