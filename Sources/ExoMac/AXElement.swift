// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 JF Boily

import ApplicationServices

/// Private, but stable for years and used by every macOS window manager: the window-server ID
/// behind an Accessibility window element.
@_silgen_name("_AXUIElementGetWindow")
private func _AXUIElementGetWindow(_ element: AXUIElement, _ windowID: inout CGWindowID) -> AXError

extension AXUIElement {
    var windowID: CGWindowID? {
        var id: CGWindowID = 0
        guard _AXUIElementGetWindow(self, &id) == .success, id != 0 else { return nil }
        return id
    }

    func string(_ attribute: String) -> String? {
        copyAttribute(attribute) as? String
    }

    func bool(_ attribute: String) -> Bool? {
        copyAttribute(attribute) as? Bool
    }

    func elements(_ attribute: String) -> [AXUIElement] {
        copyAttribute(attribute) as? [AXUIElement] ?? []
    }

    func point(_ attribute: String) -> CGPoint? {
        guard let value = axValue(attribute) else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value, .cgPoint, &point) ? point : nil
    }

    func size(_ attribute: String) -> CGSize? {
        guard let value = axValue(attribute) else { return nil }
        var size = CGSize.zero
        return AXValueGetValue(value, .cgSize, &size) ? size : nil
    }

    func isSettable(_ attribute: String) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(self, attribute as CFString, &settable) == .success
            && settable.boolValue
    }

    private func copyAttribute(_ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(self, attribute as CFString, &value) == .success else { return nil }
        return value
    }

    private func axValue(_ attribute: String) -> AXValue? {
        guard let value = copyAttribute(attribute), CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        return unsafeDowncast(value, to: AXValue.self)
    }
}
