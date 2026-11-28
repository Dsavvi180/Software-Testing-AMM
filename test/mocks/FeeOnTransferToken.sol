// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title  Scaffolding: a "deflationary" token that burns 1% of every transfer
/// @notice Why it exists: some real tokens (e.g. STA, used in the 2020 Balancer exploit) deliver LESS than
///         the amount passed to transfer/transferFrom. A pool that assumes it received `amountIn` would
///         record reserves it does not hold. This mock lets us check requirement SEC4/FR6: the AMM must
///         credit only what actually arrived. See docs/testing/test-plan.md §5.
contract FeeOnTransferToken is ERC20 {
    uint256 public constant FEE_BPS = 100; // 1% = 100 basis points

    constructor() ERC20("Fee Token", "FEE") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    /// @dev Every transfer between two accounts (not mint/burn) burns 1% on the way.
    function _update(address from, address to, uint256 value) internal override {
        if (from != address(0) && to != address(0)) {
            uint256 fee = (value * FEE_BPS) / 10_000;
            super._update(from, address(0), fee); // burn the fee
            value -= fee;
        }
        super._update(from, to, value);
    }
}
