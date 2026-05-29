/**
 * Serveur de matchmaking - Node.js + Socket.IO
 *
 * RÔLE : Gère la rencontre des joueurs (partie non-web3).
 * La logique du jeu est 100% on-chain dans le smart contract.
 *
 * LANCEMENT : node backend/server.js
 */

const express = require("express");
const http = require("http");
const { Server } = require("socket.io");
const cors = require("cors");

const app = express();
app.use(cors());
app.use(express.json());

const server = http.createServer(app);
const io = new Server(server, {
  cors: { origin: "http://localhost:3000", methods: ["GET", "POST"] },
});

// État du serveur
const players = new Map();     // adresse → { pseudo, address, socketId, available }
const invitations = new Map(); // inviteId → { from, to, betAmount, timestamp }

io.on("connection", (socket) => {
  console.log(`+ Connexion: ${socket.id}`);

  // Enregistrement d'un joueur
  socket.on("register", ({ pseudo, address }) => {
    if (!pseudo || !address) return;
    players.set(address.toLowerCase(), {
      pseudo, address: address.toLowerCase(), socketId: socket.id, available: true,
    });
    console.log(`  Joueur: ${pseudo} (${address.slice(0, 8)}...)`);
    io.emit("playersUpdated", getAvailable());
  });

  // Invitation à jouer
  socket.on("invite", ({ from, to, betAmount }) => {
    const id = `${Date.now()}-${Math.random().toString(36).slice(2, 9)}`;
    invitations.set(id, { from: from.toLowerCase(), to: to.toLowerCase(), betAmount, timestamp: Date.now() });
    const target = players.get(to.toLowerCase());
    if (target) {
      io.to(target.socketId).emit("invitation", {
        inviteId: id, from: from.toLowerCase(),
        fromPseudo: players.get(from.toLowerCase())?.pseudo || "?",
        betAmount,
      });
    }
  });

  // Acceptation → notifie les 2 joueurs avec l'adresse du contrat
  socket.on("acceptInvite", ({ inviteId, gameContractAddress }) => {
    const inv = invitations.get(inviteId);
    if (!inv) return;
    const p1 = players.get(inv.from);
    const p2 = players.get(inv.to);
    if (p1) p1.available = false;
    if (p2) p2.available = false;

    const info = { gameContractAddress, player1: inv.from, player2: inv.to, betAmount: inv.betAmount };
    if (p1) io.to(p1.socketId).emit("gameStarting", info);
    if (p2) io.to(p2.socketId).emit("gameStarting", info);
    invitations.delete(inviteId);
    io.emit("playersUpdated", getAvailable());
  });

  // Refus
  socket.on("declineInvite", ({ inviteId }) => {
    const inv = invitations.get(inviteId);
    if (inv) {
      const sender = players.get(inv.from);
      if (sender) io.to(sender.socketId).emit("invitationDeclined", { inviteId });
      invitations.delete(inviteId);
    }
  });

  // Relai d'actions de jeu (notifications UI)
  socket.on("gameAction", ({ gameAddress, action, data }) => {
    socket.broadcast.emit("gameActionUpdate", { gameAddress, action, data });
  });

  // Déconnexion
  socket.on("disconnect", () => {
    for (const [addr, p] of players.entries()) {
      if (p.socketId === socket.id) {
        players.delete(addr);
        console.log(`- Deconnecte: ${p.pseudo}`);
        break;
      }
    }
    io.emit("playersUpdated", getAvailable());
  });
});

// API REST (fallback polling)
app.get("/api/players", (_, res) => res.json(getAvailable()));
app.get("/api/health", (_, res) => res.json({ status: "ok", players: players.size }));

function getAvailable() {
  return [...players.values()].filter(p => p.available).map(p => ({ pseudo: p.pseudo, address: p.address }));
}

const PORT = 3001;
server.listen(PORT, () => {
  console.log(`\n🚀 Serveur Battleship sur http://localhost:${PORT}`);
  console.log(`   WebSocket: ws://localhost:${PORT}\n`);
});
