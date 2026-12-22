// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

/// @title IBC ERC-7786 Adapter Messages
/// @notice Interface defining the IBC ERC-7786 adapter data structures
interface IIBCERC7786AdapterMsgs {
    /// @notice Route represents what the adapter trusts for a remote chain
    /// @param remoteAdapter The address of the adapter on the remote chain, in EIP-55 checksum form
    /// @param clientId The IBC client identifier on the local chain that tracks the remote chain
    struct Route {
        string remoteAdapter;
        string clientId;
    }

    /// @notice Message is what an adapter sends to its remote adapter in an ICS27-GMP call
    /// @param nonce The nonce of the message, unique per source adapter
    /// @param sender The sender of the message, as an ERC-7930 address on the source chain
    /// @param recipient The recipient of the message, as an ERC-7930 address on the destination chain
    /// @param payload The ERC-7786 payload
    struct Message {
        uint256 nonce;
        bytes sender;
        bytes recipient;
        bytes payload;
    }
}
