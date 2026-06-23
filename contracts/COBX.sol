// SPDX-License-Identifier: MIT
pragma solidity ^0.8.20;

import "@openzeppelin/contracts/token/ERC20/ERC20.sol";
import "@openzeppelin/contracts/access/Ownable.sol";

/**
 * @title COBX
 * @notice Cobox platform ERC-20 token, deployed on BNB Smart Chain (BSC, Chain ID 56).
 *         Fixed supply: the full initial supply is minted to `tokenOwner` at deployment.
 *         No further minting function is exposed, so total supply is immutable after deploy.
 *
 * @dev Deployed on BNB Smart Chain Mainnet:
 *      https://bscscan.com/address/0x8AE78dbD907FF0BDFb539aC41696190a600b66F1
 */
contract COBX is ERC20, Ownable {
    constructor(
        string memory name_,
        string memory symbol_,
        address tokenOwner,
        uint256 initialSupply
    )
        ERC20(name_, symbol_)
        Ownable(tokenOwner)
    {
        _mint(tokenOwner, initialSupply * 10 ** decimals());
    }
}
