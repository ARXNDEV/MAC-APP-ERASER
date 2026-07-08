import Foundation

struct LeftoverItem: Identifiable {
    let id = UUID()
    let url: URL
    let category: String
    let size: Int64
    var isSelected = true
}

/// Filesystem locations the scanner searches. Injectable so tests can point
/// everything at a fixture directory instead of the real disk.
struct ScanRoots {
    var home = NSHomeDirectory()
    var systemLibrary = "/Library"
    var receiptsDir = "/var/db/receipts"
    var sharedDir = "/Users/Shared"
}

enum LeftoverScanner {

    struct ScanResult {
        let appName: String
        let bundleID: String?
        let items: [LeftoverItem]
        /// Installer package IDs whose receipts matched — used for `pkgutil --forget`.
        let receiptIDs: [String]
    }

    enum Protection {
        case allowed
        case blocked(reason: String)
    }

    /// Refuses apps whose removal could damage macOS, and AppEraser itself.
    static func protection(for appURL: URL, bundleID: String?) -> Protection {
        if appURL.path.hasPrefix("/System/") {
            return .blocked(reason: "“\(appURL.deletingPathExtension().lastPathComponent)” is part of macOS and cannot be removed.")
        }
        if appURL.path == Bundle.main.bundlePath {
            return .blocked(reason: "AppEraser cannot delete itself while it is running.")
        }
        return .allowed
    }

    static func scan(
        appURL: URL,
        roots: ScanRoots = ScanRoots(),
        progress: ((String) -> Void)? = nil
    ) -> ScanResult {
        let fm = FileManager.default
        let bundle = Bundle(url: appURL)
        let bundleID = bundle?.bundleIdentifier
        let displayName = (bundle?.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle?.object(forInfoDictionaryKey: "CFBundleName") as? String)
            ?? appURL.deletingPathExtension().lastPathComponent
        let fileBaseName = appURL.deletingPathExtension().lastPathComponent

        // Folder names must match the app name exactly; file names must contain
        // the bundle ID. Bundle IDs are specific enough to avoid false positives,
        // and exact folder matching keeps short app names from matching noise.
        var exactNames = Set([displayName.lowercased(), fileBaseName.lowercased()])
        exactNames.remove("")
        let bid = bundleID?.lowercased()

        let home = roots.home
        let syslib = roots.systemLibrary
        let searchRoots: [(path: String, category: String)] = [
            ("\(home)/Library/Application Support", "Application Support"),
            ("\(home)/Library/Caches", "Caches"),
            ("\(home)/Library/Preferences", "Preferences"),
            ("\(home)/Library/Preferences/ByHost", "Preferences"),
            ("\(home)/Library/Logs", "Logs"),
            ("\(home)/Library/Containers", "Containers"),
            ("\(home)/Library/Group Containers", "Group Containers"),
            ("\(home)/Library/Saved Application State", "Saved State"),
            ("\(home)/Library/WebKit", "WebKit Data"),
            ("\(home)/Library/HTTPStorages", "HTTP Storage"),
            ("\(home)/Library/Cookies", "Cookies"),
            ("\(home)/Library/LaunchAgents", "Launch Agents"),
            ("\(home)/Library/Application Scripts", "App Scripts"),
            ("\(home)/Library/Autosave Information", "Autosave"),
            ("\(syslib)/Application Support", "System App Support"),
            ("\(syslib)/Caches", "System Caches"),
            ("\(syslib)/Preferences", "System Preferences"),
            ("\(syslib)/LaunchAgents", "System Launch Agents"),
            ("\(syslib)/LaunchDaemons", "Launch Daemons"),
            ("\(syslib)/PrivilegedHelperTools", "Helper Tools"),
            (roots.sharedDir, "Shared Files"),
        ]

        var seen = Set<String>()
        var items: [LeftoverItem] = []

        func add(_ url: URL, _ category: String) {
            guard !seen.contains(url.path) else { return }
            seen.insert(url.path)
            items.append(LeftoverItem(url: url, category: category, size: size(of: url)))
        }

        seen.insert(appURL.path)
        items.append(LeftoverItem(url: appURL, category: "Application", size: size(of: appURL)))

        for root in searchRoots {
            progress?("Scanning \(root.category)…")
            guard let entries = try? fm.contentsOfDirectory(atPath: root.path) else { continue }
            for entry in entries {
                let lower = entry.lowercased()
                let base = (lower as NSString).deletingPathExtension
                var matches = false
                if let bid, lower.contains(bid) {
                    matches = true
                } else if exactNames.contains(lower) || exactNames.contains(base) {
                    matches = true
                }
                guard matches else { continue }
                let url = URL(fileURLWithPath: root.path).appendingPathComponent(entry)
                guard url.path != appURL.path else { continue }
                add(url, root.category)
            }
        }

        // Hidden dotfolders in home, e.g. ~/.anydesk
        progress?("Scanning hidden files…")
        if let entries = try? fm.contentsOfDirectory(atPath: home) {
            for entry in entries where entry.hasPrefix(".") {
                let rest = String(entry.dropFirst()).lowercased()
                var matches = exactNames.contains(rest)
                if let bid, rest.contains(bid) { matches = true }
                guard matches else { continue }
                add(URL(fileURLWithPath: home).appendingPathComponent(entry), "Hidden Files")
            }
        }

        // Crash reports are named like "AppName-2026-07-08-….ips"
        progress?("Scanning crash reports…")
        let diagRoot = "\(home)/Library/Logs/DiagnosticReports"
        if let entries = try? fm.contentsOfDirectory(atPath: diagRoot) {
            for entry in entries {
                let lower = entry.lowercased()
                guard exactNames.contains(where: { lower.hasPrefix($0 + "-") }) else { continue }
                add(URL(fileURLWithPath: diagRoot).appendingPathComponent(entry), "Crash Reports")
            }
        }

        // Installer receipts (/var/db/receipts/<pkg-id>.plist + .bom)
        progress?("Scanning package receipts…")
        var receiptIDs = Set<String>()
        if let bid, let entries = try? fm.contentsOfDirectory(atPath: roots.receiptsDir) {
            for entry in entries where entry.lowercased().contains(bid) {
                add(URL(fileURLWithPath: roots.receiptsDir).appendingPathComponent(entry), "Package Receipts")
                receiptIDs.insert(
                    (entry as NSString).deletingPathExtension
                )
            }
        }

        items.sort { a, b in
            let pa = a.category == "Application" ? 0 : 1
            let pb = b.category == "Application" ? 0 : 1
            if pa != pb { return pa < pb }
            if a.category != b.category { return a.category < b.category }
            return a.url.path < b.url.path
        }

        return ScanResult(
            appName: displayName,
            bundleID: bundleID,
            items: items,
            receiptIDs: receiptIDs.sorted()
        )
    }

    static func size(of url: URL) -> Int64 {
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { return 0 }
        let keys: Set<URLResourceKey> = [.totalFileAllocatedSizeKey, .isRegularFileKey]
        if isDir.boolValue {
            var total: Int64 = 0
            if let enumerator = fm.enumerator(at: url, includingPropertiesForKeys: Array(keys)) {
                for case let file as URL in enumerator {
                    if let values = try? file.resourceValues(forKeys: keys),
                       values.isRegularFile == true {
                        total += Int64(values.totalFileAllocatedSize ?? 0)
                    }
                }
            }
            return total
        }
        let values = try? url.resourceValues(forKeys: [.totalFileAllocatedSizeKey])
        return Int64(values?.totalFileAllocatedSize ?? 0)
    }

    static func formatSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
