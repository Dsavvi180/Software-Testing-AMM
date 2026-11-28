// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title  Scaffolding: a token whose balances can shrink without any transfer (a "negative rebase")
/// @notice Why it exists: rebasing tokens (e.g. elastic-supply tokens) change holders' balances automatically.
///         The AMM computes "what arrived" as `balance − reserve`. If the pool's balance SHRINKS below its recorded
///         reserve, that subtraction underflows. This mock checks what happens then (review finding F-08).
contract RebasingToken is ERC20 {
    constructor() ERC20("Rebasing Token", "REB") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @notice Simulates a negative rebase: `account` loses `amount` with no transfer and no approval.
    function rebaseDown(address account, uint256 amount) external {
        _burn(account, amount);
    }
}
