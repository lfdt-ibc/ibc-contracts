// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

/// @title IBC ERC-7786 Adapter Attributes
/// @notice The ERC-7786 attributes that the IBC ERC-7786 adapter supports. Each attribute is encoded like a call to the
/// function of the same name, see IBCERC7786AttributesLib.
/// @dev These functions are not implemented by any contract. They only define the encoding of the attributes.
interface IIBCERC7786Attributes {
    /// @notice Sets the timeout of the IBC packet, in seconds from the time the message is sent
    /// @dev Must be greater than zero and at most 1 day, the ICS26 router's limit. Defaults to 1 hour.
    /// @param duration The timeout in seconds
    function ibcTimeout(uint64 duration) external;
}
