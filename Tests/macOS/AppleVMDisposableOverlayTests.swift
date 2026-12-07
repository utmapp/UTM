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
import XCTest
@testable import UTM

/// The directory that holds an Apple VM's changes while it runs without saving them, in the
/// folder chosen for it (#7997).
final class AppleVMDisposableOverlayTests: XCTestCase {
    private var folder: URL!
    private let id = UUID()

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("AppleVMDisposableOverlayTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    func testDirectoryIsCreatedInTheFolder() throws {
        let url = try UTMAppleVirtualMachine.createDisposableOverlayDirectory(in: folder, for: id)
        XCTAssertEqual(url.deletingLastPathComponent().path, folder.path)
        XCTAssertEqual(url.lastPathComponent, "disposable-\(id.uuidString)")
        var isDirectory: ObjCBool = false
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue)
    }

    /// The changes of a run that did not stop cleanly are not kept for the next one.
    func testLeftoverDirectoryIsReplaced() throws {
        let leftover = folder.appendingPathComponent("disposable-\(id.uuidString)")
        try FileManager.default.createDirectory(at: leftover, withIntermediateDirectories: false)
        try Data().write(to: leftover.appendingPathComponent("drive.asif"))
        let url = try UTMAppleVirtualMachine.createDisposableOverlayDirectory(in: folder, for: id)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: url.path), [])
    }

    /// A folder on a disk that is not connected
    func testMissingFolderIsReported() throws {
        let missing = folder.appendingPathComponent("missing")
        XCTAssertThrowsError(try UTMAppleVirtualMachine.createDisposableOverlayDirectory(in: missing, for: id)) { error in
            guard case .disposableOverlayDirectoryNotFound(let url) = error as? UTMAppleVirtualMachineError else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(url, missing)
        }
    }

    func testReadOnlyFolderIsReported() throws {
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
        XCTAssertThrowsError(try UTMAppleVirtualMachine.createDisposableOverlayDirectory(in: folder, for: id)) { error in
            guard case .disposableOverlayDirectoryNotWritable(let url) = error as? UTMAppleVirtualMachineError else {
                return XCTFail("unexpected error \(error)")
            }
            XCTAssertEqual(url, folder)
        }
    }
}
#endif
