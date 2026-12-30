import Foundation

/// Where this copy of Proofly runs. In a temporary place it cannot stay, and updates cannot install.
public enum AppPlace {
    public static let warningTitle = "Move Proofly to Applications"
    public static let warning = "Proofly is running from the disk image or another temporary place. It cannot stay or install updates there.\n\n"
        + "Quit Proofly and drag it to the Applications folder, if it is not there yet. Then open it from Applications."

    /// `isReadOnly` is true for the disk image, and for the random place where macOS opens a downloaded app that was not moved.
    public static func isTemporary(path: String, isReadOnly: Bool) -> Bool {
        if isReadOnly || path.contains("/AppTranslocation/") { return true }
        // These folders are links into /private, and macOS may give either path.
        let short = path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
        return ["/tmp/", "/var/tmp/", "/var/folders/"].contains { short.hasPrefix($0) }
    }

    public static func isTemporary(_ app: URL) -> Bool {
        // Not `volumeIsReadOnly`, which says no even for the sealed system volume. If macOS cannot say, do not warn without a reason.
        var volume = statfs()
        let isReadOnly = statfs(app.path, &volume) == 0 && volume.f_flags & UInt32(MNT_RDONLY) != 0
        return isTemporary(path: app.path, isReadOnly: isReadOnly)
    }
}
