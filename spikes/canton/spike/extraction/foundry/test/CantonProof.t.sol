// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import {Test, console} from "forge-std/Test.sol";
import {CantonProof} from "../src/CantonProof.sol";

contract Harness {
    function verify(
        bytes memory leafSalt, bytes memory leaf, uint8[] memory arity, uint8[] memory index, bytes32[] memory siblings,
        bytes memory content, CantonProof.Sig[] memory sigs, address[] memory mediators, uint256 threshold
    ) external pure returns (bytes32 root, bytes memory path, bytes memory value) {
        root = CantonProof.verify(leafSalt, leaf, arity, index, siblings, content, sigs, mediators, threshold);
        path = CantonProof.createdText(leaf, 2);
        value = CantonProof.createdText(leaf, 3);
    }
}

contract CantonProofTest is Test {
    using CantonProof for bytes;

    string json;
    Harness h;

    function setUp() public {
        json = vm.readFile("test/fixture.json");
        h = new Harness();
    }

    function _sig(string memory k) internal view returns (CantonProof.Sig memory s, address signer) {
        s.v = uint8(vm.parseJsonUint(json, string.concat(".", k, ".v")));
        s.r = vm.parseJsonBytes32(json, string.concat(".", k, ".r"));
        s.s = vm.parseJsonBytes32(json, string.concat(".", k, ".s"));
        signer = vm.parseJsonAddress(json, string.concat(".", k, ".signer"));
    }

    function _inputs() internal view returns (bytes memory salt, bytes memory leaf, uint8[] memory arity, uint8[] memory index,
        bytes32[] memory sib, bytes memory content, CantonProof.Sig[] memory sigs, address[] memory meds)
    {
        salt = vm.parseJsonBytes(json, ".leafSalt");
        leaf = vm.parseJsonBytes(json, ".leafBytes");
        uint256[] memory a = vm.parseJsonUintArray(json, ".pathArity");
        uint256[] memory ix = vm.parseJsonUintArray(json, ".pathIndex");
        arity = new uint8[](a.length);
        index = new uint8[](a.length);
        for (uint256 i = 0; i < a.length; i++) { arity[i] = uint8(a[i]); index[i] = uint8(ix[i]); }
        sib = vm.parseJsonBytes32Array(json, ".pathSiblings");
        content = vm.parseJsonBytes(json, ".content");
        sigs = new CantonProof.Sig[](2);
        meds = new address[](2);
        (sigs[0], meds[0]) = _sig("sig0");
        (sigs[1], meds[1]) = _sig("sig1");
    }

    function test_digestMatchesPython() public view {
        bytes memory content = vm.parseJsonBytes(json, ".content");
        assertEq(CantonProof.resultDigest(content), vm.parseJsonBytes32(json, ".expectedDigest"));
    }

    function test_verifyCreatedContract() public view {
        (bytes memory salt, bytes memory leaf, uint8[] memory arity, uint8[] memory index, bytes32[] memory sib,
         bytes memory content, CantonProof.Sig[] memory sigs, address[] memory meds) = _inputs();
        uint256 g = gasleft();
        (bytes32 root, bytes memory path, bytes memory value) = h.verify(salt, leaf, arity, index, sib, content, sigs, meds, 2);
        console.log("gas for verify + payload extraction:", g - gasleft());
        assertEq(root, vm.parseJsonBytes32(json, ".rootHash"));
        console.log("path :", string(path));
        console.log("value:", string(value));
        assertEq(string(path), "commitments/ports/transfer/channels/channel-0/sequences/1");
        console.log("calldata bytes: leaf", leaf.length, "content", content.length);
        bytes memory cd = abi.encodeCall(Harness.verify, (salt, leaf, arity, index, sib, content, sigs, meds, 2));
        console.log("ABI calldata bytes for verify(...):", cd.length);
    }

    function test_rejectsTamperedLeaf() public {
        (bytes memory salt, bytes memory leaf, uint8[] memory arity, uint8[] memory index, bytes32[] memory sib,
         bytes memory content, CantonProof.Sig[] memory sigs, address[] memory meds) = _inputs();
        leaf[leaf.length - 40] ^= 0x01;
        vm.expectRevert(bytes("root mismatch"));
        h.verify(salt, leaf, arity, index, sib, content, sigs, meds, 2);
    }

    function test_rejectsSingleMediatorWhenThresholdTwo() public {
        (bytes memory salt, bytes memory leaf, uint8[] memory arity, uint8[] memory index, bytes32[] memory sib,
         bytes memory content, CantonProof.Sig[] memory sigs, address[] memory meds) = _inputs();
        sigs[1] = sigs[0]; // duplicate signature from mediator1 must not count twice
        vm.expectRevert(bytes("mediator threshold"));
        h.verify(salt, leaf, arity, index, sib, content, sigs, meds, 2);
    }

    function test_rejectsTamperedContent() public {
        (bytes memory salt, bytes memory leaf, uint8[] memory arity, uint8[] memory index, bytes32[] memory sib,
         bytes memory content, CantonProof.Sig[] memory sigs, address[] memory meds) = _inputs();
        content[20] ^= 0x01; // inside the psid string: signatures no longer verify
        vm.expectRevert(bytes("mediator threshold"));
        h.verify(salt, leaf, arity, index, sib, content, sigs, meds, 2);
    }
}
