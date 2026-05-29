// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * ============================================================
 *  BATTLESHIP FACTORY - Déploiement via Proxy ERC1967 / UUPS
 * ============================================================
 *
 * 1. On déploie UNE SEULE fois BattleshipGame (l'implémentation)
 * 2. Pour chaque partie, la Factory crée un proxy léger (~50k gas)
 *    qui pointe vers cette implémentation
 * 3. Chaque proxy a son propre stockage (ses propres données)
 *    mais partage le même code logique
 */

import "@openzeppelin/contracts/proxy/ERC1967/ERC1967Proxy.sol";
import "@openzeppelin/contracts/access/Ownable.sol";
import "./BattleshipGame.sol";

contract BattleshipFactory is Ownable {

    address public gameImplementation;
    address[] public games;
    mapping(address => address[]) public playerGames;
    mapping(address => bool) public isValidGame;

    event GameCreated(address indexed gameProxy, address indexed creator, uint256 betAmount);
    event ImplementationUpdated(address indexed newImplementation);

    constructor() Ownable(msg.sender) {
        BattleshipGame impl = new BattleshipGame();
        gameImplementation = address(impl);
    }

    /**
     * @notice Crée une nouvelle partie via proxy
     * @dev Le proxy ERC1967 fait un delegatecall vers l'implémentation.
     *      abi.encodeWithSelector encode l'appel à initialize().
     */
    function createGame(uint256 _betAmount) external returns (address gameAddress) {
        bytes memory initData = abi.encodeWithSelector(
            BattleshipGame.initialize.selector,
            msg.sender,
            _betAmount
        );

        ERC1967Proxy proxy = new ERC1967Proxy(gameImplementation, initData);
        gameAddress = address(proxy);

        games.push(gameAddress);
        playerGames[msg.sender].push(gameAddress);
        isValidGame[gameAddress] = true;

        emit GameCreated(gameAddress, msg.sender, _betAmount);
    }

    /// @notice Met à jour l'implémentation pour les futures parties uniquement
    function updateImplementation(address _newImpl) external onlyOwner {
        require(_newImpl != address(0), "Adresse invalide");
        gameImplementation = _newImpl;
        emit ImplementationUpdated(_newImpl);
    }

    function getGamesCount() external view returns (uint256) { return games.length; }

    function getPlayerGames(address _player) external view returns (address[] memory) {
        return playerGames[_player];
    }

    function getRecentGames(uint256 _count) external view returns (address[] memory) {
        uint256 total = games.length;
        uint256 count = _count > total ? total : _count;
        address[] memory recent = new address[](count);
        for (uint256 i = 0; i < count; i++) {
            recent[i] = games[total - count + i];
        }
        return recent;
    }
}
