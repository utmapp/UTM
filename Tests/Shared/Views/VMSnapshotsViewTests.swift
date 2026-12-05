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

import SwiftUI
import ViewInspector
import XCTest
@testable import UTM

/// The Snapshots tab offers to run the VM without saving changes whenever the VM could be
/// started that way.
@MainActor
final class VMSnapshotsViewTests: XCTestCase {
    private var storage: TestStorage!
    private var data: UTMData!

    override func setUpWithError() throws {
        try super.setUpWithError()
        storage = try TestStorage()
        data = UTMData()
    }

    override func tearDown() async throws {
        await storage.tearDown(data)
        try await super.tearDown()
    }

    /// A stopped QEMU VM, which can be run without saving changes.
    private func stoppedQemuVM() throws -> VMData {
        let config = UTMQemuConfiguration.testFixture(named: "Snapshots")
        let vm = try UTMQemuVirtualMachine(newForConfiguration: config, destinationUrl: storage.url)
        return VMData(wrapping: vm)
    }

    private func findRunWithoutSaving(for vm: VMData) throws {
        let view = VMSnapshotsView(vm: vm).environmentObject(data!)
        _ = try view.inspect().find(viewWithAccessibilityIdentifier: UTMAccessibilityID.Details.runWithoutSaving)
    }

    func testStoppedVMOffersRunWithoutSaving() throws {
        let vm = try stoppedQemuVM()
        XCTAssertNoThrow(try findRunWithoutSaving(for: vm))
    }

    func testSuspendedVMDoesNotOfferRunWithoutSaving() throws {
        let vm = try stoppedQemuVM()
        vm.registryEntry!.setIsSuspended(true)
        XCTAssertThrowsError(try findRunWithoutSaving(for: vm))
    }

    /// A VM that is not loaded has no backend to ask.
    func testRegistryOnlyVMDoesNotOfferRunWithoutSaving() throws {
        XCTAssertThrowsError(try findRunWithoutSaving(for: VMData(from: .empty)))
    }
}
