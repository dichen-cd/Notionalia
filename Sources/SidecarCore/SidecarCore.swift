public enum SidecarCore {
    /// Single source of truth for the shipped version. `scripts/package.sh`
    /// parses these two literals when it writes `Info.plist`; keep the format.
    public static let version = "0.2.0"
    public static let build = "6"
}
