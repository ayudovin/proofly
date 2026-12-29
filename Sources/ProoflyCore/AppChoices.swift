/// Decides in which apps Proofly checks text.
public enum AppChoices {
    /// Code, shells and secrets: suggestions there are noise or a privacy risk.
    /// Take each bundle ID from the app's own Info.plist or its source, because a wrong one does nothing.
    public static let skippedByDefault: Set<String> = [
        // Terminals
        "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty", "dev.warp.Warp-Stable", "net.kovidgoyal.kitty",
        "org.alacritty", "com.github.wez.wezterm", "co.zeit.hyper", "org.tabby",
        // Code editors
        "com.apple.dt.Xcode", "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "dev.zed.Zed", "com.sublimetext.4",
        "com.vscodium", "com.microsoft.VSCodeInsiders", "com.exafunction.windsurf", "dev.zed.Zed-Preview",
        "com.panic.Nova", "com.macromates.TextMate", "org.vim.MacVim", "org.gnu.Emacs", "com.google.android.studio",
        // JetBrains editors
        "com.jetbrains.intellij", "com.jetbrains.intellij.ce", "com.jetbrains.pycharm", "com.jetbrains.pycharm.ce",
        "com.jetbrains.WebStorm", "com.jetbrains.PhpStorm", "com.jetbrains.CLion", "com.jetbrains.goland", "com.jetbrains.rider",
        "com.jetbrains.rubymine", "com.jetbrains.datagrip", "com.jetbrains.dataspell", "com.jetbrains.rustrover",
        // Password managers
        "com.apple.Passwords", "com.apple.keychainaccess", "com.1password.1password", "com.bitwarden.desktop",
        "com.agilebits.onepassword7", "org.keepassxc.keepassxc", "com.nordsec.nordpass", "com.lastpass.lastpassmacdesktop",
        "in.sinew.Enpass-Desktop.App", "me.proton.pass.electron", "com.keepersecurity.passwordmanager",
        // Launchers
        "com.apple.Spotlight", "com.raycast.macos",
    ]

    /// `choices` holds what the user picked in the menu, true for "check". It always wins over the default list.
    public static func isSkipped(_ bundleID: String?, choices: [String: Bool]) -> Bool {
        guard let bundleID else { return false }
        // JetBrains adds this suffix to the ID of early access builds.
        let isEarlyAccess = bundleID.hasPrefix("com.jetbrains.") && bundleID.hasSuffix("-EAP")
        let known = isEarlyAccess ? String(bundleID.dropLast(4)) : bundleID
        return !(choices[bundleID] ?? !skippedByDefault.contains(known))
    }
}
