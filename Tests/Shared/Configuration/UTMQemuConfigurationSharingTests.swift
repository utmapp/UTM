import XCTest
@testable import UTM

final class UTMQemuConfigurationSharingTests: XCTestCase {
    func testOnlyPlatformsWithAgentSupportHaveClipboardSharing() {
        let pc = UTMQemuConfigurationSharing(forArchitecture: .x86_64, target: QEMUTarget_x86_64.pc)
        let q35 = UTMQemuConfigurationSharing(forArchitecture: .x86_64, target: QEMUTarget_x86_64.q35)
        let isapc = UTMQemuConfigurationSharing(forArchitecture: .x86_64, target: QEMUTarget_x86_64.isapc)
        let ppc64 = UTMQemuConfigurationSharing(forArchitecture: .ppc64, target: QEMUTarget_ppc64.none)
        let x86_64 = UTMQemuConfigurationSharing(forArchitecture: .x86_64, target: QEMUTarget_x86_64.none)
        let aarch64 = UTMQemuConfigurationSharing(forArchitecture: .aarch64, target: QEMUTarget_aarch64.none)
        let aarch64Virt = UTMQemuConfigurationSharing(forArchitecture: .aarch64, target: QEMUTarget_aarch64.virt)
        XCTAssertTrue(pc.hasClipboardSharing)
        XCTAssertTrue(q35.hasClipboardSharing)
        XCTAssertFalse(isapc.hasClipboardSharing)
        XCTAssertFalse(ppc64.hasClipboardSharing)
        XCTAssertFalse(x86_64.hasClipboardSharing)
        XCTAssertFalse(aarch64.hasClipboardSharing)
        XCTAssertTrue(aarch64Virt.hasClipboardSharing)
    }
}
