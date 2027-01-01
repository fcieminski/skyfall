import ApplicationServices
import CoreGraphics
import Foundation
import Testing

@testable import SkyfallCore

private func axPointValue(_ x: Double, _ y: Double) -> CFTypeRef {
    var point = CGPoint(x: x, y: y)
    return AXValueCreate(.cgPoint, &point)!
}

private func axSizeValue(_ width: Double, _ height: Double) -> CFTypeRef {
    var size = CGSize(width: width, height: height)
    return AXValueCreate(.cgSize, &size)!
}

@Suite
struct AXWalkAndElementIdsTests {
    @Test
    func elementIdsReturns51StableSingleLetterIdsWithoutLowercaseN() {
        let first = elementIds()
        let second = elementIds()
        #expect(first.count == maxModelIds)
        #expect(first.first == "A")
        #expect(first[25] == "Z")
        #expect(first[26] == "a")
        #expect(first.last == "z")
        #expect(!first.contains("n"))
        #expect(first == second)
    }

    @Test("Attributes are not asked for one by one when the app hangs or the element is gone")
    func noSingleReadsWithoutAnAnswer() {
        #expect(!mayAnswerSingly(after: .cannotComplete))
        #expect(!mayAnswerSingly(after: .invalidUIElement))
        for error in [AXError.success, .failure, .illegalArgument, .attributeUnsupported, .notImplemented] {
            #expect(mayAnswerSingly(after: error))
        }
    }

    @Test
    func readElementFromAttrsExtractsButtonAndSwitchState() {
        let attrs: [String: CFTypeRef] = [
            "AXRole": "AXCheckBox" as CFString,
            "AXTitle": "  Auto-update\nnow  " as CFString,
            "AXEnabled": kCFBooleanTrue,
            "AXValue": NSNumber(value: 1),
            "AXPosition": axPointValue(20, 40),
            "AXSize": axSizeValue(120, 24),
        ]
        let raw = readElement(attrs: attrs)
        #expect(raw?.role == "AXCheckBox")
        #expect(raw?.label == "Auto-update now")
        #expect(raw?.enabled == true)
        #expect(raw?.on == true)
        #expect(raw?.position?.x == 20)
        #expect(raw?.size?.width == 120)
    }

    @Test
    func readElementFromAttrsRejectsZeroSizeAndRedactsPasswordValue() {
        let hidden: [String: CFTypeRef] = [
            "AXRole": "AXMenuItem" as CFString,
            "AXTitle": "Quit" as CFString,
            "AXPosition": axPointValue(0, 0),
            "AXSize": axSizeValue(0, 0),
        ]
        #expect(readElement(attrs: hidden) == nil)

        let password: [String: CFTypeRef] = [
            "AXRole": "AXTextField" as CFString,
            "AXSubrole": "AXSecureTextField" as CFString,
            "AXValue": "super-secret" as CFString,
            "AXPosition": axPointValue(10, 10),
            "AXSize": axSizeValue(200, 28),
        ]
        let raw = readElement(attrs: password)
        #expect(raw?.label == "Password")
    }

    @Test("The help tag of a control with a name is kept beside it; alone it is the name")
    func readElementKeepsTheHelpTag() {
        func read(title: String?, help: String?, secure: Bool = false) -> RawElement? {
            var attrs: [String: CFTypeRef] = [
                "AXRole": (secure ? "AXTextField" : "AXButton") as CFString,
                "AXPosition": axPointValue(10, 10),
                "AXSize": axSizeValue(40, 24),
            ]
            if secure { attrs["AXSubrole"] = "AXSecureTextField" as CFString }
            if let title { attrs["AXTitle"] = title as CFString }
            if let help { attrs["AXHelp"] = help as CFString }
            return readElement(attrs: attrs)
        }
        let named = read(title: "Share", help: "Send this page to someone")
        #expect(named?.label == "Share" && named?.help == "Send this page to someone")
        let unnamed = read(title: nil, help: "Send this page to someone")
        #expect(unnamed?.label == "Send this page to someone" && unnamed?.help == nil)
        #expect(read(title: "Share", help: nil)?.help == nil)
        #expect(read(title: "Share", help: "  ")?.help == nil)
        // Nothing beside a password field goes to the prompt.
        let secret = read(title: "Password", help: "At least 12 characters", secure: true)
        #expect(secret?.label == "Password" && secret?.help == nil)
    }
}
