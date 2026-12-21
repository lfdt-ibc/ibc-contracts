// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import { ILightClient } from "ibc/interfaces/ILightClient.sol";
import { ILightClientMsgs } from "ibc/msgs/ILightClientMsgs.sol";
import { IICS26RouterMsgs } from "ibc/msgs/IICS26RouterMsgs.sol";
import { IICS27GMPMsgs } from "ibc/msgs/IICS27GMPMsgs.sol";
import { ICS24Host } from "ibc/utils/ICS24Host.sol";
import { CantonProofLib as L } from "./CantonProofLib.sol";

/// Common part: proof = abi.encode(CantonProofLib.Proof, bytes extra). Checks the proven Commitment's path and value
/// against what the router asks for. _checkSender is where the approaches differ.
abstract contract CantonClientBase is ILightClient {
    L.Trusted internal trusted;

    constructor(L.Trusted memory t) { trusted = t; }

    function verifyMembership(ILightClientMsgs.MsgVerifyMembership calldata msg_) external view returns (uint256) {
        (L.Proof memory p, bytes memory extra) = abi.decode(msg_.proof, (L.Proof, bytes));
        L.Verified memory v = L.verify(p, trusted);
        require(msg_.path.length == 1 && keccak256(msg_.path[0]) == keccak256(v.path), "path");
        require(msg_.value.length == 32 && bytes32(msg_.value) == v.value, "value");
        _checkSender(v, msg_, extra);
        return v.requestSeconds;
    }

    function _checkSender(L.Verified memory v, ILightClientMsgs.MsgVerifyMembership calldata msg_, bytes memory extra) internal view virtual;

    function updateClient(bytes calldata) external pure returns (ILightClientMsgs.UpdateResult) { return ILightClientMsgs.UpdateResult.NoOp; }
    function verifyNonMembership(ILightClientMsgs.MsgVerifyNonMembership calldata) external pure returns (uint256) { revert("unsupported"); }
    function misbehaviour(bytes calldata) external pure { revert("unsupported"); }
    function getClientState() external pure returns (bytes memory) { return ""; }
}

/// C: status quo. Any co-signer is accepted.
contract CantonClientC is CantonClientBase {
    constructor(L.Trusted memory t) CantonClientBase(t) {}
    function _checkSender(L.Verified memory, ILightClientMsgs.MsgVerifyMembership calldata, bytes memory) internal pure override {}
}

/// A: one client per Canton app; the co-signer must be the party this client is bound to.
contract CantonClientA is CantonClientBase {
    bytes32 public immutable boundSenderHash;
    constructor(L.Trusted memory t, string memory boundSender) CantonClientBase(t) { boundSenderHash = keccak256(bytes(boundSender)); }
    function _checkSender(L.Verified memory v, ILightClientMsgs.MsgVerifyMembership calldata, bytes memory) internal view override {
        require(keccak256(v.cosigner) == boundSenderHash, "bound sender");
    }
}

/// B: the proof also carries the packet; the client recomputes the commitment and requires the GMP sender inside
/// the payload to be the co-signing party.
contract CantonClientB is CantonClientBase {
    constructor(L.Trusted memory t) CantonClientBase(t) {}
    function _checkSender(L.Verified memory v, ILightClientMsgs.MsgVerifyMembership calldata msg_, bytes memory extra) internal pure override {
        (string memory destClient, uint64 timeoutTimestamp, IICS26RouterMsgs.Payload memory payload) =
            abi.decode(extra, (string, uint64, IICS26RouterMsgs.Payload));
        IICS26RouterMsgs.Payload[] memory payloads = new IICS26RouterMsgs.Payload[](1);
        payloads[0] = payload;
        bytes32 c = ICS24Host.packetCommitmentBytes32(IICS26RouterMsgs.Packet({
            sequence: 0, sourceClient: "", destClient: destClient, timeoutTimestamp: timeoutTimestamp, payloads: payloads
        }));
        require(c == bytes32(msg_.value), "packet");
        require(
            keccak256(bytes(payload.encoding)) == keccak256("application/x-solidity-abi")
                && keccak256(bytes(payload.sourcePort)) == keccak256("gmpport"),
            "not a GMP payload"
        );
        IICS27GMPMsgs.GMPPacketData memory d = abi.decode(payload.value, (IICS27GMPMsgs.GMPPacketData));
        require(keccak256(bytes(d.sender)) == keccak256(v.cosigner), "gmp sender");
    }
}

/// D: like C, but pinned to the BoundCommitment template, whose Daml ensure ties the GMP sender to the co-signer.
contract CantonClientD is CantonClientBase {
    constructor(L.Trusted memory t) CantonClientBase(t) {}
    function _checkSender(L.Verified memory, ILightClientMsgs.MsgVerifyMembership calldata, bytes memory) internal pure override {}
}
