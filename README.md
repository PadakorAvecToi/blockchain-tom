# ⚓ Battleship DApp

Bataille navale décentralisée sur Ethereum avec Pattern Proxy UUPS et NFT Badges.

## Structure

```
battleship-dapp/
├── contracts/
│   ├── BattleshipGame.sol       # Jeu (UUPS Proxy) - grille 3x3, 1 bateau 2 cases
│   ├── BattleshipFactory.sol    # Factory qui déploie les parties via proxy ERC1967
│   └── BattleshipBadges.sol     # NFT ERC721 badges (UUPS Proxy)
├── scripts/deploy.js            # Déploiement
├── test/BattleshipGame.test.js  # Tests
├── backend/server.js            # Matchmaking Node.js + WebSockets
├── frontend/src/App.jsx         # Interface React
├── hardhat.config.js
└── docs/DOCUMENTATION.md        # Doc complète (sécurité, vulnérabilités, DAO, IPFS...)
```

## Lancement (Windows) - 4 terminaux CMD

### Étape 0 : Installation (une seule fois)

```cmd
cd C:\chemin\vers\battleship-dapp
npm install
```

Puis créer le frontend React :
```cmd
cd frontend
npx create-react-app .
npm install ethers socket.io-client
```

⚠️ Après `create-react-app`, remplacer `frontend/src/App.js` par le contenu de `frontend/src/App.jsx`.

### Terminal 1 : Blockchain locale (laisser tourner)

```cmd
npx hardhat node
```

→ Affiche 20 comptes de test avec clés privées. Copier la 1ère clé privée.

### Terminal 2 : Déployer les contrats

```cmd
npx hardhat run scripts/deploy.js --network localhost
```

→ Affiche les adresses. **Copier l'adresse "factory"** et la coller dans
`frontend/src/App.jsx` ligne `FACTORY_ADDRESS = "..."`.

### Terminal 3 : Backend

```cmd
node backend/server.js
```

→ Affiche `🚀 Serveur Battleship sur http://localhost:3001`

### Terminal 4 : Frontend

```cmd
cd frontend
npm start
```

→ Ouvre `http://localhost:3000`

### MetaMask

1. Paramètres → Réseaux → Ajouter un réseau manuellement
   - Nom : Hardhat Local
   - URL RPC : `http://127.0.0.1:8545`
   - Chain ID : `31337`
   - Symbole : ETH
2. Importer un compte → Coller la clé privée du Terminal 1
3. Pour tester à 2 : ouvrir un 2ème navigateur (ou profil Chrome) avec un autre compte
