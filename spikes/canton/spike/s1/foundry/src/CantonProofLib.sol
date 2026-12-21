// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

/// Shared by every approach (from U2): proves that a contract of a pinned template, signed by core and exactly one other
/// party S (returned), was created in an Approved Canton transaction, and that S's approval was necessary for it.
library CantonProofLib {
    struct Proof {
        bytes vpd;              // versioned ViewParticipantData leaf
        bytes vcd;              // versioned ViewCommonData leaf of the same view
        bytes32[] viewExtra;    // subview MerkleSeq root among the view node's children (0 or 1)
        uint8[] arity;          // levels above the view node, bottom-up
        uint8[] index;
        bytes32[] siblings;     // flattened, without the 0x1220 multihash prefix
        uint256 createdIndex;   // index into ViewParticipantData.created_core
        bytes resultContent;    // signed TypedSignedProtocolMessageContent(ConfirmationResultMessage)
        uint8[] sigV;
        bytes32[] sigR;
        bytes32[] sigS;
    }

    struct Trusted {
        address[] mediators;
        uint256 mediatorThreshold;
        bytes32 packageIdHash;
        bytes32 moduleHash;
        bytes32 entityHash;
        bytes32 coreHash;
    }

    struct Verified {
        bytes32 rootHash;
        bytes path;             // hex-decoded Commitment.path
        bytes32 value;          // hex-decoded Commitment.value
        bytes cosigner;         // the signatory other than core ("party::1220...")
        uint256 requestSeconds; // request id (= record time) in seconds
    }

    // ------------------------------------------------------------ protobuf
    function _varint(bytes memory b, uint256 i) private pure returns (uint256 v, uint256 j) {
        uint256 shift;
        j = i;
        while (true) {
            uint8 c = uint8(b[j++]);
            v |= uint256(c & 0x7f) << shift;
            if (c & 0x80 == 0) return (v, j);
            shift += 7;
        }
    }

    function next(bytes memory b, uint256 i) internal pure returns (uint256 fn, uint256 wt, uint256 vs, uint256 ve, uint256 ni) {
        uint256 key;
        (key, i) = _varint(b, i);
        fn = key >> 3;
        wt = key & 7;
        if (wt == 2) {
            uint256 n;
            (n, i) = _varint(b, i);
            return (fn, wt, i, i + n, i + n);
        } else if (wt == 0) {
            uint256 v;
            (v, i) = _varint(b, i);
            return (fn, wt, v, 0, i);
        } else if (wt == 1) return (fn, wt, i, i + 8, i + 8);
        else if (wt == 5) return (fn, wt, i, i + 4, i + 4);
        revert("wire type");
    }

    function sub(bytes memory b, uint256 s, uint256 e, uint256 fn, uint256 nth) internal pure returns (uint256, uint256) {
        uint256 i = s;
        while (i < e) {
            (uint256 f, uint256 wt, uint256 vs, uint256 ve, uint256 ni) = next(b, i);
            if (f == fn && wt == 2) { if (nth == 0) return (vs, ve); nth--; }
            i = ni;
        }
        revert("field missing");
    }

    function uintOr0(bytes memory b, uint256 s, uint256 e, uint256 fn) internal pure returns (uint256) {
        uint256 i = s;
        while (i < e) {
            (uint256 f, uint256 wt, uint256 vs,, uint256 ni) = next(b, i);
            if (f == fn && wt == 0) return vs;
            i = ni;
        }
        return 0;
    }

    function kec(bytes memory b, uint256 s, uint256 e) internal pure returns (bytes32 h) {
        assembly { h := keccak256(add(add(b, 0x20), s), sub(e, s)) }
    }

    function slice(bytes memory b, uint256 s, uint256 e) internal pure returns (bytes memory out) {
        out = new bytes(e - s);
        for (uint256 k = 0; k < e - s; k++) out[k] = b[s + k];
    }

    function joinedHash(bytes memory b, uint256 s, uint256 e, uint256 fn) internal pure returns (bytes32) {
        bytes memory out;
        uint256 i = s;
        while (i < e) {
            (uint256 f, uint256 wt, uint256 vs, uint256 ve, uint256 ni) = next(b, i);
            if (f == fn && wt == 2) out = out.length == 0 ? slice(b, vs, ve) : abi.encodePacked(out, ".", slice(b, vs, ve));
            i = ni;
        }
        return keccak256(out);
    }

    function hexNibble(uint8 c) private pure returns (uint8) {
        if (c >= 48 && c <= 57) return c - 48;
        if (c >= 97 && c <= 102) return c - 87;
        revert("hex");
    }

    function hexDecode(bytes memory b, uint256 s, uint256 e) internal pure returns (bytes memory out) {
        require((e - s) % 2 == 0, "hex length");
        out = new bytes((e - s) / 2);
        for (uint256 k = 0; k < out.length; k++) {
            out[k] = bytes1(hexNibble(uint8(b[s + 2 * k])) * 16 + hexNibble(uint8(b[s + 2 * k + 1])));
        }
    }

    // ------------------------------------------------------------ Merkle
    function leafHash(bytes memory leaf, uint32 purpose, uint256 expectedVersion) internal pure returns (bytes32, uint256, uint256) {
        (uint256 ds, uint256 de) = sub(leaf, 0, leaf.length, 1, 0);
        require(uintOr0(leaf, 0, leaf.length, 2) == expectedVersion, "leaf version");
        (uint256 ss, uint256 se) = sub(leaf, ds, de, 1, 0);
        (ss, se) = sub(leaf, ss, se, 2, 0);
        bytes memory salt = slice(leaf, ss, se);
        return (sha256(abi.encodePacked(purpose, uint32(salt.length), salt, uint32(leaf.length), leaf)), ds, de);
    }

    function inner(bytes memory children, uint256 n) private pure returns (bytes32) {
        return sha256(abi.encodePacked(uint32(3), uint32(n), children));
    }

    function root(Proof memory p, bytes32 vcdH, bytes32 vpdH) internal pure returns (bytes32 h) {
        require(p.viewExtra.length <= 1, "view node");
        bytes memory c = abi.encodePacked(hex"1220", vcdH, hex"1220", vpdH);
        for (uint256 k = 0; k < p.viewExtra.length; k++) c = abi.encodePacked(c, hex"1220", p.viewExtra[k]);
        h = inner(c, 2 + p.viewExtra.length);
        uint256 sIdx;
        for (uint256 l = 0; l < p.arity.length; l++) {
            bytes memory buf;
            for (uint256 k = 0; k < p.arity[l]; k++) buf = abi.encodePacked(buf, hex"1220", k == p.index[l] ? h : p.siblings[sIdx++]);
            h = inner(buf, p.arity[l]);
        }
        require(sIdx == p.siblings.length, "unused siblings");
    }

    // ------------------------------------------------------------ result + mediators
    function checkResult(Proof memory p, bytes32 rootHash, Trusted memory t) internal pure returns (uint256 requestSeconds) {
        bytes memory c = p.resultContent;
        (uint256 s, uint256 e) = sub(c, 0, c.length, 1, 0);
        (s, e) = sub(c, s, e, 3, 0);
        (s, e) = sub(c, s, e, 1, 0);
        require(uintOr0(c, s, e, 2) == 1, "view type");
        requestSeconds = uintOr0(c, s, e, 3) / 1_000_000;
        (uint256 rs, uint256 re) = sub(c, s, e, 4, 0);
        require(re - rs == 34 && c[rs] == 0x12 && c[rs + 1] == 0x20, "root multihash");
        bytes32 signedRoot;
        assembly { signedRoot := mload(add(add(c, 0x20), add(rs, 2))) }
        require(signedRoot == rootHash, "root mismatch");
        (uint256 vs, uint256 ve) = sub(c, s, e, 5, 0);
        require(ve > vs && c[vs] == 0x0a, "not approved");
        bytes32 digest = sha256(abi.encodePacked(hex"1220", sha256(abi.encodePacked(uint32(38), c))));
        uint256 seen;
        uint256 n;
        for (uint256 i = 0; i < p.sigV.length; i++) {
            address a = ecrecover(digest, p.sigV[i], p.sigR[i], p.sigS[i]);
            for (uint256 m = 0; m < t.mediators.length; m++) {
                if (a != address(0) && a == t.mediators[m] && (seen >> m) & 1 == 0) { seen |= 1 << m; n++; }
            }
        }
        require(n >= t.mediatorThreshold, "mediator threshold");
    }

    // ------------------------------------------------------------ created contract
    function checkContract(bytes memory vpd, uint256 ds, uint256 de, uint256 createdIndex, Trusted memory t, Verified memory v) internal pure {
        require(uintOr0(vpd, ds, de, 8) == 0, "rolled back");
        (uint256 s, uint256 e) = sub(vpd, ds, de, 3, createdIndex);
        require(uintOr0(vpd, s, e, 2) == 0, "consumed in core");
        (s, e) = sub(vpd, s, e, 1, 0);
        (s, e) = sub(vpd, s, e, 2, 0);                                    // FatContractInstance
        {
            (uint256 ts, uint256 te) = sub(vpd, s, e, 3, 0);
            (uint256 ps, uint256 pe) = sub(vpd, ts, te, 1, 0);
            require(kec(vpd, ps, pe) == t.packageIdHash, "template");
            require(joinedHash(vpd, ts, te, 2) == t.moduleHash && joinedHash(vpd, ts, te, 3) == t.entityHash, "template");
        }
        bool hasCore;
        uint256 others;
        for (uint256 i = s; i < e;) {                                     // signatories (field 5)
            (uint256 f, uint256 wt, uint256 vs, uint256 ve, uint256 ni) = next(vpd, i);
            if (f == 5 && wt == 2) {
                if (kec(vpd, vs, ve) == t.coreHash) hasCore = true;
                else { others++; v.cosigner = slice(vpd, vs, ve); }
            }
            i = ni;
        }
        require(hasCore && others == 1, "signatories");
        (uint256 as_, uint256 ae) = sub(vpd, s, e, 4, 0);
        (as_, ae) = sub(vpd, as_, ae, 13, 0);                             // record: core, sender, relayer, path, value, ...
        (uint256 fs, uint256 fe) = _fieldValue(vpd, as_, ae, 1, 7);
        require(kec(vpd, fs, fe) == keccak256(v.cosigner), "sender field");
        (fs, fe) = _fieldValue(vpd, as_, ae, 3, 8);
        v.path = hexDecode(vpd, fs, fe);
        (fs, fe) = _fieldValue(vpd, as_, ae, 4, 8);
        require(fe - fs == 64, "value length");
        v.value = bytes32(hexDecode(vpd, fs, fe));
    }

    function _fieldValue(bytes memory b, uint256 s, uint256 e, uint256 i, uint256 kind) private pure returns (uint256, uint256) {
        (s, e) = sub(b, s, e, 1, i);
        (s, e) = sub(b, s, e, 1, 0);
        return sub(b, s, e, kind, 0);
    }

    /// S's approval must be necessary for some quorum of the view (mediator-enforced)
    function checkQuorum(bytes memory vcd, uint256 ds, uint256 de, bytes32 cosignerHash) internal pure {
        uint256 idx = type(uint256).max;
        uint256 n;
        for (uint256 i = ds; i < de;) {
            (uint256 f, uint256 wt, uint256 vs, uint256 ve, uint256 ni) = next(vcd, i);
            if (f == 2 && wt == 2) { if (kec(vcd, vs, ve) == cosignerHash) idx = n; n++; }
            i = ni;
        }
        require(idx != type(uint256).max, "quorum");
        for (uint256 i = ds; i < de;) {
            (uint256 f, uint256 wt, uint256 qs, uint256 qe, uint256 ni) = next(vcd, i);
            if (f == 3 && wt == 2) {
                uint256 total;
                uint256 w;
                for (uint256 j = qs; j < qe;) {
                    (uint256 g, uint256 wt2, uint256 ps, uint256 pe, uint256 nj) = next(vcd, j);
                    if (g == 1 && wt2 == 2) {
                        uint256 x = uintOr0(vcd, ps, pe, 2);
                        total += x;
                        if (uintOr0(vcd, ps, pe, 1) == idx) w += x;
                    }
                    j = nj;
                }
                if (w >= 1 && total - w < uintOr0(vcd, qs, qe, 2)) return;
            }
            i = ni;
        }
        revert("quorum");
    }

    function verify(Proof memory p, Trusted memory t) internal pure returns (Verified memory v) {
        (bytes32 vpdH, uint256 ds, uint256 de) = leafHash(p.vpd, 9, 32);
        (bytes32 vcdH, uint256 cs, uint256 ce) = leafHash(p.vcd, 8, 30);
        v.rootHash = root(p, vcdH, vpdH);
        v.requestSeconds = checkResult(p, v.rootHash, t);
        checkContract(p.vpd, ds, de, p.createdIndex, t, v);
        checkQuorum(p.vcd, cs, ce, keccak256(v.cosigner));
    }
}
