// SPDX-License-Identifier: Apache-2.0
pragma solidity ^0.8.28;

import { IPausable } from "../interfaces/IPausable.sol";
import { IIBCERC7786Adapter } from "./interfaces/IIBCERC7786Adapter.sol";
import { IBCERC7786AdapterUpgradeable } from "./IBCERC7786AdapterUpgradeable.sol";
import { AccessManagedUpgradeable } from "@openzeppelin-upgradeable/access/manager/AccessManagedUpgradeable.sol";
import { UUPSUpgradeable } from "@openzeppelin-contracts/proxy/utils/UUPSUpgradeable.sol";

/// @title IBC ERC-7786 Adapter Access Managed
/// @notice This is the access managed and upgradable implementation of the IBC ERC-7786 adapter
/// @dev The authority sets and removes routes, pauses and unpauses, and upgrades the adapter. Map `pause` and
/// `unpause` to separate roles, see IBCRolesLib. Route configuration stays available while paused.
/// @dev If you need another access control model, inherit from IBCERC7786AdapterUpgradeable instead of deploying
/// this contract directly
contract IBCERC7786AdapterAccessManaged is
    IPausable,
    IBCERC7786AdapterUpgradeable,
    AccessManagedUpgradeable,
    UUPSUpgradeable
{
    // natlint-disable-next-line MissingNotice
    constructor() {
        _disableInitializers();
    }

    /// @notice Initializes the IBCERC7786AdapterAccessManaged contract
    /// @param authority_ The address of the AccessManager contract
    /// @param ics27Gmp The address of the ICS27-GMP contract
    // natlint-disable-next-line MissingInheritdoc
    function initialize(address authority_, address ics27Gmp) external initializer {
        __AccessManaged_init(authority_);
        __IBCERC7786Adapter_init(ics27Gmp);
    }

    /// @inheritdoc IIBCERC7786Adapter
    function setRoute(
        bytes calldata chain,
        string calldata remoteAdapter,
        string calldata clientId
    )
        external
        restricted
    {
        _setRoute(chain, remoteAdapter, clientId);
    }

    /// @inheritdoc IIBCERC7786Adapter
    function removeRoute(bytes calldata chain) external restricted {
        _removeRoute(chain);
    }

    /// @inheritdoc IPausable
    function pause() external restricted {
        _pause();
    }

    /// @inheritdoc IPausable
    function unpause() external restricted {
        _unpause();
    }

    /// @inheritdoc UUPSUpgradeable
    function _authorizeUpgrade(address) internal override(UUPSUpgradeable) restricted { }
    // solhint-disable-previous-line no-empty-blocks
}
