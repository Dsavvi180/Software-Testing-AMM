// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title  Scaffolding: a hostile token that runs attacker code in the middle of every transfer
/// @notice Why it exists: tokens with transfer hooks (ERC-777, or any malicious token) hand control to
///         another contract while the AMM is mid-operation. In 2020 this let an attacker re-enter
///         Uniswap V1's imBTC pool and drain it. The AMM cannot choose which token code it calls, so it must
///         be safe against this (requirement SEC1).
///
///         How it works: once "armed", the next transfer calls `hookTarget` with `hookData` AFTER the balances
///         have moved (the worst moment for the AMM: tokens moved, reserves not yet synced).
///         - If the hook call reverts, the revert is bubbled up, so a test can assert on the exact reason
///           (e.g. ReentrancyGuardReentrantCall).
///         - The hook fires once per arming, so it cannot loop forever.
///         See docs/testing/test-plan.md §5.
contract ReentrantToken is ERC20 {
    address public hookTarget;
    bytes public hookData;
    bool public armed;

    constructor() ERC20("Reentrant Token", "REN") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Arm the hook: the next transfer will call `target` with `data`.
    function arm(address target, bytes calldata data) external {
        hookTarget = target;
        hookData = data;
        armed = true;
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (armed && from != address(0) && to != address(0)) {
            armed = false; // fire once
            (bool ok, bytes memory ret) = hookTarget.call(hookData);
            if (!ok) {
                // Bubble up the exact revert reason of the re-entrant call.
                assembly {
                    revert(add(ret, 32), mload(ret))
                }
            }
        }
    }
}
