# Multi-path networking plan

## Goal

One private room may contain clients that reach each other over the local
network, over Steam P2P/relay, and over a NAT-punched direct path at the same
time. Every peer pair chooses its own path, by measurement or by explicit user
choice, and the room keeps working when a path appears or disappears.

## Model

- **Control plane stays on Steam.** The private lobby still owns membership,
  room metadata, compatibility handshake, blocking and ownership handover.
  Nothing in this plan removes or bypasses those checks.
- **Data plane becomes per peer pair.** Each pair may hold up to three links:
  `lan`, `steam` and `nat`. Links are independent; a pair can hold all three.
- **Direct links are an upgrade, never a requirement.** Steam remains the
  fallback for every pair. If no direct link is ready, or a direct link stops
  answering, traffic goes back to Steam without dropping the peer.
- **Signalling reuses Steam.** Candidate endpoints and proofs travel as
  reliable lobby messages. No signalling server is introduced.
- **Public endpoints come from STUN.** A minimal binding request/response
  client discovers the reflexive endpoint of the shared UDP socket. If STUN is
  unreachable, the NAT path simply stays unavailable and the other two paths
  are unaffected.

## Direct link protocol

1. Both sides send a `link_offer` over Steam with their offer nonce, an HMAC
   proof over the room key, and up to eight candidates (local IPv4 addresses
   plus the STUN endpoints of the shared socket).
2. Each candidate becomes a link bound to one remote endpoint. Links whose
   remote address is private are `lan`; public addresses are `nat`.
3. While a link is punching it sends a `link_syn` every 150 ms for at most
   five seconds. The proof covers room, both identities, both offer nonces and
   the frame purpose, so a captured frame cannot be replayed into another
   attempt or another pair.
4. A valid `link_syn` proves the remote identity for that endpoint, so the
   receiver answers with `link_ack`. A validated acknowledgement marks the
   bidirectional link ready. A `link_syn`
   arriving from an endpoint that was not offered creates a reflexive `nat`
   link, which is how peers behind unpredictable NATs still connect.
5. Ready links carry unreliable frames only: `D` + 17-digit sender id + `U` +
   the session payload + a 32-byte HMAC-SHA256 tag. Directional keys derive
   from the room key, both identities and both offer nonces. Reliable control traffic keeps using Steam, so a lost
   direct packet can never lose a checkpoint, a shop barrier or a handover.
6. Every ready link runs its own authenticated ping/pong probe using a separate
   `P` frame marker and the same directional keys. Unauthenticated or tampered
   probes cannot change measured RTT. Cost is the same formula the
   Steam probe already uses, so the three paths are comparable.

## Selection

- `auto` (default) picks the cheapest measured path per pair and only switches
  when the current path is invalid or the candidate is better by a 12 ms
  margin. This stops flapping between two similar paths.
- `lan`, `steam` and `nat` pin one path. If the pinned path is not ready the
  pair falls back to Steam and reports `fallback`, so the room never breaks
  because of a preference.
- The lobby shows all three paths per player with the measured latency, and
  the player can pin a path for one peer or for the whole room.

## Abuse limits

- Direct frames are accepted only from a compatible room member whose proof
  matches the current offer pair.
- Offers are limited to eight candidates, punching to five seconds, and offer
  rounds to six attempts before a fifteen second backoff.
- Candidates that are not valid IPv4 unicast addresses are ignored.

## Mod compatibility

- Room admission still requires the same game version, loader version and Mod
  set. Mods that only change local presentation already work.
- Mods that own shared state register a sync channel through
  `session/netpotato_api.gd`. The room owner publishes channel state and clients
  apply it through the registered callback.
- Declared channels are part of the compatibility manifest, so two sides that
  expect different channels are refused before the run starts.

## Out of scope

- No dedicated server, no public room listing, no anti-cheat.
- No reliable traffic on direct links; that stays on Steam by design.
- Cross-device evidence for NAT punching, non-friend invites and eight player
  load is still required before any of it can be described as verified.
