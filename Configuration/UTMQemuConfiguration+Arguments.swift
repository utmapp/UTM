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
#if os(macOS)
import CoreGraphics // host display size for the PassthroughOpenGL panel
import AppKit // NSScreen safe area (notch) for the PassthroughOpenGL panel
import Carbon.HIToolbox // physical keyboard layout for Intel Mac guests
import Virtualization // for getting network interfaces
#endif

/// Build QEMU arguments from config
@MainActor extension UTMQemuConfiguration {
    /// Helper function to generate a final argument
    /// - Parameter string: Argument fragment
    /// - Returns: Final argument fragment
    private func f(_ string: String = "") -> QEMUArgumentFragment {
        QEMUArgumentFragment(final: string)
    }

    /// Shared group ID for main process and helper
    var appGroupIdentifier: String? {
        let appGroup = Bundle.main.infoDictionary?["AppGroupIdentifier"] as? String
        if let appGroup, !appGroup.hasPrefix("invalid.") {
            return appGroup
        }
        return nil
    }

    /// App group that prefixes the names of POSIX shared memory (virglrenderer's blob resources)
    ///
    /// The sandbox allows shared memory only under a group the process is entitled to. An
    /// unsigned build is entitled to its group without a team prefix even though it does not use
    /// the group's container (see `appGroupIdentifier`), so its shared memory goes there.
    var sharedMemoryGroupIdentifier: String? {
        if let appGroupIdentifier {
            return appGroupIdentifier
        }
        let appGroup = Bundle.main.infoDictionary?["AppGroupIdentifier"] as? String
        if let appGroup, appGroup.hasPrefix("invalid.") {
            return String(appGroup.dropFirst("invalid.".count))
        }
        return nil
    }

    /// Shared between helper and main process to store Unix sockets
    var socketURL: URL {
        #if os(iOS) || os(visionOS)
        return FileManager.default.temporaryDirectory
        #else
        let helper = Bundle.main.infoDictionary?["HelperIdentifier"] as? String
        // default to unsigned sandbox path
        var parentURL: URL = FileManager.default.homeDirectoryForCurrentUser
        parentURL.deleteLastPathComponent()
        parentURL.deleteLastPathComponent()
        parentURL.appendPathComponent(helper ?? "com.utmapp.QEMUHelper")
        parentURL.appendPathComponent("Data")
        parentURL.appendPathComponent("tmp")
        if let appGroup = appGroupIdentifier {
            if let containerURL = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup) {
                return containerURL
            }
        }
        return parentURL
        #endif
    }
    
    /// Return the socket file for communicating with SPICE
    var spiceSocketURL: URL {
        socketURL.appendingPathComponent(information.uuid.uuidString).appendingPathExtension("spice")
    }
    
    /// Return the socket file for giving the guest camera its pictures
    var cameraSocketURL: URL {
        socketURL.appendingPathComponent(information.uuid.uuidString).appendingPathExtension("camera")
    }
    
    /// Return the socket file for communicating with SWTPM
    var swtpmSocketURL: URL {
        socketURL.appendingPathComponent(information.uuid.uuidString).appendingPathExtension("swtpm")
    }
    
    /// Used only if in remote server mode. Holds the files that the main process creates for QEMU.
    ///
    /// These cannot go in `socketURL`: without an app group that is the helper's container,
    /// where the main process can connect to a socket but cannot create a file.
    var remoteSessionURL: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent(information.uuid.uuidString).appendingPathExtension("remote")
    }

    /// Used only if in remote server mode.
    var monitorPipeURL: URL {
        remoteSessionURL.appendingPathComponent("qmp")
    }

    /// Used only if in remote server mode.
    var guestAgentPipeURL: URL {
        remoteSessionURL.appendingPathComponent("qga")
    }

    /// Used only if in remote server mode.
    var spiceTlsKeyUrl: URL {
        remoteSessionURL.appendingPathComponent("spice.pem")
    }

    /// Used only if in remote server mode.
    var spiceTlsCertUrl: URL {
        remoteSessionURL.appendingPathComponent("spice.crt")
    }

    /// Used by virglrenderer to allocate shmem
    var shmemDirectoryURL: URL {
        socketURL
    }

    /// Used for placeholder images
    var placeholderUrl: URL {
        #if os(macOS)
        URL(fileURLWithPath: "/dev/null")
        #else
        let empty = FileManager.default.temporaryDirectory.appendingPathComponent("empty")
        FileManager.default.createFile(atPath: empty.path, contents: nil)
        return empty
        #endif
    }

    /// Global setting to always use file lock or not
    private var isUseFileLock: Bool {
        return UserDefaults.standard.value(forKey: "UseFileLock") == nil || UserDefaults.standard.bool(forKey: "UseFileLock")
    }

    /// Special arguments should disable use of bootindex
    private var shouldDisableBootIndex: Bool {
        // currently, we only identified this issue in PPC machines
        guard system.architecture == .ppc || system.architecture == .ppc64 else {
            return false
        }
        let arguments = parsedUserArguments
        for (index, arg) in arguments.enumerated() {
            // when user specifies '-prom-env boot-device=hd:,\yaboot' for example, it should inhibit bootindex
            if arg == "-prom-env" && index != arguments.count - 1 && arguments[index+1].starts(with: "boot-device=") {
                return true
            }
        }
        return false
    }

    /// Combined generated and user specified arguments.
    @QEMUArgumentBuilder var allArguments: [QEMUArgument] {
        generatedArguments
        userArguments
    }
    
    /// Only UTM generated arguments.
    @QEMUArgumentBuilder var generatedArguments: [QEMUArgument] {
        f("-L")
        resourceURL
        f()
        f("-S") // startup stopped
        iommuArguments // must come before the devices it serves
        spiceArguments
        boardArguments // before other PCI devices, so they keep the board's own slots
        if isRadeonUsed {
            // The Radeon must sit in slot 0xE (its OpenBIOS and boot-command
            // expect /pci@f2000000/QEMU,VGA@e). Emit it before the NIC so an
            // auto-placed sungem cannot take that slot first.
            displayArguments
            networkArguments
        } else {
            networkArguments
            displayArguments
        }
        serialArguments
        cpuArguments
        machineArguments
        architectureArguments
        soundArguments
        if isUsbUsed {
            usbArguments
        }
        otherInputsArguments
        if isRadeonR300Used {
            // Also reaches a tablet added by the user's own arguments.
            f("-global")
            f("usb-tablet.abs-scale=\(Self.macOSXTabletScale)")
        }
        if isIntelMacGuest || isMacOSXPPCGuest {
            // Mac OS X 10.6 and older give a tablet without a pressure element
            // pressure 0 on every dragged point, so Photoshop paints only the
            // first dab with the mouse not captured. Report the left button as
            // pen tip pressure, as a real pen tablet does. Also reaches a tablet
            // added by the user's own arguments.
            f("-global")
            f("usb-tablet.tip-pressure=on")
        }
        if isIntelMacGuest {
            // VirtualIntelMac's tablet: side buttons and the horizontal wheel
            // (fed through QMP by the display window, see `mouseWheel`).
            f("-global")
            f("usb-tablet.extra-controls=on")
            // Advertise only the RTC's implemented index/data ports in ACPI:
            // AppleRTC reads a larger range as a second CMOS bank and makes up
            // a sleep-failure record from it (VirtualIntelMac).
            f("-global")
            f("mc146818rtc.acpi-io-ports=2")
        }
        drivesArguments
        sharingArguments
        miscArguments
    }

    /// Take user arguments and replace any quotes
    private var parsedUserArguments: [String] {
        var list = [String]()
        let regex = try! NSRegularExpression(pattern: "((?:[^\"\\s]*\"[^\"]*\"[^\"\\s]*)+|[^\"\\s]+)")
        for arg in qemu.additionalArguments {
            let argString = arg.string
            if argString.count > 0 {
                let range = NSRange(argString.startIndex..<argString.endIndex, in: argString)
                let split = regex.matches(in: argString, options: [], range: range)
                for match in split {
                    let matchRange = Range(match.range(at: 1), in: argString)!
                    var fragment = argString[matchRange]
                    if fragment.first == "\"" && fragment.last == "\"" {
                        fragment = fragment.dropFirst().dropLast()
                    }
                    list.append(String(fragment))
                }
            }
        }
        return list
    }

    @QEMUArgumentBuilder private var userArguments: [QEMUArgument] {
        for arg in parsedUserArguments {
            f(arg)
        }
    }
    
    @QEMUArgumentBuilder private var spiceArguments: [QEMUArgument] {
        f("-spice")
        if let port = qemu.spiceServerPort {
            if qemu.isSpiceServerTlsEnabled {
                "tls-port=\(port)"
                "tls-channel=default"
                "x509-key-file="
                spiceTlsKeyUrl
                "x509-cert-file="
                spiceTlsCertUrl
                "x509-cacert-file="
                spiceTlsCertUrl
            } else {
                "port=\(port)"
            }
        } else {
            "unix=on"
            "addr=\(spiceSocketURL.lastPathComponent)"
        }
        if let _ = qemu.spiceServerPassword {
            "password-secret=secspice0"
        } else {
            "disable-ticketing=on"
        }
        if !isRemoteSpice {
            "image-compression=off"
            "playback-compression=off"
            "streaming-video=off"
        } else {
            "streaming-video=filter"
        }
        "gl=\(glBackend)"
        f()
        f("-chardev")
        if isRemoteSpice {
            "pipe"
            "path="
            monitorPipeURL
        } else {
            "spiceport"
            "name=org.qemu.monitor.qmp.0"
        }
        "id=org.qemu.monitor.qmp"
        f()
        f("-mon")
        f("chardev=org.qemu.monitor.qmp,mode=control")
        if !isSparc { // disable -vga and other default devices
            // prevent QEMU default devices, which leads to duplicate CD drive (fix #2538)
            // see https://github.com/qemu/qemu/blob/6005ee07c380cbde44292f5f6c96e7daa70f4f7d/docs/qdev-device-use.txt#L382
            f("-nodefaults")
            f("-vga")
            f("none")
        }
        if let password = qemu.spiceServerPassword {
            // assume anyone who can read this is in our trust domain
            f("-object")
            f("secret,id=secspice0,data=\(password)")
        }
    }

    private func filterDisplayIfRemote(_ display: any QEMUDisplayDevice) -> any QEMUDisplayDevice {
        if isRemoteSpice {
            let rawValue = display.rawValue
            if rawValue.hasSuffix("-gl") {
                return AnyQEMUConstant(rawValue: String(rawValue.dropLast(3)))!
            } else if rawValue.contains("-gl-") {
                return AnyQEMUConstant(rawValue: String(rawValue.replacingOccurrences(of: "-gl-", with: "-")))!
            } else {
                return display
            }
        } else {
            return display
        }
    }

    private func shouldSkipDisplay(_ display: UTMQemuConfigurationDisplay) -> Bool {
        return display.hardware.rawValue == QEMUDisplayDevice_m68k.nubus_macfb.rawValue
    }

    @QEMUArgumentBuilder private var displayArguments: [QEMUArgument] {
        if displays.isEmpty {
            f("-nographic")
        } else if isSparc { // only one display supported
            f("-vga")
            displays[0].hardware
            if let vgaRamSize = displays[0].vgaRamMib {
                "vgamem_mb=\(vgaRamSize)"
            }
            f()
        } else {
            for display in displays {
                if isIntelMacAppleGfxGuest && isDisplayAppleGfx(display), let mode = appleGfxInitialDisplayMode {
                    // VirtualIntelMac's initial native mode (JSON: display-modes is an array property)
                    f("-device")
                    f("{\"driver\":\"apple-gfx-pci\",\"display-modes\":[\"\(mode)\"]}")
                } else if isRadeonR100(display) {
                    // QEMU's ati-vga in R100 mode; ATI's own Mac OS 9 drivers drive it
                    let size = radeonR100InitialSize
                    f("-device")
                    "ati-vga"
                    "id=ati0"
                    "model=r100"
                    "vgamem_mb=\(display.vgaRamMib ?? Self.radeonR100DefaultVramMib)"
                    "romfile=" // OpenBIOS (openbios-ppc-r100-retail) builds the device node
                    "guest_hwcursor=off"
                    "xres=\(size.0)"
                    "yres=\(size.1)"
                    "refresh_rate=60000"
                    f()
                } else if !shouldSkipDisplay(display) {
                    f("-device")
                    filterDisplayIfRemote(display.hardware)
                    if isRadeon(display) {
                        if isPowerMacG5 {
                            "bus=pci.0"
                            "addr=0x10" // the AGP slot
                        } else {
                            // slot e matches the OpenFirmware path in the boot-command below
                            "addr=e.0"
                        }
                        "vgamem_mb=\(radeonVramMib)"
                        "renderer=metal"
                        "romfile=" // no ROM, OpenFirmware properties are set in boot-command
                        if let size = radeonPanelSize {
                            // the NDRV lists this size and smaller ones of its shape
                            "xres=\(size.0)"
                            "yres=\(size.1)"
                        }
                    } else if isClassicMacAccelDisplay(display) {
                        // the PVMAC OpenGL stream lives in VRAM and needs at least 16 MiB
                        "vgamem_mb=\(max(displays[0].vgaRamMib ?? 0, Self.classicMacAccelMinVramMib))"
                    } else if let vgaRamSize = displays[0].vgaRamMib, !isDisplayAppleGfx(display) {
                        "vgamem_mb=\(vgaRamSize)"
                    }
                    if display.hardware.rawValue.lowercased().contains("vga") && isClassicMacNewWorld {
                        "edid=on"
                    }
                    #if os(macOS)
                    if display.hardware.rawValue == "vmware-svga" && display.isPassthroughOpenGL {
                        // host executor ships as VIMPassthroughOpenGLHost.framework
                        "passthrough-opengl-bridge=on"
                    }
                    #endif
                    if isClassicMacAccelDisplay(display) {
                        // hardware cursor for the bundled Mac OS 9 qemu_vga.ndrv
                        "mac-accel=on"
                    }
                    if display.isGLSupported && isVulkanSupported {
                        "hostmem=8G"
                        "blob=true"
                        "venus=true"
                    }
                    if display.isGLSupported && isNeptuneSupported {
                        if !isVulkanSupported {
                            "hostmem=8G"
                            "blob=true"
                        }
                        "neptune=true"
                    }
                    if display.hardware.rawValue.hasPrefix("virtio"), let refreshRate = qemu.hostRefreshRate, refreshRate > 0 {
                        "refresh_rate=\(refreshRate * 1000)"
                    }
                    f()
                    #if os(macOS)
                    if display.hardware.rawValue == "vmware-svga" && display.isPassthroughOpenGL {
                        for global in passthroughOpenGLHostPanelGlobals(retina: display.isNativeResolution, followsWindow: display.isDynamicResolution) {
                            f("-global")
                            f(global)
                        }
                    }
                    #endif
                }
            }
            if displays.contains(where: { isClassicMacAccelDisplay($0) }), let size = classicMacVGABootSize {
                // qemu_vga.ndrv lists the boot size and smaller ones of its shape
                f("-g")
                f("\(size.0)x\(size.1)x32")
            } else if isRadeonR100Used, userArgumentsGraphicSize == nil {
                // OpenBIOS draws the startup screen at -g and publishes it as the boot mode;
                // without it Mac OS 9 starts at QEMU's 800x600 before ATI's driver sets the
                // Radeon's size.
                let size = radeonR100InitialSize
                f("-g")
                f("\(size.0)x\(size.1)x32")
            }
        }
    }

    private var isGLSupported: Bool {
        displays.contains { display in
            display.isGLSupported || isDisplayPassthroughOpenGL(display)
        }
    }

    /// Physical layout of the host keyboard for QEMU's usb-kbd `apple-layout`
    /// (VirtualIntelMac's VIMHostKeyboardLayout): ansi, iso or jis.
    private static var hostKeyboardLayout: String {
        #if os(macOS)
        switch KBGetLayoutType(Int16(LMGetKbdType())) {
        case PhysicalKeyboardLayoutType(kKeyboardISO): return "iso"
        case PhysicalKeyboardLayoutType(kKeyboardJIS): return "jis"
        default: return "ansi"
        }
        #else
        return "ansi"
        #endif
    }

    /// Mac OS X Intel guest on VMware SVGA with OpenGL passthrough (Snow Leopard … High Sierra).
    var isIntelMacPassthroughGuest: Bool {
        isIntelMacGuest && !isIntelMacAppleGfxGuest
    }

    /// Mac OS X Intel guest on the OpenGL passthrough card: gets VirtualIntelMac 2.2's
    /// CPU profile, TCG fast paths and Hybrid Hypervisor.
    var isIntelMacGuest: Bool {
        #if os(macOS) && arch(arm64)
        return system.architecture == .x86_64 && displays.contains { isDisplayPassthroughOpenGL($0) || isDisplayAppleGfx($0) }
        #else
        return false
        #endif
    }

    #if os(macOS)
    /// The guest has a camera that shows the host's. Not in remote sessions: the socket is local.
    var hasMacCamera: Bool {
        (isIntelMacGuest || isMacOSXPPCGuest) && input.macCamera != .disabled && input.usbBusSupport != .disabled && !isRemoteSpice
    }

    /// The guest's camera is the built-in iSight, the only one Mac OS X on PowerPC is offered.
    var isMacCameraISight: Bool {
        isMacOSXPPCGuest || input.macCamera == .isight
    }

    /// The iSight's frames only fit a USB 2.0 bus. Intel guests have one as the machine's own;
    /// the PowerPC machines' is USB 1.1, so there the camera goes to the USB 2.0 controller.
    private var macCameraBus: String {
        if isPowerMacG5 {
            return "usb-bus.2"
        }
        return isMacOSXPPCGuest ? "usb-controller-0.0" : "usb-bus.0"
    }

    /// Cameras the guest's device has, fixed at launch: one for each of the host's, but the iSight
    /// and a camera the user chose are one.
    var macCameraFunctions: Int {
        isMacCameraISight ? 1 : max(1, VIMCameraCapture.hostCameras(forUID: input.hostCamera).count)
    }

    var macCameraFrameRate: Int {
        isMacCameraISight && !isMacOSXPPCGuest ? 10 : 30
    }

    private var macCameraMJPEGFrames: UInt32 {
        VIMCameraCapture.mjpegFrames(forCameraUID: VIMCameraCapture.hostCameras(forUID: input.hostCamera).first?["UID"] ?? "")
    }
    #endif

    /// Mac OS X Intel guest on the paravirtualized display (Mojave and later): VirtualIntelMac 2.3.3
    /// runs the Intel guest protocol inside QEMU, with Apple's arm64 framework from `appleGfxDonorURL`.
    private var isIntelMacAppleGfxGuest: Bool {
        isIntelMacGuest && displays.contains { isDisplayAppleGfx($0) }
    }

    private func isDisplayAppleGfx(_ display: UTMQemuConfigurationDisplay) -> Bool {
        display.hardware.rawValue == "apple-gfx-pci"
    }

    /// Apple donors QEMU loads, shipped inside the app (VirtualIntelMac's
    /// Runtime/Donor), so nothing outside the bundle (such as the purgeable caches) can lose them.
    private var appleGfxDonorURL: URL {
        Bundle.main.resourceURL!.appendingPathComponent("pvg-donor", isDirectory: true)
    }

    /// Environment for the QEMU process, as VirtualIntelMac 2.2 sets it on Apple silicon.
    var qemuEnvironment: [String: String] {
        guard isIntelMacGuest else {
            return classicMacAccelEnvironment
        }
        var environment = [
            // TCG fast paths (each is opt-in in QEMU)
            "PVG_TCG_TSO": "0", "PVG_TCG_LAZY_JMP_CACHE": "1", "PVG_TCG_KEEP_PHYS_TLB": "1",
            "PVG_TCG_INLINE_JMP_CACHE": "1", "PVG_TCG_NATIVE_FP_FLAGS": "0",
            "PVG_TCG_NATIVE_PACKED_FP": "1", "PVG_TCG_NATIVE_EXACT_FP": "1",
            "PVG_TCG_ALTERNATE_LOOKUP": "1", "PVG_TCG_PCID_CONTEXTS": "1",
            "PVG_TCG_CONTEXT_JMP_CACHE": "1", "PVG_TCG_FAST_PTW": "1",
            "PVG_TCG_TLB_FLOOR_BITS": "12", "PVG_TCG_TLB_FLOOR_MASK": "4",
            // Hybrid Hypervisor with its qualified baseline (falls back to TCG)
            "LC_HVDBT": "1", "LC_HVDBT_KEEP_KPTI": "0", "LC_HVDBT_INLINE_SHR8": "0",
            "LC_HVDBT_PTE_SAME64": "0", "LC_HVDBT_RETAIN_SHARED_DEAD": "0",
            "LC_HVDBT_KEEPER_INACTIVE_GUARD": "0", "LC_HVDBT_PAGE_REP": "0",
            "LC_HVDBT_PROFILE_SHIFT_HELPERS": "0", "LC_HVDBT_PROFILE_INVALIDATION": "0",
            "LC_HVDBT_PROFILE_COMPILE_INPUTS": "0", "LC_HVDBT_MMU_OBSERVATIONS": "0",
            "ENGINE_TRACE": "0",
            // QEMU's exit status after a reset under -action reboot=shutdown
            "QEMU_REBOOT_EXIT_STATUS": "75",
        ].merging(appleGfxEnvironment) { $1 }
        // guest RAM as POSIX shared memory: the sandbox allows names under the app group only
        if let appGroup = appGroupIdentifier {
            environment["QEMU_SHM_APP_GROUP"] = appGroup
        }
        return environment
    }

    /// Smallest VRAM for the Mac OS 9 OpenGL stream (QEMU's PVMAC_GL_MIN_VRAM).
    private static let classicMacAccelMinVramMib = 16

    /// Mac OS on the VGA card (Mac OS X 10.0-10.1, Mac OS 9): start at the host screen's size in
    /// points, below the notch, so a mode fills it 1:1 in full screen. Kept within half the video
    /// memory (two pages) and the shape kept. A `-g` in the user's arguments wins.
    private var classicMacVGABootSize: (Int, Int)? {
        guard userArgumentsGraphicSize == nil, let host = hostFullScreenPixelSize else {
            return nil
        }
        let vramMib = max(displays.first?.vgaRamMib ?? 0, 16) // QEMU's default is 16 MiB
        var width = Double(host.0 / host.2), height = Double(host.1 / host.2)
        let fit = min(1, (Double(vramMib * 1024 * 1024 / 2) / (width * height * 4)).squareRoot())
        width *= fit
        height *= fit
        return (Int(width) & ~7, Int(height) & ~1)
    }

    /// Mac OS 9 / Mac OS X PowerPC VGA with the accelerated qemu_vga.ndrv (hardware cursor, OpenGL stream).
    private func isClassicMacAccelDisplay(_ display: UTMQemuConfigurationDisplay) -> Bool {
        display.hardware.rawValue == "VGA" && isClassicMacNewWorld
    }

    /// The Mac OS 9 OpenGLLibrary reaches the host executor through the same in-process library
    /// as the Intel guests.
    private var classicMacAccelEnvironment: [String: String] {
        #if os(macOS)
        guard displays.contains(where: { isClassicMacAccelDisplay($0) }),
              let frameworks = Bundle.main.privateFrameworksURL else {
            return [:]
        }
        return ["VIM_PASSTHROUGH_OPENGL_INPROCESS_LIBRARY": frameworks.appendingPathComponent("VIMPassthroughOpenGLHost.framework/Versions/A/VIMPassthroughOpenGLHost").path]
        #else
        return [:]
        #endif
    }

    /// VirtualIntelMac 2.3.3's PVG settings (VIMSession.m).
    private var appleGfxEnvironment: [String: String] {
        guard isIntelMacAppleGfxGuest else {
            return [:]
        }
        let donor = appleGfxDonorURL
        var environment = [
            "PVG_OOP_DONOR": donor.appendingPathComponent("System/Library/Frameworks/ParavirtualizedGraphics.framework/Versions/A/ParavirtualizedGraphics").path,
            // panel capability, so the guest can offer HiDPI modes
            "PVG_OOP_SCALE_FACTOR": "2", "PVG_APP_DISPLAY_SCALE": "2",
            "PVG_PRESERVE_IOSURFACE": "1", "PVG_SHADOW_COALESCE": "1",
            "PVG_SHADOW_MAX_CHUNK": "1048576", "PVG_SHADOW_TEXTURE_PAGING": "1",
        ]
        // Mojave's Metal shaders are repaired (AIR) with the host's own GPUCompiler. Like most
        // system libraries it exists only in the dyld cache, so its path cannot be checked here.
        environment["PVG_HOST_AIR_LLVM"] = "/System/Library/PrivateFrameworks/GPUCompiler.framework/Versions/Current/Libraries/libLLVM.dylib"
        // Mojave's OpenGL commands reach the PassthroughOpenGL executor through vim-gl-headless
        if let frameworks = Bundle.main.privateFrameworksURL {
            environment["VIM_PASSTHROUGH_OPENGL_INPROCESS_LIBRARY"] = frameworks.appendingPathComponent("VIMPassthroughOpenGLHost.framework/Versions/A/VIMPassthroughOpenGLHost").path
        }
        return environment
    }

    /// The OpenGL passthrough bridge presents host-rendered IOSurfaces as Metal
    /// scanouts, which reach the client through the GL SPICE display.
    #if os(macOS)
    /// VirtualIntelMac's guest driver publishes one native panel; start it at the host display's
    /// resolution (Retina: HiDPI). The boot panel is bounded to 2560x1600 (scale 2 needs at least
    /// 2048x1536); a larger host size follows once the driver opts into large scanout.
    /// The size is the full-screen area: on a Mac with a notch, full-screen windows stay below it,
    /// so a panel that includes the notch strip would be letterboxed.
    /// Retina Mode on with a 4K or larger display that the host runs at 1x: the guest still gets a
    /// Retina panel (and so the Retina choices in its Displays preferences), as a Mac on that display
    /// would. Not when the resolution follows the window, whose size is then in 1x pixels.
    /// Retina Mode off (Snow Leopard, or 1x resolutions): passthrough-opengl-hidpi=off; on a 4K or
    /// larger 1x display, a 1x panel of the display's shape that fits the boot panel.
    /// Placed before the user's arguments, so their own -global panel settings still win.
    private func passthroughOpenGLHostPanelGlobals(retina: Bool, followsWindow: Bool) -> [String] {
        let prefix = "vmware-svga.passthrough-opengl-"
        let hidpi = retina ? [] : ["\(prefix)hidpi=off"]
        guard let host = hostFullScreenPixelSize else {
            return hidpi
        }
        let (pixelWidth, pixelHeight, hostScale) = host
        var scale = hostScale
        if retina && !followsWindow && scale == 1 && pixelWidth >= 3840 && pixelHeight >= 2160 {
            scale = 2
        }
        var panelWidth = pixelWidth, panelHeight = pixelHeight
        if !retina && scale == 1 && (pixelWidth > 2560 || pixelHeight > 1600) {
            // Retina Mode off on a 4K or larger display at 1x: a 1x panel of the display's shape
            // within the boot panel, with no later switch to the full host size. A 1x panel that
            // large makes Mavericks add HiDPI twins ("low resolution") and list only those, so
            // the usual 1x sizes (1920x1080, 1600x900, ...) were missing from Displays.
            let fit = min(2560.0 / Double(pixelWidth), 1600.0 / Double(pixelHeight))
            panelWidth = Int(Double(pixelWidth) * fit) & ~1
            panelHeight = Int(Double(pixelHeight) * fit) & ~1
            return hidpi + ["\(prefix)panel-width=\(panelWidth)", "\(prefix)panel-height=\(panelHeight)", "\(prefix)ui-scale=1"]
        }
        if pixelWidth > 2560 || pixelHeight > 1600 || (scale == 2 && (pixelWidth < 2048 || pixelHeight < 1536)) {
            panelWidth = 2560
            panelHeight = 1600
        }
        var globals = hidpi + ["\(prefix)panel-width=\(panelWidth)", "\(prefix)panel-height=\(panelHeight)", "\(prefix)ui-scale=\(scale)"]
        if (panelWidth, panelHeight) != (pixelWidth, pixelHeight) {
            globals += ["\(prefix)host-width=\(pixelWidth)", "\(prefix)host-height=\(pixelHeight)", "\(prefix)host-scale=\(scale)"]
        }
        return globals
    }
    #endif

    /// Pixel size of a full-screen window on the host's main display, and its backing scale.
    /// On a Mac with a notch, full-screen windows stay below it, so the notch strip is left out.
    /// Even sizes, as VirtualIntelMac's display agent requires.
    private var hostFullScreenPixelSize: (Int, Int, Int)? {
        #if os(macOS)
        guard let mode = CGDisplayCopyDisplayMode(CGMainDisplayID()), mode.width > 0, mode.height > 0 else {
            return nil
        }
        let scale = mode.pixelWidth > mode.width ? 2 : 1
        var notch = 0
        if #available(macOS 12, *), let screen = NSScreen.screens.first {
            notch = Int(screen.safeAreaInsets.top.rounded(.up))
        }
        let pixelWidth = mode.pixelWidth & ~1
        let pixelHeight = (mode.pixelHeight * (mode.height - notch) / mode.height) & ~1
        guard pixelWidth >= 640, pixelHeight >= 400 else {
            return nil
        }
        return (pixelWidth, pixelHeight, scale)
        #else
        return nil
        #endif
    }

    /// Mojave and later on apple-gfx-pci start at the host's full-screen size, as VirtualIntelMac
    /// starts them at its window size, instead of QEMU's default 1920x1080, which doesn't fit a
    /// full-screen window (on a notch Mac, the area below the notch) and gets letterboxed.
    private var appleGfxInitialDisplayMode: String? {
        guard let host = hostFullScreenPixelSize, host.0 <= 8192, host.1 <= 8192 else {
            return nil
        }
        return "\(host.0)x\(host.1)@60"
    }

    private func isDisplayPassthroughOpenGL(_ display: UTMQemuConfigurationDisplay) -> Bool {
        #if os(macOS)
        return display.hardware.rawValue == "vmware-svga" && display.isPassthroughOpenGL
        #else
        return false
        #endif
    }

    private var rendererBackend: UTMQEMURendererBackend {
        let rawValue = UserDefaults.standard.integer(forKey: "QEMURendererBackend")
        return UTMQEMURendererBackend(rawValue: rawValue) ?? .qemuRendererBackendDefault
    }

    private var glBackend: String {
        if isGLSupported && !isRemoteSpice {
            #if os(macOS)
            if rendererBackend == .qemuRendererBackendCGL {
                return "core"
            } else {
                return "es"
            }
            #else
            return "on"
            #endif
        } else {
            return "off"
        }
    }

    private var vulkanDriver: UTMQEMUVulkanDriver {
        let rawValue = UserDefaults.standard.integer(forKey: "QEMUVulkanDriver")
        return UTMQEMUVulkanDriver(rawValue: rawValue) ?? .qemuVulkanDriverDefault
    }

    private var directXDriver: UTMQEMUDirectXDriver {
        let rawValue = UserDefaults.standard.integer(forKey: "QEMUDirectXDriver")
        return UTMQEMUDirectXDriver(rawValue: rawValue) ?? .qemuDirectXDriverDefault
    }

    private var isVulkanSupported: Bool {
        isGLSupported &&
        (rendererBackend == .qemuRendererBackendAngleMetal || rendererBackend == .qemuRendererBackendDefault) &&
        vulkanDriver != .qemuVulkanDriverDisabled
    }

    private var isNeptuneSupported: Bool {
        if #available(macOS 13, iOS 16, *) {
            return isGLSupported &&
            (rendererBackend == .qemuRendererBackendAngleMetal || rendererBackend == .qemuRendererBackendDefault) &&
            directXDriver != .qemuDirectXDriverDisabled
        } else {
            return false
        }
    }

    private var isSparc: Bool {
        system.architecture == .sparc || system.architecture == .sparc64
    }

    private var isRemoteSpice: Bool {
        qemu.spiceServerPort != nil
    }

    private var isClassicMacM68K: Bool {
        system.architecture == .m68k && system.target.rawValue == QEMUTarget_m68k.q800.rawValue
    }

    private static let radeonR300DefaultVramMib = 128

    private func isRadeonR300(_ display: UTMQemuConfigurationDisplay) -> Bool {
        (isClassicMacNewWorld || isPowerMacG5) && display.hardware.rawValue == QEMUDisplayDevice_ppc.ati_radeon_9700.rawValue
    }

    /// The Radeon 9000 (RV250) for Mac OS X 10.2 Jaguar, which has no R300 driver.
    private func isRadeonRV250(_ display: UTMQemuConfigurationDisplay) -> Bool {
        isClassicMacNewWorld && display.hardware.rawValue == QEMUDisplayDevice_ppc.ati_radeon_9000.rawValue
    }

    private static let radeonR100DefaultVramMib = 32

    /// The Radeon 7000 (R100) for Mac OS 9: ati-vga with ATI's own drivers, no qemu_vga NDRV.
    private func isRadeonR100(_ display: UTMQemuConfigurationDisplay) -> Bool {
        isClassicMacNewWorld && display.hardware.rawValue == QEMUDisplayDevice_ppc.ati_radeon_7000.rawValue
    }

    private var isRadeonR100Used: Bool {
        displays.contains { isRadeonR100($0) }
    }

    /// Resolution the guest starts in: the size the user asked for with `-g` (so the
    /// firmware, the card's preferred mode and the mode Mac OS 9 saved all agree from
    /// power-on to the desktop), else the host's full-screen size in points, below the
    /// notch; 1024x768 when unknown. A Radeon 7000 drives at most 2048x1536: a larger
    /// screen gets the largest size of its shape within that.
    private var radeonR100InitialSize: (Int, Int) {
        if let size = userArgumentsGraphicSize {
            return size
        }
        guard let host = hostFullScreenPixelSize else {
            return (1024, 768)
        }
        var width = Double(host.0 / host.2), height = Double(host.1 / host.2)
        let fit = min(1, 2048 / width, 1536 / height)
        width *= fit
        height *= fit
        // CRTC widths are whole 8-pixel characters
        return (Int(width) & ~7, Int(height) & ~1)
    }

    /// Tiger and Leopard have no HiDPI: the host screen in points, below the notch, so a
    /// mode fills it 1:1 in full screen on any Mac.
    private var radeonPanelSize: (Int, Int)? {
        guard let host = hostFullScreenPixelSize else {
            return nil
        }
        return (host.0 / host.2, host.1 / host.2)
    }

    private func isRadeon(_ display: UTMQemuConfigurationDisplay) -> Bool {
        isRadeonR300(display) || isRadeonRV250(display)
    }

    private var isRadeonRV250Used: Bool {
        displays.contains { isRadeonRV250($0) }
    }

    /// Either Radeon: both take slot 0xE, the hardware-cursor NDRV and the Mac OS X NVRAM layout.
    private var isRadeonUsed: Bool {
        displays.contains { isRadeon($0) }
    }

    /// Mac OS X 10.4/10.5 PowerPC guest (Radeon 9700): gets VirtualIntelMac's guest helpers
    /// (PowerPC build in the guest kit) on two PCI serial ports. Tiger and Leopard name a QEMU
    /// pci-serial /dev/cu.pci-serialNN, NN being the decimal PCI slot: the agent uses slot 0x1d
    /// (pci-serial29), the clipboard 0x1e (pci-serial30). Slot 0x1f gets no interrupt in OpenBIOS.
    /// Earlier releases have no PCI serial driver; the ports stay unused there.
    var isMacOSXPPCGuest: Bool {
        isRadeonR300Used
    }

    /// Mac OS 9 on a NewWorld Mac (mac99 without the Mac OS X Radeon 9700 profile): its text
    /// clipboard goes through the UTM Clipboard extension (guest kit) on a VirtIO console port,
    /// driven by the .VirtioSerial driver in the ppc-ndrvloader UTM passes.
    var isMacOS9Guest: Bool {
        isClassicMacNewWorld && !isRadeonR300Used
    }

    /// PCI slot for the n-th VirtIO device of a Mac OS 9 guest (tablet 0, console 1, 9p 2).
    ///
    /// mac99 has four PCI interrupt lines (pin A of slot s uses line s % 4), so devices share
    /// them. Mac OS 9 keeps one handler per line: a driver installing its handler replaces the
    /// one already there. Apple's drivers (USB, Ethernet, ATI) do not pass on interrupts that
    /// are not theirs, so a VirtIO device sharing their line is never serviced and its level
    /// interrupt fires for ever (boot hangs at "Starting Up"). The classicvirtio drivers do
    /// pass them on, so all VirtIO devices go together on one line no Apple device uses:
    /// slots 0x14, 0x18 and 0x1c, which the built-in and auto-placed devices never reach.
    private func macOS9VirtioAddress(_ index: Int) -> String {
        "addr=0x" + String(0x14 + 4 * index, radix: 16)
    }

    /// The Radeon 9700 (Mac OS X 10.3-10.5), which needs its own OpenBIOS and boot properties.
    private var isRadeonR300Used: Bool {
        displays.contains { isRadeonR300($0) }
    }

    private var radeonVramMib: Int {
        displays.first.flatMap { $0.vgaRamMib } ?? Self.radeonR300DefaultVramMib
    }

    /// An installed Mac OS X 10.4 stretches USB tablet input by about 1.1775
    /// about the screen centre, so the guest cursor drifts away from the host
    /// pointer (which UTM draws itself with the Radeon's hardware cursor).
    /// QEMU's usb-tablet `abs-scale` undoes it (1/10000 units).
    private static let macOSXTabletScale = 11775

    /// True when the user's own QEMU arguments already add a USB tablet
    /// (e.g. `-usbdevice tablet`), so UTM must not add a second one.
    private var userArgumentsAddTablet: Bool {
        qemu.additionalArguments.contains { $0.string.contains("tablet") }
    }

    /// Width and height of a `-g WxH[xD]` in the user's own arguments.
    private var userArgumentsGraphicSize: (Int, Int)? {
        for argument in qemu.additionalArguments {
            let words = argument.string.split(separator: " ").map(String.init)
            for (i, word) in words.enumerated() where word == "-g" && i + 1 < words.count {
                let parts = words[i + 1].split(separator: "x").compactMap { Int($0) }
                if parts.count >= 2, parts[0] > 0, parts[1] > 0 {
                    return (parts[0], parts[1])
                }
            }
        }
        return nil
    }

    /// A Power Mac G4 (mac99 with a 32-bit CPU).
    private var isClassicMacNewWorld: Bool {
        [.ppc, .ppc64].contains(system.architecture) && system.target.rawValue == QEMUTarget_ppc.mac99.rawValue && !isPowerMacG5
    }

    /// A Power Mac G5 (mac99 with a 970 CPU). Its on-board devices sit behind HyperTransport
    /// bridges; cards go to the U3's own bus, `pci.0`.
    private var isPowerMacG5: Bool {
        system.isPowerMacG5
    }

    /// The real machines had one or two processors, four at most.
    private static let powerMacG5DefaultCpuCount = 2
    private static let powerMacG5MaxCpuCount = 4

    /// The aCube Sam460ex board has one CPU, and with -nodefaults it has neither its SATA
    /// controller nor its UART, which its firmware needs to start.
    private var isSam460ex: Bool {
        [.ppc, .ppc64].contains(system.architecture) && system.target.rawValue == QEMUTarget_ppc.sam460ex.rawValue
    }

    /// The most CPUs QEMU starts each PowerPC board with (`cpu-max` in `query-machines`).
    /// powernv and pseries take more than any host has.
    private static let powerPCMaxCpuCounts: [String: Int] = [
        "40p": 1,
        "amigaone": 1,
        "bamboo": 1,
        "g3beige": 1,
        "mac99": 1,
        "none": 1,
        "pegasos2": 1,
        "sam460ex": 1,
        "virtex-ml507": 1,
        "mpc8544ds": 15,
        "ppce500": 32,
    ]

    private var powerPCMaxCpuCount: Int? {
        guard [.ppc, .ppc64].contains(system.architecture) else {
            return nil
        }
        if isPowerMacG5 {
            return Self.powerMacG5MaxCpuCount
        }
        return Self.powerPCMaxCpuCounts[system.target.rawValue]
    }

    /// Board devices that QEMU only creates without -nodefaults.
    @QEMUArgumentBuilder private var boardArguments: [QEMUArgument] {
        if isSam460ex {
            // one SiI3112 SATA controller (two buses of one unit) for every two IDE drives
            let ideDrives = drives.filter { $0.interface == .ide && ($0.imageType == .disk || $0.imageType == .cd) }.count
            for _ in stride(from: 0, to: ideDrives, by: 2) {
                f("-device")
                f("sii3112")
            }
            // the board maps its UART only when it has a backend, and U-Boot does not start without it
            if !serials.contains(where: { $0.target == .autoDevice }) {
                f("-serial")
                f("null")
            }
        }
    }

    @QEMUArgumentBuilder private var serialArguments: [QEMUArgument] {
        for i in serials.indices {
            f("-chardev")
            switch serials[i].mode {
            case .builtin:
                f("spiceport,id=term\(i),name=com.utmapp.terminal.\(i)")
            case .tcpClient:
                "socket"
                "id=term\(i)"
                "port=\(serials[i].tcpPort ?? 1234)"
                "host=\(serials[i].tcpHostAddress ?? "example.com")"
                "server=off"
                f()
            case .tcpServer:
                "socket"
                "id=term\(i)"
                "port=\(serials[i].tcpPort ?? 1234)"
                "host=\(serials[i].isRemoteConnectionAllowed == true ? "0.0.0.0" : "127.0.0.1")"
                "server=on"
                "wait=\(serials[i].isWaitForConnection == true ? "on" : "off")"
                f()
            #if os(macOS)
            case .ptty:
                f("pty,id=term\(i)")
            #endif
            }
            switch serials[i].target {
            case .autoDevice:
                f("-serial")
                f("chardev:term\(i)")
            case .manualDevice:
                f("-device")
                f("\(serials[i].hardware?.rawValue ?? "invalid"),chardev=term\(i)")
            case .monitor:
                f("-mon")
                f("chardev=term\(i),mode=readline")
            case .gdb:
                f("-gdb")
                f("chardev:term\(i)")
            }
        }
    }
    
    @QEMUArgumentBuilder private var cpuArguments: [QEMUArgument] {
        if system.cpu.rawValue == system.architecture.cpuType.default.rawValue {
            // if default and not hypervisor, we don't pass any -cpu argument for x86 and use host for ARM
            if isHypervisorUsed {
                #if arch(x86_64)
                if let cpu = highestIntelCPUConfigurationForHost() {
                    f("-cpu")
                    cpu
                    if system.architecture == .x86_64 {
                        // Windows uses the TSC as its clock only if it is invariant and no hypervisor is reported.
                        "+invtsc"
                        "-hypervisor"
                    }
                    f()
                }
                #else
                f("-cpu")
                f("host")
                #endif
            } else if system.architecture == .aarch64 {
                // ARM64 QEMU does not support "-cpu default" so we hard code a sensible default
                f("-cpu")
                f("cortex-a72")
            } else if system.architecture == .arm {
                // ARM64 QEMU does not support "-cpu default" so we hard code a sensible default
                f("-cpu")
                f("cortex-a15")
            } else if isIntelMacGuest {
                // VirtualIntelMac 2.2's Penryn profile; TSC at 1.2 GHz (Snow Leopard's
                // 64-bit commpage needs more than ~1 GHz)
                f("-cpu")
                f("Penryn,vendor=GenuineIntel,+sse4.2,+popcnt,+aes,+pclmulqdq,+pcid,tsc-frequency=1200000000,vmware-cpuid-freq=off")
            } else if system.architecture == .x86_64, let cpu = highestIntelCPUConfigurationForHost() {
                f("-cpu")
                f(cpu)
            }
        } else {
            f("-cpu")
            system.cpu
            for flag in system.cpuFlagsAdd {
                "+\(flag.rawValue)"
            }
            for flag in system.cpuFlagsRemove {
                "-\(flag.rawValue)"
            }
            f()
        }
        let emulatedCpuCount = self.emulatedCpuCount
        f("-smp")
        "cpus=\(emulatedCpuCount.1)"
        "sockets=1"
        "cores=\(emulatedCpuCount.0)"
        "threads=\(emulatedCpuCount.1/emulatedCpuCount.0)"
        f()
        if isIntelMacGuest && system.target.rawValue.contains("q35") {
            // route PIRQ F like VirtualIntelMac so Apple's 8254X driver keeps its link IRQ
            f("-global")
            f("ICH9-LPC.x-apic-pirq-f-native-only=on")
        }
        if isIntelMacGuest {
            // a reset ends QEMU and UTM starts a new process, as VirtualIntelMac
            // reboots: Hybrid Hypervisor would otherwise run the next boot's
            // firmware on TCG with every RAM write tracked (minutes at the logo)
            f("-action")
            f("reboot=shutdown")
        }
    }
    
    private static func sysctlIntRead(_ name: String) -> UInt64 {
        var value: UInt64 = 0
        var size = MemoryLayout<UInt64>.size
        sysctlbyname(name, &value, &size, nil, 0)
        return value
    }
    
    /// Cores and CPUs for -smp, limited to what the board supports, as QEMU refuses to start
    /// a board with more CPUs than that, whether they come from the host or from the user.
    private var emulatedCpuCount: (Int, Int) {
        let count = requestedCpuCount
        if let maxCpuCount = powerPCMaxCpuCount, count.1 > maxCpuCount || count.1 < 1 {
            return (maxCpuCount, maxCpuCount)
        }
        return count
    }

    private var requestedCpuCount: (Int, Int) {
        let singleCpu = (1, 1)
        let hostPhysicalCpu = Int(Self.sysctlIntRead("hw.physicalcpu"))
        let hostLogicalCpu = Int(Self.sysctlIntRead("hw.logicalcpu"))
        let userCpu = system.cpuCount
        if userCpu > 0 || hostPhysicalCpu == 0 {
            return (userCpu, userCpu) // user override
        }
        if isIntelMacGuest {
            return (4, 4) // VirtualIntelMac's default; the Hybrid Hypervisor runs up to 8
        }
        if isPowerMacG5 {
            return (Self.powerMacG5DefaultCpuCount, Self.powerMacG5DefaultCpuCount)
        }
        // SPARC5 defaults to single CPU
        if isSparc {
            return singleCpu
        }
        #if arch(arm64)
        let hostPcorePhysicalCpu = Int(Self.sysctlIntRead("hw.perflevel0.physicalcpu"))
        let hostPcoreLogicalCpu = Int(Self.sysctlIntRead("hw.perflevel0.logicalcpu"))
        // in ARM we can only emulate other weak architectures
        let weakArchitectures: [QEMUArchitecture] = [.alpha, .arm, .aarch64, .avr, .mips, .mips64, .mipsel, .mips64el, .ppc, .ppc64, .riscv32, .riscv64, .xtensa, .xtensaeb]
        if weakArchitectures.contains(system.architecture) {
            if hostPcorePhysicalCpu > 0 {
                return (hostPcorePhysicalCpu, hostPcoreLogicalCpu)
            } else {
                return (hostPhysicalCpu, hostLogicalCpu)
            }
        } else {
            return singleCpu
        }
        #elseif arch(x86_64)
        // in x86 we can emulate weak on strong
        return (hostPhysicalCpu, hostLogicalCpu)
        #else
        return singleCpu
        #endif
    }
    
    private var isHypervisorUsed: Bool {
        system.architecture.hasHypervisorSupport && qemu.hasHypervisor
    }
    
    private var isQ35: Bool {
        let target = system.target.rawValue
        return target == "q35" || target.hasPrefix("pc-q35-")
    }

    /// Interrupt remapping lets the guest run its local APIC in x2APIC mode, where APIC accesses are
    /// MSR exits instead of MMIO exits that hold the global lock. DMA translation stays off.
    private var isInterruptRemappingUsed: Bool {
        system.architecture == .x86_64 && isHypervisorUsed && isQ35 && qemu.hasInterruptRemapping
    }

    @QEMUArgumentBuilder private var iommuArguments: [QEMUArgument] {
        if isInterruptRemappingUsed {
            f("-device")
            "intel-iommu"
            "intremap=on"
            "eim=on"
            "dma-translation=off"
            f()
        }
    }

    /// Keeps guest RAM resident so the host does not compress or swap it.
    private var isMemoryLockUsed: Bool {
        system.architecture == .x86_64 && isHypervisorUsed && qemu.hasMemoryLock
    }

    private var isTSOUsed: Bool {
        system.architecture.hasTSOSupport && qemu.hasTSO
    }
    
    private var isUsbUsed: Bool {
        system.architecture.hasUsbSupport && system.target.hasUsbSupport && input.usbBusSupport != .disabled
    }
    
    private var isSecureBootUsed: Bool {
        system.hasSecureBootSupport && qemu.hasTPMDevice
    }
    
    @QEMUArgumentBuilder private var machineArguments: [QEMUArgument] {
        f("-machine")
        system.target
        f(machineProperties)
        if isHypervisorUsed {
            f("-accel")
            "hvf"
            if isTSOUsed {
                "tso=on"
            }
            if isVulkanSupported {
                "ipa-granule-size=0x1000"
            }
            f()
        } else {
            f("-accel")
            "tcg"
            if system.isForceMulticore || isIntelMacGuest {
                "thread=multi"
            }
            var tbSize = system.effectiveJitCacheSizeMib
            if system.jitCacheSize == 0 && (isClassicMacNewWorld || isPowerMacG5) {
                // Mac OS X PPC fills a few hundred MiB with translated code on
                // boot and desktop alone; a full cache throws everything away and
                // translates it again (ppc-osx-vgpu: 1 GiB lasted ~45 min incl. Doom 3).
                tbSize = max(tbSize, 1024)
            }
            "tb-size=\(tbSize)"
            #if WITH_JIT
            // use mirror mapping when we don't have JIT entitlements
            if !UTMCapabilities.current.contains(.hasJitEntitlements) {
                "split-wx=on"
            }
            #endif
            f()
        }
    }
    
    private var machineProperties: String {
        let target = system.target.rawValue
        let architecture = system.architecture.rawValue
        var properties = qemu.machinePropertyOverride ?? ""
        if isPcCompatible {
            properties = properties.appendingDefaultPropertyName("vmport", value: "off")
            // disable PS/2 emulation if we are not legacy input and it's not explicitly enabled
            if isUsbUsed && !qemu.hasPS2Controller {
                properties = properties.appendingDefaultPropertyName("i8042", value: "off")
            }
            #if os(macOS)
            if useCoreAudioBackend && sound.contains(where: { $0.hardware.rawValue == "pcspk" }) {
                properties = properties.appendingDefaultPropertyName("pcspk-audiodev", value: "audio1")
            }
            #endif
            // disable HPET because it causes issues for some OS and also hinders performance
            properties = properties.appendingDefaultPropertyName("hpet", value: "off")
            if isIntelMacGuest {
                properties = properties.appendingDefaultPropertyName("memory-backend", value: "pvg-ram")
            }
        }
        if target == "virt" || target.hasPrefix("virt-") && !architecture.hasPrefix("riscv") {
            if #available(macOS 12.4, iOS 15.5, *, *) {
                // default highmem value is fine here
            } else {
                // a kernel panic is triggered on M1 Max if highmem=on and running < macOS 12.4
                properties = properties.appendingDefaultPropertyName("highmem", value: "off")
            }
            // required to boot Windows ARM on TCG
            if system.architecture == .aarch64 && !isHypervisorUsed {
                properties = properties.appendingDefaultPropertyName("virtualization", value: "on")
            }
            // required for > 8 CPUs, improves performance regardless
            if system.architecture == .aarch64 {
                properties = properties.appendingDefaultPropertyName("gic-version", value: "3")
            }
        }
        if isClassicMacM68K {
            if sound.contains(where: { $0.hardware.rawValue == QEMUSoundDevice_m68k.asc.rawValue }) {
                properties = properties.appendingDefaultPropertyName("audiodev", value: "audio0")
            }
        }
        if isClassicMacNewWorld || isPowerMacG5 {
            properties = properties.appendingDefaultPropertyName("via", value: "pmu")
            if isRadeonUsed {
                // the Radeon's hardware cursor is driven by this NDRV
                properties = properties.appendingDefaultPropertyName("ndrv", value: "qemu_vga_hwc.ndrv")
                // NVRAM layout Mac OS X can read: nvram and bless (the last
                // step of an install) fail without it
                properties = properties.appendingDefaultPropertyName("osx-nvram", value: "on")
                // H.264 decoded by the host (VideoToolbox) for the guest kit's
                // QuickTime component; without the component nothing changes
                properties = properties.appendingDefaultPropertyName("host-video", value: "on")
            }
        }
        return properties
    }
    
    @QEMUArgumentBuilder private var architectureArguments: [QEMUArgument] {
        if (isClassicMacNewWorld || isPowerMacG5) && isRadeonUsed {
            // Mac OS X does not sleep while the case is open; like S3 below,
            // only the display is turned off
            f("-global")
            f("via-pmu.case-open=on")
        }
        if system.architecture == .x86_64 || system.architecture == .i386 {
            f("-global")
            f("PIIX4_PM.disable_s3=1") // applies for pc-i440fx-* types
            f("-global")
            f("ICH9-LPC.disable_s3=1") // applies for pc-q35-* types
        }
        if isIntelMacGuest {
            // VirtualIntelMac: no reliable S3/S4 resume, so hibernation is not offered either
            f("-global")
            f("ICH9-LPC.disable_s4=1")
        }
        if isIntelMacGuest && !isIntelMacAppleGfxGuest {
            // VirtualIntelMac (Snow Leopard … High Sierra): a period memory speed in the
            // DIMM records its MacPro5,1 profile keeps
            f("-smbios")
            f("type=17,speed=1066")
        }
        if qemu.hasUefiBoot, let prefix = UTMQemuConfigurationQEMU.uefiImagePrefix(forArchitecture: system.architecture) {
            let secure = isSecureBootUsed ? "-secure" : ""
            let bios = resourceURL.appendingPathComponent("\(prefix)\(secure)-code.fd")
            let vars = qemu.efiVarsURL ?? URL(fileURLWithPath: "/\(QEMUPackageFileName.efiVariables.rawValue)")
            if !hasCustomBios && FileManager.default.fileExists(atPath: bios.path) {
                f("-drive")
                "if=pflash"
                "format=raw"
                "unit=0"
                "file.filename="
                bios
                "file.locking=off"
                "readonly=on"
                f()
                f("-drive")
                "if=pflash"
                "unit=1"
                "file.filename="
                vars
                if !isUseFileLock {
                    "file.locking=off"
                }
                f()
            }
        }
        if isClassicMacM68K {
            let declrom = resourceURL.appendingPathComponent("m68k-declrom")
            f("-device")
            "nubus-virtio-mmio"
            "romfile="
            declrom
            f()
        }
        if isPowerMacG5 {
            if !hasCustomBios {
                f("-bios")
                f("openbios-ppc-g5")
            }
            // startup disk and boot arguments, as the Mac's flash keeps them
            f("-drive")
            "if=mtd"
            "format=raw"
            "file.filename="
            qemu.macNvramURL ?? URL(fileURLWithPath: "/\(QEMUPackageFileName.macNvram.rawValue)")
            if !isUseFileLock {
                "file.locking=off"
            }
            f()
            if isRadeonR300Used {
                f("-prom-env")
                f("vga-ndrv?=true")
                // The Mac OS X driver finds the card through these OpenFirmware properties.
                let vramBytes = String(radeonVramMib * 1024 * 1024, radix: 16)
                f("-prom-env")
                f(#"boot-command=" /pci/ATY" ['] find-device catch 0= if h# \#(vramBytes) encode-int " VRAM,totalsize" property " ATY,R300" encode-string " model" property " 113-A06500-124" encode-string " ATY,Rom#" property " 109-A06501-00" encode-string " ATY,Card#" property " 1.88" encode-string " ATY,Fcode" property device-end then boot"#)
            }
        } else if isRadeonUsed {
            if !hasCustomBios {
                // only the OpenBIOS VGA table (the card's PCI ID) differs
                f("-bios")
                f(isRadeonRV250Used ? "openbios-ppc-rv250" : "openbios-ppc-r300")
            }
            f("-global")
            f("uni-north-pci.agp-capable=on")
        }
        if isRadeonR100Used && !hasCustomBios {
            f("-bios")
            f("openbios-ppc-r100-retail")
        }
        if isClassicMacNewWorld {
            let ndrvloader = resourceURL.appendingPathComponent("ppc-ndrvloader")
            f("-device")
            "loader"
            "addr=0x4000000"
            "file="
            ndrvloader
            f()
            f("-prom-env")
            if isRadeonRV250Used {
                // Jaguar's driver only needs the VRAM size.
                let vramBytes = String(radeonVramMib * 1024 * 1024, radix: 16)
                f(#"boot-command=" /pci@f2000000/QEMU,VGA@e" ['] find-device catch 0= if h# \#(vramBytes) encode-int " VRAM,totalsize" property device-end then init-program go"#)
            } else if isRadeonR300Used {
                // The Mac OS X driver finds the card through these OpenFirmware properties.
                let vramBytes = String(radeonVramMib * 1024 * 1024, radix: 16)
                f(#"boot-command=" /pci@f2000000/QEMU,VGA@e" ['] find-device catch 0= if h# \#(vramBytes) encode-int " VRAM,totalsize" property " ATY,R300" encode-string " model" property " 113-A06500-124" encode-string " ATY,Rom#" property " 109-A06501-00" encode-string " ATY,Card#" property " 1.88" encode-string " ATY,Fcode" property device-end then init-program go"#)
            } else {
                f("boot-command=init-program go")
            }
        }
        f("-m")
        system.memorySize
        f()
        if isIntelMacGuest {
            // As VirtualIntelMac on Apple silicon, for every Intel Mac guest: guest RAM in
            // POSIX shared memory, named under the app group so the sandbox allows it
            // (QEMU_SHM_APP_GROUP). The PVG helper maps it from a shared file descriptor.
            // Builds without an app group (unsigned) use a file.
            f("-object")
            if appGroupIdentifier != nil {
                "memory-backend-shm"
                "id=pvg-ram"
                "size=\(system.memorySize)M"
                "share=on"
            } else {
                "memory-backend-file"
                "id=pvg-ram"
                "size=\(system.memorySize)M"
                "mem-path="
                resourceURL
                "share=on"
            }
            f()
        }
        if isIntelMacAppleGfxGuest {
            // VirtualIntelMac's GL command transport (no display): the guest's GL engine
            // selector uses PassthroughOpenGL when this device is present
            f("-device")
            "vim-gl-headless"
            f()
        }
        if isMemoryLockUsed {
            f("-overcommit")
            f("mem-lock=on")
        }
    }
    
    var hasCustomBios: Bool {
        for drive in drives {
            if drive.imageType == .disk || drive.imageType == .cd {
                if drive.interface == .pflash {
                    return true
                }
            } else if drive.imageType == .bios || drive.imageType == .linuxKernel {
                return true
            }
        }
        return false
    }
    
    private var resourceURL: URL {
        #if DEBUG
        if let override = Self.resourceURLOverride {
            return override
        }
        #endif
        return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!.appendingPathComponent("qemu", isDirectory: true)
    }

    #if DEBUG
    /// Replaces the QEMU resource cache so tests can control which firmware images exist.
    nonisolated(unsafe) static var resourceURLOverride: URL?
    #endif
    
    private var soundBackend: UTMQEMUSoundBackend {
        let value = UserDefaults.standard.integer(forKey: "QEMUSoundBackend")
        if let backend = UTMQEMUSoundBackend(rawValue: value), backend != .qemuSoundBackendMax {
            return backend
        } else {
            return .qemuSoundBackendDefault
        }
    }
    
    private var useCoreAudioBackend: Bool {
        #if os(iOS) || os(visionOS)
        return false
        #else
        // only support SPICE audio if we are running remotely
        if isRemoteSpice {
            return false
        }
        // pcspk doesn't work with SPICE audio
        if sound.contains(where: { $0.hardware.rawValue == "pcspk" }) {
            return true
        }
        if soundBackend == .qemuSoundBackendCoreAudio {
            return true
        }
        return false
        #endif
    }

    private func isInternalAudioDevice(_ device: any QEMUSoundDevice) -> Bool {
        [QEMUSoundDevice_i386.pcspk.rawValue, QEMUSoundDevice_ppc.screamer.rawValue, QEMUSoundDevice_m68k.asc.rawValue].contains(device.rawValue)
    }

    @QEMUArgumentBuilder private var soundArguments: [QEMUArgument] {
        // the screamer is built into Power Macs, so it needs a backend even when another card is selected
        let hasScreamer = system.target.isPowerMacMachine || sound.contains(where: { $0.hardware.rawValue == QEMUSoundDevice_ppc.screamer.rawValue })
        if sound.isEmpty {
            f("-audio")
            f("none")
        } else if hasScreamer {
            #if os(iOS) || os(visionOS)
            f("-audio")
            f("none")
            #else
            // force CoreAudio backend for mac99 which only supports 44100 Hz
            f("-audio")
            f("coreaudio")
            #endif
        }
        if useCoreAudioBackend {
            f("-audiodev")
            "coreaudio"
            f("id=audio1")
        }
        f("-audiodev")
        "spice"
        f("id=audio0")
        // screamer has no extra device, pcspk is handled in machineProperties
        for _sound in sound.filter({ !isInternalAudioDevice($0.hardware) }) {
            f("-device")
            _sound.hardware
            if _sound.hardware.rawValue.contains("hda") {
                f()
                f("-device")
                if soundBackend == .qemuSoundBackendCoreAudio && useCoreAudioBackend {
                    "hda-output"
                    "audiodev=audio1"
                } else {
                    "hda-duplex"
                    "audiodev=audio0"
                }
                f()
            } else {
                if soundBackend == .qemuSoundBackendCoreAudio && useCoreAudioBackend {
                    f("audiodev=audio1")
                } else {
                    f("audiodev=audio0")
                }
            }
        }
    }
    
    @QEMUArgumentBuilder private var drivesArguments: [QEMUArgument] {
        var busInterfaceMap: [String: Int] = [:]
        let disableBootindex = shouldDisableBootIndex
        for drive in drives {
            let hasImage = !drive.isExternal && drive.imageURL != nil
            if drive.imageType == .disk || drive.imageType == .cd {
                driveArgument(for: drive, busInterfaceMap: &busInterfaceMap, disableBootIndex: disableBootindex)
            } else if hasImage {
                switch drive.imageType {
                case .bios:
                    f("-bios")
                    drive.imageURL!
                case .linuxKernel:
                    f("-kernel")
                    drive.imageURL!
                case .linuxInitrd:
                    f("-initrd")
                    drive.imageURL!
                case .linuxDtb:
                    f("-dtb")
                    drive.imageURL!
                default:
                    f()
                }
                f()
            }
        }
    }

    private var isPcCompatible: Bool {
        guard system.architecture == .x86_64 || system.architecture == .i386 else {
            return false
        }
        return system.target.rawValue.starts(with: "pc") || system.target.rawValue == "q35" || system.target.rawValue == "isapc"
    }

    /// The SCSI controller device, or nil when the machine has a built-in SCSI bus.
    /// ARM64 kernels such as RHEL's lack the LSI driver and the ARM64 UEFI firmware
    /// cannot boot from it, so ARM64 virt machines use VirtIO SCSI.
    private var scsiControllerDevice: String? {
        switch system.architecture {
        case .sparc, .sparc64:
            return nil
        case .m68k:
            return system.target.rawValue == QEMUTarget_m68k.virt.rawValue ? "virtio-scsi-device" : nil
        case .aarch64 where system.target.rawValue.hasPrefix("virt"):
            return "virtio-scsi-pci"
        default:
            return "lsi53c895a"
        }
    }

    /// These machines are hard coded to have one IDE unit per bus in QEMU
    private var isIdeInterfaceSingleUnit: Bool {
        isPcCompatible ||
        system.target.rawValue == "microvm" ||
        system.target.rawValue == "cubieboard" ||
        system.target.rawValue == "highbank" ||
        system.target.rawValue == "midway" ||
        system.target.rawValue == "xlnx_zcu102" ||
        isSam460ex
    }
    
    @QEMUArgumentBuilder private func driveArgument(for drive: UTMQemuConfigurationDrive, busInterfaceMap: inout [String: Int], disableBootIndex: Bool = false) -> [QEMUArgument] {
        let isRemovable = drive.imageType == .cd || drive.isExternal
        let isCd = drive.imageType == .cd && drive.interface != .floppy
        var bootindex = busInterfaceMap["boot", default: 0]
        var busindex = busInterfaceMap[drive.interface.rawValue, default: 0]
        var realInterface = QEMUDriveInterface.none
        if drive.interface == .ide {
            f("-device")
            if isCd {
                "ide-cd"
            } else {
                "ide-hd"
            }
            if isPowerMacG5 {
                // hard disks on the two SATA ports; optical drives, and disks past the
                // second, on the ATA-100 (QEMU counts two unused KeyLargo buses first)
                let sataIndex = busInterfaceMap["g5-sata", default: 0]
                if !isCd && sataIndex < 2 {
                    "bus=sata.\(sataIndex)"
                    busInterfaceMap["g5-sata"] = sataIndex + 1
                } else {
                    let ataIndex = busInterfaceMap["g5-ata", default: 0]
                    "bus=ide.2"
                    "unit=\(ataIndex)"
                    busInterfaceMap["g5-ata"] = ataIndex + 1
                }
            } else if drive.interfaceVersion >= 1 && !isIdeInterfaceSingleUnit {
                "bus=ide.\(busindex / 2)"
                "unit=\(busindex % 2)"
            } else {
                "bus=ide.\(busindex)"
            }
            busindex += 1
            "drive=drive\(drive.id)"
            if !disableBootIndex {
                "bootindex=\(bootindex)"
            }
            bootindex += 1
            f()
        } else if drive.interface == .scsi {
            var bus = "scsi"
            if let controller = scsiControllerDevice {
                bus = "scsi0"
                if busindex == 0 {
                    f("-device")
                    f("\(controller),id=scsi0")
                }
            }
            f("-device")
            if isCd {
                "scsi-cd"
            } else {
                "scsi-hd"
            }
            "bus=\(bus).0"
            "channel=0"
            "scsi-id=\(busindex)"
            busindex += 1
            "drive=drive\(drive.id)"
            if !disableBootIndex {
                "bootindex=\(bootindex)"
            }
            bootindex += 1
            f()
        } else if drive.interface == .virtio {
            f("-device")
            if system.architecture == .s390x {
                "virtio-blk-ccw"
            } else if system.architecture == .m68k {
                "virtio-blk-device"
            } else {
                "virtio-blk-pci"
            }
            "drive=drive\(drive.id)"
            "serial=\(drive.serial)"
            if !disableBootIndex {
                "bootindex=\(bootindex)"
            }
            bootindex += 1
            f()
        } else if drive.interface == .nvme {
            f("-device")
            "nvme"
            "drive=drive\(drive.id)"
            "serial=\(drive.id)"
            if !disableBootIndex {
                "bootindex=\(bootindex)"
            }
            bootindex += 1
            f()
        } else if drive.interface == .usb {
            f("-device")
            // use usb 3 bus for virt system, unless using legacy input setting (this mirrors the code in argsForUsb)
            let isUsb3 = isUsbUsed && system.target.rawValue.hasPrefix("virt")
            "usb-storage"
            "drive=drive\(drive.id)"
            "removable=\(isRemovable)"
            if !disableBootIndex {
                "bootindex=\(bootindex)"
            }
            bootindex += 1
            if isUsb3 {
                "bus=usb-bus.0"
            }
            f()
        } else if drive.interface == .floppy {
            if isPcCompatible {
                f("-device")
                "isa-fdc"
                "id=fdc\(busindex)"
                if !disableBootIndex {
                    "bootindexA=\(bootindex)"
                }
                bootindex += 1
                f()
                f("-device")
                "floppy"
                "unit=0"
                "bus=fdc\(busindex).0"
                busindex += 1
                "drive=drive\(drive.id)"
                f()
            } else {
                realInterface = drive.interface
            }
        } else {
            realInterface = drive.interface
        }
        busInterfaceMap["boot"] = bootindex
        busInterfaceMap[drive.interface.rawValue] = busindex
        f("-drive")
        switch realInterface {
        case .ide:
            "if=ide"
        case .scsi:
            "if=scsi"
        case .sd:
            "if=sd"
        case .mtd:
            "if=mtd"
        case .floppy:
            "if=floppy"
        case .pflash:
            "if=pflash"
        default:
            "if=none"
        }
        if isCd {
            "media=cdrom"
        } else {
            "media=disk"
        }
        "id=drive\(drive.id)"
        if let imageURL = drive.imageURL {
            "file.filename="
            imageURL
        } else if !isCd {
            "file.filename="
            placeholderUrl
        }
        if drive.isReadOnly || isCd {
            if drive.imageURL != nil {
                "file.locking=off"
            }
            "readonly=on"
        } else {
            "discard=unmap"
            "detect-zeroes=unmap"
        }
        if !isUseFileLock && (!isCd || drive.imageURL != nil) {
            "file.locking=off"
        }
        f()
    }

    @QEMUArgumentBuilder private var usbArguments: [QEMUArgument] {
        if system.target.rawValue.hasPrefix("virt") {
            f("-device")
            f("nec-usb-xhci,id=usb-bus")
        } else {
            f("-usb")
        }
        if !isClassicMacNewWorld && !(isPowerMacG5 && userArgumentsAddTablet) {
            f("-device")
            f("usb-tablet,bus=usb-bus.0")
        } else if isRadeonR300Used && !userArgumentsAddTablet {
            // Mac OS X has no virtio-input driver, so give it a USB tablet
            // for the uncaptured (absolute) mouse mode.
            f("-device")
            f("usb-tablet,bus=usb-bus.0")
        }
        if !qemu.hasPS2Controller {
            f("-device")
            f("usb-mouse,bus=usb-bus.0")
            f("-device")
            if isIntelMacGuest {
                // Apple keyboard identity with the host's physical layout, as VirtualIntelMac,
                // so Mac OS X maps ISO and JIS keys without asking for the keyboard type
                f("usb-kbd,bus=usb-bus.0,apple-layout=\(Self.hostKeyboardLayout)")
            } else {
                f("usb-kbd,bus=usb-bus.0")
            }
        }
        if (isClassicMacNewWorld || isPowerMacG5) && input.hasGameController {
            // The host's game controller as a USB gamepad Mac OS X recognises
            // without a driver; UTMGamepadBridge feeds it over this SPICE port.
            f("-chardev")
            f("spiceport,name=com.utmapp.gamepad.0,id=gamepad0")
            f("-device")
            f("poweremu-gamepad,chardev=gamepad0,bus=usb-bus.0")
        }
        #if WITH_USB
        let maxDevices = input.maximumUsbShare
        #if os(macOS)
        // the camera of a Power Mac G4 needs a controller even with no device to share
        let buses = max((maxDevices + 2) / 3, hasMacCamera && isMacOSXPPCGuest ? 1 : 0)
        #else
        let buses = (maxDevices + 2) / 3
        #endif
        if isMacOS9Guest {
            // Mac OS 9 drives only the machine's own OHCI controller: it has no
            // EHCI, UHCI or xHCI driver, and an EHCI it cannot drive on a PCI
            // interrupt line it shares with another device (mac99 has four for
            // every slot) stops that device's interrupts being serviced, which
            // hangs startup when it is the Radeon. Redirect USB devices to the
            // OHCI bus, where Mac OS 9 can use them; QEMU adds a hub there when
            // its ports run out.
        } else if isPowerMacG5 {
            // the machine has a USB 2.0 controller (NEC, five ports), as the real one
        } else if input.usbBusSupport == .usb3_0 && !isMacOSXPPCGuest { // which has no xHCI driver
            var controller = "qemu-xhci"
            if isPcCompatible {
                controller = "nec-usb-xhci"
            }
            for i in 0..<buses {
                f("-device")
                f("\(controller),id=usb-controller-\(i)")
            }
        } else {
            for i in 0..<buses {
                f("-device")
                f("ich9-usb-ehci1,id=usb-controller-\(i)")
                f("-device")
                f("ich9-usb-uhci1,masterbus=usb-controller-\(i).0,firstport=0,multifunction=on")
                f("-device")
                f("ich9-usb-uhci2,masterbus=usb-controller-\(i).0,firstport=2,multifunction=on")
                f("-device")
                f("ich9-usb-uhci3,masterbus=usb-controller-\(i).0,firstport=4,multifunction=on")
            }
        }
        // set up usb forwarding
        for i in 0..<maxDevices {
            f("-chardev")
            f("spicevmc,name=usbredir,id=usbredirchardev\(i)")
            f("-device")
            if isClassicMacNewWorld && !isRadeonR300Used {
                f("usb-redir,chardev=usbredirchardev\(i),id=usbredirdev\(i),bus=usb-bus.0")
            } else if isPowerMacG5 {
                f("usb-redir,chardev=usbredirchardev\(i),id=usbredirdev\(i),bus=usb-bus.2")
            } else {
                f("usb-redir,chardev=usbredirchardev\(i),id=usbredirdev\(i),bus=usb-controller-\(i/3).0")
            }
        }
        #endif
        #if os(macOS)
        if hasMacCamera {
            // VirtualIntelMac's camera; UTMIntelMacCamera connects to the socket and feeds it
            f("-chardev")
            f("socket,id=camera0,path=\(cameraSocketURL.lastPathComponent),server=on,wait=off")
            f("-device")
            if isMacCameraISight {
                f("usb-camera,chardev=camera0,bus=\(macCameraBus),isight=on,fps=\(macCameraFrameRate)")
            } else {
                f("usb-camera,chardev=camera0,bus=\(macCameraBus),functions=\(macCameraFunctions),fps=\(macCameraFrameRate),mjpeg=\(macCameraMJPEGFrames)")
            }
        }
        #endif
    }

    @QEMUArgumentBuilder private var otherInputsArguments: [QEMUArgument] {
        // Mac OS X (the Radeon 9700 guests) has no virtio-input driver and uses
        // the USB tablet. A second absolute device there would break the
        // uncaptured mouse: UTM selects the first absolute mouse QEMU lists,
        // and that is often the virtio tablet the guest ignores.
        if isClassicMacNewWorld && !isRadeonUsed {
            f("-device")
            "virtio-tablet-pci"
            if isMacOS9Guest {
                macOS9VirtioAddress(0)
            }
            f()
        }
        if isClassicMacM68K {
            f("-device")
            f("virtio-tablet-device")
        }
    }

    private func parseNetworkSubnet(from network: UTMQemuConfigurationNetwork) -> (start: String, end: String, mask: String)? {
        guard let net = network.vlanGuestAddress else {
            return nil
        }
        let components = net.split(separator: "/")
        let address: String
        let binaryMask: UInt32
        guard components.count >= 1 else {
            return nil
        }
        if components.count == 2 {
            var netmaskAddr = in_addr()
            if inet_pton(AF_INET, String(components[1]), &netmaskAddr) == 1 {
                binaryMask = UInt32(bigEndian: netmaskAddr.s_addr)
            } else {
                let topbits = Int(components[1])
                guard let topbits = topbits, topbits >= 0 && topbits < 32 else {
                    return nil
                }
                binaryMask = (0xFFFFFFFF as UInt32) << (32 - topbits)
            }
        } else {
            binaryMask = 0xFFFFFF00
        }
        address = String(components[0])
        var networkAddr = in_addr()
        let netmask = in_addr(s_addr: in_addr_t(bigEndian: binaryMask))
        guard inet_pton(AF_INET, address, &networkAddr) == 1 else {
            return nil
        }
        let firstAddr = in_addr(s_addr: (in_addr_t(bigEndian: networkAddr.s_addr & netmask.s_addr) + 1).bigEndian)
        let lastAddr = in_addr(s_addr: (in_addr_t(bigEndian: networkAddr.s_addr | ~netmask.s_addr) - 1).bigEndian)
        let firstAddrStr = String(cString: inet_ntoa(firstAddr))
        let lastAddrStr = String(cString: inet_ntoa(lastAddr))
        let netmaskStr = String(cString: inet_ntoa(netmask))
        return (network.vlanDhcpStartAddress ?? firstAddrStr, network.vlanDhcpEndAddress ?? lastAddrStr, netmaskStr)
    }
    
    #if os(macOS)
    private var defaultBridgedInterface: String {
        VZBridgedNetworkInterface.networkInterfaces.first?.identifier ?? "en0"
    }
    #endif
    
    @QEMUArgumentBuilder private var networkArguments: [QEMUArgument] {
        for i in networks.indices {
            if (isSparc && networks[i].hardware.rawValue == QEMUNetworkDevice_sparc.lance.rawValue) ||
                (isClassicMacM68K && networks[i].hardware.rawValue == QEMUNetworkDevice_m68k.dp8393x.rawValue) {
                f("-net")
                "nic"
                if networks[i].hardware.rawValue == QEMUNetworkDevice_sparc.lance.rawValue {
                    "model=lance"
                }
                "macaddr=\(networks[i].macAddress)"
                "netdev=net\(i)"
                f()
            } else if isPowerMacG5 && i == 0 && networks[i].hardware.rawValue == QEMUNetworkDevice_ppc.sungem.rawValue {
                // the machine's own Ethernet, which only takes a -net nic
                f("-net")
                "nic"
                "model=sungem"
                "macaddr=\(networks[i].macAddress)"
                "netdev=net\(i)"
                f()
            } else {
                f("-device")
                networks[i].hardware
                "mac=\(networks[i].macAddress)"
                "netdev=net\(i)"
                f()
            }
            f("-netdev")
            let useVMnet = networks[i].isVmnet
            #if os(macOS)
            if networks[i].mode == .shared {
                "vmnet-shared"
                "id=net\(i)"
            } else if networks[i].mode == .bridged {
                "vmnet-bridged"
                "id=net\(i)"
                "ifname=\(networks[i].bridgeInterface ?? defaultBridgedInterface)"
            } else if networks[i].mode == .host {
                "vmnet-host"
                "id=net\(i)"
                if let netUuid = networks[i].hostNetUuid {
                    "net-uuid=\(netUuid)"
                }
            } else {
                "user"
                "id=net\(i)"
            }
            #else
            "user"
            "id=net\(i)"
            #endif
            if networks[i].isIsolateFromHost {
                if useVMnet {
                    "isolated=on"
                } else {
                    "restrict=on"
                }
            }
            if useVMnet {
                if let subnet = parseNetworkSubnet(from: networks[i]) {
                    "start-address=\(subnet.start)"
                    "end-address=\(subnet.end)"
                    "subnet-mask=\(subnet.mask)"
                }
                if let nat66prefix = networks[i].vlanGuestAddressIPv6 {
                    "nat66-prefix=\(nat66prefix)"
                }
            } else {
                if let guestAddress = networks[i].vlanGuestAddress {
                    "net=\(guestAddress)"
                }
                if let hostAddress = networks[i].vlanHostAddress {
                    "host=\(hostAddress)"
                }
                if let guestAddressIPv6 = networks[i].vlanGuestAddressIPv6 {
                    "ipv6-net=\(guestAddressIPv6)"
                }
                if let hostAddressIPv6 = networks[i].vlanHostAddressIPv6 {
                    "ipv6-host=\(hostAddressIPv6)"
                }
                if let dhcpStartAddress = networks[i].vlanDhcpStartAddress {
                    "dhcpstart=\(dhcpStartAddress)"
                }
                if let dnsServerAddress = networks[i].vlanDnsServerAddress {
                    "dns=\(dnsServerAddress)"
                }
                if let dnsServerAddressIPv6 = networks[i].vlanDnsServerAddressIPv6 {
                    "ipv6-dns=\(dnsServerAddressIPv6)"
                }
                if let dnsSearchDomain = networks[i].vlanDnsSearchDomain {
                    "dnssearch=\(dnsSearchDomain)"
                }
                if let dhcpDomain = networks[i].vlanDhcpDomain {
                    "domainname=\(dhcpDomain)"
                }
                for forward in networks[i].portForward {
                    "hostfwd=\(forward.protocol.rawValue.lowercased()):\(forward.hostAddress ?? ""):\(forward.hostPort)-\(forward.guestAddress ?? ""):\(forward.guestPort)"
                }
            }
            f()
        }
        if networks.count == 0 {
            f("-nic")
            f("none")
        }
    }
    
    private var isSpiceAgentUsed: Bool {
        guard system.architecture.hasAgentSupport && system.target.hasAgentSupport else {
            return false
        }
        return sharing.hasClipboardSharing || sharing.directoryShareMode == .webdav || displays.contains(where: { $0.isDynamicResolution })
    }
    
    @QEMUArgumentBuilder private var sharingArguments: [QEMUArgument] {
        if system.architecture.hasAgentSupport && system.target.hasAgentSupport {
            f("-device")
            f("virtio-serial")
            f("-device")
            if isIntelMacPassthroughGuest {
                // Snow Leopard … High Sierra have no VirtIO console driver: VirtualIntelMac's
                // root agent (QGA protocol) reads COM2 (/dev/cu.serial2)
                f("isa-serial,chardev=org.qemu.guest_agent,index=1")
            } else {
                f("virtserialport,chardev=org.qemu.guest_agent,name=org.qemu.guest_agent.0")
            }
            f("-chardev")
            if isRemoteSpice {
                "pipe"
                "path="
                guestAgentPipeURL
            } else {
                "spiceport"
                "name=org.qemu.guest_agent.0"
            }
            "id=org.qemu.guest_agent"
            f()
        }
        if isMacOSXPPCGuest {
            f("-chardev")
            if isRemoteSpice {
                "pipe"
                "path="
                guestAgentPipeURL
            } else {
                "spiceport"
                "name=org.qemu.guest_agent.0"
            }
            "id=org.qemu.guest_agent"
            f()
            f("-device")
            f("pci-serial,chardev=org.qemu.guest_agent\(isPowerMacG5 ? ",bus=pci.0" : ""),addr=0x1d")
            if sharing.hasClipboardSharing && !isRemoteSpice {
                f("-chardev")
                f("spiceport,name=org.vim.clipboard,id=vimclipboard")
                f("-device")
                f("pci-serial,chardev=vimclipboard\(isPowerMacG5 ? ",bus=pci.0" : ""),addr=0x1e")
            }
        }
        if isMacOS9Guest && sharing.hasClipboardSharing && !isRemoteSpice {
            // UTM Clipboard (Mac OS 9 extension) on a VirtIO console port named like
            // VirtualIntelMac's: classicvirtio's .VirtioSerial driver opens it by that name
            f("-device")
            f("virtio-serial-pci,\(macOS9VirtioAddress(1))")
            f("-chardev")
            f("spiceport,name=org.vim.clipboard,id=vimclipboard")
            f("-device")
            f("virtserialport,chardev=vimclipboard,name=org.vim.clipboard")
        }
        if isIntelMacPassthroughGuest && sharing.hasClipboardSharing && !isRemoteSpice {
            // VirtualIntelMac's text clipboard helper uses COM1 (/dev/cu.serial1) on these guests
            f("-chardev")
            f("spiceport,name=org.vim.clipboard,id=vimclipboard")
            f("-device")
            f("isa-serial,chardev=vimclipboard,index=0")
        }
        if isIntelMacAppleGfxGuest && sharing.hasClipboardSharing && !isRemoteSpice &&
            system.architecture.hasAgentSupport && system.target.hasAgentSupport {
            // Mojave and later: the helper finds its VirtIO console port by name, as in VirtualIntelMac
            f("-chardev")
            f("spiceport,name=org.vim.clipboard,id=vimclipboard")
            f("-device")
            f("virtserialport,chardev=vimclipboard,name=org.vim.clipboard")
        }
        if isIntelMacAppleGfxGuest && !isRemoteSpice &&
            system.architecture.hasAgentSupport && system.target.hasAgentSupport {
            // The donated framebuffer drivers don't report display sleep to the host: the guest
            // helper does, on its own channel (VirtualIntelMac's display power observer)
            f("-chardev")
            f("spiceport,name=org.vim.display,id=vimdisplay")
            f("-device")
            f("virtserialport,chardev=vimdisplay,name=org.vim.display")
        }
        if isSpiceAgentUsed {
            f("-device")
            f("virtserialport,chardev=vdagent,name=com.redhat.spice.0")
            f("-chardev")
            f("spicevmc,id=vdagent,debug=0,name=vdagent")
            if sharing.directoryShareMode == .webdav {
                f("-device")
                f("virtserialport,chardev=charchannel1,id=channel1,name=org.spice-space.webdav.0")
                f("-chardev")
                f("spiceport,name=org.spice-space.webdav.0,id=charchannel1")
            }
        }
        if system.architecture.hasSharingSupport && sharing.directoryShareMode == .virtfs, let url = sharing.directoryShareUrl {
            f("-fsdev")
            "local"
            "id=virtfs0"
            "path="
            url
            "security_model=mapped-xattr"
            if sharing.isDirectoryShareReadOnly {
                "readonly=on"
            }
            f()
            f("-device")
            if system.architecture == .s390x {
                "virtio-9p-ccw"
            } else if system.architecture == .m68k {
                "virtio-9p-device"
            } else {
                "virtio-9p-pci"
            }
            "fsdev=virtfs0"
            if isMacOS9Guest {
                macOS9VirtioAddress(2)
            }
            if isClassicMacM68K || isClassicMacNewWorld {
                "mount_tag=share_1"
            } else {
                "mount_tag=share"
            }
        }
    }
    
    private func cleanupName(_ name: String) -> String {
        let allowedCharacterSet = CharacterSet.alphanumerics.union(.whitespaces)
        let filteredString = name.components(separatedBy: allowedCharacterSet.inverted)
                                 .joined(separator: "")
        return filteredString
    }
    
    @QEMUArgumentBuilder private var miscArguments: [QEMUArgument] {
        f("-name")
        f(cleanupName(information.name))
        if qemu.isDisposable {
            f("-snapshot")
        }
        f("-uuid")
        f(information.uuid.uuidString)
        if qemu.hasRTCLocalTime {
            f("-rtc")
            f("base=localtime")
        }
        if qemu.hasRNGDevice {
            f("-device")
            f("virtio-rng-pci")
        }
        if qemu.hasBalloonDevice {
            f("-device")
            f("virtio-balloon-pci")
        }
        if qemu.hasTPMDevice {
            tpmArguments
        }
    }
    
    @QEMUArgumentBuilder private var tpmArguments: [QEMUArgument] {
        f("-chardev")
        "socket"
        "id=chrtpm0"
        "path=\(swtpmSocketURL.lastPathComponent)"
        f()
        f("-tpmdev")
        "emulator"
        "id=tpm0"
        "chardev=chrtpm0"
        f()
        f("-device")
        if system.target.rawValue.hasPrefix("virt") {
            "tpm-crb-device"
        } else if system.architecture == .ppc64 {
            "tpm-spapr"
        } else {
            "tpm-tis"
        }
        "tpmdev=tpm0"
        f()
    }
}

@MainActor
private extension UTMQemuConfiguration {
    #if arch(x86_64)
    func highestIntelCPUConfigurationForHost() -> String? {
        let cpufamily = Self.sysctlIntRead("hw.cpufamily")
        // source: https://github.com/apple-oss-distributions/xnu/blob/main/osfmk/mach/machine.h
        switch cpufamily {
        case 0x78ea4fbc: return "Penryn"
        case 0x6b5a4cd2: return "Nehalem"
        case 0x573b5eec: return "Westmere"
        case 0x5490b78c: return "SandyBridge"
        case 0x1f65e835: return "IvyBridge"
        case 0x10b282dc: return "Haswell"
        case 0x582ed09c: return "Broadwell"
        case 0x37fc219f /* Skylake */, 0x0f817246 /* Kabylake */, 0x1cf8a03e /* Cometlake */: return "Skylake-Client"
        case 0x38435547 /* Icelake */: return "Icelake-Server" // client doesn't exist
        default: return nil
        }
    }
    #else
    func highestIntelCPUConfigurationForHost() -> String? {
        return "Skylake-Client"
    }
    #endif
}

private extension String {
    func appendingDefaultPropertyName(_ name: String, value: String) -> String {
        if !self.contains(name + "=") {
            return self.appending("\(self.count > 0 ? "," : "")\(name)=\(value)")
        } else {
            return self
        }
    }
}
