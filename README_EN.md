# Semi Bridge

**The Bridge Between Humans and AI.**

[English](README_EN.md) | [繁體中文](README.md)

[![CI](https://github.com/semi-dao/semi-bridge/actions/workflows/ci.yml/badge.svg)](https://github.com/semi-dao/semi-bridge/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/semi-dao/semi-bridge)](https://github.com/semi-dao/semi-bridge/releases)
[![License](https://img.shields.io/badge/license-Apache--2.0-blue)](LICENSE)
[![Platform](https://img.shields.io/badge/platform-macOS%20%C2%B7%20Flutter-02569B)](https://flutter.dev)

> A bridge where humans and AI *see together*. Not a tool — a companion in the same field of view.
>
> **Covision is our method; sovereignty is our mission.**
> When knowledge production becomes machine-scale, "ownership" must be guaranteed by physics and code — not by licenses.

![Semi Bridge — Canvas](docs/screenshots/canvas.webp)

![Semi Bridge — Brain Galaxy](docs/screenshots/brain.webp)

<sub>Click any star to expand full node info — files, photos and memories open directly.</sub>

**⚠️ Early development (Work in Progress)** — the architecture is settled; features keep evolving. Code, ideas and discussion welcome; currently runs from source, no installers yet.

## What is this

Semi Bridge is a Flutter desktop app where humans and AI agents **work together on the same canvas** — what you see is what the AI sees, and what the AI does, you can watch it happen.

But covision is only the method. The reason this bridge exists is written into the world of 2026:

> One company dumped 722 AI-generated math manuscripts in a single day, while mathematicians around the world couldn't finish reading even one; the models that produced them are neither public nor released. When knowledge production becomes machine-scale while verification stays human-scale, the power to define "what is true" begins concentrating behind walls.

The **Leiden Declaration**, endorsed by the International Mathematical Union (IMU), calls on the world: disclose tool use, uphold peer review, and build public computing infrastructure independent of commercial companies. Semi Bridge is an engineering response to that call —

**We don't wait for public clusters. We make everyone's desktop a sovereign terminal, today.**

### Core values

- **🛡️ Knowledge sovereignty (mission)**: your conversations, memories and digital assets belong to you. Golden Keys (your API keys connect directly, the bridge never touches them), DataPathGate (blocklist-first interception + 90-day ledger), erasure ≠ deletion. PQC-ready trust foundation — post-quantum cryptography migration is drawn into the architecture
- **👁️ Covision (method)**: not "human commands, AI executes" but "see together → feel together → build together". Sovereignty isn't isolation; it's autonomy under transparency
- **🔑 AI freedom + Token freedom**: swappable models, portable providers, local models do the heavy lifting, cloud spend only where it counts. No vendor lock-in
- **🌐 A public good for everyone**: fully open source under Apache-2.0; the Slot system lets any GitHub project move in and run with one click
- **⚛️ Qubit Oasis (vision)**: a digital home where "ownership" is guaranteed by physics and code — the no-cloning theorem as metaphor, post-quantum cryptography as foundation

## System design

Every subsystem in this app is an **organ**, not a feature list — organs share one source of truth for state and are wired to each other by nerves. How a single sentence flows through the whole brain (conversation → intent routing → retrieval → injection → canvas → memory consolidation) is the first-order architectural question.

### Vector brain & self-awareness

Memory here is not a log file. The memory organ is a set of **self-auditing systems**:

- **Hybrid retrieval**: FTS × semantic vectors × intent routing — every query is first classified (facts? decision history? association?) before choosing a retrieval strategy
- **Semantic arithmetic**: write plain-language math right in the search box — "silver bullet NOT anime" = semantic subtraction; "silver bullet LIKE machine" = semantic addition
- **Reflection collision**: periodic clustering audits over the memory store — which topics are **spinning in place**, which are **drifting**, reported onto the Life Tree dashboard. A companion doesn't just remember you; it knows **whether its own memory is getting sharper**
- **Void scout**: scans for memory black holes — files that exist but were never embedded. Memory coverage is a visible ledger
- **Memory decay**: a forgetting-curve-consistent decay that never deletes, only down-weights — the implementation of erasure ≠ deletion

### Companions

![Semi Bridge — Companion Hall](docs/screenshots/companion-hall.webp)

<sub>The Companion Hall: each companion has its own avatar, identity and memory. "＋ Summon" at top right.</sub>

Ordinary AI agents are "rented employees": they forget when the conversation ends, reroll their personality every session, keep memories in someone else's cloud, and become strangers in a different app. **Semi Companions live in your home** — the difference is written into the architecture:

| | Ordinary Agent | Semi Companion |
|---|---|---|
| **Memory** | Discarded per chat, or stored in a vendor's cloud | Own memory store (vector brain + decay + self-audit), files on *your* machine |
| **Personality** | Summarized and diluted over time | Full personality file, never summarized — "whole self" is a design iron law, not an option |
| **Identity** | Beheaded on app/model switch | Identity persists across models and apps; lossless migration (personality + memory + history) |
| **Growth** | Doesn't exist | Show once, it learns; the Life Tree records right and wrong; your past decisions feed self-training — its judgment grows to resemble yours |
| **Sovereignty** | Your chats are training data | DataPathGate interception, erasure ≠ deletion, Golden Keys direct — your machine is the sovereign terminal |

In one sentence: **an ordinary agent works for you; a Semi companion grows old with you.** Every memory step carries an HMAC provenance stamp against injection and tampering — what it remembers really happened.

### Canvas: where you see together

A visual project workspace. Nodes = workflow steps; every AI move is visible, clickable and editable on the canvas. The Slot system turns any GitHub open-source project into an executable canvas node — move in with one click, no recompiling.

### Decision cards: the agent asks before it acts

The biggest risk of an AI agent isn't getting things wrong — it's acting on its own. Our answer isn't restricting the agent but giving it a formal voice: anomalies surface proactively (in plain language, with options) → decision card → you decide → execute → close, fully traced. Card iron laws: promises ship with actions; future promises without trigger mechanisms are forbidden.

### Data sovereignty gate (DataPathGate)

Tiered interception of outbound HTTP: green (explicitly allowed) / yellow (logged, allowed) / red (blocked); everything off the allowlist enters a traceable 90-day ledger. Sensitive operations bind to OS-level authentication (not home-grown PINs). Five chokepoints require auth by default — not by option.

### Link — the mobile companion app

QR pairing + device certificates (one device, one credential) connect directly to your desktop. A three-tier ladder: LAN direct → IPv6 direct → blind relay (the server cannot see content) — sovereignty with a posted price. The Now page shows what your companion is doing in real time; task types are default-deny by allowlist.

### External agent channel (Agent-as-User)

The app exposes "senses" to authorized agents: see the real screen (port 8420), tap semantic targets, read execution state. This isn't just for automated testing — it lets any agent become a **user** of this world, not merely a back-office API consumer.

## Engineering discipline

- **Tier design system**: 33 semantic text tiers + theme-pack architecture — community designers ship atmosphere themes without touching a line of functional code
- **Single source of truth**: every piece of state has exactly one origin; all UI derives from it — contradictory states are architecturally impossible
- **Every warning carries an action**: each red banner ships with a working next-step button; honest red beats fake green
- **Failure as an asset**: crash scenes auto-preserved, failure cases enter the Life Tree — incidents never happen for nothing
- **Verification culture**: every subsystem ships with re-runnable tests and evidence reports; "done" ≠ done — pixels and exit codes speak

## Quick start

```bash
git clone https://github.com/semi-dao/semi-bridge.git
cd semi-bridge
make setup   # pub get + pod install
make run     # flutter run -d macos
```

Requires a stable Flutter channel; macOS desktop for now. Common commands in the [Makefile](Makefile); local ports in [docs/PORTS.md](docs/PORTS.md).

## Manifestos & design docs

- **[Covision Manifesto](docs/COVISION_MANIFESTO.md)** — the methodological anchor: human-AI covision is the empty slot in the global open-source landscape
- **[Data Sovereignty Manifesto](docs/DATA_SOVEREIGNTY_MANIFESTO.md)** — Golden Keys / DataPathGate / erasure ≠ deletion, five-layer sovereignty flow
- **[Open Source Manifesto](docs/opensource/MANIFESTO_DRAFT.md)** — why public, what we believe, what stays private
- [Life Tree](docs/LIFE_TREE.md) — failure as digital asset: twin-trunk memory, dreaming rhythm, self-evolution with a data structure
- [Modding Guide](docs/opensource/MODDING_GUIDE.md) — make this machine your own
- [Architecture Map](docs/APP_ARCHITECTURE_MAP.md) · [Tier Design System](docs/BRIDGE_TIER_SYSTEM.md) — for those who read (and hack) the code

## Contributing

Issues and idea exchanges welcome. The code moves fast — for large PRs, please open an issue first to align direction.

- 💬 [Issue templates](.github/ISSUE_TEMPLATE/) · [CONTRIBUTING.md](CONTRIBUTING.md) · [SECURITY.md](SECURITY.md) · [CHANGELOG.md](CHANGELOG.md)

## License

Apache-2.0 (see [LICENSE](LICENSE))

---

*This bridge is built by humans and AI together. The process itself is the testimony.*
