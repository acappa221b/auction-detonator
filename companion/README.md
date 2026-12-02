# Auction Detonator Companion

Desktop app for Windows that works with the Auction Detonator addon (the addon is free).

It reads only the files that the addon saves (`WTF\Account\<account>\SavedVariables\AuctionDetonator.lua`).
It never reads game memory, never touches the game process, and never does anything in the game for you.
The game writes these files on `/reload`, on character change and on logout.

Status: 0.3.0 alpha (phases 1 to 7: sync, accounting, professions, inventory, disenchant, auction house, alerts). Plan: `docs/COMPANION-FASE0.md`. Privacy: `docs/PRIVACY.md`. Security review: `docs/COMPANION-SEGURANCA.md`.

## Install

Download `AuctionDetonator-Companion-Setup-<version>.exe` from the GitHub Releases page (tags `companion-v*`) and run it.
The installer is not signed yet: Windows SmartScreen may warn ("More info" > "Run anyway").

## Run it

From the repository root:

```bash
npm install
```

```bash
node node_modules/electron/install.js
```

```bash
npm run dev
```

## Build the installer

The cloud keys go in `companion/.env.local` (see `companion/.env.example`; git ignores it).

```bash
npm run dist --workspace companion
```

The installer lands in `companion/release/`.

## Release

1. Set the version in `companion/package.json` and write its section in `CHANGELOG-COMPANION.md`.
2. Push an annotated tag `companion-v<version>`. The workflow `companion-release.yml` checks everything, builds the installer with the repository secrets and makes the GitHub Release.

## Check it

```bash
npm run check
```

This runs lint, typecheck, tests and build.

## Where it keeps data

- Database and settings: `%APPDATA%\Auction Detonator Companion\` (the folder keeps its old name, so an update finds your data; `src/main/identity.ts`)
- Logs (14 days): `%APPDATA%\Auction Detonator Companion\logs\`

## License

GPL-3.0, like the addon.
