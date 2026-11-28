// SPDX-License-Identifier: MIT
pragma solidity 0.8.39; // Pinned compiler version (no floating pragma) 

import {ERC20} from "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {Math} from "@openzeppelin/contracts/utils/math/Math.sol";

/// @title  Constant-product Automated Market Maker for a single ERC-20 token pair
/// @notice Traders swap token0 <-> token1 against a pool priced by x * y = k.
///         Liquidity providers (LPs) deposit both tokens and receive LP tokens
///         (this contract is itself provides the ERC-20 LP token functionality) representing their share.

/// Report Section: 'OpenZeppelin ERC-20 Technical Standard Contracts' 
contract AMM is ERC20, ReentrancyGuard { /// ERC20 is an industry technical standard for smart contracts that defines a common interface for fungible tokens
    using SafeERC20 for IERC20; /// SafeERC20 is an OpenZeppelin wrapper library that makes external ERC-20 token calls safe by handling 
                                /// non-standard implementations (like USDT returning nothing) and reverting on silent transfer failures.

    /*//////////////////////////////////////////////////////////////
                            CONSTANTS & STATE
    //////////////////////////////////////////////////////////////*/

    uint256 public constant MINIMUM_LIQUIDITY = 1000;

    /// @notice Swap fee of 0.3%: only 997/1000 of the input counts towards the price.
    ///         The fee stays in the pool, so k grows and LPs earn it. 
    /// We use 997/1000 (fixed point arithmetic) to represent 99.7% to avoid floating point arithmetic rounding errors
    uint256 public constant FEE_NUMERATOR = 997;
    uint256 public constant FEE_DENOMINATOR = 1000;

    /// @dev OpenZeppelin v5 forbids minting to address(0), permanent burn address because no one holds the private key to generate 
    /// that specific address (finding a private key for a chosen 20-byte hash is cryptographically impossible). Any LP tokens sent to DEAD are locked forever.
    address private constant DEAD = 0x000000000000000000000000000000000000dEaD;

    /// @notice The two tokens of the pair.  
    IERC20 public immutable token0;
    IERC20 public immutable token1;

    /// @notice The pool's internal record of its balances. Prices and LP shares are computed
    ///         from these, NOT from live balanceOf(), so tokens sent directly to the contract
    ///         (donations) cannot manipulate them. 
    uint256 public reserve0;
    uint256 public reserve1;

    /*//////////////////////////////////////////////////////////////
                             EVENTS & ERRORS
    //////////////////////////////////////////////////////////////*/

    /// Events and Errors are log schemas that get wrriten on-chain and can be tracked by on-chain analytics indexers
    event LiquidityAdded(address indexed provider, uint256 amount0, uint256 amount1, uint256 liquidity);
    event LiquidityRemoved(address indexed provider, uint256 amount0, uint256 amount1, uint256 liquidity);
    event Swap(address indexed trader, address indexed tokenIn, uint256 amountIn, uint256 amountOut);

    // Custom errors are cheaper than revert strings. 
    error ZeroAddress();
    error IdenticalTokens();
    error Expired();
    error InvalidToken();
    error InsufficientAmount();
    error InsufficientLiquidity();
    error SlippageExceeded();
    error KInvariantViolated();

    /// @notice Rejects transactions executed after the user's deadline, so a transaction held
    ///         back in the mempool cannot be executed later at a worse price. 
    ///         Validators can shift block.timestamp by only a few seconds, which is harmless here.
    modifier ensure(uint256 deadline) {
        // forge-lint: disable-next-line(block-timestamp)
        if (block.timestamp > deadline) revert Expired();
        _;
    }

    /// @param _token0 First token of the pair.
    /// @param _token1 Second token of the pair.
    constructor(IERC20 _token0, IERC20 _token1) ERC20("AMM Liquidity Token", "AMM-LP") {
        if (address(_token0) == address(0) || address(_token1) == address(0)) revert ZeroAddress();
        if (address(_token0) == address(_token1)) revert IdenticalTokens();
        token0 = _token0;
        token1 = _token1;
    }

    /*//////////////////////////////////////////////////////////////
                                LIQUIDITY
    //////////////////////////////////////////////////////////////*/

    /// @notice Deposit both tokens and receive LP tokens.
    /// @dev    After the first deposit, tokens are only taken in the pool's current ratio:
    ///         the user states the maximum they will give (`amountXDesired`) and the minimum
    ///         they accept being used (`amountXMin`, slippage protection).
    /// @return liquidity Number of LP tokens minted to the caller.
    function addLiquidity(
        uint256 amount0Desired,
        uint256 amount1Desired,
        uint256 amount0Min,
        uint256 amount1Min,
        uint256 deadline
    ) external nonReentrant ensure(deadline) returns (uint256 liquidity) {
        uint256 r0 = reserve0;
        uint256 r1 = reserve1;
        uint256 supply = totalSupply();

        // 1. Decide how much of each token to take.
        uint256 amount0;
        uint256 amount1;
        if (supply == 0) {
            // First deposit sets the initial price, so take exactly what was offered.
            (amount0, amount1) = (amount0Desired, amount1Desired);
        } else {
            // Later deposits must match the current ratio r0 : r1 so the price is unchanged.
            uint256 amount1Optimal = quote(amount0Desired, r0, r1);
            if (amount1Optimal <= amount1Desired) {
                (amount0, amount1) = (amount0Desired, amount1Optimal);
            } else {
                (amount0, amount1) = (quote(amount1Desired, r1, r0), amount1Desired);
            }
        }
        if (amount0 < amount0Min || amount1 < amount1Min) revert SlippageExceeded();

        // 2. Pull the tokens, then credit only what actually arrived (safe for fee-on-transfer tokens).
        token0.safeTransferFrom(msg.sender, address(this), amount0);
        token1.safeTransferFrom(msg.sender, address(this), amount1);
        uint256 received0 = token0.balanceOf(address(this)) - r0;
        uint256 received1 = token1.balanceOf(address(this)) - r1;

        // 3. Mint LP tokens proportional to the contribution.
        if (supply == 0) {
            // Geometric mean makes the initial share count independent of the chosen price.
            uint256 root = Math.sqrt(received0 * received1);
            if (root <= MINIMUM_LIQUIDITY) revert InsufficientLiquidity();
            liquidity = root - MINIMUM_LIQUIDITY;
            _mint(DEAD, MINIMUM_LIQUIDITY); // permanently locked 
        } else {
            // Share of the pool = share of the reserves contributed. Taking the minimum
            // (and rounding down) means a provider can never mint more than they paid for.
            liquidity = Math.min((received0 * supply) / r0, (received1 * supply) / r1);
        }
        if (liquidity == 0) revert InsufficientLiquidity();

        _mint(msg.sender, liquidity);
        _sync();
        emit LiquidityAdded(msg.sender, received0, received1, liquidity);
    }

    /// @notice Burn LP tokens and withdraw the matching share of both reserves.
    /// @return amount0 Amount of token0 sent to the caller.
    /// @return amount1 Amount of token1 sent to the caller.
    function removeLiquidity(uint256 liquidity, uint256 amount0Min, uint256 amount1Min, uint256 deadline)
        external
        nonReentrant
        ensure(deadline)
        returns (uint256 amount0, uint256 amount1)
    {
        uint256 supply = totalSupply();
        // Pro-rata share, rounded down in the pool's favour. Accumulated fees are included.
        amount0 = (liquidity * reserve0) / supply;
        amount1 = (liquidity * reserve1) / supply;
        if (amount0 == 0 || amount1 == 0) revert InsufficientLiquidity();
        if (amount0 < amount0Min || amount1 < amount1Min) revert SlippageExceeded();

        // Checks-effects-interactions: burn the shares before sending any tokens.
        _burn(msg.sender, liquidity);
        token0.safeTransfer(msg.sender, amount0);
        token1.safeTransfer(msg.sender, amount1);

        _sync();
        emit LiquidityRemoved(msg.sender, amount0, amount1, liquidity);
    }

    /*//////////////////////////////////////////////////////////////
                                  SWAP
    //////////////////////////////////////////////////////////////*/

    /// @notice Swap an exact amount of `tokenIn` for as much of the other token as possible.
    /// @param tokenIn      Address of the token being sold (token0 or token1).
    /// @param amountIn     Amount of `tokenIn` to sell.
    /// @param amountOutMin Minimum output accepted (slippage / sandwich-attack protection). [Report §4]
    /// @return amountOut   Amount of the other token sent to the caller.
    function swap(address tokenIn, uint256 amountIn, uint256 amountOutMin, uint256 deadline)
        external
        nonReentrant
        ensure(deadline)
        returns (uint256 amountOut)
    {
        if (amountIn == 0) revert InsufficientAmount();

        // Work out the direction of the trade.
        bool zeroForOne = tokenIn == address(token0);
        if (!zeroForOne && tokenIn != address(token1)) revert InvalidToken();
        (IERC20 tIn, IERC20 tOut) = zeroForOne ? (token0, token1) : (token1, token0);
        (uint256 rIn, uint256 rOut) = zeroForOne ? (reserve0, reserve1) : (reserve1, reserve0);
        uint256 kBefore = rIn * rOut;

        // Pull the input and measure what actually arrived.
        tIn.safeTransferFrom(msg.sender, address(this), amountIn);
        uint256 received = tIn.balanceOf(address(this)) - rIn;

        // Price the trade with the constant-product formula (fee included).
        amountOut = getAmountOut(received, rIn, rOut);
        if (amountOut == 0) revert InsufficientAmount();
        if (amountOut < amountOutMin) revert SlippageExceeded();

        tOut.safeTransfer(msg.sender, amountOut);
        _sync();

        // Defence in depth: the product of the reserves must never decrease. 
        if (reserve0 * reserve1 < kBefore) revert KInvariantViolated();

        emit Swap(msg.sender, tokenIn, received, amountOut);
    }

    /*//////////////////////////////////////////////////////////////
                              PRICING (VIEW)
    //////////////////////////////////////////////////////////////*/

    /// @notice Output amount for an exact input, after the 0.3% fee. 
    /// @dev    With fee factor g = 997/1000, keeping (x + g*dx)(y - dy) = x*y gives
    ///         dy = y*g*dx / (x + g*dx). Scaled by 1000 to stay in integers; division
    ///         rounds down, so the pool never pays out more than the formula allows.
    function getAmountOut(uint256 amountIn, uint256 reserveIn, uint256 reserveOut) public pure returns (uint256) {
        if (amountIn == 0) revert InsufficientAmount();
        if (reserveIn == 0 || reserveOut == 0) revert InsufficientLiquidity();
        uint256 amountInWithFee = amountIn * FEE_NUMERATOR;
        return (amountInWithFee * reserveOut) / (reserveIn * FEE_DENOMINATOR + amountInWithFee);
    }

    /// @notice Amount of token B with the same value as `amountA` at the current pool ratio
    ///         (no fee, no price impact). Used to keep deposits proportional. 
    function quote(uint256 amountA, uint256 reserveA, uint256 reserveB) public pure returns (uint256) {
        if (amountA == 0) revert InsufficientAmount();
        return (amountA * reserveB) / reserveA;
    }

    /*//////////////////////////////////////////////////////////////
                                INTERNAL
    //////////////////////////////////////////////////////////////*/

    /// @dev Record the pool's real balances as its reserves at the end of every state change. 
    function _sync() private {
        reserve0 = token0.balanceOf(address(this));
        reserve1 = token1.balanceOf(address(this));
    }
}
