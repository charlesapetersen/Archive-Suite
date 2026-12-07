// Compiled and run through tart exec. This probe reads the guest's AX tree.
import AppKit
import ApplicationServices
import Foundation

guard CommandLine.arguments.count == 2 else { exit(2) }
let name = CommandLine.arguments[1]
let workspace = NSWorkspace.shared
let frontmost = workspace.frontmostApplication
let target = workspace.runningApplications.first { $0.localizedName == name ||
    $0.executableURL?.lastPathComponent == name }

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}

var budget = 180
func summary(_ element: AXUIElement, depth: Int) -> [String: Any] {
    budget -= 1
    var result: [String: Any] = [:]
    for key in ["AXRole", "AXSubrole", "AXTitle", "AXDescription", "AXIdentifier", "AXValue",
                "AXSelected", "AXEnabled"] {
        switch attribute(element, key) {
        case let value as String where !value.isEmpty:
            result[key] = String(value.prefix(240))
        case let value as NSNumber:
            result[key] = value
        default:
            break
        }
    }
    if depth == 0 || result["AXRole"] as? String == "AXWindow" {
        var point = CGPoint.zero
        var size = CGSize.zero
        if let position = attribute(element, "AXPosition"), let dimensions = attribute(element, "AXSize"),
           CFGetTypeID(position) == AXValueGetTypeID(), CFGetTypeID(dimensions) == AXValueGetTypeID(),
           AXValueGetValue(position as! AXValue, .cgPoint, &point),
           AXValueGetValue(dimensions as! AXValue, .cgSize, &size) {
            result["frame"] = [point.x, point.y, size.width, size.height]
        }
    }
    if depth < 8, let children = attribute(element, "AXChildren") as? [AXUIElement] {
        var captured: [[String: Any]] = []
        for child in children.prefix(36) where budget > 0 {
            captured.append(summary(child, depth: depth + 1))
        }
        if !captured.isEmpty { result["children"] = captured }
        if captured.count < children.count { result["omittedChildren"] = children.count - captured.count }
    }
    return result
}

var result: [String: Any] = [
    "frontmost": frontmost?.localizedName ?? "?",
    "trusted": AXIsProcessTrusted(),
    "windowsStatus": AXError.invalidUIElement.rawValue,
    "windows": [],
]
if let target {
    result["pid"] = target.processIdentifier
    result["targetIsFrontmost"] = target.processIdentifier == frontmost?.processIdentifier
    let app = AXUIElementCreateApplication(target.processIdentifier)
    AXUIElementSetMessagingTimeout(app, 0.5)
    if let focus = attribute(app, "AXFocusedUIElement"), CFGetTypeID(focus) == AXUIElementGetTypeID() {
        result["focus"] = summary(focus as! AXUIElement, depth: 8)
    }
    var windows: CFTypeRef?
    result["windowsStatus"] = AXUIElementCopyAttributeValue(app, "AXWindows" as CFString, &windows).rawValue
    if let windows = windows as? [AXUIElement] {
        result["windows"] = windows.prefix(8).map { window -> [String: Any] in
            budget = 180
            return summary(window, depth: 0)
        }
    }
}
let data = try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
