public enum SidecarCore {
    /// Single source of truth for the shipped version. `scripts/package.sh`
    /// parses these two literals when it writes `Info.plist`; keep the format.
    public static let version = "0.4.1"
    public static let build = "10"
}
