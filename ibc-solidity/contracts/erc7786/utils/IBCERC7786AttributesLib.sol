// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IIBCERC7786Attributes } from "../interfaces/IIBCERC7786Attributes.sol";
import { IIBCERC7786AdapterErrors } from "../errors/IIBCERC7786AdapterErrors.sol";
import { IERC7786GatewaySource } from "@openzeppelin-contracts/interfaces/draft-IERC7786.sol";

/// @title IBC ERC-7786 Adapter Attributes Library
/// @notice Encodes and parses the ERC-7786 attributes of the IBC ERC-7786 adapter
library IBCERC7786AttributesLib {
    /// @notice Timeout of the IBC packet when the sender sets none (1 hour)
    uint64 internal constant DEFAULT_TIMEOUT = 1 hours;

    /// @notice Maximum timeout of the IBC packet (1 day), the ICS26 router's limit
    uint64 internal constant MAX_TIMEOUT = 1 days;

    /// @notice Length of an encoded `ibcTimeout` attribute: a selector and a word
    uint256 private constant IBC_TIMEOUT_LENGTH = 36;

    /// @notice Encodes the `ibcTimeout` attribute
    /// @param duration The timeout in seconds
    /// @return The encoded attribute
    function ibcTimeout(uint64 duration) internal pure returns (bytes memory) {
        return abi.encodeCall(IIBCERC7786Attributes.ibcTimeout, (duration));
    }

    /// @notice Returns whether the adapter supports an attribute
    /// @param selector The selector of the attribute
    /// @return True if the attribute is supported
    function isSupported(bytes4 selector) internal pure returns (bool) {
        return selector == IIBCERC7786Attributes.ibcTimeout.selector;
    }

    /// @notice Parses the attributes of a message
    /// @dev Reverts with `UnsupportedAttribute` on an unknown attribute, as ERC-7786 requires, and with an error of
    /// the adapter on a duplicate or invalid attribute
    /// @param attributes The attributes
    /// @return timeout The timeout of the IBC packet in seconds
    function parse(bytes[] calldata attributes) internal pure returns (uint64 timeout) {
        timeout = DEFAULT_TIMEOUT;
        bool hasTimeout = false;
        for (uint256 i = 0; i < attributes.length; ++i) {
            bytes calldata attribute = attributes[i];
            bytes4 selector = bytes4(attribute);
            if (selector == IIBCERC7786Attributes.ibcTimeout.selector) {
                require(!hasTimeout, IIBCERC7786AdapterErrors.IBCERC7786AdapterDuplicateAttribute(selector));
                hasTimeout = true;
                timeout = _decodeTimeout(attribute);
            } else {
                revert IERC7786GatewaySource.UnsupportedAttribute(selector);
            }
        }
    }

    /// @notice Decodes an `ibcTimeout` attribute
    /// @dev Reverts unless the attribute is exactly a selector and a word, with a timeout between 1 second and
    /// `MAX_TIMEOUT`
    /// @param attribute The attribute
    /// @return The timeout in seconds
    function _decodeTimeout(bytes calldata attribute) private pure returns (uint64) {
        require(
            attribute.length == IBC_TIMEOUT_LENGTH,
            IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidAttribute(attribute)
        );
        uint256 duration = uint256(bytes32(attribute[4:]));
        require(
            duration != 0 && duration <= MAX_TIMEOUT,
            IIBCERC7786AdapterErrors.IBCERC7786AdapterInvalidAttribute(attribute)
        );
        return uint64(duration);
    }
}
