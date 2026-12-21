// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import {Test, console} from "forge-std/Test.sol";
import {ICS24Host} from "ibc/utils/ICS24Host.sol";
import {IICS26RouterMsgs} from "ibc/msgs/IICS26RouterMsgs.sol";

/// Computes the packet commitment with the real ICS24Host library from lfdt-ibc/ibc-contracts and compares it
/// with the Python reference (which the Daml result is compared to in t11_crypto.canton).
contract CommitmentTest is Test {
    function test_commitmentMatchesReference() public view {
        string memory json = vm.readFile("../out/t11/t11_inputs.json");
        IICS26RouterMsgs.Payload[] memory payloads = new IICS26RouterMsgs.Payload[](2);
        for (uint256 i = 0; i < 2; i++) {
            string memory k = string.concat(".payloads[", vm.toString(i), "]");
            payloads[i] = IICS26RouterMsgs.Payload({
                sourcePort: vm.parseJsonString(json, string.concat(k, ".sourcePort")),
                destPort: vm.parseJsonString(json, string.concat(k, ".destPort")),
                version: vm.parseJsonString(json, string.concat(k, ".version")),
                encoding: vm.parseJsonString(json, string.concat(k, ".encoding")),
                value: vm.parseBytes(string.concat("0x", vm.parseJsonString(json, string.concat(k, ".valueHex"))))
            });
        }
        IICS26RouterMsgs.Packet memory packet = IICS26RouterMsgs.Packet({
            sequence: 1,
            sourceClient: "canton-0",
            destClient: vm.parseJsonString(json, ".destClient"),
            timeoutTimestamp: uint64(vm.parseJsonUint(json, ".timeoutTimestamp")),
            payloads: payloads
        });
        bytes32 c = ICS24Host.packetCommitmentBytes32(packet);
        console.log("ICS24Host.packetCommitmentBytes32:");
        console.logBytes32(c);
        assertEq(c, vm.parseJsonBytes32(json, ".expected"));
    }
}
