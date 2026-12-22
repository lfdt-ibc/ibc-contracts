// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

// solhint-disable custom-errors,max-line-length,max-states-count,gas-small-strings

import { IICS26RouterMsgs } from "../../../../contracts/msgs/IICS26RouterMsgs.sol";
import { IICS27GMPMsgs } from "../../../../contracts/msgs/IICS27GMPMsgs.sol";
import { IIBCERC7786AdapterMsgs } from "../../../../contracts/erc7786/msgs/IIBCERC7786AdapterMsgs.sol";

import { IICS26Router } from "../../../../contracts/interfaces/IICS26Router.sol";
import { IIBCERC7786Adapter } from "../../../../contracts/erc7786/interfaces/IIBCERC7786Adapter.sol";
import { IIBCERC7786AdapterDelivery } from "../../../../contracts/erc7786/interfaces/IIBCERC7786AdapterDelivery.sol";

import { Vm } from "forge-std/Vm.sol";

import { IbcImpl } from "../../utils/IbcImpl.sol";
import { LightClientDriverTest } from "../drivers/LightClientDriverTest.sol";
import { TestHelper } from "../../utils/TestHelper.sol";
import { IntegrationEnv } from "../../utils/IntegrationEnv.sol";
import { IBCERC7786AdapterAccessManaged } from "../../../../contracts/erc7786/IBCERC7786AdapterAccessManaged.sol";
import { IBCERC7786AttributesLib } from "../../../../contracts/erc7786/utils/IBCERC7786AttributesLib.sol";
import { ICS24Host } from "../../../../contracts/utils/ICS24Host.sol";
import { ICS27Lib } from "../../../../contracts/utils/ICS27Lib.sol";
import { Strings } from "@openzeppelin-contracts/utils/Strings.sol";
import { InteroperableAddress } from "@openzeppelin-contracts/utils/draft-InteroperableAddress.sol";
import { ERC1967Proxy } from "@openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";

abstract contract IBCERC7786AdapterIntegrationSuite is LightClientDriverTest {
    IbcImpl public ibcImplA;
    IbcImpl public ibcImplB;
    // ibcImplA (clientIdAB) <--> (clientIdBA) ibcImplB
    string public clientIdAB;
    string public clientIdBA;

    TestHelper public th;
    IntegrationEnv public integrationEnv;

    IBCERC7786AdapterAccessManaged public adapterOnA;
    IBCERC7786AdapterAccessManaged public adapterOnB;

    // Both chains run on the same EVM, so each test sets the chain ID of the chain it acts on
    uint256 public constant CHAIN_ID_A = 1001;
    uint256 public constant CHAIN_ID_B = 1002;

    function setUp() public {
        _beforeSetUp();
        th = new TestHelper();
        integrationEnv = new IntegrationEnv();

        ibcImplA = _newIbcImpl(0, integrationEnv.permit2());
        ibcImplB = _newIbcImpl(1, integrationEnv.permit2());

        clientIdAB =
            ibcImplA.addClient(ibcImplB.nextClientId(), _newDriver(ibcImplA.ics26Router(), ibcImplB.ics26Router()));
        clientIdBA = ibcImplB.addClient(clientIdAB, _newDriver(ibcImplB.ics26Router(), ibcImplA.ics26Router()));

        IBCERC7786AdapterAccessManaged impl = new IBCERC7786AdapterAccessManaged();

        ERC1967Proxy proxyA = new ERC1967Proxy(
            address(impl),
            abi.encodeCall(
                IBCERC7786AdapterAccessManaged.initialize,
                (address(ibcImplA.accessManager()), address(ibcImplA.ics27Gmp()))
            )
        );
        adapterOnA = IBCERC7786AdapterAccessManaged(address(proxyA));

        ERC1967Proxy proxyB = new ERC1967Proxy(
            address(impl),
            abi.encodeCall(
                IBCERC7786AdapterAccessManaged.initialize,
                (address(ibcImplB.accessManager()), address(ibcImplB.ics27Gmp()))
            )
        );
        adapterOnB = IBCERC7786AdapterAccessManaged(address(proxyB));

        // This contract is the admin of both access managers
        adapterOnA.setRoute(
            InteroperableAddress.formatEvmV1(CHAIN_ID_B), Strings.toChecksumHexString(address(adapterOnB)), clientIdAB
        );
        adapterOnB.setRoute(
            InteroperableAddress.formatEvmV1(CHAIN_ID_A), Strings.toChecksumHexString(address(adapterOnA)), clientIdBA
        );
    }

    function test_deployment() public view {
        IIBCERC7786AdapterMsgs.Route memory routeOnA = adapterOnA.getRoute(InteroperableAddress.formatEvmV1(CHAIN_ID_B));
        assertEq(routeOnA.remoteAdapter, Strings.toChecksumHexString(address(adapterOnB)));
        assertEq(routeOnA.clientId, clientIdAB);
        assertEq(adapterOnA.getClientChain(clientIdAB), InteroperableAddress.formatEvmV1(CHAIN_ID_B));

        IIBCERC7786AdapterMsgs.Route memory routeOnB = adapterOnB.getRoute(InteroperableAddress.formatEvmV1(CHAIN_ID_A));
        assertEq(routeOnB.remoteAdapter, Strings.toChecksumHexString(address(adapterOnA)));
        assertEq(routeOnB.clientId, clientIdBA);
        assertEq(adapterOnB.getClientChain(clientIdBA), InteroperableAddress.formatEvmV1(CHAIN_ID_A));
    }

    function testFuzz_sendMessage_commitsGmpPacket(bytes calldata payload) public {
        address sender = integrationEnv.createUser();
        bytes memory recipient = InteroperableAddress.formatEvmV1(CHAIN_ID_B, makeAddr("recipient"));

        vm.chainId(CHAIN_ID_A);
        vm.recordLogs();
        vm.prank(sender);
        bytes32 sendId = adapterOnA.sendMessage(recipient, payload, new bytes[](0));
        assertEq(sendId, bytes32(uint256(1)));

        Vm.Log[] memory logs = vm.getRecordedLogs();
        IICS26RouterMsgs.Packet memory packet = abi.decode(
            _findEvent(logs, address(ibcImplA.ics26Router()), IICS26Router.SendPacket.selector),
            (IICS26RouterMsgs.Packet)
        );
        assertEq(packet.sourceClient, clientIdAB);
        assertEq(packet.destClient, clientIdBA);
        assertEq(packet.timeoutTimestamp, block.timestamp + IBCERC7786AttributesLib.DEFAULT_TIMEOUT);
        assertEq(packet.payloads.length, 1);
        assertEq(packet.payloads[0].sourcePort, ICS27Lib.DEFAULT_PORT_ID);
        assertEq(packet.payloads[0].destPort, ICS27Lib.DEFAULT_PORT_ID);

        // The packet calls `deliverMessage` on the adapter of chain B, from the adapter of chain A, with an empty salt
        IICS27GMPMsgs.GMPPacketData memory data = abi.decode(packet.payloads[0].value, (IICS27GMPMsgs.GMPPacketData));
        assertEq(data.sender, Strings.toChecksumHexString(address(adapterOnA)));
        assertEq(data.receiver, Strings.toChecksumHexString(address(adapterOnB)));
        assertEq(data.salt, "");
        assertEq(data.memo, "");
        IIBCERC7786AdapterMsgs.Message memory message = IIBCERC7786AdapterMsgs.Message({
            nonce: 1,
            sender: InteroperableAddress.formatEvmV1(CHAIN_ID_A, sender),
            recipient: recipient,
            payload: payload
        });
        assertEq(data.payload, abi.encodeCall(IIBCERC7786AdapterDelivery.deliverMessage, (message)));

        // The event links the message to its packet
        (string memory clientId, uint64 sequence) = abi.decode(
            _findEvent(logs, address(adapterOnA), IIBCERC7786Adapter.MessagePacketSent.selector), (string, uint64)
        );
        assertEq(clientId, clientIdAB);
        assertEq(sequence, packet.sequence);

        bytes32 path = ICS24Host.packetCommitmentKeyCalldata(packet.sourceClient, packet.sequence);
        assertEq(
            ibcImplA.ics26Router().getCommitment(path),
            ICS24Host.packetCommitmentBytes32(packet),
            "packet should be committed"
        );
    }

    function testFuzz_sendMessage_ibcTimeout(uint64 duration) public {
        duration = uint64(bound(duration, 1, IBCERC7786AttributesLib.MAX_TIMEOUT));
        address sender = integrationEnv.createUser();
        bytes memory recipient = InteroperableAddress.formatEvmV1(CHAIN_ID_B, makeAddr("recipient"));
        bytes[] memory attributes = new bytes[](1);
        attributes[0] = IBCERC7786AttributesLib.ibcTimeout(duration);

        vm.chainId(CHAIN_ID_A);
        vm.recordLogs();
        vm.prank(sender);
        adapterOnA.sendMessage(recipient, "hello", attributes);

        IICS26RouterMsgs.Packet memory packet = _extractPacketFromLogs();
        assertEq(packet.timeoutTimestamp, block.timestamp + duration);
    }

    function test_sendMessage_sequencesAndNonces() public {
        address sender = integrationEnv.createUser();
        bytes memory recipient = InteroperableAddress.formatEvmV1(CHAIN_ID_B, makeAddr("recipient"));
        vm.chainId(CHAIN_ID_A);

        uint64 previousSequence = 0;
        for (uint256 nonce = 1; nonce <= 3; ++nonce) {
            vm.recordLogs();
            vm.prank(sender);
            bytes32 sendId = adapterOnA.sendMessage(recipient, "hello", new bytes[](0));
            assertEq(sendId, bytes32(nonce));

            IICS26RouterMsgs.Packet memory packet = _extractPacketFromLogs();
            assertGt(packet.sequence, previousSequence, "each message is a new packet");
            previousSequence = packet.sequence;
        }
    }

    /// @dev Returns the data of the first event with `selector` emitted by `emitter`
    function _findEvent(Vm.Log[] memory logs, address emitter, bytes32 selector) internal pure returns (bytes memory) {
        for (uint256 i = 0; i < logs.length; ++i) {
            if (logs[i].emitter == emitter && logs[i].topics.length > 0 && logs[i].topics[0] == selector) {
                return logs[i].data;
            }
        }
        // solhint-disable-next-line gas-custom-errors
        revert("Event not found");
    }

    function _extractPacketFromLogs() internal view returns (IICS26RouterMsgs.Packet memory) {
        bytes memory packetBz = th.getValueFromEvent(IICS26Router.SendPacket.selector);
        return abi.decode(packetBz, (IICS26RouterMsgs.Packet));
    }
}
