import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct DeletionFailure: Identifiable {
    let id = UUID()
    let url: URL
    let reason: String
}

@MainActor
final class ZapModel: ObservableObject {
    static let shared = ZapModel()

    enum Phase {
        case idle
        case scanning
        case results
        case deleting
        case done
        case blocked
    }

    @Published var phase: Phase = .idle
    // Lives here instead of an @State in the view: the CLT-only toolchain
    // can't expand SwiftUI's State macro (no SwiftUIMacros plugin).
    @Published var isDropTargeted = false
    @Published var showPermanentDeleteConfirm = false

    @Published var appName = ""
    @Published var bundleID: String?
    @Published var appIcon: NSImage?
    @Published var items: [LeftoverItem] = []
    @Published var scanStatus = ""
    @Published var blockedReason = ""
    @Published var failures: [DeletionFailure] = []
    @Published var summary = ""
    @Published var deletePermanently: Bool {
        didSet { UserDefaults.standard.set(deletePermanently, forKey: "deletePermanently") }
    }

    private var receiptIDs: [String] = []

    init() {
        deletePermanently = UserDefaults.standard.bool(forKey: "deletePermanently")
    }

    var selectedCount: Int { items.filter(\.isSelected).count }
    var selectedSize: Int64 { items.filter(\.isSelected).reduce(0) { $0 + $1.size } }

    // MARK: - Loading & scanning

    func chooseApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowsMultipleSelection = false
        panel.message = "Choose an application to remove completely"
        if panel.runModal() == .OK, let url = panel.url {
            load(appURL: url)
        }
    }

    func load(appURL: URL) {
        guard appURL.pathExtension.lowercased() == "app" else { return }

        let bundleID = Bundle(url: appURL)?.bundleIdentifier
        if case .blocked(let reason) = LeftoverScanner.protection(for: appURL, bundleID: bundleID) {
            blockedReason = reason
            appIcon = NSWorkspace.shared.icon(forFile: appURL.path)
            appName = appURL.deletingPathExtension().lastPathComponent
            phase = .blocked
            return
        }

        phase = .scanning
        scanStatus = "Preparing…"
        appName = appURL.deletingPathExtension().lastPathComponent
        appIcon = NSWorkspace.shared.icon(forFile: appURL.path)
        items = []
        failures = []
        receiptIDs = []

        Task.detached(priority: .userInitiated) {
            let result = LeftoverScanner.scan(appURL: appURL) { status in
                Task { @MainActor in
                    ZapModel.shared.scanStatus = status
                }
            }
            await MainActor.run {
                let model = ZapModel.shared
                model.appName = result.appName
                model.bundleID = result.bundleID
                model.items = result.items
                model.receiptIDs = result.receiptIDs
                model.phase = .results
            }
        }
    }

    func setAllSelected(_ selected: Bool) {
        for index in items.indices {
            items[index].isSelected = selected
        }
    }

    // MARK: - Deletion

    /// Entry point from the UI. Permanent deletion asks for confirmation first.
    func requestDeletion() {
        guard selectedCount > 0 else { return }
        if deletePermanently {
            showPermanentDeleteConfirm = true
        } else {
            performDeletion()
        }
    }

    func performDeletion() {
        let targets = items.filter(\.isSelected)
        guard !targets.isEmpty else { return }
        phase = .deleting

        let permanent = deletePermanently
        let bundleID = bundleID
        let appName = appName

        Task {
            await Self.quitRunningApp(bundleID: bundleID)

            let outcome = await Task.detached(priority: .userInitiated) {
                Self.delete(targets: targets, permanently: permanent)
            }.value

            self.failures = outcome.failures
            let action = permanent ? "Deleted" : "Moved to Trash"
            self.summary = "\(action): \(outcome.deleted) item\(outcome.deleted == 1 ? "" : "s"), "
                + "\(LeftoverScanner.formatSize(outcome.freed)) freed."
            self.writeLog(appName: appName, action: action, outcome: outcome)
            self.phase = .done
        }
    }

    private struct DeletionOutcome: Sendable {
        var deleted = 0
        var freed: Int64 = 0
        var deletedPaths: [String] = []
        var failures: [DeletionFailure] = []
    }

    private nonisolated static func delete(targets: [LeftoverItem], permanently: Bool) -> DeletionOutcome {
        let fm = FileManager.default
        var outcome = DeletionOutcome()
        for item in targets {
            do {
                if permanently {
                    try fm.removeItem(at: item.url)
                } else {
                    try fm.trashItem(at: item.url, resultingItemURL: nil)
                }
                outcome.deleted += 1
                outcome.freed += item.size
                outcome.deletedPaths.append(item.url.path)
            } catch {
                outcome.failures.append(DeletionFailure(url: item.url, reason: error.localizedDescription))
            }
        }
        return outcome
    }

    /// Asks the app to quit, waits up to 3 seconds, then force-quits.
    private nonisolated static func quitRunningApp(bundleID: String?) async {
        guard let bundleID else { return }
        let apps = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID)
        guard !apps.isEmpty else { return }
        for app in apps { app.terminate() }
        for _ in 0..<30 {
            if apps.allSatisfy(\.isTerminated) { return }
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
        for app in apps where !app.isTerminated {
            app.forceTerminate()
        }
    }

    // MARK: - Admin retry for protected locations

    /// Removes the paths that failed (files in /Library, receipts, …) with admin
    /// rights, then forgets matching installer receipts. Only ever touches the
    /// exact paths that were scanned, shown, and selected by the user.
    func retryFailedWithAdmin() {
        guard !failures.isEmpty else { return }

        var commands: [String] = []
        let quotedPaths = failures.map { Self.shellQuote($0.url.path) }.joined(separator: " ")
        commands.append("/bin/rm -rf \(quotedPaths)")
        for pkgID in receiptIDs {
            commands.append("/usr/sbin/pkgutil --forget \(Self.shellQuote(pkgID)) || true")
        }
        let shellCommand = commands.joined(separator: "; ")
        let escaped = shellCommand
            .replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
        let source = "do shell script \"\(escaped)\" with administrator privileges"

        var errorInfo: NSDictionary?
        NSAppleScript(source: source)?.executeAndReturnError(&errorInfo)

        // Trust the filesystem, not the script's exit status.
        let fm = FileManager.default
        let remaining = failures.filter { fm.fileExists(atPath: $0.url.path) }
        let removed = failures.count - remaining.count
        if removed > 0 {
            summary += " Removed \(removed) protected item\(removed == 1 ? "" : "s") with admin rights."
            writeLogLines(["ADMIN_REMOVED \(removed) protected item(s)"])
        }
        failures = remaining
    }

    private nonisolated static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    // MARK: - Logging

    private static let logDirectory = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/AppEraser")

    static var logFileURL: URL { logDirectory.appendingPathComponent("AppEraser.log") }

    private func writeLog(appName: String, action: String, outcome: DeletionOutcome) {
        var lines = ["UNINSTALL \(appName) — \(action.uppercased())"]
        lines += outcome.deletedPaths.map { "  removed \($0)" }
        lines += outcome.failures.map { "  FAILED \($0.url.path): \($0.reason)" }
        writeLogLines(lines)
    }

    private func writeLogLines(_ lines: [String]) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.logDirectory, withIntermediateDirectories: true)
        let stamp = ISO8601DateFormatter().string(from: Date())
        let text = lines.map { "\(stamp) \($0)" }.joined(separator: "\n") + "\n"
        let file = Self.logFileURL
        if let handle = try? FileHandle(forWritingTo: file) {
            defer { try? handle.close() }
            _ = try? handle.seekToEnd()
            try? handle.write(contentsOf: Data(text.utf8))
        } else {
            try? text.write(to: file, atomically: true, encoding: .utf8)
        }
    }

    // MARK: -

    func reset() {
        phase = .idle
        appName = ""
        bundleID = nil
        appIcon = nil
        items = []
        failures = []
        receiptIDs = []
        summary = ""
        scanStatus = ""
        blockedReason = ""
    }
}
