// Scanner test suite. Run via: ./build.sh test
// Builds a fixture directory tree with a fake app and fake leftovers, then
// verifies the scanner finds exactly what it should — and nothing else.
import Foundation

var failureCount = 0
func expect(_ condition: Bool, _ label: String) {
    if condition {
        print("PASS  \(label)")
    } else {
        failureCount += 1
        print("FAIL  \(label)")
    }
}

let fm = FileManager.default
let fixtureRoot = URL(fileURLWithPath: NSTemporaryDirectory())
    .appendingPathComponent("apperaser-tests-\(UUID().uuidString)")

func touch(_ relativePath: String, contents: String = "x") {
    let full = fixtureRoot.appendingPathComponent(relativePath)
    try! fm.createDirectory(at: full.deletingLastPathComponent(), withIntermediateDirectories: true)
    fm.createFile(atPath: full.path, contents: Data(contents.utf8))
}

func fixturePath(_ relativePath: String) -> String {
    fixtureRoot.appendingPathComponent(relativePath).path
}

// --- Fixture: a fake app bundle ---
let infoPlist = """
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>CFBundleIdentifier</key><string>com.test.fakeapp</string>
	<key>CFBundleName</key><string>FakeApp</string>
	<key>CFBundleDisplayName</key><string>FakeApp</string>
	<key>CFBundlePackageType</key><string>APPL</string>
</dict>
</plist>
"""
touch("Apps/FakeApp.app/Contents/Info.plist", contents: infoPlist)
touch("Apps/FakeApp.app/Contents/MacOS/FakeApp")

// --- Fixture: leftovers that SHOULD be found ---
touch("home/Library/Application Support/FakeApp/data.db")
touch("home/Library/Caches/com.test.fakeapp/cache.bin")
touch("home/Library/Preferences/com.test.fakeapp.plist")
touch("home/Library/Preferences/ByHost/com.test.fakeapp.ABC123.plist")
touch("home/Library/Saved Application State/com.test.fakeapp.savedState/state.data")
touch("home/Library/Group Containers/TEAMID.com.test.fakeapp/store.db")
touch("home/.fakeapp/config")
touch("home/Library/Logs/DiagnosticReports/FakeApp-2026-01-01-000000.ips")
touch("syslib/LaunchDaemons/com.test.fakeapp.helper.plist")
touch("shared/FakeApp/notes.txt")
touch("receipts/com.test.fakeapp.pkg.plist")
touch("receipts/com.test.fakeapp.pkg.bom")

// --- Fixture: files that should NOT be matched ---
touch("home/Library/Application Support/OtherApp/data.db")
touch("home/Library/Preferences/com.test.other.plist")
touch("home/Library/Logs/DiagnosticReports/Unrelated-2026-01-01-000000.ips")
touch("home/.fakeapprc")
touch("home/Library/Caches/fakeapp-extras/cache.bin")

// --- Run the scan against the fixtures ---
let roots = ScanRoots(
    home: fixturePath("home"),
    systemLibrary: fixturePath("syslib"),
    receiptsDir: fixturePath("receipts"),
    sharedDir: fixturePath("shared")
)
let appURL = fixtureRoot.appendingPathComponent("Apps/FakeApp.app")
let result = LeftoverScanner.scan(appURL: appURL, roots: roots)
let foundPaths = Set(result.items.map(\.url.path))

// --- Metadata ---
expect(result.appName == "FakeApp", "app name read from bundle")
expect(result.bundleID == "com.test.fakeapp", "bundle ID read from bundle")

// --- Should be found ---
expect(foundPaths.contains(appURL.path), "the .app bundle itself")
expect(foundPaths.contains(fixturePath("home/Library/Application Support/FakeApp")), "Application Support folder (exact name)")
expect(foundPaths.contains(fixturePath("home/Library/Caches/com.test.fakeapp")), "Caches folder (bundle ID)")
expect(foundPaths.contains(fixturePath("home/Library/Preferences/com.test.fakeapp.plist")), "Preferences plist")
expect(foundPaths.contains(fixturePath("home/Library/Preferences/ByHost/com.test.fakeapp.ABC123.plist")), "ByHost preferences")
expect(foundPaths.contains(fixturePath("home/Library/Saved Application State/com.test.fakeapp.savedState")), "saved application state")
expect(foundPaths.contains(fixturePath("home/Library/Group Containers/TEAMID.com.test.fakeapp")), "group container with team prefix")
expect(foundPaths.contains(fixturePath("home/.fakeapp")), "hidden dotfolder in home")
expect(foundPaths.contains(fixturePath("home/Library/Logs/DiagnosticReports/FakeApp-2026-01-01-000000.ips")), "crash report")
expect(foundPaths.contains(fixturePath("syslib/LaunchDaemons/com.test.fakeapp.helper.plist")), "launch daemon in system Library")
expect(foundPaths.contains(fixturePath("shared/FakeApp")), "folder in Users/Shared")
expect(foundPaths.contains(fixturePath("receipts/com.test.fakeapp.pkg.plist")), "package receipt plist")
expect(foundPaths.contains(fixturePath("receipts/com.test.fakeapp.pkg.bom")), "package receipt bom")
expect(result.receiptIDs == ["com.test.fakeapp.pkg"], "receipt package ID collected once")

// --- Should NOT be found ---
expect(!foundPaths.contains(fixturePath("home/Library/Application Support/OtherApp")), "unrelated app folder not matched")
expect(!foundPaths.contains(fixturePath("home/Library/Preferences/com.test.other.plist")), "unrelated preferences not matched")
expect(!foundPaths.contains(fixturePath("home/Library/Logs/DiagnosticReports/Unrelated-2026-01-01-000000.ips")), "unrelated crash report not matched")
expect(!foundPaths.contains(fixturePath("home/.fakeapprc")), "dotfile with extra suffix not matched")
expect(!foundPaths.contains(fixturePath("home/Library/Caches/fakeapp-extras")), "folder that merely starts with app name not matched")

// --- Selection defaults & sizes ---
expect(result.items.allSatisfy(\.isSelected), "all items selected by default")
expect(result.items.allSatisfy { $0.size > 0 }, "every item has a nonzero size")
expect(result.items.first?.category == "Application", "the app bundle sorts first")

// --- Protection rules ---
func isBlocked(_ path: String, _ bundleID: String?) -> Bool {
    if case .blocked = LeftoverScanner.protection(for: URL(fileURLWithPath: path), bundleID: bundleID) {
        return true
    }
    return false
}
expect(isBlocked("/System/Applications/Mail.app", "com.apple.mail"), "apps in /System are blocked")
expect(isBlocked(Bundle.main.bundlePath, nil), "the running bundle itself is blocked")
expect(!isBlocked("/Applications/SomeVendor.app", "com.vendor.app"), "normal third-party apps are allowed")

try? fm.removeItem(at: fixtureRoot)

if failureCount > 0 {
    print("\n\(failureCount) test(s) FAILED")
    exit(1)
}
print("\nAll tests passed")
