// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * ============================================================
 *  BATTLESHIP BADGES - NFTs de récompense (ERC721 + UUPS)
 * ============================================================
 *
 * Badges : 0=Victoire, 1=10 victoires, 2=20 participations,
 *          3=Bateau détruit d'un coup, 4=Victoire parfaite
 *
 * Seul un minter autorisé (backend) peut créer des badges.
 */

import "@openzeppelin/contracts-upgradeable/token/ERC721/ERC721Upgradeable.sol";
import "@openzeppelin/contracts-upgradeable/token/ERC721/extensions/ERC721URIStorageUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";

contract BattleshipBadges is
    Initializable,
    ERC721Upgradeable,
    ERC721URIStorageUpgradeable,
    UUPSUpgradeable,
    OwnableUpgradeable
{
    enum BadgeType {
        SingleVictory,
        TenVictories,
        TwentyParticipations,
        ShipDestroyedOneShot,
        FlawlessVictory
    }

    struct BadgeInfo {
        BadgeType badgeType;
        address player;
        address game;
        uint256 timestamp;
    }

    uint256 private _nextTokenId;
    mapping(uint256 => BadgeInfo) public badges;
    mapping(address => uint256) public victories;
    mapping(address => uint256) public participations;
    mapping(address => mapping(BadgeType => bool)) public hasBadge;
    mapping(address => bool) public minters;

    event BadgeMinted(uint256 indexed tokenId, address indexed player, BadgeType badgeType, address game);
    event MinterAdded(address indexed minter);
    event MinterRemoved(address indexed minter);

    modifier onlyMinter() {
        require(minters[msg.sender] || msg.sender == owner(), "Non autorise");
        _;
    }

    /**
     * @notice Initialise le contrat de badges (UUPS proxy)
     * @dev On n'appelle PAS __ERC721URIStorage_init() ni __UUPSUpgradeable_init()
     *      car ces fonctions ont été supprimées dans OpenZeppelin v5 (no-op).
     */
    function initialize() public initializer {
        __ERC721_init("Battleship Badges", "BSHIP");
        __Ownable_init(msg.sender);
        _nextTokenId = 1;
    }

    function _authorizeUpgrade(address) internal override onlyOwner {}

    // ==================== GESTION MINTERS ====================

    function addMinter(address _m) external onlyOwner { minters[_m] = true; emit MinterAdded(_m); }
    function removeMinter(address _m) external onlyOwner { minters[_m] = false; emit MinterRemoved(_m); }

    // ==================== MINT ====================

    function mintBadge(address _player, BadgeType _type, address _game, string calldata _uri)
        external onlyMinter returns (uint256)
    {
        uint256 id = _nextTokenId++;
        _safeMint(_player, id);
        _setTokenURI(id, _uri);
        badges[id] = BadgeInfo(_type, _player, _game, block.timestamp);
        hasBadge[_player][_type] = true;
        emit BadgeMinted(id, _player, _type, _game);
        return id;
    }

    function recordVictory(address _player, address _game, bool _flawless, bool _oneShot)
        external onlyMinter
    {
        victories[_player]++;
        participations[_player]++;
        _mintIfNew(_player, BadgeType.SingleVictory, _game);
        if (victories[_player] >= 10) _mintIfNew(_player, BadgeType.TenVictories, _game);
        if (participations[_player] >= 20) _mintIfNew(_player, BadgeType.TwentyParticipations, _game);
        if (_flawless) _mintIfNew(_player, BadgeType.FlawlessVictory, _game);
        if (_oneShot) _mintIfNew(_player, BadgeType.ShipDestroyedOneShot, _game);
    }

    function recordParticipation(address _player) external onlyMinter {
        participations[_player]++;
        if (participations[_player] >= 20) _mintIfNew(_player, BadgeType.TwentyParticipations, address(0));
    }

    // ==================== LECTURE ====================

    function getPlayerBadges(address _player) external view returns (uint256[] memory) {
        uint256 bal = balanceOf(_player);
        uint256[] memory ids = new uint256[](bal);
        uint256 idx = 0;
        for (uint256 i = 1; i < _nextTokenId; i++) {
            if (_ownerOf(i) == _player) { ids[idx++] = i; }
        }
        return ids;
    }

    // ==================== INTERNE ====================

    function _mintIfNew(address _player, BadgeType _type, address _game) internal {
        if (!hasBadge[_player][_type]) {
            uint256 id = _nextTokenId++;
            _safeMint(_player, id);
            badges[id] = BadgeInfo(_type, _player, _game, block.timestamp);
            hasBadge[_player][_type] = true;
            emit BadgeMinted(id, _player, _type, _game);
        }
    }

    // ==================== OVERRIDES OBLIGATOIRES ====================

    function tokenURI(uint256 id) public view override(ERC721Upgradeable, ERC721URIStorageUpgradeable) returns (string memory) {
        return super.tokenURI(id);
    }

    function supportsInterface(bytes4 iface) public view override(ERC721Upgradeable, ERC721URIStorageUpgradeable) returns (bool) {
        return super.supportsInterface(iface);
    }
}
