// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {CantonCommitmentProof as C} from "../src/CantonCommitmentProof.sol";

contract Client {
    /// what an IBC light client would call: returns the proven (path, value)
    function verifyCommitment(C.Proof calldata p, C.Trusted calldata t) external pure returns (bytes32, bytes memory, bytes32) {
        return C.verify(p, t);
    }
}

contract CantonCommitmentProofTest is Test {
    Client client;

    function setUp() public { client = new Client(); }

    function load(string memory name) internal view returns (C.Proof memory p, C.Trusted memory t, string memory j) {
        j = vm.readFile(string.concat("test/", name, ".json"));
        p.vpd = vm.parseJsonBytes(j, ".vpd");
        p.vcd = vm.parseJsonBytes(j, ".vcd");
        p.viewExtra = vm.parseJsonBytes32Array(j, ".viewExtra");
        uint256[] memory a = vm.parseJsonUintArray(j, ".arity");
        uint256[] memory ix = vm.parseJsonUintArray(j, ".index");
        p.arity = new uint8[](a.length);
        p.index = new uint8[](a.length);
        for (uint256 i = 0; i < a.length; i++) { p.arity[i] = uint8(a[i]); p.index[i] = uint8(ix[i]); }
        p.siblings = vm.parseJsonBytes32Array(j, ".siblings");
        p.createdIndex = vm.parseJsonUint(j, ".createdIndex");
        p.resultContent = vm.parseJsonBytes(j, ".content");
        uint256[] memory v = vm.parseJsonUintArray(j, ".sigV");
        p.sigV = new uint8[](v.length);
        for (uint256 i = 0; i < v.length; i++) p.sigV[i] = uint8(v[i]);
        p.sigR = vm.parseJsonBytes32Array(j, ".sigR");
        p.sigS = vm.parseJsonBytes32Array(j, ".sigS");
        t.mediators = vm.parseJsonAddressArray(j, ".mediators");
        t.mediatorThreshold = vm.parseJsonUint(j, ".mediatorThreshold");
        t.packageIdHash = keccak256(bytes(vm.parseJsonString(j, ".packageId")));
        t.coreHash = keccak256(bytes(vm.parseJsonString(j, ".core")));
        t.iftHash = keccak256(bytes(vm.parseJsonString(j, ".ift")));
    }

    function accept(string memory name) internal {
        (C.Proof memory p, C.Trusted memory t, string memory j) = load(name);
        bytes memory cd = abi.encodeCall(Client.verifyCommitment, (p, t));
        uint256 g = gasleft();
        (bytes32 r, bytes memory path, bytes32 value) = client.verifyCommitment(p, t);
        uint256 used = g - gasleft();
        assertEq(r, vm.parseJsonBytes32(j, ".rootHash"));
        assertEq(path, vm.parseJsonBytes(j, ".path"));
        assertEq(value, vm.parseJsonBytes32(j, ".value"));
        console.log(string.concat(name, ": gas, calldata bytes, levels above view"), used, cd.length, p.arity.length);
    }

    function test_A_change() public { accept("A_change"); }
    function test_B_nochange() public { accept("B_nochange"); }
    function test_C_relayer_observes_client() public { accept("C_relayer_observes_client"); }

    function test_F1_fakeTemplateRejected() public {
        (C.Proof memory p, C.Trusted memory t,) = load("F1_fake_template");
        vm.expectRevert(bytes("template"));
        client.verifyCommitment(p, t);
    }

    function test_F2_senderIsCoreRejected() public {
        (C.Proof memory p, C.Trusted memory t,) = load("F2_sender_is_core");
        vm.expectRevert(bytes("signatories"));
        client.verifyCommitment(p, t);
    }

    function test_tamperedValueRejected() public {
        (C.Proof memory p, C.Trusted memory t,) = load("A_change");
        p.vpd[p.vpd.length - 200] ^= 0x01;
        vm.expectRevert();
        client.verifyCommitment(p, t);
    }

    function test_wrongCreatedIndexRejected() public {
        (C.Proof memory p, C.Trusted memory t,) = load("C_relayer_observes_client");
        p.createdIndex = 0; // the ClientState created in the same view
        vm.expectRevert(bytes("template"));
        client.verifyCommitment(p, t);
    }

    function test_otherViewsVcdRejected() public {
        (C.Proof memory p, C.Trusted memory t,) = load("A_change");
        (C.Proof memory q,,) = load("B_nochange");
        p.vcd = q.vcd; // a valid ViewCommonData, but of another transaction
        vm.expectRevert(bytes("root mismatch"));
        client.verifyCommitment(p, t);
    }

    function test_iftNotRequiredRejected() public {
        // a different (trusted) app party: the proof must not be accepted for it
        (C.Proof memory p, C.Trusted memory t,) = load("A_change");
        t.iftHash = keccak256("other::1220");
        vm.expectRevert(bytes("signatories"));
        client.verifyCommitment(p, t);
    }
}
