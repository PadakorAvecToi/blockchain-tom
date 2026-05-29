# Battleship DApp - Documentation Complète

## 1. Architecture et Pattern Token Proxy UUPS

### Qu'est-ce que le Pattern Proxy UUPS ?

Le UUPS (Universal Upgradeable Proxy Standard) sépare le stockage des données de la logique métier.

**Problème** : un smart contract déployé est immuable. Le proxy permet de "mettre à jour" la logique sans perdre les données.

**Fonctionnement** :
```
┌──────────────────┐    delegatecall    ┌──────────────────┐
│  PROXY ERC1967   │ ────────────────── │ IMPLEMENTATION   │
│  Stocke données  │                    │ Contient logique │
│  Reçoit appels   │                    │ Remplaçable      │
└──────────────────┘                    └──────────────────┘
```
1. L'utilisateur appelle le proxy
2. Le proxy fait un `delegatecall` vers l'implémentation
3. Le code s'exécute avec le stockage du proxy
4. Le résultat est retourné à l'utilisateur

**Pourquoi `initialize()` au lieu de `constructor` ?**
Un constructeur s'exécute au déploiement. Mais le proxy ne peut pas appeler le constructeur de l'implémentation. On utilise `initialize()` protégée par `initializer` (une seule exécution possible).

**UUPS vs Transparent Proxy** :
- Transparent : logique d'upgrade dans le proxy
- UUPS : logique d'upgrade dans l'implémentation (`_authorizeUpgrade`)
- UUPS est plus léger en gas et recommandé par OpenZeppelin v5

---

## 2. Préconisations de sécurité pour l'application Web

### 2.1 Authentification
- Ne jamais stocker de clé privée côté serveur
- Utiliser EIP-4361 (Sign-In with Ethereum)
- Protéger les endpoints API avec JWT ou signature

### 2.2 Attaques courantes
- XSS : échapper les entrées, Content-Security-Policy strict
- CSRF : tokens CSRF, vérifier l'origin des WebSockets
- Injection : valider les adresses Ethereum avec regex `^0x[0-9a-fA-F]{40}$`

### 2.3 Communication
- HTTPS et WSS obligatoires en production
- Rate limiting (100 req/min par IP)
- Valider la structure de chaque message WebSocket

### 2.4 Données
- Ne jamais exposer les positions de bateaux avant la fin
- Stockage minimal côté serveur
- MetaMask gère les clés privées, jamais le frontend

### 2.5 Frontend
- Vérifier l'adresse du contrat via la Factory on-chain
- Afficher les détails de chaque transaction avant signature
- Ne jamais exposer de stack traces

---

## 3. Vulnérabilités des Smart Contracts (5)

### 3.1 Reentrancy (Réentrance)

Un contrat malveillant rappelle la fonction pendant son exécution.

```solidity
// ❌ VULNÉRABLE
contract Vulnerable {
    mapping(address => uint256) public balances;
    function withdraw() external {
        uint256 amount = balances[msg.sender];
        (bool ok, ) = msg.sender.call{value: amount}("");  // Envoi AVANT la MAJ
        require(ok);
        balances[msg.sender] = 0;  // Trop tard, l'attaquant a déjà rappelé withdraw()
    }
}

// 🔴 ATTAQUANT
contract Attacker {
    Vulnerable target;
    receive() external payable {
        if (address(target).balance > 0) {
            target.withdraw();  // Re-entre dans withdraw() !
        }
    }
}
```

### 3.2 Front-Running

L'attaquant observe le mempool et passe devant avec plus de gas.

```solidity
// ❌ VULNÉRABLE - la réponse est visible dans le mempool
contract VulnerableQuiz {
    function submitAnswer(bytes32 _guess) external {
        if (_guess == answer) winner = msg.sender;
    }
}

// ✅ SOLUTION : Commit-Reveal (notre approche)
contract Secure {
    mapping(address => bytes32) public commits;
    function commit(bytes32 _hash) external { commits[msg.sender] = _hash; }
    function reveal(bytes32 _answer, string calldata _salt) external {
        require(keccak256(abi.encodePacked(_answer, _salt)) == commits[msg.sender]);
    }
}
```

### 3.3 Integer Overflow/Underflow

```solidity
// ❌ Solidity < 0.8 : 0 - 1 = 2^256 - 1
pragma solidity ^0.7.6;
contract Vuln {
    function transfer(uint256 _amount) external {
        balances[msg.sender] -= _amount;  // Overflow !
    }
}

// ✅ Solidity >= 0.8 : revert automatique
pragma solidity ^0.8.24;
contract Safe {
    function transfer(uint256 _amount) external {
        balances[msg.sender] -= _amount;  // Revert si insuffisant
    }
}
```

### 3.4 Manipulation de Timestamp

```solidity
// ❌ Manipulable par les mineurs (±15 sec)
contract Vuln {
    function isExpired() public view returns (bool) {
        return block.timestamp >= deadline;
    }
}

// ✅ Utiliser block.number (notre approche)
contract Safe {
    uint256 public constant TIMEOUT = 30;  // ~6 min
    function isExpired() public view returns (bool) {
        return block.number >= lastActionBlock + TIMEOUT;
    }
}
```

### 3.5 Accès non contrôlé (Missing Access Control)

```solidity
// ❌ N'importe qui peut upgrader ou se déclarer gagnant
contract Vuln {
    function upgrade(address _new) external { implementation = _new; }
    function declareWinner(address _w) external { payable(_w).transfer(balance); }
}

// ✅ Modificateurs de contrôle d'accès
contract Safe is OwnableUpgradeable, UUPSUpgradeable {
    function _authorizeUpgrade(address) internal override onlyOwner {}
    modifier onlyPlayer() {
        require(msg.sender == player1 || msg.sender == player2);
        _;
    }
}
```

---

## 4. Bonnes Pratiques de Sécurité (5)

### 4.1 Checks-Effects-Interactions (CEI)

```solidity
// ✅ Vérifier → Modifier état → Interagir
function claimPrize() external {
    require(msg.sender == winner);          // CHECK
    require(!prizeClaimed);
    prizeClaimed = true;                     // EFFECT (avant l'envoi !)
    gameState = GameState.Finished;
    (bool ok, ) = payable(winner).call{value: prize}("");  // INTERACTION
    require(ok);
}
```

### 4.2 Pattern Commit-Reveal

```solidity
// Phase COMMIT : soumet le hash (secret)
function commitShips(bytes32 _hash) external {
    player.shipHash = _hash;
}

// Phase REVEAL : prouve les positions en fin de partie
function claimPrize(uint8[] calldata _pos, string calldata _salt) external {
    bytes32 computed = keccak256(abi.encodePacked(_pos, _salt));
    require(computed == player.shipHash, "Triche detectee");
}
```

### 4.3 Modifiers réutilisables

```solidity
modifier inState(GameState _expected) {
    require(gameState == _expected, "Etat invalide");
    _;
}
modifier onlyCurrentPlayer() {
    require(msg.sender == currentPlayer, "Pas votre tour");
    _;
}
// Combinaison :
function attack(uint8 x, uint8 y) external onlyCurrentPlayer inState(GameState.Playing) { ... }
```

### 4.4 Events pour la traçabilité

```solidity
event AttackMade(address indexed attacker, uint8 x, uint8 y);
event GameOver(address indexed winner);

function attack(uint8 x, uint8 y) external {
    // ... logique ...
    emit AttackMade(msg.sender, x, y);  // Le frontend écoute en temps réel
}
```

### 4.5 Pattern Proxy UUPS pour l'évolutivité

```solidity
contract GameV2 is Initializable, UUPSUpgradeable, OwnableUpgradeable {
    function initialize(address _p1, uint256 _bet) public initializer {
        __Ownable_init(msg.sender);  // Pas de constructor avec proxy
        player1.addr = _p1;
    }
    function _authorizeUpgrade(address) internal override onlyOwner {}
    // RÈGLE CRITIQUE : ne jamais changer l'ordre des variables existantes
    // Ajouter uniquement à la fin
}
```

---

## 5. IPFS et FileCoin

### IPFS avec Smart Contracts

**Avantages** :
- Stockage économique (vs ~20k gas/32 octets on-chain)
- Immutabilité via CID (hash du contenu)
- Décentralisation (pas de serveur central)
- Idéal pour métadonnées NFT (images, descriptions)

**Inconvénients** :
- Pas de garantie de disponibilité (besoin de pinning)
- Latence de résolution
- Pas de mise à jour (nouveau CID nécessaire)
- Pas de recherche

### FileCoin

**Avantages** :
- Disponibilité garantie (fournisseurs payés en FIL, pénalisés si perte)
- Preuves cryptographiques (Proof-of-Replication, Proof-of-Spacetime)
- Stockage long terme
- Coût prévisible

**Inconvénients** :
- Plus cher que IPFS pur
- Complexité (deals, portefeuilles FIL)
- Latence de déscellement
- Taille minimale ~1 Mo
- Écosystème moins mature

**Recommandation** : IPFS + Pinata pour les badges NFT. FileCoin pour archiver l'historique complet des parties.

---

## 6. DAO et AragonDAO

### Qu'est-ce qu'un DAO ?

Organisation gérée par smart contracts. Décisions par vote des membres.

**Avantages pour l'équipe projet** :
- Gouvernance transparente (décisions on-chain)
- Vote démocratique proportionnel aux tokens
- Trésorerie partagée contrôlée par vote
- Automatisation des propositions approuvées
- Inclusion mondiale
- Historique immuable

### Implémentation AragonDAO pour Battleship

**Scénario** : un groupe veut populariser Battleship avec un token de gouvernance et des NFTs.

**Architecture** :

1. **Token $BSHIP** (ERC20Votes) : 1 token = 1 vote
   - 40% trésorerie DAO
   - 30% récompenses de jeu
   - 20% équipe fondatrice (vesting 2 ans)
   - 10% airdrop premiers joueurs

2. **Trésorerie** : alimentée par % des mises, finance les tournois

3. **Propositions** : quorum 10%, vote 7 jours, exécution auto

4. **NFTs** : badges de jeu + gouvernance + tournoi + contribution

```solidity
// Token de gouvernance
contract BattleshipToken is ERC20, ERC20Votes, Ownable {
    constructor() ERC20("Battleship Governance", "BSHIP")
                  Ownable(msg.sender)
                  ERC20Permit("Battleship Governance") {
        _mint(msg.sender, 1_000_000 * 10**18);
    }
    function rewardPlayer(address _player, uint256 _amount) external onlyOwner {
        _mint(_player, _amount);
    }
}

// Gouvernance simplifiée
contract BattleshipGovernance {
    struct Proposal {
        string description;
        uint256 forVotes;
        uint256 againstVotes;
        uint256 deadline;
        bool executed;
    }
    function propose(string calldata _desc) external returns (uint256) {
        require(token.getVotes(msg.sender) >= quorum / 10);
        // Crée la proposition...
    }
    function vote(uint256 _id, bool _support) external {
        uint256 weight = token.getVotes(msg.sender);
        // Enregistre le vote pondéré...
    }
}
```
