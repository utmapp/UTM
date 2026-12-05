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

/// Flows through the library, the wizard and the settings sheet on iOS, without starting a VM.
final class VMLibraryFlowTests: UTMUITestCase {
    private let vmName = "UI Test VM"

    func testCreatingAVmThroughTheWizardShowsItInTheLibraryAndItsDetails() {
        createVM(named: vmName)
        // the new VM's details (f7c38dc5 crashed here)
        XCTAssertTrue(app.staticTexts["Architecture"].firstMatch.waitForExistence(timeout: 10))
        backToLibrary()
        element(UTMAccessibilityID.Library.card(named: vmName), timeout: 30).tap()
        element(UTMAccessibilityID.Details.delete).tap()
        dialogButton("Delete").tap()
        backToLibrary()
        let card = app.descendants(matching: .any).matching(identifier: UTMAccessibilityID.Library.card(named: vmName)).firstMatch
        XCTAssertTrue(card.waitForNonExistence(timeout: 30), "the VM is still listed after deletion")
    }

    /// Running without saving changes is offered in the Snapshots tab (`VMSnapshotsViewTests`)
    /// on iOS 26 and later, and in the context menu before the tab is available.
    func testContextMenuOffersRunWithoutSavingOnlyWithoutSnapshotsTab() {
        let hasSnapshotsTab = ProcessInfo.processInfo.isOperatingSystemAtLeast(OperatingSystemVersion(majorVersion: 26, minorVersion: 0, patchVersion: 0))
        createVM(named: vmName)
        backToLibrary()
        element(UTMAccessibilityID.Library.card(named: vmName), timeout: 30).press(forDuration: 1.0)
        // the row has a Run button of its own, so wait for an item only the menu has
        XCTAssertTrue(app.buttons["Install Windows Guest Tools…"].firstMatch.waitForExistence(timeout: 10), "the context menu did not open")
        XCTAssertEqual(app.buttons["Run without saving changes"].exists, !hasSnapshotsTab, "the context menu should offer it only without a Snapshots tab")
    }

    /// A failed create reports its error (dfb8fdb5): here a second VM with the same name.
    func testCreatingAVmWithAnExistingNameShowsAnError() {
        createVM(named: vmName)
        backToLibrary()
        element(UTMAccessibilityID.Library.card(named: vmName), timeout: 30)
        saveVM(named: vmName)
        let message = app.staticTexts["An existing virtual machine already exists with this name."].firstMatch
        XCTAssertTrue(message.waitForExistence(timeout: 30), "no error was shown for the duplicate name")
        dialogButton("OK").tap()
    }

    /// The Emulate choice does not depend on JIT being available at launch (87f47e24).
    func testWizardOffersEmulation() {
        element(UTMAccessibilityID.Library.newVM).tap()
        XCTAssertTrue(element(UTMAccessibilityID.Wizard.emulate).isEnabled)
        element(UTMAccessibilityID.Wizard.cancel).tap()
    }

    /// The settings sheet's Save and Cancel are reachable.
    func testSettingsSaveAndCancelAreReachable() {
        createVM(named: vmName)
        element(UTMAccessibilityID.Details.edit).tap()
        let save = element(UTMAccessibilityID.Settings.save)
        let cancel = element(UTMAccessibilityID.Settings.cancel)
        XCTAssertTrue(save.isHittable)
        XCTAssertTrue(cancel.isHittable)
        cancel.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 10))
    }

    /// The details show the VM's size again after the settings changed its files (#7923):
    /// the size was computed only when the VM was selected, so a new or compressed drive
    /// was not counted until another VM was selected and then this one again.
    func testDetailsSizeUpdatesAfterTheSettingsAddADrive() {
        createVM(named: vmName)
        let size = element(UTMAccessibilityID.Details.size)
        let zero = ByteCountFormatter.string(fromByteCount: 0, countStyle: .binary)
        XCTAssertTrue(waitForText(of: size, toDifferFrom: zero), "the size was never computed")
        let before = text(of: size)
        element(UTMAccessibilityID.Details.edit).tap()
        element(UTMAccessibilityID.Settings.newDrive).tap()
        element(UTMAccessibilityID.Drive.create).tap()
        let save = element(UTMAccessibilityID.Settings.save)
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 30), "the settings did not close")
        XCTAssertTrue(waitForText(of: size, toDifferFrom: before), "the size is still \(before) after a drive was added")
    }

    private func text(of element: XCUIElement) -> String {
        if let value = element.value as? String, !value.isEmpty {
            return value
        }
        return element.label
    }

    private func waitForText(of element: XCUIElement, toDifferFrom text: String, timeout: TimeInterval = 15) -> Bool {
        let changed = NSPredicate { _, _ in self.text(of: element) != text }
        return XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: changed, object: nil)], timeout: timeout) == .completed
    }

    /// A huge drive size does not crash the app (8c18e750).
    func testHugeDriveSizeDoesNotCrash() {
        createVM(named: vmName)
        element(UTMAccessibilityID.Details.edit).tap()
        element(UTMAccessibilityID.Settings.newDrive).tap()
        // SwiftUI gives the field's label the same identifier, so ask for the text field
        let field = app.textFields.matching(identifier: UTMAccessibilityID.Drive.size).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 10), "the size field did not appear")
        field.tap()
        field.typeText("99999999999999999999")
        // the number pad has no Return key: moving to the unit button commits the value
        element(UTMAccessibilityID.Drive.sizeUnit).tap()
        XCTAssertEqual(app.state, .runningForeground)
        element(UTMAccessibilityID.Drive.cancel).tap()
        XCTAssertTrue(field.waitForNonExistence(timeout: 10), "the new drive sheet did not close")
        element(UTMAccessibilityID.Settings.cancel).tap()
    }
}
