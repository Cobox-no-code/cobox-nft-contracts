// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {Pausable} from "@openzeppelin/contracts/utils/Pausable.sol";
import {ReentrancyGuard} from "@openzeppelin/contracts/utils/ReentrancyGuard.sol";

/**
 * @title CoboxNFTRevenue
 * @notice Shared revenue / treasury base for Cobox NFT contracts.
 *
 * Revenue model:
 * - Users pay mintPrice into the NFT contract during mint.
 * - Contract tracks mint revenue in pendingTreasuryWithdrawals.
 * - Anyone may call withdrawTreasury(), but funds can only go to treasury.
 * - treasury is on-chain contract state and can only be changed by ADMIN_FINANCE_ROLE.
 * - A sweeper wallet can safely trigger withdrawTreasury() without being able to redirect funds,
 *   unless it is incorrectly granted ADMIN_FINANCE_ROLE.
 *
 * Production role recommendation:
 * - DEFAULT_ADMIN_ROLE and ADMIN_FINANCE_ROLE should be assigned to a Gnosis Safe / multisig.
 * - Sweeper should hold no privileged roles and should only pay gas for withdrawTreasury().
 */
abstract contract CoboxNFTRevenue is AccessControl, Pausable, ReentrancyGuard {
    bytes32 public constant ADMIN_FINANCE_ROLE = keccak256("ADMIN_FINANCE_ROLE");
    bytes32 public constant PAUSER_ROLE = keccak256("PAUSER_ROLE");

    /// @notice Price in wei required for a user-paid mint. May be zero.
    uint256 public mintPrice;

    /// @notice On-chain destination for swept revenue.
    address public treasury;

    /// @notice Mint revenue accrued but not yet swept to treasury.
    uint256 public pendingTreasuryWithdrawals;

    event MintPriceUpdated(uint256 oldPrice, uint256 newPrice);
    event TreasuryUpdated(address indexed oldTreasury, address indexed newTreasury);
    event TreasuryWithdrawn(address indexed treasury, uint256 amount, address indexed caller);
    event UntrackedNativeRecovered(address indexed treasury, uint256 amount, address indexed caller);

    error ZeroAddress();
    error NothingToWithdraw();
    error NothingToRecover();
    error TreasuryTransferFailed();
    error IncorrectPayment(uint256 expected, uint256 actual);
    error InvalidMetadataURI();

    constructor(address admin, address treasury_, uint256 mintPrice_) {
        if (admin == address(0) || treasury_ == address(0)) revert ZeroAddress();

        _grantRole(DEFAULT_ADMIN_ROLE, admin);
        _grantRole(ADMIN_FINANCE_ROLE, admin);
        _grantRole(PAUSER_ROLE, admin);

        treasury = treasury_;
        mintPrice = mintPrice_;
    }

    // --------------------------------------------------------------------- //
    //                            Financial config                           //
    // --------------------------------------------------------------------- //

    function setMintPrice(uint256 newPrice) external onlyRole(ADMIN_FINANCE_ROLE) {
        emit MintPriceUpdated(mintPrice, newPrice);
        mintPrice = newPrice;
    }

    function setTreasury(address newTreasury) external onlyRole(ADMIN_FINANCE_ROLE) {
        if (newTreasury == address(0)) revert ZeroAddress();
        emit TreasuryUpdated(treasury, newTreasury);
        treasury = newTreasury;
    }

    // --------------------------------------------------------------------- //
    //                              Pause control                            //
    // --------------------------------------------------------------------- //

    /// @notice Emergency pause. Child NFT contracts must enforce this in _update()
    ///         so mint, transfer, and burn are all paused.
    function pause() external onlyRole(PAUSER_ROLE) {
        _pause();
    }

    function unpause() external onlyRole(PAUSER_ROLE) {
        _unpause();
    }

    // --------------------------------------------------------------------- //
    //                               Treasury                                //
    // --------------------------------------------------------------------- //

    /// @notice Push all tracked mint revenue to treasury.
    /// @dev Permissionless by design. Caller cannot choose the destination.
    function withdrawTreasury() external nonReentrant {
        uint256 amount = pendingTreasuryWithdrawals;
        if (amount == 0) revert NothingToWithdraw();

        pendingTreasuryWithdrawals = 0;

        address dest = treasury;
        (bool ok, ) = payable(dest).call{value: amount}("");
        if (!ok) revert TreasuryTransferFailed();

        emit TreasuryWithdrawn(dest, amount, msg.sender);
    }

    /// @notice Recover forced/dust native balance not tracked as mint revenue.
    /// @dev This should not affect pendingTreasuryWithdrawals accounting.
    function recoverUntrackedNative() external onlyRole(ADMIN_FINANCE_ROLE) nonReentrant {
        uint256 tracked = pendingTreasuryWithdrawals;
        uint256 balance = address(this).balance;
        if (balance <= tracked) revert NothingToRecover();

        uint256 amount = balance - tracked;
        address dest = treasury;
        (bool ok, ) = payable(dest).call{value: amount}("");
        if (!ok) revert TreasuryTransferFailed();

        emit UntrackedNativeRecovered(dest, amount, msg.sender);
    }

    // --------------------------------------------------------------------- //
    //                          Internal helpers                             //
    // --------------------------------------------------------------------- //

    function _collectMintPayment() internal {
        if (msg.value != mintPrice) revert IncorrectPayment(mintPrice, msg.value);
        if (msg.value > 0) {
            pendingTreasuryWithdrawals += msg.value;
        }
    }

    function _requireNonEmptyMetadataURI(string calldata metadataURI) internal pure {
        if (bytes(metadataURI).length == 0) revert InvalidMetadataURI();
    }
}
