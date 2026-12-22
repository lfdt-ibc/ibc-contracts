// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IIBCERC7786AdapterMsgs } from "../msgs/IIBCERC7786AdapterMsgs.sol";

/// @title IBC ERC-7786 Adapter Delivery Interface
/// @notice The call that an adapter makes on the adapter of the destination chain, through ICS27-GMP
/// @dev The function called identifies the message format. A new format gets a new function, such as
/// `deliverMessageV2`, so that adapters keep accepting packets in flight in the old format.
interface IIBCERC7786AdapterDelivery {
    /// @notice Delivers a message to its recipient
    /// @dev Only callable by the ICS27-GMP account of a remote adapter
    /// @param message The message
    function deliverMessage(IIBCERC7786AdapterMsgs.Message calldata message) external;
}
