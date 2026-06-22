// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {CoboxNFTRevenue} from "./CoboxNFTRevenue.sol";

/**
 * @title UsernameNFT
 * @notice On-chain identity for Cobox. One username NFT per wallet.
 *         Username minting is always user-paid: msg.sender signs, pays gas,
 *         pays mintPrice, and receives the username NFT.
 *
 * @dev No sponsored/admin username mint exists. This prevents third-party griefing
 *      where someone mints an unwanted username to another wallet.
 */
contract UsernameNFT is ERC721, ERC721URIStorage, CoboxNFTRevenue {
    bytes32 public constant RESERVATION_ROLE = keccak256("RESERVATION_ROLE");

    /// @notice Backend role allowed to mint usernames to other wallets (gas-free onboarding).
    /// @dev    Can ONLY be granted to a sponsor-whitelisted address (see {grantRole}).
    bytes32 public constant SPONSOR_ROLE = keccak256("SPONSOR_ROLE");

    uint256 public constant MIN_USERNAME_LENGTH = 3;
    uint256 public constant MAX_USERNAME_LENGTH = 32;

    struct UsernameRecord {
        string username;
        bytes32 usernameHash;
        uint256 mintedAt;
    }

    uint256 private _nextTokenId = 1;
    uint256 private _totalMinted;

    mapping(bytes32 usernameHash => bool) public usernameTaken;
    mapping(bytes32 usernameHash => bool) public usernameReserved;
    mapping(bytes32 usernameHash => bool) public usernameBanned;
    mapping(bytes32 usernameHash => uint256 tokenId) private _hashToTokenId;
    mapping(uint256 tokenId => UsernameRecord) private _records;
    mapping(address owner => uint256 tokenId) private _ownerToTokenId;

    /// @notice Addresses approved to be granted SPONSOR_ROLE. Precondition for sponsoring.
    mapping(address account => bool) public sponsorWhitelisted;

    /// @notice Cap on the number of backend-sponsored username mints.
    uint256 public sponsoredMintLimit;

    /// @notice Number of sponsored username mints already consumed.
    uint256 public sponsoredMintsUsed;

    event UsernameMinted(
        uint256 indexed tokenId,
        address indexed owner,
        bytes32 indexed usernameHash,
        string username,
        string metadataURI
    );
    event UsernameBurned(uint256 indexed tokenId, address indexed owner, bytes32 indexed usernameHash, string username);
    event UsernameBanned(bytes32 indexed usernameHash, string username);
    event UsernameReserved(bytes32 indexed usernameHash, string username);
    event UsernameUnreserved(bytes32 indexed usernameHash, string username);
    event SponsorWhitelisted(address indexed account, bool whitelisted);
    event SponsoredMintLimitUpdated(uint256 oldLimit, uint256 newLimit);
    event SponsoredMintUsed(address indexed to, uint256 indexed tokenId, uint256 sponsoredMintsRemaining);

    error InvalidUsername();
    error UsernameUnavailable();
    error AlreadyOwnsUsername(address owner);
    error UnknownUsername();
    error SponsorNotWhitelisted(address account);
    error SponsoredMintLimitReached();

    constructor(
        address admin,
        address treasury_,
        uint256 mintPrice_
    ) ERC721("Cobox Username", "CBXU") CoboxNFTRevenue(admin, treasury_, mintPrice_) {
        _grantRole(RESERVATION_ROLE, admin);
    }

    // --------------------------------------------------------------------- //
    //                                Minting                                //
    // --------------------------------------------------------------------- //

    /// @notice User-paid mint. The username is always minted to msg.sender.
    function mintUsername(
        string calldata username,
        string calldata metadataURI
    ) external payable whenNotPaused returns (uint256 tokenId) {
        _collectMintPayment();
        tokenId = _mintUsername(msg.sender, username, metadataURI);
    }

    /// @notice Backend-sponsored mint for gas-less onboarding: a SPONSOR_ROLE
    ///         wallet pays and mints the username to `to`. No mintPrice is charged.
    /// @dev    Only SPONSOR_ROLE may mint to an address other than itself, which
    ///         stops third parties from spamming usernames onto random wallets.
    ///         Consumes one sponsored-mint allowance.
    function mintUsernameFor(
        address to,
        string calldata username,
        string calldata metadataURI
    ) external onlyRole(SPONSOR_ROLE) whenNotPaused returns (uint256 tokenId) {
        tokenId = _mintUsername(to, username, metadataURI);
        _consumeSponsoredMint(to, tokenId);
    }

    function _mintUsername(
        address to,
        string calldata username,
        string calldata metadataURI
    ) private returns (uint256 tokenId) {
        if (to == address(0)) revert ZeroAddress();
        _requireNonEmptyMetadataURI(metadataURI);

        bytes32 hash = _validateAndHash(username);
        if (usernameTaken[hash] || usernameReserved[hash] || usernameBanned[hash]) revert UsernameUnavailable();

        tokenId = _nextTokenId++;
        _totalMinted += 1;

        usernameTaken[hash] = true;
        _hashToTokenId[hash] = tokenId;
        _records[tokenId] = UsernameRecord({username: username, usernameHash: hash, mintedAt: block.timestamp});

        _safeMint(to, tokenId);
        _setTokenURI(tokenId, metadataURI);

        emit UsernameMinted(tokenId, to, hash, username, metadataURI);
    }

    // --------------------------------------------------------------------- //
    //                         Reservation / burning                         //
    // --------------------------------------------------------------------- //

    function reserveUsername(string calldata username) external onlyRole(RESERVATION_ROLE) {
        bytes32 hash = _validateAndHash(username);
        if (usernameTaken[hash] || usernameBanned[hash]) revert UsernameUnavailable();
        usernameReserved[hash] = true;
        emit UsernameReserved(hash, username);
    }

    function unreserveUsername(string calldata username) external onlyRole(RESERVATION_ROLE) {
        bytes32 hash = _validateAndHash(username);
        usernameReserved[hash] = false;
        emit UsernameUnreserved(hash, username);
    }

    /// @notice Burn and permanently ban a username from being minted again.
    function burnUsername(bytes32 usernameHash) external onlyRole(DEFAULT_ADMIN_ROLE) {
        uint256 tokenId = _hashToTokenId[usernameHash];
        if (tokenId == 0) revert UnknownUsername();

        address owner = ownerOf(tokenId);
        string memory username = _records[tokenId].username;

        usernameBanned[usernameHash] = true;
        delete usernameTaken[usernameHash];
        delete usernameReserved[usernameHash];
        delete _hashToTokenId[usernameHash];
        delete _records[tokenId];

        _burn(tokenId);

        emit UsernameBurned(tokenId, owner, usernameHash, username);
        emit UsernameBanned(usernameHash, username);
    }

    // --------------------------------------------------------------------- //
    //                      Sponsorship (gas-less onboarding)                //
    // --------------------------------------------------------------------- //

    /**
     * @notice Add or remove an address from the sponsor whitelist.
     * @dev    Precondition for SPONSOR_ROLE: an address must be whitelisted here
     *         BEFORE it can be granted SPONSOR_ROLE (enforced in {grantRole}).
     *         De-whitelisting also revokes SPONSOR_ROLE if currently held, so the
     *         invariant "every sponsor is whitelisted" always holds.
     */
    function setSponsorWhitelisted(address account, bool whitelisted) external onlyRole(DEFAULT_ADMIN_ROLE) {
        if (account == address(0)) revert ZeroAddress();
        sponsorWhitelisted[account] = whitelisted;
        emit SponsorWhitelisted(account, whitelisted);

        if (!whitelisted && hasRole(SPONSOR_ROLE, account)) {
            _revokeRole(SPONSOR_ROLE, account);
        }
    }

    /// @notice Cap how many usernames may be sponsored (e.g. the first 1,000).
    function setSponsoredMintLimit(uint256 newLimit) external onlyRole(ADMIN_FINANCE_ROLE) {
        emit SponsoredMintLimitUpdated(sponsoredMintLimit, newLimit);
        sponsoredMintLimit = newLimit;
    }

    /// @notice Number of sponsored username mints still available.
    function sponsoredMintsAvailable() public view returns (uint256) {
        if (sponsoredMintsUsed >= sponsoredMintLimit) return 0;
        return sponsoredMintLimit - sponsoredMintsUsed;
    }

    function _consumeSponsoredMint(address to, uint256 tokenId) private {
        if (sponsoredMintsUsed >= sponsoredMintLimit) revert SponsoredMintLimitReached();
        unchecked {
            sponsoredMintsUsed += 1;
        }
        emit SponsoredMintUsed(to, tokenId, sponsoredMintsAvailable());
    }

    /**
     * @dev Gate role grants: SPONSOR_ROLE can only be granted to a whitelisted
     *      address. The parent {grantRole} still enforces that the caller holds
     *      the role's admin (DEFAULT_ADMIN_ROLE). All other roles are unaffected.
     */
    function grantRole(bytes32 role, address account) public override {
        if (role == SPONSOR_ROLE && !sponsorWhitelisted[account]) revert SponsorNotWhitelisted(account);
        super.grantRole(role, account);
    }

    // --------------------------------------------------------------------- //
    //                              View helpers                             //
    // --------------------------------------------------------------------- //

    function usernameAvailable(string calldata username) external view returns (bool) {
        bytes32 hash = _tryHash(username);
        if (hash == bytes32(0)) return false;
        return !usernameTaken[hash] && !usernameReserved[hash] && !usernameBanned[hash];
    }

    function getTokenIdByOwner(address owner) external view returns (uint256) {
        return _ownerToTokenId[owner];
    }

    function getUsernameRecord(uint256 tokenId) external view returns (UsernameRecord memory) {
        _requireOwned(tokenId);
        return _records[tokenId];
    }

    function getTokenIdByHash(bytes32 usernameHash) external view returns (uint256) {
        return _hashToTokenId[usernameHash];
    }

    function totalMinted() external view returns (uint256) {
        return _totalMinted;
    }

    // --------------------------------------------------------------------- //
    //                        Validation / hashing                           //
    // --------------------------------------------------------------------- //

    function _validateAndHash(string calldata username) private pure returns (bytes32) {
        bytes32 hash = _tryHash(username);
        if (hash == bytes32(0)) revert InvalidUsername();
        return hash;
    }

    function _tryHash(string calldata username) private pure returns (bytes32) {
        bytes memory b = bytes(username);
        uint256 len = b.length;
        if (len < MIN_USERNAME_LENGTH || len > MAX_USERNAME_LENGTH) return bytes32(0);

        for (uint256 i = 0; i < len; i++) {
            bytes1 c = b[i];
            bool ok = (c >= 0x61 && c <= 0x7a) || (c >= 0x30 && c <= 0x39) || (c == 0x5f);
            if (!ok) return bytes32(0);
        }
        return keccak256(b);
    }

    // --------------------------------------------------------------------- //
    //                          Transfer / pause hook                        //
    // --------------------------------------------------------------------- //

    /// @dev Pause stops mint, transfer, and burn. Also enforces one username per wallet.
    function _update(
        address to,
        uint256 tokenId,
        address auth
    ) internal override(ERC721) whenNotPaused returns (address from) {
        from = super._update(to, tokenId, auth);

        if (to != address(0) && to != from) {
            if (_ownerToTokenId[to] != 0) revert AlreadyOwnsUsername(to);
            _ownerToTokenId[to] = tokenId;
        }
        if (from != address(0) && from != to) {
            delete _ownerToTokenId[from];
        }
    }

    // --------------------------------------------------------------------- //
    //                          Required overrides                           //
    // --------------------------------------------------------------------- //

    function tokenURI(uint256 tokenId) public view override(ERC721, ERC721URIStorage) returns (string memory) {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(
        bytes4 interfaceId
    ) public view override(ERC721, ERC721URIStorage, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}
