// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

/// Spike: verify that a Daml contract was created on a Canton synchronizer, from
///  - the salted ViewParticipantData leaf (exact bytes as carried in the decrypted view) + Merkle path,
///  - the ConfirmationResultMessage content bytes the mediators signed + their secp256k1 signatures.
/// Mediator addresses/threshold are a trusted input here (in a real light client: from verified topology).
library CantonProof {
    uint32 internal constant PURPOSE_INNER = 3;
    uint32 internal constant PURPOSE_VPD = 9;
    uint32 internal constant PURPOSE_SIGNED_PROTOCOL_MESSAGE = 38;

    struct Sig { uint8 v; bytes32 r; bytes32 s; }

    // ---------------------------------------------------------------- protobuf (minimal)
    function _varint(bytes memory b, uint256 i) internal pure returns (uint256 v, uint256 j) {
        uint256 shift;
        j = i;
        while (true) {
            uint8 c = uint8(b[j++]);
            v |= uint256(c & 0x7f) << shift;
            if (c & 0x80 == 0) return (v, j);
            shift += 7;
        }
    }

    /// Returns [start, end) of the first occurrence of length-delimited field `fn` within b[start:end],
    /// or the varint value (start = value, end = 0) for wire type 0. Reverts if absent.
    function field(bytes memory b, uint256 start, uint256 end, uint256 fn) internal pure returns (uint256, uint256) {
        uint256 i = start;
        while (i < end) {
            (uint256 key, uint256 j) = _varint(b, i);
            uint256 wt = key & 7;
            if (wt == 2) {
                (uint256 n, uint256 k) = _varint(b, j);
                if (key >> 3 == fn) return (k, k + n);
                i = k + n;
            } else if (wt == 0) {
                (uint256 v, uint256 k) = _varint(b, j);
                if (key >> 3 == fn) return (v, 0);
                i = k;
            } else if (wt == 1) { i = j + 8; }
            else if (wt == 5) { i = j + 4; }
            else revert("wire type");
        }
        revert("field missing");
    }

    /// n-th (0-based) occurrence of length-delimited field fn
    function fieldN(bytes memory b, uint256 start, uint256 end, uint256 fn, uint256 nth) internal pure returns (uint256, uint256) {
        uint256 i = start;
        while (i < end) {
            (uint256 key, uint256 j) = _varint(b, i);
            require(key & 7 == 2, "expected bytes");
            (uint256 n, uint256 k) = _varint(b, j);
            if (key >> 3 == fn) { if (nth == 0) return (k, k + n); nth--; }
            i = k + n;
        }
        revert("field missing");
    }

    function slice(bytes memory b, uint256 s, uint256 e) internal pure returns (bytes memory out) {
        out = new bytes(e - s);
        for (uint256 i = 0; i < e - s; i++) out[i] = b[s + i];
    }

    // ---------------------------------------------------------------- hashing
    function leafHash(bytes memory salt, bytes memory leaf) internal pure returns (bytes32) {
        return sha256(abi.encodePacked(PURPOSE_VPD, uint32(salt.length), salt, uint32(leaf.length), leaf));
    }

    function rootFromPath(bytes32 h, uint8[] memory arity, uint8[] memory index, bytes32[] memory siblings)
        internal pure returns (bytes32)
    {
        uint256 k;
        for (uint256 l = 0; l < arity.length; l++) {
            bytes memory buf = abi.encodePacked(PURPOSE_INNER, uint32(arity[l]));
            for (uint256 c = 0; c < arity[l]; c++) {
                bytes32 child = c == index[l] ? h : siblings[k++];
                buf = abi.encodePacked(buf, hex"1220", child);
            }
            h = sha256(buf);
        }
        return h;
    }

    // ---------------------------------------------------------------- confirmation result
    /// content = UntypedVersionedMessage{data=1: TypedSignedProtocolMessageContent{confirmation_result=3:
    ///           UntypedVersionedMessage{data=1: ConfirmationResultMessage{view_type=2, root_hash=4, verdict=5}}}}
    function parseResult(bytes memory content) internal pure returns (bytes32 rootHash, uint256 viewType, bool approve) {
        (uint256 s, uint256 e) = field(content, 0, content.length, 1);
        (s, e) = field(content, s, e, 3);
        (s, e) = field(content, s, e, 1);
        (viewType,) = field(content, s, e, 2);
        (uint256 rs, uint256 re) = field(content, s, e, 4);
        require(re - rs == 34 && content[rs] == 0x12 && content[rs + 1] == 0x20, "root hash multihash");
        assembly { rootHash := mload(add(add(content, 0x20), add(rs, 2))) }
        (uint256 vs, uint256 ve) = field(content, s, e, 5);
        // Verdict { oneof: approve = 1 (Empty) } -> first key byte 0x0a
        approve = ve > vs && content[vs] == 0x0a;
    }

    function resultDigest(bytes memory content) internal pure returns (bytes32) {
        bytes32 h1 = sha256(abi.encodePacked(PURPOSE_SIGNED_PROTOCOL_MESSAGE, content));
        return sha256(abi.encodePacked(hex"1220", h1)); // ECDSA-SHA256 over the 34-byte multihash
    }

    function countSigners(bytes32 digest, Sig[] memory sigs, address[] memory mediators) internal pure returns (uint256 n) {
        uint256 seen;
        for (uint256 i = 0; i < sigs.length; i++) {
            address a = ecrecover(digest, sigs[i].v, sigs[i].r, sigs[i].s);
            for (uint256 m = 0; m < mediators.length; m++) {
                if (a != address(0) && a == mediators[m] && (seen >> m) & 1 == 0) { seen |= 1 << m; n++; }
            }
        }
    }

    // ---------------------------------------------------------------- contract payload
    /// leaf = UntypedVersionedMessage{data=1: ViewParticipantData{created_core=3: CreatedContract{contract=1:
    ///        lf.Versioned{payload=2: FatContractInstance{create_arg=4: Value{record=13: Record{fields=1 (repeated)
    ///        : Field{value=1: Value{text=8}}}}}}}}}
    function createdText(bytes memory leaf, uint256 fieldIndex) internal pure returns (bytes memory) {
        (uint256 s, uint256 e) = field(leaf, 0, leaf.length, 1);
        (s, e) = field(leaf, s, e, 3);
        (s, e) = field(leaf, s, e, 1);
        (s, e) = field(leaf, s, e, 2);
        (s, e) = field(leaf, s, e, 4);
        (s, e) = field(leaf, s, e, 13);
        (s, e) = fieldN(leaf, s, e, 1, fieldIndex);
        (s, e) = field(leaf, s, e, 1);
        (s, e) = field(leaf, s, e, 8);
        return slice(leaf, s, e);
    }

    function verify(
        bytes memory leafSalt, bytes memory leaf,
        uint8[] memory arity, uint8[] memory index, bytes32[] memory siblings,
        bytes memory resultContent, Sig[] memory sigs, address[] memory mediators, uint256 threshold
    ) internal pure returns (bytes32 root) {
        root = rootFromPath(sha256leaf(leafSalt, leaf), arity, index, siblings);
        (bytes32 signedRoot, uint256 viewType, bool approve) = parseResult(resultContent);
        require(signedRoot == root, "root mismatch");
        require(viewType == 1 && approve, "not an approved transaction");
        require(countSigners(resultDigest(resultContent), sigs, mediators) >= threshold, "mediator threshold");
    }

    function sha256leaf(bytes memory salt, bytes memory leaf) private pure returns (bytes32) { return leafHash(salt, leaf); }
}
