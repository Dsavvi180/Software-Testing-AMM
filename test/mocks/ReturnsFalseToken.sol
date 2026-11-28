// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";

/// @title  Scaffolding: a token that can be switched to "fail silently" by returning false
/// @notice Why it exists: some older tokens signal failure by returning `false` instead of reverting. A pool
///         that ignores the return value would believe it was paid when it was not, and anyone could then
///         take its reserves for free. This mock checks that the AMM (via SafeERC20) treats `false` as a
///         failure and reverts (requirement SEC4). See docs/testing/test-plan.md §5.
contract ReturnsFalseToken is ERC20 {
    bool public failTransfers;

    constructor() ERC20("Returns False", "RFT") {}

    function mint(address to, uint256 amount) external {
        _mint(to, amount);
    }

    function setFailTransfers(bool fail) external {
        failTransfers = fail;
    }

    /// @dev When switched on, return false WITHOUT moving tokens, like a non-reverting failure.
    function transfer(address to, uint256 value) public override returns (bool) {
        if (failTransfers) return false;
        return super.transfer(to, value);
    }

    function transferFrom(address from, address to, uint256 value) public override returns (bool) {
        if (failTransfers) return false;
        return super.transferFrom(from, to, value);
    }
}
