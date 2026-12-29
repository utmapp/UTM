//
// Copyright © 2020 osy. All rights reserved.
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

import Logging
import TipKit
#if os(macOS)
import AppKit
#else
import UIKit
#endif
#if os(iOS) && WITH_JIT
import SwipDebugKit
#endif

let logger = Logger(label: "com.utmapp.UTM") { label in
    var utmLogger = UTMLoggingSwift(label: label)
    var stdOutLogger = StreamLogHandler.standardOutput(label: label)
    #if DEBUG
    utmLogger.logLevel = .debug
    stdOutLogger.logLevel = .debug
    #endif
    return MultiplexLogHandler([
        utmLogger,
        stdOutLogger
    ])
}

@main
class Main {
    static var jitAvailable = true

    /// JIT is either available already or can be enabled when a virtual machine starts
    @MainActor static var isJitSupported: Bool {
        #if os(iOS) && WITH_JIT
        jitAvailable || SwipDebug.isInstalled
        #else
        jitAvailable
        #endif
    }
    
    static func main() {
        #if DEBUG
        UTMTestSupport.applyLaunchArguments()
        #endif
        if isTestHost {
            UTMPatches.patchAll()
            #if os(iOS) || os(visionOS)
            registerDefaultsFromSettingsBundle()
            #endif
            runAsTestHost()
            return
        }
        #if (os(iOS) || os(visionOS)) && WITH_JIT
        // check if we have jailbreak
        if jb_spawn_ptrace_child(CommandLine.argc, CommandLine.unsafeArgv) {
            logger.info("JIT: ptrace() child spawn trick")
        } else if jb_has_jit_entitlement() {
            logger.info("JIT: found entitlement")
        } else if jb_has_cs_disabled() {
            logger.info("JIT: CS_KILL disabled")
        } else if jb_enable_ptrace_hack() {
            logger.info("JIT: ptrace() hack supported")
        } else {
            logger.info("JIT: ptrace() hack failed")
            jitAvailable = false
        }
        // raise memlimits on jailbroken devices
        if jb_increase_memlimit() {
            logger.info("MEM: successfully removed memory limits")
        }
        #endif
        // do patches
        UTMPatches.patchAll()
        #if os(iOS) || os(visionOS)
        // register defaults
        registerDefaultsFromSettingsBundle()
        // register tips
        if #available(iOS 17, macOS 14, *) {
            #if DEBUG
            // a tip's popover would cover the toolbar the UI tests drive
            if UTMTestSupport.isTestMode {
                Tips.hideAllTipsForTesting()
            }
            #endif
            try? Tips.configure()
        }
        #endif
        UTMApp.main()
    }
    
    /// True when XCTest loaded this app as the host for a unit test bundle.
    ///
    /// An app launched by a UI test runs normally even if the runner's environment reaches it.
    static private var isTestHost: Bool {
        #if DEBUG
        if CommandLine.arguments.contains(UTMTestSupport.testModeArgument) {
            return false
        }
        #endif
        let environment = ProcessInfo.processInfo.environment
        return environment["XCTestConfigurationFilePath"] != nil || environment["XCTestBundlePath"] != nil || environment["XCTestSessionIdentifier"] != nil
    }

    /// Runs an empty, invisible application so the test bundle can be injected
    /// without the home window opening, the VM list being scanned, or release
    /// notes being fetched.
    static private func runAsTestHost() {
        #if os(macOS)
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApplication.shared.run()
        #else
        _ = UIApplicationMain(CommandLine.argc, CommandLine.unsafeArgv, nil, nil)
        #endif
    }

    // https://stackoverflow.com/a/44675628
    static private func registerDefaultsFromSettingsBundle() {
        let userDefaults = UserDefaults.standard

        if let settingsURL = Bundle.main.url(forResource: "Root", withExtension: "plist", subdirectory: "Settings.bundle"),
            let settings = NSDictionary(contentsOf: settingsURL),
            let preferences = settings["PreferenceSpecifiers"] as? [NSDictionary] {

            var defaultsToRegister = [String: AnyObject]()
            for prefSpecification in preferences {
                if let key = prefSpecification["Key"] as? String,
                    let value = prefSpecification["DefaultValue"] {

                    defaultsToRegister[key] = value as AnyObject
                    logger.debug("registerDefaultsFromSettingsBundle: (\(key), \(value)) \(type(of: value))")
                }
            }
            
            // register version numbers
            if let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] {
                userDefaults.set(version, forKey: "LastBootedVersion")
            }
            if let build = Bundle.main.infoDictionary?["CFBundleVersion"] {
                userDefaults.set(build, forKey: "LastBootedBuild")
            }

            userDefaults.register(defaults: defaultsToRegister)
        } else {
            logger.debug("registerDefaultsFromSettingsBundle: Could not find Settings.bundle")
        }
    }
}
