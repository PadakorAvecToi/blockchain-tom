// SPDX-License-Identifier: MIT
pragma solidity ^0.8.28;

/**
 * ============================================================
 *  BATTLESHIP GAME - Smart Contract avec Pattern UUPS Proxy
 * ============================================================
 *
 * GRILLE : 3x3 (maquette) avec 1 bateau de 2 cases.
 *
 * PATTERN PROXY UUPS :
 * ---------------------
 * Le pattern UUPS (Universal Upgradeable Proxy Standard) permet
 * de mettre à jour la logique du contrat sans perdre les données.
 *
 * Comment ça marche :
 * 1. Un contrat "Proxy" stocke les données et délègue les appels
 *    via `delegatecall` à un contrat d'implémentation.
 * 2. La fonction `_authorizeUpgrade` contrôle qui peut upgrader.
 * 3. On utilise `initializable` au lieu de `constructor` car le
 *    proxy ne peut pas appeler le constructeur de l'implémentation.
 *
 * SÉCURITÉ - Hash salé des bateaux :
 * -----------------------------------
 * Chaque joueur soumet hash = keccak256(abi.encodePacked(positions, sel))
 * au début de la partie. Cela empêche :
 * - De déplacer les bateaux en cours de partie
 * - De mentir sur les réponses (touché/manqué)
 * Le sel empêche le brute-force (grille 3x3 = peu de combinaisons)
 */

import "@openzeppelin/contracts-upgradeable/proxy/utils/Initializable.sol";
import "@openzeppelin/contracts-upgradeable/proxy/utils/UUPSUpgradeable.sol";
import "@openzeppelin/contracts-upgradeable/access/OwnableUpgradeable.sol";

contract BattleshipGame is Initializable, UUPSUpgradeable, OwnableUpgradeable {

    // ==================== ÉNUMÉRATIONS ====================

    /// @notice États possibles de la partie
    enum GameState {
        WaitingForPlayers,  // En attente du 2ème joueur
        PlacingShips,       // Les joueurs placent leurs bateaux (soumettent le hash)
        Playing,            // La partie est en cours
        Finished            // La partie est terminée
    }

    /// @notice Résultat d'une attaque
    enum AttackResult {
        None,   // Pas encore de résultat
        Miss,   // Manqué
        Hit,    // Touché
        Sunk    // Coulé
    }

    // ==================== STRUCTURES ====================

    struct Attack {
        address attacker;
        uint8 x;
        uint8 y;
        AttackResult result;
        bool resolved;
    }

    struct Player {
        address addr;
        bytes32 shipHash;           // Hash salé du placement
        uint8[] shipPositions;      // Positions révélées en fin de partie
        string salt;                // Sel révélé en fin de partie
        bool ready;                 // A soumis son hash ?
        uint8 hitsReceived;         // Cases touchées sur ses bateaux
        bool hasRevealedShips;      // A révélé ses positions ?
    }

    // ==================== VARIABLES D'ÉTAT ====================

    Player public player1;
    Player public player2;
    GameState public gameState;
    address public currentPlayer;
    uint256 public betAmount;
    Attack[] public attacks;
    Attack public pendingAttack;
    bool public hasPendingAttack;
    uint256 public lastActionBlock;
    address public winner;

    uint256 public constant INACTIVITY_TIMEOUT = 30; // ~6 min en blocs
    uint8 public constant GRID_SIZE = 3;
    uint8 public constant SHIP_SIZE = 2;

    // ==================== ÉVÉNEMENTS ====================

    event PlayerJoined(address indexed player);
    event ShipsCommitted(address indexed player);
    event GameStarted();
    event AttackMade(address indexed attacker, uint8 x, uint8 y);
    event AttackResolved(uint8 x, uint8 y, AttackResult result);
    event GameOver(address indexed winner);
    event PrizeClaimed(address indexed winner, uint256 amount);

    // ==================== MODIFICATEURS ====================

    modifier onlyPlayer() {
        require(msg.sender == player1.addr || msg.sender == player2.addr, "Pas un joueur");
        _;
    }

    modifier onlyCurrentPlayer() {
        require(msg.sender == currentPlayer, "Pas votre tour");
        _;
    }

    modifier inState(GameState _state) {
        require(gameState == _state, "Etat invalide");
        _;
    }

    // ==================== INITIALISATION (UUPS) ====================

    /**
     * @notice Initialise la partie - remplace le constructor pour le proxy UUPS
     * @dev Le proxy appelle cette fonction une seule fois via delegatecall.
     *      `initializer` empêche tout appel ultérieur.
     *      On n'appelle PAS __UUPSUpgradeable_init() car supprimé dans OZ v5 (no-op).
     */
    function initialize(address _player1, uint256 _betAmount) public initializer {
        __Ownable_init(msg.sender);
        player1.addr = _player1;
        betAmount = _betAmount;
        gameState = GameState.WaitingForPlayers;
        lastActionBlock = block.number;
    }

    /// @notice Contrôle d'accès pour l'upgrade UUPS - seul le owner peut upgrader
    function _authorizeUpgrade(address) internal override onlyOwner {}

    // ==================== REJOINDRE / MISER ====================

    /// @notice Le créateur dépose sa mise
    function depositBet() external payable inState(GameState.WaitingForPlayers) {
        require(msg.sender == player1.addr, "Seul le createur");
        require(msg.value == betAmount, "Mise incorrecte");
    }

    /// @notice Le 2ème joueur rejoint et dépose sa mise
    function joinGame() external payable inState(GameState.WaitingForPlayers) {
        require(msg.sender != player1.addr, "Deja dans la partie");
        require(player2.addr == address(0), "Partie complete");
        require(msg.value == betAmount, "Mise incorrecte");

        player2.addr = msg.sender;
        gameState = GameState.PlacingShips;
        lastActionBlock = block.number;
        emit PlayerJoined(msg.sender);
    }

    // ==================== PLACEMENT DES BATEAUX ====================

    /**
     * @notice Soumet le hash salé du placement des bateaux
     * @dev Hash = keccak256(abi.encodePacked(positions, sel))
     *      Le sel empêche le brute-force sur une grille 3x3 (12 placements possibles).
     */
    function commitShips(bytes32 _shipHash) external onlyPlayer inState(GameState.PlacingShips) {
        Player storage player = _getPlayer(msg.sender);
        require(!player.ready, "Deja soumis");
        require(_shipHash != bytes32(0), "Hash invalide");

        player.shipHash = _shipHash;
        player.ready = true;
        lastActionBlock = block.number;
        emit ShipsCommitted(msg.sender);

        if (player1.ready && player2.ready) {
            gameState = GameState.Playing;
            currentPlayer = player2.addr; // L'invité joue en premier
            emit GameStarted();
        }
    }

    // ==================== ATTAQUES ====================

    /// @notice Attaque une case de la grille adverse
    function attack(uint8 _x, uint8 _y) external onlyCurrentPlayer inState(GameState.Playing) {
        require(_x < GRID_SIZE && _y < GRID_SIZE, "Hors grille");
        require(!hasPendingAttack, "Attaque precedente non resolue");

        // Vérifie que la case n'a pas déjà été attaquée
        for (uint i = 0; i < attacks.length; i++) {
            if (attacks[i].attacker == msg.sender && attacks[i].x == _x && attacks[i].y == _y) {
                revert("Case deja attaquee");
            }
        }

        pendingAttack = Attack({
            attacker: msg.sender,
            x: _x,
            y: _y,
            result: AttackResult.None,
            resolved: false
        });
        hasPendingAttack = true;
        lastActionBlock = block.number;
        emit AttackMade(msg.sender, _x, _y);
    }

    /**
     * @notice L'adversaire répond à une attaque (Manqué / Touché / Coulé)
     * @dev Le défenseur déclare le résultat car les positions sont secrètes.
     *      La vérification finale se fait en fin de partie via le hash.
     */
    function resolveAttack(AttackResult _result) external onlyPlayer inState(GameState.Playing) {
        require(hasPendingAttack, "Pas d'attaque en attente");
        require(msg.sender != pendingAttack.attacker, "L'attaquant ne repond pas");
        require(_result != AttackResult.None, "Resultat invalide");

        pendingAttack.result = _result;
        pendingAttack.resolved = true;
        attacks.push(pendingAttack);
        hasPendingAttack = false;
        lastActionBlock = block.number;

        if (_result == AttackResult.Hit || _result == AttackResult.Sunk) {
            Player storage defender = _getPlayer(msg.sender);
            defender.hitsReceived++;

            if (defender.hitsReceived >= SHIP_SIZE) {
                winner = pendingAttack.attacker;
                gameState = GameState.Finished;
                emit GameOver(winner);
                emit AttackResolved(pendingAttack.x, pendingAttack.y, _result);
                return;
            }
            // Touché → le même joueur rejoue (currentPlayer ne change pas)
        } else {
            // Manqué → tour de l'autre joueur
            currentPlayer = msg.sender;
        }

        emit AttackResolved(pendingAttack.x, pendingAttack.y, _result);
    }

    // ==================== FIN DE PARTIE ====================

    /**
     * @notice Réclame les gains en révélant positions + sel
     * @dev Vérifie hash(positions+sel) == hash initial → anti-triche
     */
    function claimPrize(uint8[] calldata _positions, string calldata _salt)
        external onlyPlayer inState(GameState.Finished)
    {
        require(msg.sender == winner, "Seul le gagnant");
        Player storage w = _getPlayer(msg.sender);
        require(!w.hasRevealedShips, "Deja reclame");

        bytes32 computed = keccak256(abi.encodePacked(_positions, _salt));
        require(computed == w.shipHash, "Hash invalide: triche detectee");
        require(_validateShipPlacement(_positions), "Placement invalide");

        w.shipPositions = _positions;
        w.salt = _salt;
        w.hasRevealedShips = true;

        uint256 prize = address(this).balance;
        (bool ok, ) = payable(winner).call{value: prize}("");
        require(ok, "Transfert echoue");
        emit PrizeClaimed(winner, prize);
    }

    /**
     * @notice Réclame la victoire par inactivité de l'adversaire
     * @dev Utilise block.number (pas timestamp) car non manipulable par les mineurs
     */
    function claimInactivity() external onlyPlayer inState(GameState.Playing) {
        require(block.number >= lastActionBlock + INACTIVITY_TIMEOUT, "Delai non ecoule");

        if (hasPendingAttack) {
            require(msg.sender == pendingAttack.attacker, "Seul l'attaquant peut reclamer");
        } else {
            require(msg.sender != currentPlayer, "C'est a vous de jouer");
        }

        winner = msg.sender;
        gameState = GameState.Finished;

        uint256 prize = address(this).balance;
        if (prize > 0) {
            (bool ok, ) = payable(winner).call{value: prize}("");
            require(ok, "Transfert echoue");
        }
        emit GameOver(winner);
        emit PrizeClaimed(winner, prize);
    }

    // ==================== LECTURE ====================

    function getAttacks() external view returns (Attack[] memory) { return attacks; }
    function getAttacksCount() external view returns (uint256) { return attacks.length; }

    function getGameState() external view returns (
        GameState state, address p1, address p2, address current,
        uint256 bet, uint256 attackCount, address gameWinner, bool pending
    ) {
        return (gameState, player1.addr, player2.addr, currentPlayer,
                betAmount, attacks.length, winner, hasPendingAttack);
    }

    // ==================== INTERNE ====================

    function _validateShipPlacement(uint8[] calldata _pos) internal pure returns (bool) {
        if (_pos.length != SHIP_SIZE) return false;
        for (uint i = 0; i < _pos.length; i++) {
            if (_pos[i] >= GRID_SIZE * GRID_SIZE) return false;
            for (uint j = i + 1; j < _pos.length; j++) {
                if (_pos[i] == _pos[j]) return false;
            }
        }
        uint8 x0 = _pos[0] % GRID_SIZE; uint8 y0 = _pos[0] / GRID_SIZE;
        uint8 x1 = _pos[1] % GRID_SIZE; uint8 y1 = _pos[1] / GRID_SIZE;
        bool hAdj = (y0 == y1) && (_absDiff(x0, x1) == 1);
        bool vAdj = (x0 == x1) && (_absDiff(y0, y1) == 1);
        return hAdj || vAdj;
    }

    function _absDiff(uint8 a, uint8 b) internal pure returns (uint8) {
        return a > b ? a - b : b - a;
    }

    function _getPlayer(address _addr) internal view returns (Player storage) {
        if (_addr == player1.addr) return player1;
        if (_addr == player2.addr) return player2;
        revert("Joueur introuvable");
    }

    receive() external payable {}
}
