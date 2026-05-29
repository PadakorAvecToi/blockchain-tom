const { expect } = require("chai");
const { ethers, upgrades } = require("hardhat");

describe("BattleshipGame", function () {
  let factory, game;
  let owner, player1, player2, outsider;
  const BET = ethers.parseEther("0.1");

  // Grille 3x3 :  0|1|2 / 3|4|5 / 6|7|8
  const P1_POS = [0, 1]; // Horizontal haut-gauche
  const P2_POS = [3, 6]; // Vertical gauche
  const P1_SALT = "SEL_P1_ABC123";
  const P2_SALT = "SEL_P2_XYZ789";

  function hash(positions, salt) {
    return ethers.keccak256(ethers.solidityPacked(["uint8[]", "string"], [positions, salt]));
  }

  beforeEach(async function () {
    [owner, player1, player2, outsider] = await ethers.getSigners();
    const F = await ethers.getContractFactory("BattleshipFactory");
    factory = await F.deploy();
    await factory.waitForDeployment();

    const tx = await factory.connect(player1).createGame(BET);
    const receipt = await tx.wait();
    const evt = receipt.logs.find(l => {
      try { return factory.interface.parseLog(l)?.name === "GameCreated"; } catch { return false; }
    });
    const addr = factory.interface.parseLog(evt).args.gameProxy;
    game = await ethers.getContractAt("BattleshipGame", addr);
  });

  describe("Init", function () {
    it("initialise correctement via proxy", async function () {
      const s = await game.getGameState();
      expect(s.state).to.equal(0);
      expect(s.p1).to.equal(player1.address);
      expect(s.bet).to.equal(BET);
    });

    it("empeche la double initialisation", async function () {
      await expect(game.initialize(outsider.address, BET)).to.be.reverted;
    });
  });

  describe("Rejoindre", function () {
    it("player2 rejoint avec la bonne mise", async function () {
      await game.connect(player1).depositBet({ value: BET });
      await expect(game.connect(player2).joinGame({ value: BET }))
        .to.emit(game, "PlayerJoined");
      expect((await game.getGameState()).state).to.equal(1);
    });

    it("refuse une mise incorrecte", async function () {
      await game.connect(player1).depositBet({ value: BET });
      await expect(game.connect(player2).joinGame({ value: ethers.parseEther("0.05") }))
        .to.be.revertedWith("Mise incorrecte");
    });
  });

  describe("Commit bateaux", function () {
    beforeEach(async function () {
      await game.connect(player1).depositBet({ value: BET });
      await game.connect(player2).joinGame({ value: BET });
    });

    it("demarre la partie quand les deux ont commit", async function () {
      await game.connect(player1).commitShips(hash(P1_POS, P1_SALT));
      await expect(game.connect(player2).commitShips(hash(P2_POS, P2_SALT)))
        .to.emit(game, "GameStarted");
      const s = await game.getGameState();
      expect(s.state).to.equal(2);
      expect(s.current).to.equal(player2.address); // invité joue en premier
    });
  });

  describe("Jeu", function () {
    beforeEach(async function () {
      await game.connect(player1).depositBet({ value: BET });
      await game.connect(player2).joinGame({ value: BET });
      await game.connect(player1).commitShips(hash(P1_POS, P1_SALT));
      await game.connect(player2).commitShips(hash(P2_POS, P2_SALT));
    });

    it("attaque -> manque -> changement de tour", async function () {
      await game.connect(player2).attack(2, 2);
      await game.connect(player1).resolveAttack(1); // Miss
      expect((await game.getGameState()).current).to.equal(player1.address);
    });

    it("attaque -> touche -> meme joueur rejoue", async function () {
      await game.connect(player2).attack(0, 0);
      await game.connect(player1).resolveAttack(2); // Hit
      expect((await game.getGameState()).current).to.equal(player2.address);
    });

    it("coule le bateau -> fin de partie", async function () {
      await game.connect(player2).attack(0, 0);
      await game.connect(player1).resolveAttack(2); // Hit
      await game.connect(player2).attack(1, 0);
      await expect(game.connect(player1).resolveAttack(3)) // Sunk
        .to.emit(game, "GameOver").withArgs(player2.address);
      expect((await game.getGameState()).state).to.equal(3);
    });

    it("refuse attaque hors grille", async function () {
      await expect(game.connect(player2).attack(3, 0)).to.be.revertedWith("Hors grille");
    });

    it("refuse si pas son tour", async function () {
      await expect(game.connect(player1).attack(0, 0)).to.be.revertedWith("Pas votre tour");
    });
  });

  describe("Gains", function () {
    beforeEach(async function () {
      await game.connect(player1).depositBet({ value: BET });
      await game.connect(player2).joinGame({ value: BET });
      await game.connect(player1).commitShips(hash(P1_POS, P1_SALT));
      await game.connect(player2).commitShips(hash(P2_POS, P2_SALT));
      await game.connect(player2).attack(0, 0);
      await game.connect(player1).resolveAttack(2);
      await game.connect(player2).attack(1, 0);
      await game.connect(player1).resolveAttack(3); // GameOver
    });

    it("gagnant reclame avec le bon hash", async function () {
      await expect(game.connect(player2).claimPrize(P2_POS, P2_SALT))
        .to.emit(game, "PrizeClaimed");
    });

    it("refuse un mauvais sel (anti-triche)", async function () {
      await expect(game.connect(player2).claimPrize(P2_POS, "FAUX"))
        .to.be.revertedWith("Hash invalide: triche detectee");
    });

    it("refuse le perdant", async function () {
      await expect(game.connect(player1).claimPrize(P1_POS, P1_SALT))
        .to.be.revertedWith("Seul le gagnant");
    });
  });

  describe("Inactivite", function () {
    beforeEach(async function () {
      await game.connect(player1).depositBet({ value: BET });
      await game.connect(player2).joinGame({ value: BET });
      await game.connect(player1).commitShips(hash(P1_POS, P1_SALT));
      await game.connect(player2).commitShips(hash(P2_POS, P2_SALT));
    });

    it("victoire apres timeout", async function () {
      for (let i = 0; i < 31; i++) await ethers.provider.send("evm_mine", []);
      await expect(game.connect(player1).claimInactivity())
        .to.emit(game, "GameOver").withArgs(player1.address);
    });

    it("refuse avant le delai", async function () {
      await expect(game.connect(player1).claimInactivity())
        .to.be.revertedWith("Delai non ecoule");
    });
  });

  describe("Badges NFT", function () {
    let badges;
    beforeEach(async function () {
      const B = await ethers.getContractFactory("BattleshipBadges");
      badges = await upgrades.deployProxy(B, [], { initializer: "initialize", kind: "uups" });
      await badges.waitForDeployment();
    });

    it("init correcte", async function () {
      expect(await badges.name()).to.equal("Battleship Badges");
      expect(await badges.symbol()).to.equal("BSHIP");
    });

    it("mint par minter autorise", async function () {
      await badges.addMinter(owner.address);
      await expect(badges.mintBadge(player1.address, 0, ethers.ZeroAddress, "ipfs://b1"))
        .to.emit(badges, "BadgeMinted");
      expect(await badges.balanceOf(player1.address)).to.equal(1);
    });

    it("refuse mint par non-minter", async function () {
      await expect(badges.connect(outsider).mintBadge(player1.address, 0, ethers.ZeroAddress, "ipfs://b1"))
        .to.be.revertedWith("Non autorise");
    });

    it("badges auto apres 10 victoires", async function () {
      await badges.addMinter(owner.address);
      for (let i = 0; i < 10; i++) {
        await badges.recordVictory(player1.address, ethers.ZeroAddress, false, false);
      }
      expect(await badges.hasBadge(player1.address, 0)).to.be.true;
      expect(await badges.hasBadge(player1.address, 1)).to.be.true;
    });
  });
});
