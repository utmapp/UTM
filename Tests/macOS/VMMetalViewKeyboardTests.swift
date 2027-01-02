//
// Copyright © 2026 Turing Software, LLC. All rights reserved.
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.
//

import XCTest
import Carbon.HIToolbox
@testable import UTM

/// While a key is held, macOS sends repeated key-down events. A guest on QEMU's PS/2
/// keyboard (DOS, Windows 9x/XP) gets no repeat unless these reach it as more presses,
/// because QEMU's PS/2 keyboard has no typematic repeat of its own.
@MainActor
final class VMMetalViewKeyboardTests: XCTestCase {
    private final class RecordingInputDelegate: VMMetalViewInputDelegate {
        var keyDowns: [Int] = []
        var keyUps: [Int] = []

        var shouldUseCmdOptForCapture: Bool { false }
        func mouseMove(absolutePoint: CGPoint, buttonMask: CSInputButton) {}
        func mouseMove(relativePoint: CGPoint, buttonMask: CSInputButton) {}
        func mouseDown(button: CSInputButton, mask: CSInputButton) {}
        func mouseUp(button: CSInputButton, mask: CSInputButton) {}
        func mouseScroll(dy: CGFloat, buttonMask: CSInputButton) {}
        func keyDown(scanCode: Int) { keyDowns.append(scanCode) }
        func keyUp(scanCode: Int) { keyUps.append(scanCode) }
        func syncCapsLock(with modifier: NSEvent.ModifierFlags?) {}
        func captureMouse() {}
        func releaseMouse() {}
        func didUseNumericPad() {}
    }

    private func keyEvent(_ type: NSEvent.EventType, keyCode: Int, isARepeat: Bool = false) -> NSEvent {
        NSEvent.keyEvent(with: type,
                         location: .zero,
                         modifierFlags: [],
                         timestamp: ProcessInfo.processInfo.systemUptime,
                         windowNumber: 0,
                         context: nil,
                         characters: "a",
                         charactersIgnoringModifiers: "a",
                         isARepeat: isARepeat,
                         keyCode: UInt16(keyCode))!
    }

    func testHeldKeyRepeatsReachTheGuest() {
        let view = VMMetalView(frame: .zero, device: nil)
        let delegate = RecordingInputDelegate()
        view.inputDelegate = delegate
        let scanCodeA = Int(KeyCodeMap.keyCodeToScanCodes[kVK_ANSI_A]!.down)

        view.keyDown(with: keyEvent(.keyDown, keyCode: kVK_ANSI_A))
        for _ in 0..<3 {
            view.keyDown(with: keyEvent(.keyDown, keyCode: kVK_ANSI_A, isARepeat: true))
        }
        view.keyUp(with: keyEvent(.keyUp, keyCode: kVK_ANSI_A))

        XCTAssertEqual(delegate.keyDowns, Array(repeating: scanCodeA, count: 4),
                       "the first press and each of the 3 repeats should be sent as a press")
        XCTAssertEqual(delegate.keyUps, [scanCodeA])
    }

    /// An event the way remote desktop apps post text: key code 0, which is also the A key.
    private func textEvent(_ text: String, modifiers: CGEventFlags = [], senderPID: Int64 = 1) -> NSEvent {
        let event = CGEvent(keyboardEventSource: nil, virtualKey: 0, keyDown: true)!
        let characters = Array(text.utf16)
        event.keyboardSetUnicodeString(stringLength: characters.count, unicodeString: characters)
        event.flags = modifiers
        event.setIntegerValueField(.eventSourceUnixProcessID, value: senderPID)
        return NSEvent(cgEvent: event)!
    }

    private func scanCode(_ keyCode: Int) -> Int {
        Int(KeyCodeMap.keyCodeToScanCodes[keyCode]!.down)
    }

    private func typed(_ events: NSEvent...) -> RecordingInputDelegate {
        let view = VMMetalView(frame: .zero, device: nil)
        let delegate = RecordingInputDelegate()
        view.inputDelegate = delegate
        events.forEach { view.keyDown(with: $0) }
        return delegate
    }

    func testTextWithoutKeyCodeTypesItsOwnKeyAndReleasesIt() {
        let delegate = typed(textEvent("h"), textEvent("5"))
        XCTAssertEqual(delegate.keyDowns, [scanCode(kVK_ANSI_H), scanCode(kVK_ANSI_5)])
        XCTAssertEqual(delegate.keyUps, delegate.keyDowns)
    }

    func testUppercaseTextHoldsShift() {
        for text in ["H", "A"] {
            let key = scanCode(text == "H" ? kVK_ANSI_H : kVK_ANSI_A)
            let delegate = typed(textEvent(text))
            XCTAssertEqual(delegate.keyDowns, [scanCode(kVK_Shift), key])
            XCTAssertEqual(delegate.keyUps, [key, scanCode(kVK_Shift)])
        }
    }

    func testTextHoldsOptionEvenIfItIsSwappedWithCommand() {
        let setting = "IsCmdOptSwapped"
        let oldValue = UserDefaults.standard.object(forKey: setting)
        defer { UserDefaults.standard.set(oldValue, forKey: setting) }
        for isSwapped in [false, true] {
            UserDefaults.standard.set(isSwapped, forKey: setting)
            let delegate = typed(textEvent("©"))
            XCTAssertEqual(delegate.keyDowns, [scanCode(kVK_Option), scanCode(kVK_ANSI_G)])
            XCTAssertEqual(delegate.keyUps, [scanCode(kVK_ANSI_G), scanCode(kVK_Option)])
        }
    }

    func testTextWithSeveralCharactersAndControlKeys() {
        let delegate = typed(textEvent("hi\n"), textEvent("\u{7F}"))
        XCTAssertEqual(delegate.keyDowns, [kVK_ANSI_H, kVK_ANSI_I, kVK_Return, kVK_Delete].map(scanCode))
        XCTAssertEqual(delegate.keyUps, delegate.keyDowns)
    }

    func testTextNoKeyCanTypeIsNotTypedAsA() {
        XCTAssertEqual(typed(textEvent("😀")).keyDowns, [])
    }

    func testRealAKeyIsUnchanged() {
        let key = scanCode(kVK_ANSI_A)
        let real = typed(textEvent("h", senderPID: 0))
        XCTAssertEqual(real.keyDowns, [key], "an event from a keyboard is always the key it names")
        XCTAssertEqual(typed(textEvent("a")).keyDowns, [key])
        XCTAssertEqual(typed(textEvent("\u{1}", modifiers: .maskControl)).keyDowns, [key])
    }
}
