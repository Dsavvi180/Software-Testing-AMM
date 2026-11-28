// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

/// @title  Scaffolding: a USDT-style token whose transfer/transferFrom/approve return NOTHING
/// @notice Why it exists: the ERC-20 standard says these functions return `bool`, but USDT (one of the most
///         used tokens) returns nothing. A contract that decodes a `bool` from the empty return data reverts,
///         so naive pools cannot list USDT at all. Our AMM uses OpenZeppelin SafeERC20, which should accept
///         an empty return. This mock checks that (requirement SEC4).
///         It also copies USDT's approve rule: you cannot change an allowance from non-zero to non-zero.
///         That exercises SafeERC20.forceApprove in CommitRevealSwap. See docs/testing/test-plan.md §5.
/// @dev    Deliberately NOT inheriting OpenZeppelin ERC20, because its functions must return bool.
contract NoReturnToken {
    string public constant name = "No Return Token";
    string public constant symbol = "NRT";
    uint8 public constant decimals = 18;
    uint256 public totalSupply;
    mapping(address => uint256) public balanceOf;
    mapping(address => mapping(address => uint256)) public allowance;

    function mint(address to, uint256 amount) external {
        balanceOf[to] += amount;
        totalSupply += amount;
    }

    function transfer(address to, uint256 amount) external {
        _move(msg.sender, to, amount);
    }

    function transferFrom(address from, address to, uint256 amount) external {
        uint256 allowed = allowance[from][msg.sender];
        if (allowed != type(uint256).max) {
            require(allowed >= amount, "allowance");
            allowance[from][msg.sender] = allowed - amount;
        }
        _move(from, to, amount);
    }

    function approve(address spender, uint256 amount) external {
        // USDT rule: an existing non-zero allowance must be reset to 0 before setting a new non-zero one.
        require(amount == 0 || allowance[msg.sender][spender] == 0, "USDT: reset allowance first");
        allowance[msg.sender][spender] = amount;
    }

    function _move(address from, address to, uint256 amount) private {
        require(balanceOf[from] >= amount, "balance");
        balanceOf[from] -= amount;
        balanceOf[to] += amount;
    }
}
