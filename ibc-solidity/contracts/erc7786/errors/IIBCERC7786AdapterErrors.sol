// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

/// @title IIBCERC7786AdapterErrors
/// @notice Interface for IBC ERC-7786 adapter errors
interface IIBCERC7786AdapterErrors {
    /// @notice The chain is not an ERC-7930 eip155 chain without an address, in its canonical form
    /// @param chain The chain
    error IBCERC7786AdapterInvalidChain(bytes chain);

    /// @notice The remote adapter is not a nonzero address in EIP-55 checksum form
    /// @param remoteAdapter The remote adapter
    error IBCERC7786AdapterInvalidRemoteAdapter(string remoteAdapter);

    /// @notice The client is already bound to another chain
    /// @param clientId The client identifier
    /// @param chain The chain the client is bound to
    error IBCERC7786AdapterClientBoundToOtherChain(string clientId, bytes chain);

    /// @notice No route is set for the chain
    /// @param chain The chain
    error IBCERC7786AdapterRouteNotFound(bytes chain);

    /// @notice The recipient is not a 20-byte ERC-7930 eip155 address, in its canonical form
    /// @param recipient The recipient
    error IBCERC7786AdapterInvalidRecipient(bytes recipient);

    /// @notice Native value was attached to a message
    error IBCERC7786AdapterValueNotSupported();

    /// @notice The same attribute was given more than once
    /// @param selector The selector of the attribute
    error IBCERC7786AdapterDuplicateAttribute(bytes4 selector);

    /// @notice The attribute is supported, but its encoding or its value is invalid
    /// @param attribute The attribute
    error IBCERC7786AdapterInvalidAttribute(bytes attribute);
}
