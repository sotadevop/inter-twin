import AppKit
import ApplicationServices

/// The macOS permission to move the pointer, click and type.
///
/// Its name depends on the version: Accessibility up to macOS 26, "Device Control and Data Access"
/// from 27.0, and "System & App Protection Override" from 27.3. Since 27.3 it can also be limited to
/// chosen apps, which isn't enough here, because the pointer goes everywhere.
enum ControlPermission {
    enum Status { case granted, limited, missing, needsApp }

    static var status: Status {
        // Started from Terminal, the permission would go to Terminal and everything that runs in it.
        guard Bundle.main.bundleIdentifier != nil else { return .needsApp }
        guard AXIsProcessTrusted() else { return .missing }
        guard isAtLeast(27, 3) else { return .granted }
        // New in macOS 27.3. The names aren't in older SDKs, so their values are written out.
        let everywhere = ["AXTrustedCheckOptionTargetBundleIdentifier": "*"] as CFDictionary
        return AXIsProcessTrustedWithOptions(everywhere) ? .granted : .limited
    }

    /// Explains what to do, and opens the right page of System Settings.
    static func request() {
        let alert = NSAlert()
        alert.messageText = "Let the mouse and keyboard on Windows steer this Mac?"
        alert.informativeText = """
            macOS gives this permission only as a whole: an app that has it can control your Mac and, through other \
            apps, reach your data. InterTwin uses it only to pass on the mouse and keyboard of your paired PC, and only while its pointer is here.

            \(steps)
            """
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let prompt = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(prompt) // puts InterTwin on the list
        if let page = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(page)
        }
    }

    private static var steps: String {
        if isAtLeast(27, 3) {
            return "In \"System & App Protection Override\", add InterTwin with the plus button and choose \"Bypass System Protections\"."
        }
        return "In \"\(isAtLeast(27, 0) ? "Device Control and Data Access" : "Accessibility")\", turn InterTwin on."
    }

    private static func isAtLeast(_ major: Int, _ minor: Int) -> Bool {
        ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: major, minorVersion: minor, patchVersion: 0))
    }
}
