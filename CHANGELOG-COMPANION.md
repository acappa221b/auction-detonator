# Auction Detonator Companion changelog

Tags: `companion-vX.Y.Z` (never `v*`, which publishes the addon).

## 0.21.0

- **The addon's new Opportunities screen.** The Companion picks, for each of your auction houses, the items that sell the most and are cheaper at one hour and dearer at another, week after week, and sends them to the game (updated every hour). The game shows when to buy, when to sell and the profit.
- **Item page: 13 weeks on the day and hour map.** When your auction house has more than 30 days of hourly prices, the map uses up to 13 weeks (a line says how many). The game gets the same 13 weeks for its map.
- The hour-by-hour charts work out faster.

## 0.20.0

- **Item page: hour by hour.** When is an item usually cheaper or pricier? A new part of the item page shows the hours of the day and the days of the week, with the weekly reset marked:
  - the cheapest hours (and, with the auction house prices, the hours with the least competition to post and the most buying), only when the pattern repeats week after week;
  - the hour of the day as a chart and a 24-hour clock;
  - the week hour by hour, with the past weeks and a typical week;
  - a day × hour map, also as a table;
  - the units that leave the auction house each hour;
  - the last 30 days (a click on a day opens its week).
- **Search: a "Hour by hour" view.** A switch next to the search box shows your items (on your lists, in your auctions, in your bags and banks) with the price now against the usual price of this hour, a small chart of the 24 hours with the cheapest hours, and how the price moves after the weekly reset. The items furthest below usual come first. Click an item for its hours.
- **Now against usual:** next to the price now, "▼ 11% below usual for Tue 20h" says if this is a good price for this hour.
- The hours are your PC's clock, or the realm's (as the game tells the addon). Blue is cheaper than usual, orange pricier, a purple dashed line is the weekly reset.

## 0.19.0 (2026-11-17)

- **Dashboard: what sells at your auction house.** A new map shows what is traded the most at the auction house of your server, by item type (Herb, Cloth, Potion...). The bigger the box, the more gold went through it in the last 7 days; green means its price went up, red that it went down. Click a box to see its busiest items, then an item to open its page.

## 0.18.9 (2026-11-16)

- **A "Phone app" button in the top bar.** It has two buttons: one for the iPhone app (App Store) and one for the Android app (Google Play). Sign in on the phone with the same Google account as the Companion. The iPhone link is no longer in "Support our team".

## 0.18.8 (2026-11-15)

- **Settings in four tabs.** General (theme, language, how the app starts and closes, the welcome steps), Game (the World of Warcraft folder and your characters), Sync (what the app read, the auction house prices mode, the community cloud) and Account and data (your account, the cloud copy, the local history, privacy). Before, everything was on one long page.
- **"Start with Windows" and "Keep running in the background" are in Settings > General only.** They left Alerts > Rules, which now has only the notification options.

## 0.18.7 (2026-11-15)

- **The app no longer breaks when you turn the PC off after you close it (Windows).** A new version used to install quietly when the app closed. If the PC went off in that moment, the install stopped halfway and the app was gone: you had to install it again. Now a downloaded version installs when you open the app (a notification tells you, and the app opens again by itself in a moment) or when you click restart. Nothing installs while the app closes. Thanks, Morwen!
- **Start with the computer is in Settings.** "Keep running in the background" and "Start with Windows" are now in Settings too (they were only in Alerts > Rules).
- **A start that fails says so.** If the app cannot start, it shows a message with the folder of its log file, and no longer stays running with no window.

## 0.18.6 (2026-11-13)

- **The Panel no longer shows a loss you did not have.** Two things from older addon versions stayed in your history and were counted: a click on "Train" that did nothing saved as a purchase, and the same auction house letter counted twice. The app now checks every purchase against the gold that really left that day, and leaves out a purchase no gold left for and a letter read twice. It applies to your whole history.
- **Alerts: two tabs.** "Alerts" opens first and shows what fired, with the unread count and "Mark as read". "Rules" has your rules (make one, turn one off, delete one) and when and where an alert shows: notifications, quiet hours, how many per hour, the background and startup options, and the notification test.

## 0.18.5 (2026-11-13)

- **Remove a character you deleted in the game.** Settings has a new Characters card: "Remove" takes a character out of every screen and every list of the app, and tells the addon to forget it at your next /reload, so the cloud copy does not bring it back. "Bring back" undoes it, and a character you play again comes back by itself. Its history stays in the app. Needs the addon v0.21.34-beta or newer for the game side.

## 0.18.4 (2026-11-12)

- **Professions: what you farmed costs nothing.** The cost of a crafted item you sold is now what you really paid for its materials. Ore you mined, herbs you picked, loot and quest rewards cost nothing, so bars from your own ore are all profit, whatever ore costs on the auction house today. Materials you bought cost what you paid, the oldest purchase first. A tag on each item says when it was farmed, and the cost cell shows what the materials would cost at today's prices. Thank you, Cmdr Clueless, for the report.

## 0.18.3 (2026-11-12)

- **The Panel's expenses were too high.** Three things counted gold twice, and all your history is counted again the right way when this version opens:
  - Gold you mailed to an alt showed as a postage expense of the same amount (the game gives the cost of a letter with the gold in it). Only the real postage is a cost.
  - Gold paid to a trainer could show once as the training and once as "other expenses", when the addon had filed that gold as mail gold.
  - With the addon v0.21.26-beta, a purchase the game refused is no longer saved as a purchase.

## 0.18.2 (2026-11-12)

- **Ready for the addon's smaller file.** The addon (v0.21.25-beta) now saves its price history as short text, so its file stays small. This version reads both the old and the new form: your scans, price days and sales come in as before.

## 0.18.1 (2026-11-11)

- **The auction house prices come through Cloudflare.** The Companion downloads them from the same fast copy that already brings the updates. Only signed-in accounts with the cloud on can read them, as before. If that copy does not answer, the Companion downloads them as before, so the prices never stop.

## 0.18.0 (2026-11-10)

- **The prices of the whole auction house, read every hour.** Our server now reads the full list of every WoW: Forever auction house from Blizzard's own data, about once an hour, and the Companion downloads the one you play in. You get a price for every item on sale, also the ones nobody scanned.
- **30 days of history for every item, in the game.** The Companion keeps every hourly reading and gives the game the price of every item in each of the last 720 hours. The addon (v0.21.19-beta or newer) shows it in its price chart. The game reads it at login and at /reload.
- **The history starts on 10 November 2026.** Blizzard's data has only the list of now, never the past, so the hourly readings exist from that day on; the hours before show the prices of your own scans.
- **Search and the item page show these prices** next to your own scans.
- The Companion finds your auction house from your latest scan: scan once in the game, then /reload or log out, and the prices come in a few minutes later. Until then, everything works as before.

## 0.17.1 (2026-11-10)

- **Each PC keeps its own cloud copy.** With two PCs, the one that saved last no longer writes over the copy of the other. Your account still comes to every PC you sign in on.

## 0.17.0 (2026-11-09)

- **Your account follows you to a new PC.** Sign in on the new PC: the Companion brings your account from the cloud copy, and after a /reload the game has your characters, alts, prices, lists and settings. Nothing already on that PC is replaced. A PC where you keep playing gets what changed on the other one the same way.

## 0.16.1 (2026-11-05)

- **WoW: Forever by realm type.** Next to the server at the top, pick every type or just PvE, PvP, RP or RP-PvP. Every screen then shows only those characters and their auction houses. The realms show by their type instead of the game's inner names.

## 0.16.0 (2026-11-04)

- **100% local mode.** When you pick "100% local" in the addon, the Companion opens without a sign-in and uses no online service: it only reads the scans on your PC. A "100% local" badge shows at the top, and Settings show the choice of each WoW account. Updates still come.
- **Shared mode** works as before: community prices every hour, alerts away from the auction house, the cloud copy and the phone.
- The log now says where each update download came from.

## 0.15.0 (2026-11-04)

- **Community prices for all your characters.** The Companion now gets the prices of every auction house your characters use, even before their first scan, and writes them for the addon right away.
- **TBC Anniversary and Classic Era community prices**, for each realm and faction.
- **New accounts count from day one.** Your scans help the community prices at once.
- **Faster, smaller updates.** Updates now come from a faster server. On Windows the Companion downloads only the parts of the installer that changed, and the addon update downloads only the files that changed.

## 0.14.0 (2026-11-03)

- **Everything is open to every account.** The cloud copy, the phone app, the community prices of the whole auction house and the Goblin Manager now work for everyone who signs in with Google.
- **Support our team** (the heart at the top) now has only the PayPal and Patreon buttons. A donation is voluntary and helps keep the project free. The iPhone app button is there too.

## 0.13.0 (2026-11-01)

- **The iPhone app:** Premium accounts get a "Get the iPhone app" button in the Premium window. It opens the App Store page.
- **Donate:** the Premium window has PayPal and Patreon buttons for every account. A donation is not the Premium subscription and turns nothing on: it only supports the project.
- **Community prices come from Premium accounts only.** The free Companion no longer sends your scans. A community price now needs at least 3 accounts, and it is the middle of their prices, so one account can no longer move it.
- **Safer sign-in and updates.** A broken answer to the Google sign-in page no longer stops the sign-in. The update is checked again just before it installs. Your sign-in files can be read only by your Windows or Linux user.
- **Safer files for the game.** The prices and lists the Companion writes for the addon can no longer carry text that the game would read as code.

## 0.12.1 (2026-11-01)

- **Disenchant: where to disenchant in the addon.** The screen now says that every disenchant shows here, both the ones you do by hand and the ones you do in the Goblin Workshop. It also says how to open the Workshop: the Workshop button on the addon's panel next to the Enchanting window, the addon's minimap icon menu, or /adeto de. The empty screen no longer points to the old ATP tab.

## 0.12.0 (2026-10-29)

- **Every WoW install of your PC:** the Companion now finds the addon's games in every World of Warcraft install it can see (the folder in Settings, the Battle.net one, and the usual folders of each drive), so a Classic Era install on another drive is found too.
- **Compatible games on this PC:** the Updates screen lists each WoW: Forever, TBC Anniversary and Classic Era folder, what it holds (not installed, an older copy, up to date) and its own Install or Update button.
- A folder removed in Settings shows in that list too: its button installs the addon there and brings the folder back.

## 0.11.0 (2026-10-29)

- **The addon goes into every game it works in:** when a new Auction Detonator version is out, the Companion installs it in each WoW: Forever, TBC Anniversary and Classic Era folder you have, also where the addon is not installed yet. A folder you removed in Settings and the test realms (PTR, beta) are never touched.
- It checks a few seconds after it opens, and every 6 hours.
- A version that does not work in a game never goes into that game's folder.

## 0.10.0 (2026-10-29)

- **Classic Era too:** the Companion reads your Auction Detonator file of WoW Classic Era (the _classic_era_ folder, with its Hardcore and Season of Discovery realms) as well as WoW: Forever's and TBC Anniversary's.
- **Pick at the top:** Forever, TBC Anniversary or Classic Era; in TBC and Classic Era, then the realm (or every realm).
- The Classic Era copy of the addon is never replaced by the WoW: Forever release. The community prices stay WoW: Forever's.

## 0.9.0 (2026-10-29)

- **TBC Anniversary instead of Retail:** the Retail support of 0.8.0 is gone. The Companion reads your Auction Detonator file of TBC Anniversary (the _anniversary_ folder) as well as WoW: Forever's.
- **Pick at the top:** the game, Forever or TBC Anniversary; in TBC, then the realm (or every realm).
- The TBC copy of the addon is never replaced by the WoW: Forever release. The community prices stay WoW: Forever's.

## 0.8.0 (2026-10-27)

- **Retail too:** the Companion reads your Auction Detonator file of Retail (the _retail_ folder) as well as WoW: Forever's. Your data stays on your PC, as before.
- **Pick at the top:** first the game, Forever or Retail; in Retail, then the realm (or every realm). Every screen shows only those characters and their auction house.
- It keeps the addon up to date in Retail too, when it is installed there. The PTR (test realm) folder is still ignored.
- The community prices stay WoW: Forever's: Retail prices are not shared.

## 0.7.4 (2026-10-26)

- **Auction Detonator Companion everywhere:** the program, its installer and its name in the Task Manager. Your data, settings and sign-in move to the new name by themselves.
- On Linux the app may ask you to sign in once more.

## 0.7.3 (2026-10-26)

- **New name: Auction Detonator Companion**, with the orange torpedo icon.
- Works with the renamed addon (the AuctionDetonator folder): it reads the new file, installs and updates the new folder, and removes the folders of the old name.

## 0.7.2 (2026-10-26)

- **WoW: Forever only:** the Companion reads the official _forever_ folder (for example D:\World of Warcraft\_forever_) and the top bar shows Forever. Old beta folders are ignored.

## 0.7.1 (2026-10-25)

- **Premium on the phone:** the Companion now sends your Premium results to the phone app too, so it shows the same screens and tells you about new alerts.
- Small fixes to the texts.

## 0.7.0 (2026-10-25)

- **The Companion is free and local:** every screen works with your own data (your scans, sales, inventory, mail and alerts), right on your PC. Your scans still help the community when you /reload or close the game.
- **Premium (US$ 3/month), from the new "Support our team" button at the top:** your data saved in the cloud, access from anywhere, the iOS and Android app, the whole auction house updated every hour even when you are not in the game, and the Goblin Manager. Payment by Stripe in your browser; cancel any time from the same button.
- The Goblin Manager is now part of Premium.

## 0.6.2 (2026-10-24)

- **Free for everyone:** every screen, every alert and the cloud copy, with nothing to pay and no countdown.

## 0.6.1 (2026-10-24)

- **The Companion on Linux:** a new AppImage (Ubuntu, Fedora, Steam Deck and most others) next to the Windows installer, on the website and in every update. It finds WoW: Forever under Wine, Lutris, Bottles and Steam, updates itself, can start with the computer, and its texts say Linux instead of Windows.

## 0.6.0 (2026-10-24)

- **New Goblin Manager screen**, right after the Dashboard, with three tabs: **Today** (where you can earn the most with your bags and bank, in order of gold: repost, post, buy, craft), **Alerts** and **Summary** (what happened to your auctions yesterday).
- **18 new alerts** in two columns: **Quality of life** (gold waiting in the mail, auctions ending, cooldowns ready, a daily summary and a weekly goal) and **Money** (cheap items to buy, ways to sell better and crafts with a profit, with the whole community's prices). Each alert has its own switch, filters and a Windows notification; the old alerts get their switch there too. Profits already take the auction house cut, and buy alerts only use prices from the last 30 minutes.
- **Community prices almost live:** your scans go up right after /reload, and while the window is open the community prices come every minute (every 10 minutes when the app is minimized or in the tray).
- **What Auction Detonator costs us:** a new card at the bottom of the Dashboard shows what the servers, the store accounts and the tools cost the team this month.
- **No internet for a few days?** The screens keep working with your own data.
- **New torpedo logo** in the window, the Updates screen and the app icon.

## 0.5.4 (2026-10-23)

- **Your whole history on the phone:** the Companion now sends every gold move it keeps (not only the addon's 30 days) and the daily prices of the items you traded to your private cloud folder. The phone app joins it with the addon's days, so its Transactions and Reports show everything. It goes up at most every 10 minutes, only when something changed, with the Cloud copy option on and while your plan lasts.
- **Admin (team only):** the website's visits and clicks.

## 0.5.3 (2026-10-22)

- **Your whole history stays here:** the addon now keeps 30 days; the Companion keeps every day it reads, now also your daily net worth and the Sniper's book.
- **The plan is checked at once:** when a trial or a paid month ends, the app locks right away (not hours later). Without a plan, no Windows alerts and no cloud copy.
- **Cloud copy:** it opens only while your plan lasts. After a check, the app picks up the change by itself.

## 0.5.2 (2026-10-21)

- **Admin (team only):** every user in one list with a filter by e-mail. Pick an account and give it X free days (added on top of what it has) or make it lifetime, with no charge.

## 0.5.1 (2026-10-20)

- **Admin screen for the Auction Detonator team:** find an account by e-mail, see its installs, cloud backups and help requests, and fix it from inside the app (free forever, a license until a date, 7 new days, release the characters, close a request). Only the team's e-mails see it, and the server checks every call.

## 0.5.0 (2026-10-20)

- **Updates screen**, like the CurseForge app: the addon and the Companion side by side, a number on the menu when something is waiting, and "Update addon", "Update Companion" or "Update all". The addon goes into the right WoW: Forever folder (also one that has no addon yet). After an addon update, a window reminds you to type /reload in the game.
- **Sync is now part of Settings.**
- **Pick the language at the top of the window**, next to the server.
- **Settings:** remove a game folder you do not want (the game files are not touched; you can bring it back). Themes are Dark and Light.
- **Community prices and the data addon are always on.** Sending your scans still needs the option in the addon.
- Diagnostics is now for the Auction Detonator team only.

## 0.4.0 (2026-10-20)

- **Sign in with Google to open the app.** New accounts get 7 free days. The addon stays free forever.
- **Pick your server at the top:** Forever or Forever Beta. Characters of other games never show.
- **First run works with the game open.** Each step (WoW folder, addon, first file) turns green by itself, and every screen updates seconds after a /reload.
- **Welcome steps** after the first sign-in.
- **New Inventory:** one big list of everything your alts can sell (bags, bank, mail, auctions and the gold in the mail) at the AH price, a filter per character and the total at the bottom. Soulbound items stay out.
- **Item colors and tooltips** like the game's, with the AH price and how many you own.
- **Lists** go into the game: the Sniper and Invest show every item of a list on sale, and the Alerts tab turns a list into alerts.
- **Cloud copy:** a private copy of your addon files. On a new PC, sign in and your characters are back.
- **The addon updates by itself** in WoW: Forever.
- **Community prices are on by default**, even before your first scan.
- **8 languages**, like the addon. A new install starts in your Windows language.
- **Ask for help** from the app (for example, to move your characters to another e-mail).

## 0.3.0 (2026-10-20)

The big one: every screen of the app is here.

- **Dashboard:** income, expenses and profit of any period and character, against the period before, with a chart. Every number opens its transactions.
- **Transactions and Reports:** every gold move with its category and confidence; rules; reports by item, category, character, day or month; CSV.
- **Professions:** the gold made by crafting, the materials' cost, the margin, what pays to craft now, skills, cooldowns and queue.
- **Inventory:** what every character owns (bags, bank, account bank, guild bank, auctions, mail) with the age of each part.
- **Disenchant:** every disenchant, bought or found, the materials, what they sold for and the real profit.
- **Search and item page:** every item the auction house showed you, the price now and its source, the typical price, sales per day, and a price history chart with zoom. Bait listings never top the list.
- **Auctions:** your auctions and what happened to each one (sold, expired, cancelled only from the auction mail; undercut when someone lists cheaper).
- **Alerts:** prices, sales, expired and undercut auctions, mail about to expire; Windows notifications that never flood, quiet hours, tray.
- **Fixes old addon data:** material sales the addon saved as minus the auction cut, and purchases saved as 1 copper each, are repaired or marked unknown (update the addon to 0.9.3).
- **Updates by itself:** the app looks for a new version, downloads it and installs it when you restart or close it.
- Keyboard shortcuts (F1 shows them), a privacy summary in Settings, and the file is read in the background (the window never waits).

## 0.2.1 (2026-10-19)

- **Finds the WoW folder by itself:** from the Battle.net install path, or any usual folder on any drive. You can also pick any folder inside the game (like `_classic_beta_`): the app finds the install.
- **WoW: Forever only:** Settings lists every game folder and which one is WoW: Forever (by its version). The files of other games are never read.

## 0.2.0 (2026-10-19)

First public test build (alpha) of the desktop app for Windows.

- **Sync:** the app watches the addon's files and reads them each time the game writes them (/reload, character change, logout). Reading the same file again adds nothing.
- Keeps the full history of your sales, purchases, news, disenchants and prices (the addon keeps 30 to 60 days).
- Writes the small data addon AuctionDetonatorData: it tells the addon what the app has read, and brings community prices into the game.
- **Community prices (off by default):** download them, and send the prices of your scans (only when it is on in the app AND in the addon). Prices only: no names, gold, inventory or characters. Uploads wait in a queue and are retried; nothing is lost without network.
- **Sign in with Google** (in your browser; the app never sees your password), or stay anonymous.
- Screens: Dashboard, Sync, Settings (WoW folder, theme, language, community options) and Diagnostics. The other screens show what comes next.
- Your data stays on your PC: `%APPDATA%\Auction Detonator Companion`. Logs are kept 14 days, with secrets hidden.
- The app never touches the game: it only reads the addon's saved files.

Note: the full link (outbox, scan log, sharing your scans) needs the next addon version. With the addon you have now, the app already reads your history.

The installer is not signed yet: Windows SmartScreen may warn. Click "More info", then "Run anyway".
