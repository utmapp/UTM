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
import Virtualization
import XCTest
@testable import UTM

/// What an Apple Virtualization VM writes to its registry entry when its configuration is saved.
@MainActor
final class AppleVMRegistryTests: XCTestCase {
    private var packageDirectory: URL!
    private var vm: UTMAppleVirtualMachine?

    override func setUpWithError() throws {
        try super.setUpWithError()
        packageDirectory = FileManager.default.temporaryDirectory.appendingPathComponent("AppleVMRegistryTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: packageDirectory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let vm = vm {
            UTMRegistry.shared.remove(entry: vm.registryEntry)
            UTMRegistry.shared.sync()
        }
        vm = nil
        if let packageDirectory = packageDirectory {
            try? FileManager.default.removeItem(at: packageDirectory)
        }
        try super.tearDownWithError()
    }

    /// Clearing the restore image in the configuration clears it in the registry as well, so
    /// that a reload does not bring it back (7339e5ff: the registry kept the old path and the
    /// VM still asked to install from it).
    func testClearedRestoreImageIsClearedInTheRegistry() async throws {
        let ipsw = packageDirectory.appendingPathComponent("restore.ipsw")
        try Data("not really an ipsw".utf8).write(to: ipsw)
        let config = UTMAppleConfiguration()
        config.information.name = "registry"
        config.system.boot.macRecoveryIpswURL = ipsw
        let package = packageDirectory.appendingPathComponent("registry.utm", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let vm = try UTMAppleVirtualMachine(packageUrl: package, configuration: config)
        self.vm = vm
        try await vm.updateRegistryFromConfig()
        XCTAssertEqual(vm.registryEntry.macRecoveryIpsw?.url.resolvingSymlinksInPath().path, ipsw.resolvingSymlinksInPath().path, "the restore image was not recorded")
        config.system.boot.macRecoveryIpswURL = nil
        try await vm.updateRegistryFromConfig()
        XCTAssertNil(vm.registryEntry.macRecoveryIpsw, "the registry still names the cleared restore image")
        vm.updateConfigFromRegistry()
        XCTAssertNil(config.system.boot.macRecoveryIpswURL, "the cleared restore image came back from the registry")
    }

    /// A removable drive given as a plain file URL (as AppleScript's `source` sends it) can be
    /// accessed at the first start after the VM is saved, not only after a relaunch resolves
    /// its bookmark (#8129: "Cannot access resource" on the first start).
    func testRemovableDriveIsAccessibleAfterSaving() async throws {
        // saving validates the configuration with Virtualization, which a VM guest may not offer
        try XCTSkipUnless(VZVirtualMachine.isSupported, "Virtualization is not available on this Mac")
        let iso = packageDirectory.appendingPathComponent("removable.iso")
        try Data("not really an iso".utf8).write(to: iso)
        let config = UTMAppleConfiguration()
        config.information.name = "removable"
        config.system.boot = try UTMAppleConfigurationBoot(for: .linux)
        config.drives = [UTMAppleConfigurationDrive(existingURL: URL(fileURLWithPath: iso.path), isExternal: true)]
        let package = packageDirectory.appendingPathComponent("removable.utm", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let vm = try UTMAppleVirtualMachine(packageUrl: package, configuration: config)
        self.vm = vm
        try await vm.save()
        let drive = try XCTUnwrap(vm.config.drives.first)
        let url = try XCTUnwrap(drive.imageURL, "the removable drive lost its image")
        let registryUrl = try XCTUnwrap(vm.registryEntry.externalDrives[drive.id]?.url, "the removable drive was not recorded")
        for (url, place) in [(url, "configuration"), (registryUrl, "registry")] {
            XCTAssertEqual(url.resolvingSymlinksInPath().path, iso.resolvingSymlinksInPath().path, "the \(place) names another image")
            let isAccessing = url.startAccessingSecurityScopedResource()
            if isAccessing {
                url.stopAccessingSecurityScopedResource()
            }
            XCTAssertTrue(isAccessing, "the removable drive in the \(place) cannot be accessed until its bookmark is resolved")
        }
    }

    /// A removable drive that is read-only (the default) takes an image the user may only read:
    /// its bookmark asks for read access only, as when the drive is loaded from the configuration
    /// (#8266: "couldn't be opened" when choosing an image without write permission).
    func testReadOnlyRemovableDriveTakesAnImageWithoutWritePermission() async throws {
        guard #available(macOS 15, *) else {
            throw XCTSkip("a stopped VM changes its removable medium through the registry alone before macOS 15")
        }
        try XCTSkipUnless(VZVirtualMachine.isSupported, "Virtualization is not available on this Mac")
        // root may write any file, so the image would not deny writes
        try XCTSkipIf(geteuid() == 0, "the tests run as root")
        let image = packageDirectory.appendingPathComponent("readonly.img")
        try Data(count: 1024 * 1024).write(to: image)
        try FileManager.default.setAttributes([.posixPermissions: 0o400], ofItemAtPath: image.path)
        let config = UTMAppleConfiguration()
        config.information.name = "readonly"
        config.system.boot = try UTMAppleConfigurationBoot(for: .linux)
        config.drives = [UTMAppleConfigurationDrive(existingURL: nil, isExternal: true)]
        let package = packageDirectory.appendingPathComponent("readonly.utm", isDirectory: true)
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: true)
        let vm = try UTMAppleVirtualMachine(packageUrl: package, configuration: config)
        self.vm = vm
        let drive = try XCTUnwrap(vm.config.drives.first)
        XCTAssertTrue(drive.isReadOnly, "a new removable drive is expected to be read-only")
        try await vm.changeMedium(drive, to: image)
        let file = try XCTUnwrap(vm.registryEntry.externalDrives[drive.id], "the image was not recorded")
        XCTAssertTrue(file.isReadOnly, "the registry records the image as writable")
        XCTAssertEqual(file.url.resolvingSymlinksInPath().path, image.resolvingSymlinksInPath().path, "the registry names another image")
        let reloaded = try UTMRegistryEntry.File(path: file.path, bookmark: file.bookmark, isReadOnly: file.isReadOnly)
        XCTAssertEqual(reloaded.url.resolvingSymlinksInPath().path, image.resolvingSymlinksInPath().path, "the bookmark does not resolve to the image")
    }
}
#endif
