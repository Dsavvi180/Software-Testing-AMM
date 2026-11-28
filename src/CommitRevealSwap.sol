// SPDX-License-Identifier: MIT
pragma solidity 0.8.39;

import {IERC20} from "@openzeppelin/contracts/token/ERC20/IERC20.sol";
import {SafeERC20} from "@openzeppelin/contracts/token/ERC20/utils/SafeERC20.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";
import {AMM} from "./AMM.sol";

/// @title  Commit-reveal swaps: an optional MEV-protection layer for the AMM
/// @notice A swap is done in two steps instead of one:
///         1. commit: the trader publishes only a hash of the trade, so its details stay hidden.
///         2. reveal: at least one block later, the trader publishes the details. The contract checks
///            they match the hash and then executes the swap on the AMM.
/// @dev    A separate contract, so the core contract AMM.sol is unchanged. Traders who don't need protection can still
///         call AMM.swap directly.
///
///         Protects: while the trade is pending, bots watching the mempool see only a random-looking hash
///         and cannot learn the trade's direction, size or limit. The committed amountOutMin and deadline
///         cannot be changed later, only the original trader can reveal, and each commitment works once.
///
///         Limitation: the reveal transaction is public, so a bot can still try to sandwich it within the
///         same block. The loss is capped by the committed amountOutMin. Sending the reveal through a private
///         relay/RPC node, or settling trades in batch auctions, would close this gap. Fee-on-transfer tokens are not
///         supported on this route (such swaps revert safely).
///
/// Report Section: 'MEV Protection: Commit-Reveal'
contract CommitRevealSwap is ReentrancyGuard {
    using SafeERC20 for IERC20;

    /// @notice The AMM pool that revealed swaps are executed on.
    /// amm stores the blockchain address of the AMM instance that was deployed a passed into CommitRevealSwap's constructor 
    AMM public immutable amm;

    /// @notice Minimum number of blocks between commit and reveal, so the two can never share a block.
    uint256 public constant MIN_DELAY = 1;

    /// @notice trader => commitment hash => block number it was committed in (0 = no commitment).
    ///         Stored per trader, so nobody can create, overwrite or use someone else's commitment.
    mapping(address trader => mapping(bytes32 commitment => uint256 blockNumber)) public commitments;

    event Committed(address indexed trader, bytes32 indexed commitment);
    event Revealed(address indexed trader, bytes32 indexed commitment, uint256 amountOut);

    error UnknownCommitment();
    error RevealTooEarly();
    error InvalidToken();

    constructor(AMM _amm) {
        amm = _amm;
    }

    /// @notice Builds the commitment hash for a trade. Call it off-chain (free); never send the salt early.
    /// @param salt A random secret. Without it, a bot could guess the trade by hashing likely amounts.
    function getCommitment(address tokenIn, uint256 amountIn, uint256 amountOutMin, uint256 deadline, bytes32 salt)
        public
        pure /// pure function neither reads from nor modifies the blockchain's state 
        returns (bytes32)
    {
        return keccak256(abi.encode(tokenIn, amountIn, amountOutMin, deadline, salt));
        /// abi.encode() converts the input variables into a single continuous byte array, keccak256() runs a cryptographic 
        /// hash function on the encoded byte array, producing a fixed length bytes32 (256 bit) hash
    }

    /// @notice Step 1: record a hidden trade. Only the hash goes on-chain.
    function commit(bytes32 commitment) external {
        commitments[msg.sender][commitment] = block.number;
        emit Committed(msg.sender, commitment);
    }

    /// @notice Step 2: reveal the trade details and execute the swap.
    /// @dev    The parameters must be exactly those used to build the commitment.
    /// @return amountOut Amount of the other token sent to the trader.
    function reveal(address tokenIn, uint256 amountIn, uint256 amountOutMin, uint256 deadline, bytes32 salt)
        external
        nonReentrant
        returns (uint256 amountOut)
    {
        // Check that the details match a commitment made by this trader in an earlier block.
        bytes32 commitment = getCommitment(tokenIn, amountIn, amountOutMin, deadline, salt);
        uint256 committedAt = commitments[msg.sender][commitment];
        if (committedAt == 0) revert UnknownCommitment();
        if (block.number < committedAt + MIN_DELAY) revert RevealTooEarly();

        // Delete before any external call (checks-effects-interactions): each commitment can be used only once and the 
        // trade cannot be revealed and be executed multiple times via a reentrancy attack
        delete commitments[msg.sender][commitment];

        // Work out which token goes in and which comes out; reject anything not in the pair.
        IERC20 token0 = amm.token0();
        IERC20 token1 = amm.token1();
        (IERC20 tIn, IERC20 tOut) = tokenIn == address(token0) ? (token0, token1) : (token1, token0);
        if (address(tIn) != tokenIn) revert InvalidToken();

        // Pull the input from the trader, let the AMM take it, and swap. The AMM still enforces
        // the deadline, the slippage limit (amountOutMin) and the k invariant.
        tIn.safeTransferFrom(msg.sender, address(this), amountIn);
        tIn.forceApprove(address(amm), amountIn);
        amountOut = amm.swap(tokenIn, amountIn, amountOutMin, deadline);

        // Pass the output on to the trader. This contract keeps no tokens between calls.
        tOut.safeTransfer(msg.sender, amountOut);
        // Emitted last because amountOut is only known after the swap; nonReentrant stops any reordering.
        // forge-lint: disable-next-line(reentrancy-events) - stops warnings when running
        emit Revealed(msg.sender, commitment, amountOut);
    }
}
