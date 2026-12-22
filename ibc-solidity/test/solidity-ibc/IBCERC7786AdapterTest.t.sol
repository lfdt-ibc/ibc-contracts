// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

// solhint-disable custom-errors,max-line-length,gas-small-strings,function-max-lines

import { Test } from "forge-std/Test.sol";

import { IIBCERC7786AdapterMsgs } from "../../contracts/erc7786/msgs/IIBCERC7786AdapterMsgs.sol";
import { IICS27GMPMsgs } from "../../contracts/msgs/IICS27GMPMsgs.sol";

import { IIBCERC7786Adapter } from "../../contracts/erc7786/interfaces/IIBCERC7786Adapter.sol";
import { IIBCERC7786Attributes } from "../../contracts/erc7786/interfaces/IIBCERC7786Attributes.sol";
import { IIBCERC7786AdapterDelivery } from "../../contracts/erc7786/interfaces/IIBCERC7786AdapterDelivery.sol";
import { IIBCERC7786AdapterErrors } from "../../contracts/erc7786/errors/IIBCERC7786AdapterErrors.sol";
import { IICS27GMP } from "../../contracts/interfaces/IICS27GMP.sol";
import { IICS02Client } from "../../contracts/interfaces/IICS02Client.sol";
import { IICS02ClientErrors } from "../../contracts/errors/IICS02ClientErrors.sol";
import { IERC7786GatewaySource } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";
import { IAccessManaged } from "@openzeppelin-contracts/access/manager/IAccessManaged.sol";

import { IBCERC7786AdapterAccessManaged } from "../../contracts/erc7786/IBCERC7786AdapterAccessManaged.sol";
import { IBCERC7786AttributesLib } from "../../contracts/erc7786/utils/IBCERC7786AttributesLib.sol";
import { TestHelper } from "./utils/TestHelper.sol";
import { AccessManager } from "@openzeppelin-contracts/access/manager/AccessManager.sol";
import { ERC1967Proxy } from "@openzeppelin-contracts/proxy/ERC1967/ERC1967Proxy.sol";
import { Initializable } from "@openzeppelin-contracts/proxy/utils/Initializable.sol";
import { PausableUpgradeable } from "@openzeppelin-upgradeable/utils/PausableUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin-contracts/proxy/utils/UUPSUpgradeable.sol";
import { InteroperableAddress } from "@openzeppelin-contracts/utils/draft-InteroperableAddress.sol";
import { Strings } from "@openzeppelin-contracts/utils/Strings.sol";
import { Bytes } from "@openzeppelin-contracts/utils/Bytes.sol";

contract IBCERC7786AdapterTest is Test {
    // solhint-disable gas-indexed-events
    IBCERC7786AdapterAccessManaged public adapter;
    AccessManager public manager;

    TestHelper public th = new TestHelper();

    uint256 public constant REMOTE_CHAIN_ID = 1001;
    uint256 public constant OTHER_CHAIN_ID = 1002;
    uint64 public constant MOCK_SEQUENCE = 42;
    /// @dev The selector of ERC-7985's `minGasLimit(uint256)`, which the adapter does not support
    bytes4 public constant MIN_GAS_LIMIT_SELECTOR = 0x39f87ba1;

    address public mockICS27 = makeAddr("mockICS27");
    address public mockICS26 = makeAddr("mockICS26");
    // admin is the admin of the access manager
    address public admin = makeAddr("admin");
    address public user = makeAddr("user");
    address public recipientAddr = makeAddr("recipient");

    bytes public remoteChain = InteroperableAddress.formatEvmV1(REMOTE_CHAIN_ID);
    bytes public otherChain = InteroperableAddress.formatEvmV1(OTHER_CHAIN_ID);
    bytes public recipient = InteroperableAddress.formatEvmV1(REMOTE_CHAIN_ID, recipientAddr);
    string public remoteAdapter = Strings.toChecksumHexString(makeAddr("remoteAdapter"));
    string public clientId = th.FIRST_CLIENT_ID();

    function setUp() public {
        vm.mockCall(mockICS27, abi.encodeCall(IICS27GMP.ics26, ()), abi.encode(mockICS26));
        vm.mockCall(mockICS26, IICS02Client.getClient.selector, abi.encode(makeAddr("mockLightClient")));
        vm.mockCallRevert(
            mockICS26,
            abi.encodeCall(IICS02Client.getClient, (th.INVALID_ID())),
            abi.encodeWithSelector(IICS02ClientErrors.IBCClientNotFound.selector, th.INVALID_ID())
        );

        manager = new AccessManager(admin);
        address impl = address(new IBCERC7786AdapterAccessManaged());
        ERC1967Proxy proxy = new ERC1967Proxy(
            impl, abi.encodeCall(IBCERC7786AdapterAccessManaged.initialize, (address(manager), mockICS27))
        );
        adapter = IBCERC7786AdapterAccessManaged(address(proxy));
    }

    // ------------------------------------------------------------------
    // Deployment
    // ------------------------------------------------------------------

    function test_deployment() public view {
        assertEq(address(adapter.ics27()), mockICS27);
        assertEq(adapter.authority(), address(manager));
        assertFalse(adapter.paused());
    }

    function test_initialize_revertsTwice() public {
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        adapter.initialize(address(manager), mockICS27);
    }

    function test_initialize_revertsOnImplementation() public {
        IBCERC7786AdapterAccessManaged impl = new IBCERC7786AdapterAccessManaged();
        vm.expectRevert(Initializable.InvalidInitialization.selector);
        impl.initialize(address(manager), mockICS27);
    }

    // ------------------------------------------------------------------
    // Routes
    // ------------------------------------------------------------------

    function test_setRoute_success() public {
        vm.expectEmit(address(adapter));
        emit IIBCERC7786Adapter.RouteSet(remoteChain, remoteAdapter, clientId);
        _setRoute(remoteChain, remoteAdapter, clientId);

        IIBCERC7786AdapterMsgs.Route memory route = adapter.getRoute(remoteChain);
        assertEq(route.remoteAdapter, remoteAdapter);
        assertEq(route.clientId, clientId);
        assertEq(adapter.getClientChain(clientId), remoteChain);
    }

    function test_setRoute_sameRouteTwice() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        _setRoute(remoteChain, remoteAdapter, clientId);

        assertEq(adapter.getRoute(remoteChain).clientId, clientId);
        assertEq(adapter.getClientChain(clientId), remoteChain);
    }

    function test_setRoute_switchesClient() public {
        string memory newClientId = th.SECOND_CLIENT_ID();
        string memory newRemoteAdapter = Strings.toChecksumHexString(makeAddr("newRemoteAdapter"));
        _setRoute(remoteChain, remoteAdapter, clientId);

        vm.expectEmit(address(adapter));
        emit IIBCERC7786Adapter.RouteSet(remoteChain, newRemoteAdapter, newClientId);
        _setRoute(remoteChain, newRemoteAdapter, newClientId);

        IIBCERC7786AdapterMsgs.Route memory route = adapter.getRoute(remoteChain);
        assertEq(route.remoteAdapter, newRemoteAdapter);
        assertEq(route.clientId, newClientId);
        assertEq(adapter.getClientChain(newClientId), remoteChain);
        assertEq(adapter.getClientChain(clientId), remoteChain, "the previous client stays bound");
    }

    function test_setRoute_revertsIfUnauthorized() public {
        address unauthorized = makeAddr("unauthorized");
        vm.expectRevert(abi.encodeWithSelector(IAccessManaged.AccessManagedUnauthorized.selector, unauthorized));
        vm.prank(unauthorized);
        adapter.setRoute(remoteChain, remoteAdapter, clientId);
    }

    function test_setRoute_revertsOnInvalidChain() public {
        bytes[] memory chains = new bytes[](7);
        // A chain with an address
        chains[0] = InteroperableAddress.formatEvmV1(REMOTE_CHAIN_ID, recipientAddr);
        // A chain that is not eip155
        chains[1] = InteroperableAddress.formatV1(0x0002, hex"01", "");
        // A chain reference that is not minimal
        chains[2] = abi.encodePacked(bytes4(0x00010000), uint8(3), uint24(REMOTE_CHAIN_ID), uint8(0));
        // Trailing bytes
        chains[3] = abi.encodePacked(remoteChain, hex"00");
        // An address without a chain
        chains[4] = InteroperableAddress.formatEvmV1(recipientAddr);
        chains[5] = "";
        chains[6] = hex"deadbeef";

        for (uint256 i = 0; i < chains.length; ++i) {
            vm.expectRevert(
                abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidChain.selector, chains[i])
            );
            _setRoute(chains[i], remoteAdapter, clientId);
        }
    }

    function test_setRoute_revertsOnInvalidRemoteAdapter() public {
        address remote = makeAddr("remoteAdapter");
        string memory lowercase = Strings.toHexString(remote);
        assertNotEq(lowercase, remoteAdapter, "the checksum form must differ from the lowercase form");

        string[] memory remotes = new string[](6);
        remotes[0] = lowercase;
        // Without the 0x prefix
        remotes[1] = string(Bytes.slice(bytes(remoteAdapter), 2));
        remotes[2] = Strings.toChecksumHexString(address(0));
        remotes[3] = "";
        remotes[4] = "cosmos1abc";
        remotes[5] = Strings.toHexString(uint256(uint160(remote)), 21);

        for (uint256 i = 0; i < remotes.length; ++i) {
            vm.expectRevert(
                abi.encodeWithSelector(
                    IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidRemoteAdapter.selector, remotes[i]
                )
            );
            _setRoute(remoteChain, remotes[i], clientId);
        }
    }

    function test_setRoute_revertsIfClientNotFound() public {
        string memory invalidId = th.INVALID_ID();
        vm.expectRevert(abi.encodeWithSelector(IICS02ClientErrors.IBCClientNotFound.selector, invalidId));
        _setRoute(remoteChain, remoteAdapter, invalidId);
    }

    function test_setRoute_revertsIfClientBoundToOtherChain() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        vm.expectRevert(
            abi.encodeWithSelector(
                IIBCERC7786AdapterErrors.IBCERC7786AdapterClientBoundToOtherChain.selector, clientId, remoteChain
            )
        );
        _setRoute(otherChain, remoteAdapter, clientId);
    }

    function test_removeRoute_success() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        vm.expectEmit(address(adapter));
        emit IIBCERC7786Adapter.RouteRemoved(remoteChain);
        vm.prank(admin);
        adapter.removeRoute(remoteChain);

        vm.expectRevert(
            abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterRouteNotFound.selector, remoteChain)
        );
        adapter.getRoute(remoteChain);
        assertEq(adapter.getClientChain(clientId), remoteChain, "the client stays bound");

        // The client cannot serve another chain, even without a route
        vm.expectRevert(
            abi.encodeWithSelector(
                IIBCERC7786AdapterErrors.IBCERC7786AdapterClientBoundToOtherChain.selector, clientId, remoteChain
            )
        );
        _setRoute(otherChain, remoteAdapter, clientId);

        // But it can serve its chain again
        _setRoute(remoteChain, remoteAdapter, clientId);
        assertEq(adapter.getRoute(remoteChain).clientId, clientId);
    }

    function test_removeRoute_revertsIfNotFound() public {
        vm.expectRevert(
            abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterRouteNotFound.selector, remoteChain)
        );
        vm.prank(admin);
        adapter.removeRoute(remoteChain);
    }

    function test_removeRoute_revertsIfUnauthorized() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        address unauthorized = makeAddr("unauthorized");
        vm.expectRevert(abi.encodeWithSelector(IAccessManaged.AccessManagedUnauthorized.selector, unauthorized));
        vm.prank(unauthorized);
        adapter.removeRoute(remoteChain);
    }

    function test_getClientChain_emptyIfNeverRouted() public view {
        assertEq(adapter.getClientChain(clientId), "");
    }

    // ------------------------------------------------------------------
    // Sending
    // ------------------------------------------------------------------

    function test_sendMessage_success() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        bytes memory payload = "hello";
        bytes[] memory attributes = new bytes[](0);

        IICS27GMPMsgs.SendCallMsg memory expected =
            _expectedSendCall(1, user, payload, IBCERC7786AttributesLib.DEFAULT_TIMEOUT);
        _mockSendCall(expected);

        vm.expectCall(mockICS27, abi.encodeCall(IICS27GMP.sendCall, (expected)));
        vm.expectEmit(address(adapter));
        emit IERC7786GatewaySource.MessageSent(
            bytes32(uint256(1)),
            InteroperableAddress.formatEvmV1(block.chainid, user),
            recipient,
            payload,
            0,
            attributes
        );
        vm.expectEmit(address(adapter));
        emit IIBCERC7786Adapter.MessagePacketSent(bytes32(uint256(1)), clientId, MOCK_SEQUENCE);

        vm.prank(user);
        bytes32 sendId = adapter.sendMessage(recipient, payload, attributes);
        assertEq(sendId, bytes32(uint256(1)));
    }

    function test_sendMessage_incrementsNonce() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        bytes memory payload = "hello";

        for (uint256 nonce = 1; nonce <= 3; ++nonce) {
            IICS27GMPMsgs.SendCallMsg memory expected =
                _expectedSendCall(nonce, user, payload, IBCERC7786AttributesLib.DEFAULT_TIMEOUT);
            _mockSendCall(expected);
            vm.expectCall(mockICS27, abi.encodeCall(IICS27GMP.sendCall, (expected)));

            vm.prank(user);
            bytes32 sendId = adapter.sendMessage(recipient, payload, new bytes[](0));
            assertEq(sendId, bytes32(nonce));
        }
    }

    function testFuzz_sendMessage_ibcTimeout(uint64 duration) public {
        duration = uint64(bound(duration, 1, IBCERC7786AttributesLib.MAX_TIMEOUT));
        _setRoute(remoteChain, remoteAdapter, clientId);
        bytes memory payload = "hello";
        bytes[] memory attributes = new bytes[](1);
        attributes[0] = IBCERC7786AttributesLib.ibcTimeout(duration);

        IICS27GMPMsgs.SendCallMsg memory expected = _expectedSendCall(1, user, payload, duration);
        _mockSendCall(expected);
        vm.expectCall(mockICS27, abi.encodeCall(IICS27GMP.sendCall, (expected)));

        vm.prank(user);
        adapter.sendMessage(recipient, payload, attributes);
    }

    function test_sendMessage_revertsWithValue() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        vm.deal(user, 1);

        vm.expectRevert(IIBCERC7786AdapterErrors.IBCERC7786AdapterValueNotSupported.selector);
        vm.prank(user);
        adapter.sendMessage{ value: 1 }(recipient, "hello", new bytes[](0));
    }

    function test_sendMessage_revertsWhilePaused() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        vm.prank(admin);
        adapter.pause();

        vm.expectRevert(PausableUpgradeable.EnforcedPause.selector);
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", new bytes[](0));

        vm.prank(admin);
        adapter.unpause();

        _mockSendCall(_expectedSendCall(1, user, "hello", IBCERC7786AttributesLib.DEFAULT_TIMEOUT));
        vm.prank(user);
        assertEq(adapter.sendMessage(recipient, "hello", new bytes[](0)), bytes32(uint256(1)));
    }

    function test_sendMessage_revertsOnInvalidRecipient() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        bytes[] memory recipients = new bytes[](8);
        // A chain without an address
        recipients[0] = remoteChain;
        // An address without a chain
        recipients[1] = InteroperableAddress.formatEvmV1(recipientAddr);
        // An address that is not 20 bytes
        recipients[2] = InteroperableAddress.formatV1(0x0000, hex"03e9", abi.encodePacked(bytes32(0)));
        // A chain that is not eip155
        recipients[3] = InteroperableAddress.formatV1(0x0002, hex"03e9", abi.encodePacked(recipientAddr));
        // A chain reference that is not minimal
        recipients[4] =
            abi.encodePacked(bytes4(0x00010000), uint8(3), uint24(REMOTE_CHAIN_ID), uint8(20), recipientAddr);
        // Trailing bytes
        recipients[5] = abi.encodePacked(recipient, hex"00");
        recipients[6] = "";
        recipients[7] = abi.encodePacked(recipientAddr);

        for (uint256 i = 0; i < recipients.length; ++i) {
            vm.expectRevert(
                abi.encodeWithSelector(
                    IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidRecipient.selector, recipients[i]
                )
            );
            vm.prank(user);
            adapter.sendMessage(recipients[i], "hello", new bytes[](0));
        }
    }

    function test_sendMessage_revertsWithoutRoute() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        vm.expectRevert(
            abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterRouteNotFound.selector, otherChain)
        );
        vm.prank(user);
        adapter.sendMessage(InteroperableAddress.formatEvmV1(OTHER_CHAIN_ID, recipientAddr), "hello", new bytes[](0));

        vm.prank(admin);
        adapter.removeRoute(remoteChain);

        vm.expectRevert(
            abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterRouteNotFound.selector, remoteChain)
        );
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", new bytes[](0));
    }

    function test_sendMessage_revertsOnUnsupportedAttribute() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        bytes[] memory attributes = new bytes[](1);
        attributes[0] = abi.encodeWithSelector(MIN_GAS_LIMIT_SELECTOR, uint256(100_000));
        vm.expectRevert(
            abi.encodeWithSelector(IERC7786GatewaySource.UnsupportedAttribute.selector, MIN_GAS_LIMIT_SELECTOR)
        );
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", attributes);

        // Shorter than a selector
        attributes[0] = hex"4506";
        vm.expectRevert(abi.encodeWithSelector(IERC7786GatewaySource.UnsupportedAttribute.selector, bytes4(0x45060000)));
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", attributes);

        // An unsupported attribute after a supported one
        attributes = new bytes[](2);
        attributes[0] = IBCERC7786AttributesLib.ibcTimeout(1 hours);
        attributes[1] = abi.encodeWithSelector(MIN_GAS_LIMIT_SELECTOR, uint256(100_000));
        vm.expectRevert(
            abi.encodeWithSelector(IERC7786GatewaySource.UnsupportedAttribute.selector, MIN_GAS_LIMIT_SELECTOR)
        );
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", attributes);
    }

    function test_sendMessage_revertsOnDuplicateAttribute() public {
        _setRoute(remoteChain, remoteAdapter, clientId);

        bytes[] memory attributes = new bytes[](2);
        attributes[0] = IBCERC7786AttributesLib.ibcTimeout(1 hours);
        attributes[1] = IBCERC7786AttributesLib.ibcTimeout(2 hours);
        vm.expectRevert(
            abi.encodeWithSelector(
                IIBCERC7786AdapterErrors.IBCERC7786AdapterDuplicateAttribute.selector,
                IIBCERC7786Attributes.ibcTimeout.selector
            )
        );
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", attributes);
    }

    function test_sendMessage_revertsOnInvalidTimeout() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        bytes4 selector = IIBCERC7786Attributes.ibcTimeout.selector;
        uint256 maxTimeout = IBCERC7786AttributesLib.MAX_TIMEOUT;

        bytes[] memory invalid = new bytes[](7);
        invalid[0] = IBCERC7786AttributesLib.ibcTimeout(0);
        invalid[1] = IBCERC7786AttributesLib.ibcTimeout(uint64(maxTimeout + 1));
        invalid[2] = IBCERC7786AttributesLib.ibcTimeout(type(uint64).max);
        // A value that does not fit in a uint64
        invalid[3] = abi.encodeWithSelector(selector, uint256(type(uint64).max) + 1);
        // Just the selector
        invalid[4] = abi.encodePacked(selector);
        // A truncated value
        invalid[5] = abi.encodePacked(selector, bytes31(0));
        // Trailing bytes
        invalid[6] = abi.encodePacked(IBCERC7786AttributesLib.ibcTimeout(1 hours), hex"00");

        bytes[] memory attributes = new bytes[](1);
        for (uint256 i = 0; i < invalid.length; ++i) {
            attributes[0] = invalid[i];
            vm.expectRevert(
                abi.encodeWithSelector(IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidAttribute.selector, invalid[i])
            );
            vm.prank(user);
            adapter.sendMessage(recipient, "hello", attributes);
        }
    }

    // ------------------------------------------------------------------
    // Attributes
    // ------------------------------------------------------------------

    function test_supportsAttribute() public view {
        assertTrue(adapter.supportsAttribute(IIBCERC7786Attributes.ibcTimeout.selector));
        assertFalse(adapter.supportsAttribute(MIN_GAS_LIMIT_SELECTOR));
        assertFalse(adapter.supportsAttribute(bytes4(0)));
    }

    function testFuzz_ibcTimeout_encoding(uint64 duration) public pure {
        assertEq(
            IBCERC7786AttributesLib.ibcTimeout(duration),
            abi.encodeWithSelector(bytes4(keccak256("ibcTimeout(uint64)")), uint256(duration))
        );
    }

    // ------------------------------------------------------------------
    // Pausing and upgrades
    // ------------------------------------------------------------------

    function test_pause_revertsIfUnauthorized() public {
        address unauthorized = makeAddr("unauthorized");

        vm.expectRevert(abi.encodeWithSelector(IAccessManaged.AccessManagedUnauthorized.selector, unauthorized));
        vm.prank(unauthorized);
        adapter.pause();

        vm.prank(admin);
        adapter.pause();

        vm.expectRevert(abi.encodeWithSelector(IAccessManaged.AccessManagedUnauthorized.selector, unauthorized));
        vm.prank(unauthorized);
        adapter.unpause();
    }

    function test_setRoute_availableWhilePaused() public {
        vm.prank(admin);
        adapter.pause();

        _setRoute(remoteChain, remoteAdapter, clientId);
        vm.prank(admin);
        adapter.removeRoute(remoteChain);
    }

    function test_upgrade() public {
        _setRoute(remoteChain, remoteAdapter, clientId);
        _mockSendCall(_expectedSendCall(1, user, "hello", IBCERC7786AttributesLib.DEFAULT_TIMEOUT));
        vm.prank(user);
        adapter.sendMessage(recipient, "hello", new bytes[](0));

        address newImpl = address(new IBCERC7786AdapterAccessManaged());
        address unauthorized = makeAddr("unauthorized");
        vm.expectRevert(abi.encodeWithSelector(IAccessManaged.AccessManagedUnauthorized.selector, unauthorized));
        vm.prank(unauthorized);
        UUPSUpgradeable(address(adapter)).upgradeToAndCall(newImpl, "");

        vm.prank(admin);
        UUPSUpgradeable(address(adapter)).upgradeToAndCall(newImpl, "");

        // The routes and the nonce are preserved
        assertEq(adapter.getRoute(remoteChain).clientId, clientId);
        _mockSendCall(_expectedSendCall(2, user, "hello", IBCERC7786AttributesLib.DEFAULT_TIMEOUT));
        vm.prank(user);
        assertEq(adapter.sendMessage(recipient, "hello", new bytes[](0)), bytes32(uint256(2)));
    }

    // ------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------

    function _setRoute(bytes memory chain, string memory remote, string memory client) internal {
        vm.prank(admin);
        adapter.setRoute(chain, remote, client);
    }

    /// @dev The ICS27-GMP call that the adapter must make to send `payload` from `sender` to `recipient`
    function _expectedSendCall(
        uint256 nonce,
        address sender,
        bytes memory payload,
        uint64 timeout
    )
        internal
        view
        returns (IICS27GMPMsgs.SendCallMsg memory)
    {
        IIBCERC7786AdapterMsgs.Message memory message = IIBCERC7786AdapterMsgs.Message({
            nonce: nonce,
            sender: InteroperableAddress.formatEvmV1(block.chainid, sender),
            recipient: recipient,
            payload: payload
        });
        return IICS27GMPMsgs.SendCallMsg({
            sourceClient: clientId,
            receiver: remoteAdapter,
            salt: "",
            payload: abi.encodeCall(IIBCERC7786AdapterDelivery.deliverMessage, (message)),
            timeoutTimestamp: uint64(block.timestamp) + timeout,
            memo: ""
        });
    }

    /// @dev Mocks ICS27-GMP for exactly this call, so that any other call reverts
    function _mockSendCall(IICS27GMPMsgs.SendCallMsg memory expected) internal {
        vm.mockCall(mockICS27, abi.encodeCall(IICS27GMP.sendCall, (expected)), abi.encode(MOCK_SEQUENCE));
    }
}
