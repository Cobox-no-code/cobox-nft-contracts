// SPDX-License-Identifier: MIT
pragma solidity 0.8.24;

import {ERC721} from "@openzeppelin/contracts/token/ERC721/ERC721.sol";
import {ERC721URIStorage} from "@openzeppelin/contracts/token/ERC721/extensions/ERC721URIStorage.sol";
import {ERC2981} from "@openzeppelin/contracts/token/common/ERC2981.sol";
import {AccessControl} from "@openzeppelin/contracts/access/AccessControl.sol";
import {CoboxNFTRevenue} from "./CoboxNFTRevenue.sol";

/**
 * @title EnvironmentNFT
 * @notice Creator-minted Cobox environments/worlds.
 *         User/creator can self-mint and choose royaltyBps up to maxRoyaltyBps.
 *         Sponsored environment minting remains available for creator onboarding only.
 *
 * @dev Metadata and royalty updates are controlled by the original creator or METADATA_ROLE,
 *      not by the current NFT holder after secondary transfer.
 */
contract EnvironmentNFT is ERC721, ERC721URIStorage, ERC2981, CoboxNFTRevenue {
    bytes32 public constant METADATA_ROLE = keccak256("METADATA_ROLE");
    bytes32 public constant SPONSOR_ROLE = keccak256("SPONSOR_ROLE");

    uint96 public constant ABSOLUTE_MAX_ROYALTY_BPS = 5_000; // 50%
    uint256 public constant MAX_EXTERNAL_ID_LENGTH = 64;

    /// @notice Dynamic royalty cap. Admin can lower/raise it, but never above 50%.
    uint96 public maxRoyaltyBps = ABSOLUTE_MAX_ROYALTY_BPS;

    /// @notice Cap on backend-sponsored environment mints.
    uint256 public sponsoredMintLimit;

    /// @notice Number of sponsored environment mints already consumed.
    uint256 public sponsoredMintsUsed;

    struct EnvironmentRecord {
        string externalId;
        address creator;
        uint96 royaltyBps;
        uint256 mintedAt;
        uint256 pricePaid;
    }

    uint256 private _nextTokenId = 1;
    uint256 private _totalMinted;

    mapping(bytes32 externalIdHash => uint256 tokenId) private _externalIdToTokenId;
    mapping(uint256 tokenId => EnvironmentRecord) private _records;

    event EnvironmentMinted(
        uint256 indexed tokenId,
        address indexed creator,
        bytes32 indexed externalIdHash,
        string externalId,
        uint96 royaltyBps,
        string metadataURI,
        uint256 pricePaid
    );
    event MetadataUpdated(uint256 indexed tokenId, string newMetadataURI);
    event RoyaltyUpdated(uint256 indexed tokenId, uint96 royaltyBps);
    event MaxRoyaltyUpdated(uint96 oldMaxRoyaltyBps, uint96 newMaxRoyaltyBps);
    event SponsoredMintLimitUpdated(uint256 oldLimit, uint256 newLimit);
    event SponsoredMintUsed(address indexed to, uint256 indexed tokenId, uint256 sponsoredMintsRemaining);

    error InvalidExternalId();
    error ExternalIdTaken();
    error RoyaltyTooHigh(uint96 royaltyBps);
    error NotAuthorized();
    error SponsoredMintLimitReached();

    constructor(
        address admin,
        address treasury_,
        uint256 mintPrice_
    ) ERC721("Cobox Environment", "CBXE") CoboxNFTRevenue(admin, treasury_, mintPrice_) {
        _grantRole(METADATA_ROLE, admin);
        _grantRole(SPONSOR_ROLE, admin);
    }

    // --------------------------------------------------------------------- //
    //                                Minting                                //
    // --------------------------------------------------------------------- //

    function mintEnvironment(
        string calldata externalId,
        uint96 royaltyBps,
        string calldata metadataURI
    ) external payable whenNotPaused returns (uint256 tokenId) {
        _collectMintPayment();
        tokenId = _mintEnvironment(msg.sender, externalId, royaltyBps, metadataURI, msg.value);
    }

    function mintEnvironmentFor(
        address to,
        string calldata externalId,
        uint96 royaltyBps,
        string calldata metadataURI
    ) external onlyRole(SPONSOR_ROLE) whenNotPaused returns (uint256 tokenId) {
        tokenId = _mintEnvironment(to, externalId, royaltyBps, metadataURI, 0);
        _consumeSponsoredMint(to, tokenId);
    }

    function _mintEnvironment(
        address to,
        string calldata externalId,
        uint96 royaltyBps,
        string calldata metadataURI,
        uint256 pricePaid
    ) private returns (uint256 tokenId) {
        if (to == address(0)) revert ZeroAddress();
        _requireNonEmptyMetadataURI(metadataURI);
        _validateExternalId(externalId);
        _validateRoyalty(royaltyBps);

        bytes32 idHash = keccak256(bytes(externalId));
        if (_externalIdToTokenId[idHash] != 0) revert ExternalIdTaken();

        tokenId = _nextTokenId++;
        _totalMinted += 1;

        _externalIdToTokenId[idHash] = tokenId;
        _records[tokenId] = EnvironmentRecord({
            externalId: externalId,
            creator: to,
            royaltyBps: royaltyBps,
            mintedAt: block.timestamp,
            pricePaid: pricePaid
        });

        _safeMint(to, tokenId);
        _setTokenURI(tokenId, metadataURI);
        if (royaltyBps > 0) {
            _setTokenRoyalty(tokenId, to, royaltyBps);
        }

        emit EnvironmentMinted(tokenId, to, idHash, externalId, royaltyBps, metadataURI, pricePaid);
    }

    // --------------------------------------------------------------------- //
    //                               Metadata                                //
    // --------------------------------------------------------------------- //

    /// @notice Only original creator or METADATA_ROLE may update metadata.
    function updateMetadata(uint256 tokenId, string calldata newMetadataURI) external whenNotPaused {
        _requireOwned(tokenId);
        _requireNonEmptyMetadataURI(newMetadataURI);

        EnvironmentRecord memory record = _records[tokenId];
        if (msg.sender != record.creator && !hasRole(METADATA_ROLE, msg.sender)) revert NotAuthorized();

        _setTokenURI(tokenId, newMetadataURI);
        emit MetadataUpdated(tokenId, newMetadataURI);
    }

    // --------------------------------------------------------------------- //
    //                                Royalty                                //
    // --------------------------------------------------------------------- //

    function setMaxRoyaltyBps(uint96 newMaxRoyaltyBps) external onlyRole(ADMIN_FINANCE_ROLE) {
        if (newMaxRoyaltyBps > ABSOLUTE_MAX_ROYALTY_BPS) revert RoyaltyTooHigh(newMaxRoyaltyBps);
        emit MaxRoyaltyUpdated(maxRoyaltyBps, newMaxRoyaltyBps);
        maxRoyaltyBps = newMaxRoyaltyBps;
    }

    /// @notice Only original creator or METADATA_ROLE may update royalty. Receiver remains original creator.
    function updateRoyalty(uint256 tokenId, uint96 newRoyaltyBps) external whenNotPaused {
        _requireOwned(tokenId);
        _validateRoyalty(newRoyaltyBps);

        EnvironmentRecord storage record = _records[tokenId];
        if (msg.sender != record.creator && !hasRole(METADATA_ROLE, msg.sender)) revert NotAuthorized();

        record.royaltyBps = newRoyaltyBps;
        if (newRoyaltyBps == 0) {
            _resetTokenRoyalty(tokenId);
        } else {
            _setTokenRoyalty(tokenId, record.creator, newRoyaltyBps);
        }

        emit RoyaltyUpdated(tokenId, newRoyaltyBps);
    }

    function _validateRoyalty(uint96 royaltyBps) private view {
        if (royaltyBps > maxRoyaltyBps) revert RoyaltyTooHigh(royaltyBps);
    }

    // --------------------------------------------------------------------- //
    //                           Sponsored mints                             //
    // --------------------------------------------------------------------- //

    function setSponsoredMintLimit(uint256 newLimit) external onlyRole(ADMIN_FINANCE_ROLE) {
        emit SponsoredMintLimitUpdated(sponsoredMintLimit, newLimit);
        sponsoredMintLimit = newLimit;
    }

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

    // --------------------------------------------------------------------- //
    //                              Validation                               //
    // --------------------------------------------------------------------- //

    function _validateExternalId(string calldata externalId) private pure {
        uint256 len = bytes(externalId).length;
        if (len == 0 || len > MAX_EXTERNAL_ID_LENGTH) revert InvalidExternalId();
    }

    // --------------------------------------------------------------------- //
    //                              View helpers                             //
    // --------------------------------------------------------------------- //

    function getEnvironmentRecord(uint256 tokenId) external view returns (EnvironmentRecord memory) {
        _requireOwned(tokenId);
        return _records[tokenId];
    }

    function getTokenIdByExternalId(string calldata externalId) external view returns (uint256) {
        return _externalIdToTokenId[keccak256(bytes(externalId))];
    }

    function totalMinted() external view returns (uint256) {
        return _totalMinted;
    }

    // --------------------------------------------------------------------- //
    //                          Transfer / pause hook                        //
    // --------------------------------------------------------------------- //

    /// @dev Pause stops mint, transfer, and burn.
    function _update(
        address to,
        uint256 tokenId,
        address auth
    ) internal override(ERC721) whenNotPaused returns (address from) {
        return super._update(to, tokenId, auth);
    }

    // --------------------------------------------------------------------- //
    //                          Required overrides                           //
    // --------------------------------------------------------------------- //

    function tokenURI(uint256 tokenId) public view override(ERC721, ERC721URIStorage) returns (string memory) {
        return super.tokenURI(tokenId);
    }

    function supportsInterface(
        bytes4 interfaceId
    ) public view override(ERC721, ERC721URIStorage, ERC2981, AccessControl) returns (bool) {
        return super.supportsInterface(interfaceId);
    }
}