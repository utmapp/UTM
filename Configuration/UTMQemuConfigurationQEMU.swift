//
// Copyright © 2022 osy. All rights reserved.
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

import Foundation
import System

/// Tweaks and advanced QEMU settings.
struct UTMQemuConfigurationQEMU: Codable {
    /// Where to store the debug log. File may not exist yet. This property is not saved to file.
    var debugLogURL: URL?
    
    /// EFI variables if EFI boot is enabled. This property is not saved to file.
    var efiVarsURL: URL?
    
    /// The Power Mac G5's NVRAM (startup disk, boot arguments). Not saved.
    var macNvramURL: URL?
    
    /// TPM data file if TPM is enabled. This property is not saved to file.
    var tpmDataURL: URL?
    
    /// If true, write standard output to debug.log in the VM bundle.
    var hasDebugLog: Bool = false
    
    /// If true, use UEFI boot on supported architectures.
    var hasUefiBoot: Bool = false
    
    /// If true, create a virtio-rng device on supported targets.
    var hasRNGDevice: Bool = false
    
    /// If true, create a virtio-balloon device on supported targets.
    var hasBalloonDevice: Bool = false
    
    /// If true, create a vTPM device with an emulated backend.
    var hasTPMDevice: Bool = false
    
    /// If true, use HVF hypervisor instead of TCG emulation.
    var hasHypervisor: Bool = false
    
    /// If true, enable total store ordering.
    var hasTSO: Bool = false
    
    /// If true, attempt to sync RTC with the local time.
    var hasRTCLocalTime: Bool = false
    
    /// If true, emulate a PS/2 controller instead of relying on USB emulation.
    var hasPS2Controller: Bool = false

    /// Add an interrupt remapping IOMMU for x86_64 q35 guests using the hypervisor on Intel.
    var hasInterruptRemapping: Bool = true
    /// Lock guest RAM in host memory for x86_64 guests using the hypervisor on Intel.
    var hasMemoryLock: Bool = true
    
    /// QEMU machine property that overrides the default property defined by UTM.
    var machinePropertyOverride: String?
    
    /// Additional QEMU arguments.
    var additionalArguments: [QEMUArgument] = []
    
    /// If true, changes to the VM will not be committed to disk. Not saved.
    var isDisposable: Bool = false
    
    /// Set to true to request UEFI variable reset. Not saved.
    var isUefiVariableResetRequested: Bool = false
    
    /// Set to open a port for remote SPICE session. Not saved.
    var spiceServerPort: UInt16?

    /// If true, all SPICE channels will be over TLS. Not saved.
    var isSpiceServerTlsEnabled: Bool = false
    
    /// Set to a password shared with the client. Not saved.
    var spiceServerPassword: String?

    /// Refresh rate (Hz) of the host display the VM is shown on, advertised in the guest EDID. Not saved.
    var hostRefreshRate: Int?

    /// When resetting UEFI vars, also set up Secure Boot keys
    var hasPreloadedSecureBootKeys: Bool = false

    enum CodingKeys: String, CodingKey {
        case hasDebugLog = "DebugLog"
        case hasUefiBoot = "UEFIBoot"
        case hasRNGDevice = "RNGDevice"
        case hasBalloonDevice = "BalloonDevice"
        case hasTPMDevice = "TPMDevice"
        case hasHypervisor = "Hypervisor"
        case hasTSO = "TSO"
        case hasRTCLocalTime = "RTCLocalTime"
        case hasPS2Controller = "PS2Controller"
        case hasInterruptRemapping = "InterruptRemapping"
        case hasMemoryLock = "MemoryLock"
        case machinePropertyOverride = "MachinePropertyOverride"
        case additionalArguments = "AdditionalArguments"
    }
    
    init() {
    }
    
    init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        hasDebugLog = try values.decode(Bool.self, forKey: .hasDebugLog)
        hasUefiBoot = try values.decode(Bool.self, forKey: .hasUefiBoot)
        hasRNGDevice = try values.decode(Bool.self, forKey: .hasRNGDevice)
        hasBalloonDevice = try values.decode(Bool.self, forKey: .hasBalloonDevice)
        hasTPMDevice = try values.decode(Bool.self, forKey: .hasTPMDevice)
        hasHypervisor = try values.decode(Bool.self, forKey: .hasHypervisor)
        hasTSO = try values.decodeIfPresent(Bool.self, forKey: .hasTSO) ?? false
        hasRTCLocalTime = try values.decode(Bool.self, forKey: .hasRTCLocalTime)
        hasPS2Controller = try values.decode(Bool.self, forKey: .hasPS2Controller)
        hasInterruptRemapping = try values.decodeIfPresent(Bool.self, forKey: .hasInterruptRemapping) ?? true
        hasMemoryLock = try values.decodeIfPresent(Bool.self, forKey: .hasMemoryLock) ?? true
        machinePropertyOverride = try values.decodeIfPresent(String.self, forKey: .machinePropertyOverride)
        additionalArguments = try values.decode([QEMUArgument].self, forKey: .additionalArguments)
        if let dataURL = decoder.userInfo[.dataURL] as? URL {
            debugLogURL = dataURL.appendingPathComponent(QEMUPackageFileName.debugLog.rawValue)
            efiVarsURL = dataURL.appendingPathComponent(QEMUPackageFileName.efiVariables.rawValue)
            tpmDataURL = dataURL.appendingPathComponent(QEMUPackageFileName.tpmData.rawValue)
            macNvramURL = dataURL.appendingPathComponent(QEMUPackageFileName.macNvram.rawValue)
        }
    }
    
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(hasDebugLog, forKey: .hasDebugLog)
        try container.encode(hasUefiBoot, forKey: .hasUefiBoot)
        try container.encode(hasRNGDevice, forKey: .hasRNGDevice)
        try container.encode(hasBalloonDevice, forKey: .hasBalloonDevice)
        try container.encode(hasTPMDevice, forKey: .hasTPMDevice)
        try container.encode(hasHypervisor, forKey: .hasHypervisor)
        try container.encode(hasTSO, forKey: .hasTSO)
        try container.encode(hasRTCLocalTime, forKey: .hasRTCLocalTime)
        try container.encode(hasPS2Controller, forKey: .hasPS2Controller)
        try container.encode(hasInterruptRemapping, forKey: .hasInterruptRemapping)
        try container.encode(hasMemoryLock, forKey: .hasMemoryLock)
        try container.encodeIfPresent(machinePropertyOverride, forKey: .machinePropertyOverride)
        try container.encode(additionalArguments, forKey: .additionalArguments)
    }

    static func uefiImagePrefix(forArchitecture architecture: QEMUArchitecture, isVars: Bool = false) -> String? {
        switch architecture {
        case .arm: return "edk2-arm"
        case .aarch64: return isVars ? "edk2-arm" : "edk2-aarch64"
        case .i386: return "edk2-i386"
        case .x86_64: return isVars ? "edk2-i386" : "edk2-x86_64"
        case .loongarch64: return "edk2-loongarch64"
        case .riscv64: return "edk2-riscv"
        default: return nil
        }
    }
}

// MARK: - Editing rules

extension UTMQemuConfigurationQEMU {
    /// Adds or removes the TPM. A new TPM resets the UEFI variables so the Secure Boot
    /// keys can be preloaded where the machine supports Secure Boot; removing it drops
    /// the key preload.
    mutating func setTPMDevice(_ hasTPMDevice: Bool, for system: UTMQemuConfigurationSystem) {
        self.hasTPMDevice = hasTPMDevice
        if hasTPMDevice {
            isUefiVariableResetRequested = true
            hasPreloadedSecureBootKeys = system.hasSecureBootSupport
        } else {
            hasPreloadedSecureBootKeys = false
        }
    }
    
    /// Requests or cancels a reset of the UEFI variables; keys are only preloaded into reset variables.
    mutating func setUefiVariableResetRequested(_ isRequested: Bool) {
        isUefiVariableResetRequested = isRequested
        if !isRequested {
            hasPreloadedSecureBootKeys = false
        }
    }
    
    /// Secure Boot keys can be preloaded into reset UEFI variables when a TPM is present
    /// and the machine supports Secure Boot.
    func canPreloadSecureBootKeys(for system: UTMQemuConfigurationSystem) -> Bool {
        isUefiVariableResetRequested && hasTPMDevice && system.hasSecureBootSupport
    }
}

// MARK: - Default construction

extension UTMQemuConfigurationQEMU {
    init(forArchitecture architecture: QEMUArchitecture, target: any QEMUTarget) {
        self.init()
        let rawTarget = target.rawValue
        if target.isPcOrQ35Machine {
            hasUefiBoot = true
            hasRNGDevice = true
        } else if architecture.hasUefiSupport && (rawTarget.hasPrefix("virt-") || rawTarget == "virt") {
            hasUefiBoot = true
            hasRNGDevice = true
        }
        hasHypervisor = architecture.hasHypervisorSupport
    }
}

// MARK: - Conversion of old config format

extension UTMQemuConfigurationQEMU {
    init(migrating oldConfig: UTMLegacyQemuConfiguration) {
        self.init()
        hasDebugLog = oldConfig.debugLogEnabled
        hasUefiBoot = oldConfig.systemBootUefi
        hasRNGDevice = oldConfig.systemRngEnabled
        hasHypervisor = oldConfig.useHypervisor
        hasRTCLocalTime = oldConfig.rtcUseLocalTime
        hasPS2Controller = oldConfig.forcePs2Controller
        machinePropertyOverride = oldConfig.systemMachineProperties
        if let oldAddArgs = oldConfig.systemArguments {
            additionalArguments = oldAddArgs.map({ QEMUArgument($0) })
        }
        debugLogURL = oldConfig.existingPath?.appendingPathComponent(QEMUPackageFileName.debugLog.rawValue)
        efiVarsURL = oldConfig.existingPath?.appendingPathComponent(UTMLegacyQemuConfiguration.diskImagesDirectory).appendingPathComponent(QEMUPackageFileName.efiVariables.rawValue)
    }
}

// MARK: - Saving data

extension UTMQemuConfigurationQEMU {
    @MainActor mutating func saveData(to dataURL: URL, for system: UTMQemuConfigurationSystem) async throws -> [URL] {
        var existing: [URL] = []
        if hasUefiBoot {
            let fileManager = FileManager.default
            // save EFI variables
            let resourceURL = Bundle.main.url(forResource: "qemu", withExtension: nil)!
            let templateVarsURL: URL
            // only machines with Secure Boot support ship variables with the keys preloaded
            let secure = hasPreloadedSecureBootKeys && system.hasSecureBootSupport ? "-secure" : ""
            if let prefix = Self.uefiImagePrefix(forArchitecture: system.architecture, isVars: true) {
                templateVarsURL = resourceURL.appendingPathComponent("\(prefix)\(secure)-vars.fd")
            } else {
                throw UTMQemuConfigurationError.uefiNotSupported
            }
            let varsURL = dataURL.appendingPathComponent(QEMUPackageFileName.efiVariables.rawValue)
            let isExisting = fileManager.fileExists(atPath: varsURL.path)
            if !isExisting || isUefiVariableResetRequested {
                try await Task.detached {
                    if isExisting {
                        try FileManager.default.removeItem(at: varsURL)
                    }
                    try FileManager.default.copyItem(at: templateVarsURL, to: varsURL)
                    let permissions: FilePermissions = [.ownerReadWrite, .groupRead, .otherRead]
                    try FileManager.default.setAttributes([.posixPermissions: permissions.rawValue], ofItemAtPath: varsURL.path)
                }.value
                isUefiVariableResetRequested = false
                hasPreloadedSecureBootKeys = false
            }
            efiVarsURL = varsURL
            existing.append(varsURL)
        }
        let nvramURL = dataURL.appendingPathComponent(QEMUPackageFileName.macNvram.rawValue)
        if system.isPowerMacG5 && !FileManager.default.fileExists(atPath: nvramURL.path) {
            // two 8 KiB flash banks, erased: QEMU formats them on the first start
            try Data(repeating: 0xff, count: 16 * 1024).write(to: nvramURL)
        }
        macNvramURL = nvramURL
        if FileManager.default.fileExists(atPath: nvramURL.path) {
            existing.append(nvramURL) // kept when the CPU is changed to a G4 and back
        }
        let possibleTpmDataURL = dataURL.appendingPathComponent(QEMUPackageFileName.tpmData.rawValue)
        if hasTPMDevice {
            tpmDataURL = possibleTpmDataURL
            existing.append(tpmDataURL!)
        } else if FileManager.default.fileExists(atPath: possibleTpmDataURL.path) {
            existing.append(possibleTpmDataURL) // do not delete any existing TPM data
        }
        // set like the decoder does, so a VM created in this session logs too
        debugLogURL = dataURL.appendingPathComponent(QEMUPackageFileName.debugLog.rawValue)
        if hasDebugLog {
            existing.append(debugLogURL!)
        }
        return existing
    }
}
