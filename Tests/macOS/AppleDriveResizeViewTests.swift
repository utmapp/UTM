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

#if os(macOS)
import SwiftUI
import XCTest
@testable import UTM

/// The popover that asks for the new size of an Apple Virtualization drive.
@available(macOS 14, *)
@MainActor
final class AppleDriveResizeViewTests: XCTestCase {
    private var storage: TestStorage!
    private var data: UTMData!
    private var window: NSWindow?
    private var proposedSizeMib = 0

    override func setUp() async throws {
        try await super.setUp()
        storage = try TestStorage()
        data = UTMData()
    }

    override func tearDown() async throws {
        window?.close()
        window = nil
        await storage?.tearDown(data)
        data = nil
        try await super.tearDown()
    }

    private func show(_ imageURL: URL) {
        let size = Binding(get: { self.proposedSizeMib }, set: { self.proposedSizeMib = $0 })
        let view = AppleDriveResizeView(imageURL: imageURL, proposedSizeMib: size, onConfirm: {}).environmentObject(data!)
        let window = NSWindow(contentViewController: NSHostingController(rootView: view))
        window.isReleasedWhenClosed = false
        window.orderFront(nil)
        self.window = window
    }

    private func makeImage(in directory: URL) throws -> URL {
        let image = directory.appendingPathComponent("raw.img")
        XCTAssertTrue(FileManager.default.createFile(atPath: image.path, contents: nil))
        let file = try FileHandle(forWritingTo: image)
        try file.truncate(atOffset: 64 * 1024 * 1024)
        try file.close()
        return image
    }

    private func wait(for condition: () -> Bool) async throws {
        let deadline = Date(timeIntervalSinceNow: 10)
        while !condition(), Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    /// An image that cannot be read is reported instead of crashing (#8300).
    func testUnreadableImageShowsAnError() async throws {
        show(storage.url.appendingPathComponent("missing.img"))
        try await wait { data.alertItem != nil }
        XCTAssertNotNil(data.alertItem, "no error was shown for an image that cannot be read")
        XCTAssertEqual(proposedSizeMib, 0)
    }

    func testReadableImageProposesItsSize() async throws {
        let image = try makeImage(in: storage.url)
        show(image)
        try await wait { proposedSizeMib != 0 || data.alertItem != nil }
        XCTAssertNil(data.alertItem)
        XCTAssertEqual(proposedSizeMib, 64)
    }

    func testResizeGrowsTheImage() throws {
        let image = try makeImage(in: storage.url)
        try data.resizeAppleDrive(for: image, sizeInMib: 128)
        XCTAssertEqual(try data.appleDriveInfo(for: image).size, 128 * 1024 * 1024)
    }

    func testReadOnlyImageIsNotWritable() throws {
        let image = try makeImage(in: storage.url)
        XCTAssertTrue(data.isAppleDriveWritable(image))
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: image.path)
        XCTAssertFalse(data.isAppleDriveWritable(image))
    }

    func testImageInUseByAnotherVMIsNotResized() async throws {
        let image = try makeImage(in: storage.url)
        var drive = UTMQemuConfigurationDrive(forArchitecture: .aarch64, target: QEMUTarget_aarch64.virt, isExternal: true)
        drive.imageURL = image
        let vm = try await data.create(config: UTMQemuConfiguration.testFixture(named: "Other", drives: [drive]))
        for state in [UTMVirtualMachineState.started, .paused] {
            vm.state = state
            XCTAssertThrowsError(try data.resizeAppleDrive(for: image, sizeInMib: 128), "\(state)")
        }
        XCTAssertEqual(try data.appleDriveInfo(for: image).size, 64 * 1024 * 1024)
        vm.state = .stopped
        try data.resizeAppleDrive(for: image, sizeInMib: 128)
        XCTAssertEqual(try data.appleDriveInfo(for: image).size, 128 * 1024 * 1024)
    }

    /// The layers of an image in the bundle of another VM may be there but not visible.
    func testImageInUnreadableBundleIsNotResized() throws {
        let directory = storage.url.appendingPathComponent("Other.UTM/Data", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let image = try makeImage(in: directory)
        try FileManager.default.setAttributes([.posixPermissions: 0o300], ofItemAtPath: directory.path)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        }
        XCTAssertThrowsError(try data.resizeAppleDrive(for: image, sizeInMib: 128))
        XCTAssertEqual(try data.appleDriveInfo(for: image).size, 64 * 1024 * 1024)
    }
}
#endif
