# Auction Detonator

An auction house addon for **World of Warcraft: Forever**, **TBC Anniversary** and **Classic Era**
(with Hardcore and Season of Discovery), and its desktop app, the **Auction Detonator Companion**.

- Website: https://auctiondetonator.com.br
- Download the addon: https://www.curseforge.com/wow/addons/auction-detonator
- The Companion (Windows and Linux) downloads from the website.

This repository is a copy of the source code of the addon and the Companion. It is updated when a new
version comes out. The history of the work is not here.

## What is here

| Folder | What it is |
|---|---|
| `AuctionDetonator/` | The addon (Lua). One TOC for each game. |
| `companion/` | The Companion desktop app (Electron, TypeScript, React). |
| `packages/shared/` | Shared code of the Companion: the reader of the addon file, prices, accounting (TypeScript). |
| `tools/` | The fake game client for tests, the data generators and the performance tools. |
| `assets/` | The brand art. |

The server (Firebase), the website and the phone app are not in this repository.

## Test the addon (no game needed)

```bash
luacheck AuctionDetonator
luajit tools/fake-client.lua AuctionDetonator enUS
APEDO_GAME=tbc luajit tools/fake-client.lua AuctionDetonator enUS
APEDO_GAME=era luajit tools/fake-client.lua AuctionDetonator enUS
```

The fake client loads the addon like the game does and ends with `ALL OK`.

To use the addon in the game, copy the `AuctionDetonator/` folder to
`World of Warcraft\_forever_\Interface\AddOns\`.

## Build the Companion

You need Node.js 24 or newer.

```bash
npm install
node node_modules/electron/install.js
npm run check
npm run dev
```

`npm run check` runs the lint, the type check, the tests and the build.

The cloud features need the project's keys in `companion/.env.local` (see `companion/.env.example`).
These keys are not in this repository. Without them, the cloud features do not work.

## License

GPL-3.0. See `LICENSE`.

The vendor list and the Classic Era and TBC disenchant tables come from the CMaNGOS databases
(classic-db and tbc-db, GPL-3.0). The Inter font uses the SIL Open Font License 1.1
(`AuctionDetonator/Media/Fonts/Inter-LICENSE.txt`).

World of Warcraft is a trademark of Blizzard Entertainment. This project is not made by or
supported by Blizzard Entertainment.
