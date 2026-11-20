// SPDX-License-Identifier: GPL-2.0-only
// Copyright (C) 2026 BarutSRB — https://github.com/OmniNull/OmniWM

//
// Modified for exowm by JF Boily, 2026-11-20: the private functions are looked up when first
// needed instead of linked, so a macOS without one of them still starts exowm (DESIGN.md §6.4);
// the unused IOHIDEvent declarations are gone. See NOTICE.

import ApplicationServices
import Foundation

typealias SLPSMode = UInt32
let kCPSUserGenerated: SLPSMode = 0x200

/// The private functions, or `nil` for any this macOS doesn't have. Linked directly, a missing one
/// would stop exowm from starting at all ("symbol not found"), with nothing to tell the user why.
enum PrivateFunctions {
    typealias GetWindow = @convention(c) (AXUIElement, UnsafeMutablePointer<CGWindowID>) -> AXError
    typealias GetProcessForPID = @convention(c) (pid_t, UnsafeMutablePointer<ProcessSerialNumber>) -> OSStatus
    typealias SetFrontProcess = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UInt32, SLPSMode) -> OSStatus
    typealias PostEventRecord = @convention(c) (UnsafeMutablePointer<ProcessSerialNumber>, UnsafeMutablePointer<UInt8>) -> OSStatus

    static let getWindow = function("_AXUIElementGetWindow", as: GetWindow.self)
    static let getProcessForPID = function("GetProcessForPID", as: GetProcessForPID.self)
    static let setFrontProcess = function("_SLPSSetFrontProcessWithOptions", in: skyLight, as: SetFrontProcess.self)
    static let postEventRecord = function("SLPSPostEventRecordTo", in: skyLight, as: PostEventRecord.self)

    /// Whether a single window can be focused through SkyLight; without, exowm activates the app and
    /// raises the window instead.
    static var canFocusWindows: Bool {
        getProcessForPID != nil && setFrontProcess != nil && postEventRecord != nil
    }

    nonisolated(unsafe) private static let skyLight = dlopen("/System/Library/PrivateFrameworks/SkyLight.framework/SkyLight", RTLD_LAZY)

    /// RTLD_DEFAULT: the frameworks already loaded, ApplicationServices' among them.
    private static func function<T>(_ name: String, in library: UnsafeMutableRawPointer? = UnsafeMutableRawPointer(bitPattern: -2), as _: T.Type) -> T? {
        guard let library, let symbol = dlsym(library, name) else {
            Log.app.error("this macOS has no \(name, privacy: .public)")
            return nil
        }
        return unsafeBitCast(symbol, to: T.self)
    }
}

/// Whether exowm can tell windows apart on this macOS (DESIGN.md §6.4): without it, it can't
/// manage any.
public var canReadWindowNumbers: Bool {
    PrivateFunctions.getWindow != nil
}

/// A process serial number for `pid`, if this macOS can give one.
private func processSerialNumber(_ pid: pid_t) -> ProcessSerialNumber? {
    var psn = ProcessSerialNumber()
    guard let getProcessForPID = PrivateFunctions.getProcessForPID, getProcessForPID(pid, &psn) == noErr else {
        FallbackFiringRecorder.shared.note(.skylight, "getProcessForPIDFailed")
        return nil
    }
    return psn
}

func getWindowId(from windowRef: AXUIElement) -> CGWindowID? {
    guard let getWindow = PrivateFunctions.getWindow else { return nil }
    var windowId: CGWindowID = 0
    return getWindow(windowRef, &windowId) == .success ? windowId : nil
}

@discardableResult
func performAXAction(_ element: AXUIElement, _ action: CFString, noteKey: String) -> Bool {
    let ok = AXUIElementPerformAction(element, action) == .success
    if !ok { FallbackFiringRecorder.shared.note(.ax, noteKey) }
    return ok
}

enum KeyWindowEventRecord {
    private static let bufferSize = 0x100
    private static let declaredLength: UInt8 = 0xF8
    private static let declaredLengthOffset = 0x04
    private static let eventTypeOffset = 0x08
    private static let mouseDown: UInt8 = 0x01
    private static let mouseUp: UInt8 = 0x02
    private static let windowLocationOffset = 0x20
    private static let keyWindowFlagOffset = 0x3A
    private static let keyWindowFlag: UInt8 = 0x10
    private static let windowIdOffset = 0x3C
    private static let farOffContentLocation = CGPoint(x: 300_000, y: 300_000)

    static func pressAndRelease(windowId: UInt32) -> [[UInt8]] {
        [make(windowId: windowId, eventType: mouseDown), make(windowId: windowId, eventType: mouseUp)]
    }

    private static func make(windowId: UInt32, eventType: UInt8) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: bufferSize)
        bytes[declaredLengthOffset] = declaredLength
        bytes[eventTypeOffset] = eventType
        bytes[keyWindowFlagOffset] = keyWindowFlag
        encode(farOffContentLocation, in: &bytes, at: windowLocationOffset)
        encode(windowId, in: &bytes, at: windowIdOffset)
        return bytes
    }

    private static func encode<Value>(_ value: Value, in bytes: inout [UInt8], at offset: Int) {
        encodeWindowFocusEventValue(value, in: &bytes, at: offset)
    }
}

enum SameAppFocusHandoffEventRecord {
    private static let bufferSize = 0x100
    private static let declaredLength: UInt8 = 0xF8
    private static let declaredLengthOffset = 0x04
    private static let eventTypeOffset = 0x08
    private static let eventType: UInt8 = 0x0D
    private static let windowIdOffset = 0x3C
    private static let activationStateOffset = 0x8A
    private static let activated: UInt8 = 0x01
    private static let deactivated: UInt8 = 0x02

    static func activate(windowId: UInt32) -> [UInt8] {
        make(windowId: windowId, state: activated)
    }

    static func deactivate(windowId: UInt32) -> [UInt8] {
        make(windowId: windowId, state: deactivated)
    }

    private static func make(windowId: UInt32, state: UInt8) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: bufferSize)
        bytes[declaredLengthOffset] = declaredLength
        bytes[eventTypeOffset] = eventType
        bytes[activationStateOffset] = state
        encodeWindowFocusEventValue(windowId, in: &bytes, at: windowIdOffset)
        return bytes
    }
}

private func encodeWindowFocusEventValue<Value>(
    _ value: Value,
    in bytes: inout [UInt8],
    at offset: Int
) {
    withUnsafeBytes(of: value) { encodedValue in
        for index in encodedValue.indices {
            bytes[offset + index] = encodedValue[index]
        }
    }
}

@discardableResult
func makeKeyWindow(psn: inout ProcessSerialNumber, windowId: UInt32) -> Bool {
    var succeeded = true
    for var eventBytes in KeyWindowEventRecord.pressAndRelease(windowId: windowId) {
        let status = PrivateFunctions.postEventRecord?(&psn, &eventBytes) ?? -1
        if status != noErr {
            succeeded = false
            FallbackFiringRecorder.shared.note(.skylight, "postEventRecordFailed")
        }
    }
    return succeeded
}

func focusWindow(pid: pid_t, windowId: UInt32, windowRef _: AXUIElement) {
    guard var psn = processSerialNumber(pid) else { return }

    if PrivateFunctions.setFrontProcess?(&psn, windowId, kCPSUserGenerated) != noErr {
        FallbackFiringRecorder.shared.note(.skylight, "setFrontProcessFailed")
    }
    makeKeyWindow(psn: &psn, windowId: windowId)
}

@discardableResult
func deactivateSameAppWindow(pid: pid_t, windowId: UInt32) -> Bool {
    guard var psn = processSerialNumber(pid) else { return false }
    var eventBytes = SameAppFocusHandoffEventRecord.deactivate(windowId: windowId)
    let succeeded = PrivateFunctions.postEventRecord?(&psn, &eventBytes) == noErr
    if !succeeded {
        FallbackFiringRecorder.shared.note(.skylight, "postFocusHandoffDeactivateFailed")
    }
    return succeeded
}

@discardableResult
func activateAndFocusSameAppWindow(
    pid: pid_t,
    windowId: UInt32,
    windowRef _: AXUIElement
) -> Bool {
    guard var psn = processSerialNumber(pid) else { return false }

    var eventBytes = SameAppFocusHandoffEventRecord.activate(windowId: windowId)
    var succeeded = PrivateFunctions.postEventRecord?(&psn, &eventBytes) == noErr
    if !succeeded {
        FallbackFiringRecorder.shared.note(.skylight, "postFocusHandoffActivateFailed")
    }
    if PrivateFunctions.setFrontProcess?(&psn, windowId, kCPSUserGenerated) != noErr {
        succeeded = false
        FallbackFiringRecorder.shared.note(.skylight, "setFrontProcessFailed")
    }
    return makeKeyWindow(psn: &psn, windowId: windowId) && succeeded
}
