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

    public static func resolve(windowTitle: String?,
                               virtual: VirtualState?,
                               store: BlockStore,
                               overridePageID: String? = nil) -> Identity {
        var warnings: [String] = []
        let title = pageTitle(fromWindowTitle: windowTitle)
        let urlPageID = virtual?.activeTab.flatMap { VirtualState.pageID(fromURL: $0.url) }

        if virtual == nil {
            warnings.append("virtual-state.json unavailable")
        }
        if windowTitle == nil {
            warnings.append("AX window title unavailable")
        }

        // Explicit override wins, but still verify it exists in the cache.
        if let overridePageID {
            let normalized = VirtualState.normalizePageID(overridePageID) ?? overridePageID
            let cachedTitle = store.pageTitle(normalized)
            if cachedTitle == nil {
                warnings.append("page \(normalized) not found in notion.db")
            }
            return Identity(pageID: normalized,
                            title: cachedTitle ?? title,
                            spaceID: virtual?.spaceID,
                            userID: virtual?.userID,
                            windowTitle: windowTitle,
                            source: "override",
                            confidence: cachedTitle == nil ? "low" : "high",
                            warnings: warnings)
        }

        // Primary path: AX title → page index.
        if let title {
            let candidates = store.findPages(title: title)

            if candidates.count == 1 {
                return Identity(pageID: candidates[0], title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-title",
                                confidence: "high", warnings: warnings)
            }

            if candidates.count > 1 {
                if let urlPageID, candidates.contains(urlPageID) {
                    warnings.append("duplicate page titles; URL disambiguated")
                    return Identity(pageID: urlPageID, title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "db-title+url",
                                    confidence: "high", warnings: warnings)
                }
                warnings.append("duplicate page titles; picked first")
                return Identity(pageID: candidates[0], title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-title",
                                confidence: "medium", warnings: warnings)
            }

            // A database window is titled after its collection, not a page.
            let collections = store.findCollections(title: title)
            if collections.count == 1 {
                warnings.append("database view; only viewport and selection are available")
                return Identity(pageID: nil, title: title,
                                spaceID: virtual?.spaceID, userID: virtual?.userID,
                                windowTitle: windowTitle, source: "db-collection",
                                confidence: "high", warnings: warnings,
                                collectionID: collections[0])
            }

            // Title not in the cache: the active tab may still be a different
            // page (virtual state lags behind fast navigation), so it is only
            // trusted when its cached title actually matches the window.
            if let urlPageID {
                if let cached = store.pageTitle(urlPageID),
                   Self.titlesMatch(cached, title) {
                    warnings.append("title not in notion.db; active tab confirmed by title")
                    return Identity(pageID: urlPageID, title: title,
                                    spaceID: virtual?.spaceID, userID: virtual?.userID,
                                    windowTitle: windowTitle, source: "virtual-state",
                                    confidence: "medium", warnings: warnings)
                }
                if let cached = store.pageTitle(urlPageID) {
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

        // No AX title: last resort, active tab URL.
        if let urlPageID {
            let cachedTitle = store.pageTitle(urlPageID)
            warnings.append("no window title; using active tab URL")
            return Identity(pageID: urlPageID, title: cachedTitle,
                            spaceID: virtual?.spaceID, userID: virtual?.userID,
                            windowTitle: windowTitle, source: "virtual-state",
                            confidence: "low", warnings: warnings)
        }

        warnings.append("could not resolve page")
        return Identity(spaceID: virtual?.spaceID, userID: virtual?.userID,
                        windowTitle: windowTitle, source: "none",
                        confidence: "low", warnings: warnings)
    }
}
