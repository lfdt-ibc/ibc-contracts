// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

// solhint-disable gas-indexed-events

import { IIBCERC7786AdapterMsgs } from "../msgs/IIBCERC7786AdapterMsgs.sol";
import { IICS27GMP } from "../../interfaces/IICS27GMP.sol";
import { IERC7786GatewaySource } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";

/// @title IBC ERC-7786 Adapter Interface
/// @notice An ERC-7786 gateway that sends messages through ICS27-GMP. Each message is an ICS27-GMP call from this
/// adapter to the adapter on the destination chain, which then calls the ERC-7786 recipient.
/// @dev Chains are named with ERC-7930 eip155 addresses without an address, as built by
/// `InteroperableAddress.formatEvmV1(chainId)`. Only the canonical encoding is accepted.
interface IIBCERC7786Adapter is IERC7786GatewaySource {
    /// @notice Emitted when the route to a chain is set
    /// @param chain The remote chain
    /// @param remoteAdapter The address of the adapter on the remote chain
    /// @param clientId The IBC client identifier on the local chain that tracks the remote chain
    event RouteSet(bytes chain, string remoteAdapter, string clientId);

    /// @notice Emitted when the route to a chain is removed
    /// @param chain The remote chain
    event RouteRemoved(bytes chain);

    /// @notice Emitted when a message is sent in an IBC packet
    /// @param sendId The ERC-7786 send identifier of the message
    /// @param clientId The IBC client identifier the packet was sent through
    /// @param sequence The IBC sequence number of the packet
    event MessagePacketSent(bytes32 indexed sendId, string clientId, uint64 sequence);

    /// @notice Sets the route to a remote chain, or replaces it
    /// @dev Only callable by the authority.
    /// @dev `remoteAdapter` must be in EIP-55 checksum form, as the remote ICS27-GMP writes the adapter's address.
    /// @dev The client must already exist on the ICS26 router, otherwise the call reverts, so that the client ID cannot
    /// be claimed by another light client later. A client is bound to the first chain it is routed to, and stays bound
    /// to it after the route is replaced or removed, so it can never serve another chain.
    /// @param chain The remote chain
    /// @param remoteAdapter The address of the adapter on the remote chain
    /// @param clientId The IBC client identifier on the local chain that tracks the remote chain
    function setRoute(bytes calldata chain, string calldata remoteAdapter, string calldata clientId) external;

    /// @notice Removes the route to a remote chain
    /// @dev Only callable by the authority. The client stays bound to the chain.
    /// @param chain The remote chain
    function removeRoute(bytes calldata chain) external;

    /// @notice Retrieves the route to a remote chain
    /// @dev Reverts if the chain has no route
    /// @param chain The remote chain
    /// @return The route to the chain
    function getRoute(bytes calldata chain) external view returns (IIBCERC7786AdapterMsgs.Route memory);

    /// @notice Retrieves the chain that a client is bound to
    /// @param clientId The IBC client identifier on the local chain
    /// @return The chain the client is bound to, or empty bytes if it was never routed
    function getClientChain(string calldata clientId) external view returns (bytes memory);

    /// @notice Retrieves the ICS27-GMP contract the adapter sends messages through
    /// @return The ICS27-GMP contract
    function ics27() external view returns (IICS27GMP);
}
