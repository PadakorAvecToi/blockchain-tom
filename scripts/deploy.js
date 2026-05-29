const { ethers, upgrades } = require("hardhat");
const fs = require("fs");

async function main() {
  const [deployer] = await ethers.getSigners();
  console.log("Deploiement avec:", deployer.address);

  // 1. Factory (déploie aussi l'implémentation du jeu)
  const Factory = await ethers.getContractFactory("BattleshipFactory");
  const factory = await Factory.deploy();
  await factory.waitForDeployment();
  console.log("Factory:", await factory.getAddress());
  console.log("Game Implementation:", await factory.gameImplementation());

  // 2. Badges (proxy UUPS)
  const Badges = await ethers.getContractFactory("BattleshipBadges");
  const badges = await upgrades.deployProxy(Badges, [], {
    initializer: "initialize",
    kind: "uups",
  });
  await badges.waitForDeployment();
  console.log("Badges Proxy:", await badges.getAddress());

  // 3. Sauvegarder les adresses
  const addresses = {
    factory: await factory.getAddress(),
    gameImplementation: await factory.gameImplementation(),
    badges: await badges.getAddress(),
    deployer: deployer.address,
    chainId: 31337,
  };
  fs.writeFileSync("deployed-addresses.json", JSON.stringify(addresses, null, 2));
  console.log("\n✅ Adresses sauvegardees dans deployed-addresses.json");
  console.log(JSON.stringify(addresses, null, 2));
}

main().then(() => process.exit(0)).catch((e) => { console.error(e); process.exit(1); });
