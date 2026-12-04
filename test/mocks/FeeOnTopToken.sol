// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title  Scaffolding: a token that charges its 1% fee ON TOP, so the SENDER loses more than `value`
/// @notice Why it exists: it was added after COVERAGE ANALYSIS showed that the `KInvariantViolated` branch in
///         AMM.swap had never run. With well-behaved tokens that branch is unreachable, because the pricing formula
///         already guarantees k cannot fall. This mock asks what WOULD reach it. When the pool pays out this token,
///         it loses `amountOut` plus 1%, which can lower k. The test checks that the defence-in-depth k check
///         catches it. It also revealed a defect in removeLiquidity (docs/testing/review.md).
///         (Contrast with FeeOnTransferToken, where the fee comes out of the amount, so the receiver gets less
///         and the sender loses exactly `value`.)
contract FeeOnTopToken is ERC20 {
    constructor() ERC20("Fee On Top", "FOT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function _update(address from, address to, uint256 value) internal override {
        super._update(from, to, value);
        if (from != address(0) && to != address(0)) {
            super._update(from, address(0), value / 100); // the sender also pays a 1% burn
        }
    }
}
