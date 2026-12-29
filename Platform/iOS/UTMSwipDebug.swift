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

import Foundation
import SwipDebugKit

/// Enables JIT with the SwipDebug app when it is not available otherwise
@MainActor enum UTMSwipDebug {
    static func isNeeded(for vm: UTMQemuVirtualMachine) -> Bool {
        !Main.jitAvailable && SwipDebug.isInstalled && !vm.config.isHypervisorUsed
    }

    static func requestAuthorization() async throws {
        try await SwipDebug.requestAuthorization(purpose: NSLocalizedString("UTM needs JIT to run emulated virtual machines.", comment: "UTMSwipDebug"))
    }

    /// - Returns: Session that keeps the debugger attached, or nil if QEMU does not need it to be
    static func enableJit() async throws -> SwipDebug.JITSession? {
        guard #available(iOS 26, *) else {
            try await SwipDebug.enableJIT()
            return nil
        }
        return try await SwipDebug.enableJIT(script: script)
    }

    /// Serves the `brk #0x69` that QEMU runs with the address (X0) and size (X1) of its JIT cache, then detaches
    ///
    /// Any other breakpoint is a crash, which is left for the system to report.
    private static let script = #"""
        const breakInstruction = "200d20d4";

        function readRegister(stop, number) {
            const bytes = stop.match(new RegExp(`;${number}:([0-9a-f]{16});`))[1].match(/../g);
            return BigInt("0x" + bytes.reverse().join(""));
        }

        function writeRegister(number, value) {
            const bytes = value.toString(16).padStart(16, "0").match(/../g);
            send_command(`P${number}=${bytes.reverse().join("")}`);
        }

        send_command("QSetIgnoredExceptions:EXC_BAD_ACCESS|EXC_BAD_INSTRUCTION|EXC_ARITHMETIC");
        send_command(`vAttach;${get_pid().toString(16)}`);
        let stop = send_command("c");
        while (stop.startsWith("T")) {
            if (!stop.includes(";metype:6;")) {
                stop = send_command(`C${stop.slice(1, 3)}`);
                continue;
            }
            const pc = readRegister(stop, "20");
            if (send_command(`m${pc.toString(16)},4`) === breakInstruction) {
                prepare_memory_region(readRegister(stop, "00"), readRegister(stop, "01"));
                writeRegister("20", pc + 4n);
            }
            send_command("D");
            break;
        }
        """#
}
