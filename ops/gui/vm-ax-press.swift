// vm-ax-press.swift — run INSIDE the GUI VM through `tart exec`: open a disclosure by accessibility action alone.
//
// XCUITest's click() posts a mouse event at an element's frame, so it cannot show whether assistive technology
// (VoiceOver, Switch Control) can operate a control. This probe uses the Accessibility API the way they do. It
// borrows the guest agent's Accessibility grant (see vm-seed-accessibility.sh), which an XCUITest runner lacks.
// It finds the control, lists its actions and writable attributes, tries AXPress and then a writable AXValue or
// AXExpanded, and after each attempt looks for the identifiers the control should reveal. Read-only otherwise.
//
// USAGE:  swift vm-ax-press.swift <process name> <target identifier or title> <revealed identifier>...
//         The target is matched on AXIdentifier, then AXTitle or AXDescription. When the match itself is not
//         actionable, the probe also tries its parent and that parent's AXDisclosureTriangle children.
// Prints JSON; exit 0 if a revealed identifier appeared, 1 if none did, 2 on a usage or lookup error.
// Written for W50.rc2-notes-s217-verify (S-217); used again for S-235, which added each candidate's frame.
import AppKit
import ApplicationServices
import Foundation

let arguments = CommandLine.arguments
guard arguments.count >= 4 else {
    FileHandle.standardError.write(Data("usage: vm-ax-press.swift <process> <target> <revealed>...\n".utf8))
    exit(2)
}
let name = arguments[1]
let target = arguments[2]
let revealed = Array(arguments[3...])

func attribute(_ element: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    return AXUIElementCopyAttributeValue(element, key as CFString, &value) == .success ? value : nil
}
func string(_ element: AXUIElement, _ key: String) -> String { attribute(element, key) as? String ?? "" }
func children(_ element: AXUIElement) -> [AXUIElement] { attribute(element, "AXChildren") as? [AXUIElement] ?? [] }

func walk(_ element: AXUIElement, depth: Int = 0, _ visit: (AXUIElement) -> Bool) -> Bool {
    if visit(element) { return true }
    guard depth < 30 else { return false }
    for child in children(element) where walk(child, depth: depth + 1, visit) { return true }
    return false
}

func describe(_ element: AXUIElement) -> [String: Any] {
    var actions: CFArray?
    AXUIElementCopyActionNames(element, &actions)
    var settable: [String] = []
    for key in ["AXValue", "AXExpanded", "AXDisclosing"] {
        var flag = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, key as CFString, &flag) == .success, flag.boolValue {
            settable.append(key)
        }
    }
    var result: [String: Any] = ["role": string(element, "AXRole"), "subrole": string(element, "AXSubrole"),
                                 "title": string(element, "AXTitle"), "identifier": string(element, "AXIdentifier"),
                                 "description": string(element, "AXDescription"),
                                 "actions": (actions as? [String]) ?? [], "settable": settable]
    if let value = attribute(element, "AXValue") { result["value"] = "\(value)" }
    // The frame, as VoiceOver's cursor draws it (S-235: does it cover the drawn control?).
    var point = CGPoint.zero, size = CGSize.zero
    if let position = attribute(element, "AXPosition"), CFGetTypeID(position) == AXValueGetTypeID(),
       AXValueGetValue(position as! AXValue, .cgPoint, &point),
       let extent = attribute(element, "AXSize"), CFGetTypeID(extent) == AXValueGetTypeID(),
       AXValueGetValue(extent as! AXValue, .cgSize, &size) {
        result["frame"] = [point.x, point.y, size.width, size.height].map { Double($0) }
    }
    return result
}

guard let process = NSWorkspace.shared.runningApplications.first(where: {
    $0.localizedName == name || $0.executableURL?.lastPathComponent == name
}) else { print("{\"error\": \"no running process named \(name)\"}"); exit(2) }
let app = AXUIElementCreateApplication(process.processIdentifier)
AXUIElementSetMessagingTimeout(app, 2)
var report: [String: Any] = ["trusted": AXIsProcessTrusted(), "process": name, "target": target]

func windows() -> [AXUIElement] { attribute(app, "AXWindows") as? [AXUIElement] ?? [] }
func found(_ identifier: String) -> Bool {
    windows().contains { window in walk(window) { string($0, "AXIdentifier") == identifier } }
}

var match: AXUIElement?
for window in windows() where match == nil {
    _ = walk(window) { element in
        if string(element, "AXIdentifier") == target { match = element; return true }
        return false
    }
}
for window in windows() where match == nil {
    _ = walk(window) { element in
        if string(element, "AXTitle") == target || string(element, "AXDescription") == target
            || (string(element, "AXRole") == "AXStaticText" && string(element, "AXValue") == target) {
            match = element; return true
        }
        return false
    }
}
guard let match else {
    report["error"] = "target not found"
    report["windows"] = windows().map { string($0, "AXTitle") }
    let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
    print(String(decoding: data, as: UTF8.self)); exit(2)
}

// The match, its parent, and the parent's disclosure triangles (a DisclosureGroup's label is a sibling of them).
var candidates = [match]
if let parent = attribute(match, "AXParent"), CFGetTypeID(parent) == AXUIElementGetTypeID() {
    let parent = parent as! AXUIElement
    candidates.append(parent)
    candidates += children(parent).filter { string($0, "AXRole") == "AXDisclosureTriangle" && $0 != match }
}
report["candidates"] = candidates.map(describe)
report["revealedBefore"] = revealed.filter(found)

var attempts: [[String: Any]] = []
var opened = false
for (index, element) in candidates.enumerated() where !opened {
    var tries: [(String, () -> AXError)] = []
    var actions: CFArray?
    AXUIElementCopyActionNames(element, &actions)
    if ((actions as? [String]) ?? []).contains("AXPress") {
        tries.append(("AXPress", { AXUIElementPerformAction(element, "AXPress" as CFString) }))
    }
    for key in ["AXExpanded", "AXDisclosing", "AXValue"] {
        var flag = DarwinBoolean(false)
        if AXUIElementIsAttributeSettable(element, key as CFString, &flag) == .success, flag.boolValue {
            tries.append(("set \(key)", { AXUIElementSetAttributeValue(element, key as CFString, kCFBooleanTrue) }))
        }
    }
    for (label, run) in tries where !opened {
        let status = run()
        Thread.sleep(forTimeInterval: 1.5)
        let now = revealed.filter(found)
        opened = !now.isEmpty
        attempts.append(["candidate": index, "attempt": label, "status": status.rawValue, "revealed": now])
    }
}
report["attempts"] = attempts
report["opened"] = opened
let data = try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
print(String(decoding: data, as: UTF8.self))
exit(opened ? 0 : 1)
