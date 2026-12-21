// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.24;

import { Test, console } from "forge-std/Test.sol";
import { ERC1967Proxy } from "@openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { AccessManager } from "@openzeppelin-contracts/access/manager/AccessManager.sol";
import { IERC20 } from "@openzeppelin-contracts/token/ERC20/IERC20.sol";
import { ICS26Router } from "ibc/ICS26Router.sol";
import { ICS27GMP } from "ibc/ICS27GMP.sol";
import { ICS27Account } from "ibc/utils/ICS27Account.sol";
import { ICS27Lib } from "ibc/utils/ICS27Lib.sol";
import { IFTOwnable } from "ibc/utils/IFTOwnable.sol";
import { EVMIFTSendCallConstructor } from "ibc/utils/EVMIFTSendCallConstructor.sol";
import { IIFT } from "ibc/interfaces/IIFT.sol";
import { IIFTRateLimit } from "ibc/interfaces/IIFTRateLimit.sol";
import { ICS24Host } from "ibc/utils/ICS24Host.sol";
import { IICS02ClientMsgs } from "ibc/msgs/IICS02ClientMsgs.sol";
import { IICS26RouterMsgs } from "ibc/msgs/IICS26RouterMsgs.sol";
import { ILightClientMsgs } from "ibc/msgs/ILightClientMsgs.sol";
import { CantonProofLib as L } from "../src/CantonProofLib.sol";
import { CantonClientA, CantonClientB, CantonClientC, CantonClientD, CantonClientBase } from "../src/CantonLightClients.sol";

/// End to end on Besu-side contracts: real ICS26Router + ICS27GMP + IFT token, a Canton light client per approach,
/// and proofs extracted from a real Canton run (out/fixtures/*.json).
contract S1Test is Test {
    ICS26Router router;
    ICS27GMP gmp;
    IIFT ift;
    address constant HONEST_RECIPIENT = 0x00000000000000000000000000000000000A11cE;
    address constant ATTACKER = 0x00000000000000000000000000000000000BAd00;

    function setUp() public {
        // deterministic deployment order: the IFT token address is baked into the Canton-side GMP payload
        AccessManager manager = new AccessManager(address(this));
        router = ICS26Router(address(new ERC1967Proxy(address(new ICS26Router()), abi.encodeCall(ICS26Router.initialize, (address(manager))))));
        address accountLogic = address(new ICS27Account());
        gmp = ICS27GMP(address(new ERC1967Proxy(address(new ICS27GMP()),
            abi.encodeCall(ICS27GMP.initialize, (address(router), accountLogic, address(manager))))));
        ift = IIFT(address(new ERC1967Proxy(address(new IFTOwnable()),
            abi.encodeCall(IFTOwnable.initialize, (address(this), "Canton IFT", "CIFT", address(gmp))))));
        router.addIBCApp(ICS27Lib.DEFAULT_PORT_ID, address(gmp));
        IIFTRateLimit(address(ift)).setIFTRateLimit(type(uint208).max, 1 days); // inbound limit defaults to 0
    }

    function test_printIftAddress() public view {
        console.log("IFT_ADDRESS", address(ift));
    }

    // ------------------------------------------------------------------ fixtures
    string constant DIR = "test/fixtures/";

    function proofOf(string memory j) internal pure returns (L.Proof memory p) {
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
    }

    function trustedOf(string memory j, string memory entity) internal pure returns (L.Trusted memory t) {
        t.mediators = vm.parseJsonAddressArray(j, ".mediators");
        t.mediatorThreshold = vm.parseJsonUint(j, ".mediatorThreshold");
        t.packageIdHash = keccak256(bytes(vm.parseJsonString(j, ".packageId")));
        t.moduleHash = keccak256("S1");
        t.entityHash = keccak256(bytes(entity));
        t.coreHash = keccak256(bytes(vm.parseJsonString(j, ".core")));
    }

    function packetOf(string memory j) internal pure returns (IICS26RouterMsgs.Packet memory pk) {
        IICS26RouterMsgs.Payload[] memory payloads = new IICS26RouterMsgs.Payload[](1);
        payloads[0] = IICS26RouterMsgs.Payload({
            sourcePort: ICS27Lib.DEFAULT_PORT_ID, destPort: ICS27Lib.DEFAULT_PORT_ID, version: ICS27Lib.ICS27_VERSION,
            encoding: ICS27Lib.ICS27_ENCODING, value: vm.parseJsonBytes(j, ".gmpAbi")
        });
        pk = IICS26RouterMsgs.Packet({
            sequence: uint64(vm.parseJsonUint(j, ".seq")), sourceClient: vm.parseJsonString(j, ".sourceClient"),
            destClient: vm.parseJsonString(j, ".destClient"), timeoutTimestamp: uint64(vm.parseJsonUint(j, ".timeoutTs")),
            payloads: payloads
        });
    }

    // ------------------------------------------------------------------ helpers
    struct Run { bool clientAccepted; bool minted; string clientError; uint256 clientGas; uint256 proofBytes; uint256 recvGas; bytes ack; }

    /// add a client whose counterparty is the Canton client id; returns the Besu client id
    function addClient(CantonClientBase c, string memory cantonClientId) internal returns (string memory) {
        bytes[] memory prefix = new bytes[](1);
        prefix[0] = "";
        return router.addClient(IICS02ClientMsgs.CounterpartyInfo(cantonClientId, prefix), address(c));
    }

    function registerBridge(string memory besuClientId, string memory cantonAppParty) internal {
        ift.registerIFTBridge(besuClientId, cantonAppParty, address(new EVMIFTSendCallConstructor()));
    }

    /// relays one fixture through the real router; withPacketExtra = approach B
    function relay(string memory name, CantonClientBase c, bool withPacketExtra, address recipient) internal returns (Run memory r) {
        string memory j = vm.readFile(string.concat(DIR, name, ".json"));
        IICS26RouterMsgs.Packet memory pk = packetOf(j);
        bytes memory extra = withPacketExtra ? abi.encode(pk.destClient, pk.timeoutTimestamp, pk.payloads[0]) : bytes("");
        bytes memory proof = abi.encode(proofOf(j), extra);
        r.proofBytes = proof.length;
        // 1. the light client alone (what the router calls), to see whether and why it rejects
        bytes[] memory path = new bytes[](1);
        path[0] = ICS24Host.packetCommitmentPathCalldata(pk.sourceClient, pk.sequence);
        ILightClientMsgs.MsgVerifyMembership memory m = ILightClientMsgs.MsgVerifyMembership({
            proof: proof, proofHeight: IICS02ClientMsgs.Height(0, 1), path: path,
            value: abi.encodePacked(ICS24Host.packetCommitmentBytes32(pk))
        });
        uint256 g = gasleft();
        try c.verifyMembership(m) { r.clientAccepted = true; } catch Error(string memory why) { r.clientError = why; }
        r.clientGas = g - gasleft();
        // 2. the full recvPacket path (router -> client -> GMP -> IFT)
        uint256 before = IERC20(address(ift)).balanceOf(recipient);
        g = gasleft();
        try router.recvPacket(IICS26RouterMsgs.MsgRecvPacket({ packet: pk, proofCommitment: proof, proofHeight: IICS02ClientMsgs.Height(0, 1) })) {
            r.recvGas = g - gasleft();
        } catch Error(string memory why) {
            if (bytes(r.clientError).length == 0) r.clientError = string.concat("router: ", why);
        } catch (bytes memory) {
            if (bytes(r.clientError).length == 0) r.clientError = "router: custom error";
        }
        r.minted = IERC20(address(ift)).balanceOf(recipient) > before;
        console.log(string.concat(name, " client accepted / minted / error:"), r.clientAccepted, r.minted, r.clientError);
        console.log("   client gas, proof bytes, recvPacket gas:", r.clientGas, r.proofBytes, r.recvGas);
    }

    function trusted(string memory name, string memory entity) internal view returns (L.Trusted memory) {
        return trustedOf(vm.readFile(string.concat(DIR, name, ".json")), entity);
    }

    function party(string memory name, string memory key) internal view returns (string memory) {
        return vm.parseJsonString(vm.readFile(string.concat(DIR, name, ".json")), key);
    }

    // ------------------------------------------------------------------ C: status quo
    function test_C_statusQuo() public {
        CantonClientC c = new CantonClientC(trusted("honest", "Commitment"));
        string memory id = addClient(c, "canton-0");
        registerBridge(id, party("honest", ".ift"));
        Run memory h = relay("honest", c, false, HONEST_RECIPIENT);
        assertTrue(h.clientAccepted && h.minted, "honest");
        Run memory f = relay("forgery_c0", c, false, ATTACKER);
        assertTrue(f.clientAccepted && f.minted, "C: cross-app forgery should go through (the gap)");
    }

    // ------------------------------------------------------------------ A: one client per app
    function test_A_boundClients() public {
        L.Trusted memory t = trusted("honest", "Commitment");
        CantonClientA cIft = new CantonClientA(t, party("honest", ".ift"));
        CantonClientA cX = new CantonClientA(t, party("honest", ".x"));
        string memory idIft = addClient(cIft, "canton-0");
        addClient(cX, "canton-1");
        registerBridge(idIft, party("honest", ".ift"));
        Run memory h = relay("honest", cIft, false, HONEST_RECIPIENT);
        assertTrue(h.clientAccepted && h.minted, "honest");
        // forgery through ift's client: co-signer x
        Run memory f0 = relay("forgery_c0", cIft, false, ATTACKER);
        assertTrue(!f0.clientAccepted && !f0.minted, "A: forgery via ift's client");
        // forgery through X's own client (co-signed by x, payload claims ift): client accepts, IFT refuses (no bridge for client-1)
        Run memory f1 = relay("forgery_c1", cX, false, ATTACKER);
        assertTrue(f1.clientAccepted && !f1.minted, "A: forgery via X's client must not mint");
    }

    // ------------------------------------------------------------------ B: payload in the proof
    function test_B_payloadInProof() public {
        CantonClientB c = new CantonClientB(trusted("honest", "Commitment"));
        string memory id = addClient(c, "canton-0");
        registerBridge(id, party("honest", ".ift"));
        Run memory h = relay("honest", c, true, HONEST_RECIPIENT);
        assertTrue(h.clientAccepted && h.minted, "honest");
        Run memory f = relay("forgery_c0", c, true, ATTACKER);
        assertTrue(!f.clientAccepted && !f.minted, "B: forgery");
    }

    // ------------------------------------------------------------------ D: sender bound by the Daml template
    function test_D_boundTemplate() public {
        CantonClientD c = new CantonClientD(trusted("honest_bound", "BoundCommitment"));
        string memory id = addClient(c, "canton-0");
        registerBridge(id, party("honest_bound", ".ift"));
        Run memory h = relay("honest_bound", c, false, HONEST_RECIPIENT);
        assertTrue(h.clientAccepted && h.minted, "honest");
        // the plain-Commitment forgery is not a BoundCommitment
        Run memory f = relay("forgery_c0", c, false, ATTACKER);
        assertTrue(!f.clientAccepted && !f.minted, "D: plain Commitment forgery");
        // the only BoundCommitment core+X can get approved names x itself in the GMP payload: accepted, but X's own account
        Run memory g = relay("bound_x_self", c, false, ATTACKER);
        assertTrue(g.clientAccepted && !g.minted, "D: X can only speak as X");
    }
}