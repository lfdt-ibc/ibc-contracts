// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IIBCERC7786AdapterMsgs } from "./msgs/IIBCERC7786AdapterMsgs.sol";
import { IICS27GMPMsgs } from "../msgs/IICS27GMPMsgs.sol";

import { IIBCERC7786Adapter } from "./interfaces/IIBCERC7786Adapter.sol";
import { IIBCERC7786AdapterDelivery } from "./interfaces/IIBCERC7786AdapterDelivery.sol";
import { IICS27GMP } from "../interfaces/IICS27GMP.sol";
import { IICS02Client } from "../interfaces/IICS02Client.sol";
import { IIBCERC7786AdapterErrors } from "./errors/IIBCERC7786AdapterErrors.sol";
import { IERC7786GatewaySource } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";

import { IBCERC7786AttributesLib } from "./utils/IBCERC7786AttributesLib.sol";
import { InteroperableAddress } from "@openzeppelin-contracts/utils/draft-InteroperableAddress.sol";
import { Strings } from "@openzeppelin-contracts/utils/Strings.sol";
import { PausableUpgradeable } from "@openzeppelin-upgradeable/utils/PausableUpgradeable.sol";

/**
 * @title IBC ERC-7786 Adapter Base Upgradeable Contract
 * @notice Abstract base contract for the ERC-7786 adapter over IBC
 *
 * @dev Each deployment sets its own trust assumptions: its routes, and through the client of each route, the light
 * client it trusts for that chain. Deployments can share the ICS26 router and ICS27-GMP.
 * @dev Route management is internal. Extend this contract and expose `setRoute` and `removeRoute` with the access
 * control of your choice, together with pausing and, if the contract is upgradeable, upgrades.
 */
abstract contract IBCERC7786AdapterUpgradeable is IIBCERC7786AdapterErrors, IIBCERC7786Adapter, PausableUpgradeable {
    /// @notice Storage for the IBC ERC-7786 adapter
    /// @param _ics27Gmp The ICS27-GMP contract for sending cross-chain messages
    /// @param _lastNonce The nonce of the last message sent
    /// @param _routes Mapping of remote chains to their routes
    /// @param _clientChains Mapping of client IDs to the chain each is bound to
    /// @custom:storage-location erc7201:ibc.storage.IBCERC7786Adapter
    struct IBCERC7786AdapterStorage {
        IICS27GMP _ics27Gmp;
        uint256 _lastNonce;
        mapping(bytes chain => IIBCERC7786AdapterMsgs.Route route) _routes;
        mapping(string clientId => bytes chain) _clientChains;
    }

    /// @notice ERC-7201 slot for the IBC ERC-7786 adapter storage
    /// @dev keccak256(abi.encode(uint256(keccak256("ibc.storage.IBCERC7786Adapter")) - 1)) & ~bytes32(uint256(0xff))
    bytes32 private constant IBC_ERC7786_ADAPTER_STORAGE_SLOT =
        0xec1f4c37c53c2cf537b30073ee82293e2055527ade0e9552010aa98caa0e7400;

    /// @notice Initializer for the IBC ERC-7786 adapter
    /// @param ics27Gmp The address of the ICS27-GMP contract
    function __IBCERC7786Adapter_init(address ics27Gmp) internal onlyInitializing {
        __Pausable_init();

        __IBCERC7786Adapter_init_unchained(ics27Gmp);
    }

    /// @notice Unchained initializer for the IBC ERC-7786 adapter
    /// @param ics27Gmp The address of the ICS27-GMP contract
    function __IBCERC7786Adapter_init_unchained(address ics27Gmp) internal onlyInitializing {
        IBCERC7786AdapterStorage storage $ = _getIBCERC7786AdapterStorage();
        $._ics27Gmp = IICS27GMP(ics27Gmp);
    }

    /// @inheritdoc IERC7786GatewaySource
    /// @dev Sends the message through the route of the recipient's chain, as an ICS27-GMP call to the remote adapter.
    /// The `sendId` is the nonce of the message. Reverts while paused, if value is attached, or if the recipient is
    /// not a 20-byte address on a chain with a route.
    function sendMessage(
        bytes calldata recipient,
        bytes calldata payload,
        bytes[] calldata attributes
    )
        external
        payable
        whenNotPaused
        returns (bytes32 sendId)
    {
        require(msg.value == 0, IBCERC7786AdapterValueNotSupported());
        uint64 timeout = IBCERC7786AttributesLib.parse(attributes);

        IBCERC7786AdapterStorage storage $ = _getIBCERC7786AdapterStorage();
        bytes memory chain = _recipientChain(recipient);
        IIBCERC7786AdapterMsgs.Route memory route = $._routes[chain];
        require(bytes(route.clientId).length != 0, IBCERC7786AdapterRouteNotFound(chain));

        uint256 nonce = ++$._lastNonce;
        sendId = bytes32(nonce);
        bytes memory sender = InteroperableAddress.formatEvmV1(block.chainid, _msgSender());

        IIBCERC7786AdapterMsgs.Message memory message =
            IIBCERC7786AdapterMsgs.Message({ nonce: nonce, sender: sender, recipient: recipient, payload: payload });
        uint64 sequence = $._ics27Gmp
            .sendCall(
                IICS27GMPMsgs.SendCallMsg({
                    sourceClient: route.clientId,
                    receiver: route.remoteAdapter,
                    salt: "",
                    payload: abi.encodeCall(IIBCERC7786AdapterDelivery.deliverMessage, (message)),
                    timeoutTimestamp: uint64(block.timestamp) + timeout,
                    memo: ""
                })
            );

        emit MessageSent(sendId, sender, recipient, payload, 0, attributes);
        emit MessagePacketSent(sendId, route.clientId, sequence);
    }

    /// @inheritdoc IERC7786GatewaySource
    function supportsAttribute(bytes4 selector) external pure returns (bool) {
        return IBCERC7786AttributesLib.isSupported(selector);
    }

    /// @inheritdoc IIBCERC7786Adapter
    function getRoute(bytes calldata chain) external view returns (IIBCERC7786AdapterMsgs.Route memory) {
        IIBCERC7786AdapterMsgs.Route memory route = _getIBCERC7786AdapterStorage()._routes[chain];
        require(bytes(route.clientId).length != 0, IBCERC7786AdapterRouteNotFound(chain));
        return route;
    }

    /// @inheritdoc IIBCERC7786Adapter
    function getClientChain(string calldata clientId) external view returns (bytes memory) {
        return _getIBCERC7786AdapterStorage()._clientChains[clientId];
    }

    /// @inheritdoc IIBCERC7786Adapter
    function ics27() external view returns (IICS27GMP) {
        return _getIBCERC7786AdapterStorage()._ics27Gmp;
    }

    /// @notice Sets the route to a remote chain, or replaces it
    /// @dev See `IIBCERC7786Adapter.setRoute` for the requirements
    /// @param chain The remote chain
    /// @param remoteAdapter The address of the adapter on the remote chain
    /// @param clientId The IBC client identifier on the local chain that tracks the remote chain
    function _setRoute(bytes memory chain, string memory remoteAdapter, string memory clientId) internal {
        _validateChain(chain);
        _validateRemoteAdapter(remoteAdapter);

        IBCERC7786AdapterStorage storage $ = _getIBCERC7786AdapterStorage();

        // Reverts if the client does not exist, so that the client ID cannot be claimed by another light client later.
        // The router never has a client with an empty ID, so an empty client ID marks a chain without a route.
        // slither-disable-next-line unused-return
        IICS02Client($._ics27Gmp.ics26()).getClient(clientId);

        bytes memory boundChain = $._clientChains[clientId];
        if (boundChain.length == 0) {
            $._clientChains[clientId] = chain;
        } else {
            require(
                keccak256(boundChain) == keccak256(chain),
                IBCERC7786AdapterClientBoundToOtherChain(clientId, boundChain)
            );
        }

        $._routes[chain] = IIBCERC7786AdapterMsgs.Route({ remoteAdapter: remoteAdapter, clientId: clientId });

        emit RouteSet(chain, remoteAdapter, clientId);
    }

    /// @notice Removes the route to a remote chain
    /// @dev The client of the route stays bound to the chain
    /// @param chain The remote chain
    function _removeRoute(bytes memory chain) internal {
        IBCERC7786AdapterStorage storage $ = _getIBCERC7786AdapterStorage();
        require(bytes($._routes[chain].clientId).length != 0, IBCERC7786AdapterRouteNotFound(chain));
        delete $._routes[chain];

        emit RouteRemoved(chain);
    }

    /// @notice Returns the chain of a recipient
    /// @dev Reverts unless the recipient is a canonical ERC-7930 eip155 address with a 20-byte address. Trailing
    /// bytes and non-minimal chain references are rejected, since they parse to the same chain and address.
    /// @param recipient The recipient, as an ERC-7930 address
    /// @return The chain of the recipient, without the address
    function _recipientChain(bytes calldata recipient) private pure returns (bytes memory) {
        (bool success, uint256 chainId, address addr) = InteroperableAddress.tryParseEvmV1Calldata(recipient);
        require(
            success && keccak256(recipient) == keccak256(InteroperableAddress.formatEvmV1(chainId, addr)),
            IBCERC7786AdapterInvalidRecipient(recipient)
        );
        return InteroperableAddress.formatEvmV1(chainId);
    }

    /// @notice Reverts unless the chain is a canonical ERC-7930 eip155 chain without an address
    /// @param chain The chain
    function _validateChain(bytes memory chain) private pure {
        (bool success, uint256 chainId,) = InteroperableAddress.tryParseEvmV1(chain);
        require(
            success && keccak256(chain) == keccak256(InteroperableAddress.formatEvmV1(chainId)),
            IBCERC7786AdapterInvalidChain(chain)
        );
    }

    /// @notice Reverts unless the remote adapter is a nonzero address in EIP-55 checksum form
    /// @dev The receiving adapter compares the remote adapter with the sender that the remote ICS27-GMP writes, which
    /// is in checksum form, so any other form would reject every message from the remote adapter
    /// @param remoteAdapter The remote adapter
    function _validateRemoteAdapter(string memory remoteAdapter) private pure {
        (bool success, address addr) = Strings.tryParseAddress(remoteAdapter);
        require(
            success && addr != address(0) && Strings.equal(Strings.toChecksumHexString(addr), remoteAdapter),
            IBCERC7786AdapterInvalidRemoteAdapter(remoteAdapter)
        );
    }

    /// @notice Returns the IBC ERC-7786 adapter storage
    /// @return $ The IBC ERC-7786 adapter storage struct
    function _getIBCERC7786AdapterStorage() internal pure returns (IBCERC7786AdapterStorage storage $) {
        // solhint-disable-next-line no-inline-assembly
        assembly {
            $.slot := IBC_ERC7786_ADAPTER_STORAGE_SLOT
        }
    }
}
