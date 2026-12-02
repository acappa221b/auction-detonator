# Auction Detonator changelog (the addon)

## v0.21.58-beta

- **New screen: Opportunities.** Items that are cheaper at one hour of the day and dearer at another, week after week, and that sell a lot. Each row says when to buy (blue) and when to sell (orange), the usual price at those hours, the swing, the profit of one unit after the auction house cut and the deposit, how many units leave the auction house a day, and in how many weeks the hours were the same. Click a row to open the item in Buy, with its chart and hours. You can turn the screen off in the Feature Toggle. The list needs the hour-by-hour prices of your auction house.
- **Charts: 13 weeks on the week's map.** When your auction house has more than 30 days of hourly prices, the 7 x 24 map uses up to 13 weeks. The title says how many weeks, and each square says in how many weeks it was read.

## v0.21.57-beta

- **Charts: hour by hour.** With hourly prices for an item, the chart has a new style, **Hours**: 24 bars that show at what time of the day the item is usually cheaper (blue) or dearer (orange) than usual, and where "now" is. On the Buy page it can be a 7 x 24 map, one row per day of the week, the reset day in purple.
- **Charts: the week, hour by hour.** A new range, **7d·h**: the last 7 days hour by hour, with the days of the week and the weekly reset marked. Use ◀ ▶ (or Shift + mouse wheel) to go back week by week.
- **Charts: the weekly reset.** The 7, 14 and 30 day charts mark each weekly reset with a purple dashed line. When most weeks agree, the legend says what the reset usually does to the price, for example "Reset +11% (3/4)".
- **Charts: new colors.** Blue is under the usual price, orange is over it. The legend of Classic and Candle now says "over average" and "under average".
- **Buy: when to buy, when to post.** Two small cards next to the chart styles give the cheapest and the dearest hours of the day. A new column, **vs hour**, says how the price now compares with the usual price at this hour.
- **Sell: the dearest hour.** A line under the market price gives the hours when the item usually sells dearest.
- **Tooltip: two lines at most.** When an item has a steady pattern, the tooltip gives its cheapest and dearest hours and what the weekly reset does. You can turn these lines off in the options (Feature Toggle).
- Hours and patterns only show when the pattern repeats week after week. If not, the chart says why.
- **Profitable recipes: the price column says whose price it is.** With "Sell at: Vendor", the column showed the auction house price next to a vendor profit, so the numbers did not add up (thanks Cmdr Clueless). Now the column shows the price of the same way as the profit, and its title says which: "AH price now", "NPC price" or "Disenchant value" when one way is on, "Price at best exit" when more are (each row then shows the price of its Best exit). The vendor price is in yellow and the disenchant value in blue.

## v0.21.55-beta

- **Sell: no more "a vendor pays more" on an item that is on sale for much more.** With an item on sale far over what it used to sell for (Plans: Frostguard at 47g 88s 88c, sold for about 2g before), the red line said "The market is under the vendor price. A vendor pays more": the addon set those listings aside as too high and compared the old 2g with the vendor. Now that line is about what is on sale now. Here you get the other warning instead: the cheapest on sale is far above what it usually sells for. Post my bags no longer marks such an item as "vendor" either.
- **Charts: a long price no longer runs over the border.** A price with gold, silver and copper (47g 88s 88c) was wider than the price column on the left of the chart and left the box, in Selling ATM and in Classic and Candle too. The column is now as wide as its widest price, and the bars and the lines start after it. On a chart too narrow for that, the prices in the column go short (two units).

## v0.21.54-beta

- **Shift+click links an item in the chat.** In the addon's windows an item could not be linked. Now, while you are typing a chat message, Shift + left click on an item puts its link in the message, as in the game's own bags and auction house. It works in every list of the addon (Buy, the Sniper, Post my bags, Auctions, Professions, the Workshop, the mail...) and on the item icons. An item with a random bonus links with that bonus when the addon knows it. With no chat box open, the click does what it always did.

## v0.21.53-beta

- **Gold Farm Tracker: Reset now resets.** With no session going on, the window shows your last session, and Reset did nothing there: the old numbers stayed on screen. Now Reset always puts the page back to zero. A session going on is thrown away, as before (it asks first); with none going on it just clears the page, and the last session stays in the history.
- **Gold Farm Tracker: the stopwatch is always there.** It showed only while a session was going on. Now it is always next to the state: running while you farm, 0:00 while it waits for your first loot (the window says so), and the time of your last session after it ends.
- **Gold Farm Tracker: Pause really pauses.** Pause used to end the session. Now it stops the stopwatch and the counting, and the session waits: Resume goes on with the same session from where the stopwatch stopped. So the time on the stopwatch is the time you were really farming. A paused session never ends by itself after 5 minutes (it waits up to 6 hours); End while paused keeps it with the time on the stopwatch.

## v0.21.52-beta

- **Post my bags: lock the items you never sell.** Right-click an item in the list and pick "Never sell this item (lock)". It leaves the list at once and no scan brings it back. A "Locked" button over the list shows the locked items in your bags: click one to unlock it. It is the same "Never sell" shelf of the Sell tab, so an item hidden there is locked here too.
- **Goblin Workshop: a recipe you have not learned no longer says "alt".** The level route puts in the Workshop the trainer recipes you will learn on the way. They showed as "alt", with "Another character knows this recipe", even when no character of yours knew them. Now such a recipe says "learn", and its tooltip says where: the trainer and the skill it asks for, or the vendor that sells the pattern. "alt" shows only when another character of yours really knows the recipe, with that character's name after the recipe's.
- **Who teaches a recipe, and where.** "Learn at the trainer" did not say which trainer. Every profession trainer you open is now remembered (who it is and where it stands), and a recipe to learn says so: "Learn it from Ainethil (Darnassus - Craftsmen's Terrace), at skill 90". Open your trainer once after this update. A recipe your trainer does not have no longer says "trainer": it says that a higher trainer, another trainer or a quest teaches it. The Lesser Discolored Healing Potion names its hidden trainer (Odd Child in Westfall, Apothecary Renferrel in Silverpine Forest; from player guides, not confirmed in the game).
- **Level up: the whole route to the Workshop in one click.** A new button under Buy, "Send the route to the Workshop": every recipe of the route goes to the Goblin Workshop with the crafts the route makes of it, no question per recipe, and the Workshop opens. Sending again replaces the route sent before, it never doubles it.

## v0.21.51-beta

- **Gold Farm Tracker: valuable loot alert.** When one drop is worth 5 gold or more, a notice shows at the top of the screen with a sound. Click the notice to open the tracker. The "Alert" button in the tracker changes the amount, or turns it off.
- **Dungeons get their own session.** Enter a dungeon or a raid and your open-world session waits. The run is counted on its own and goes to the history marked as a dungeon. Leave and the world session goes on. Releasing your spirit and running back keeps the same run.
- **Instances per hour.** The tracker counts the new instances your account enters, for the game's limit of 5 an hour, and tells you when the next one is allowed. Going back into the same one does not count; after a reset it does. You see it on the tracker and in the minimap button tooltip.
- **New: Zones page.** Your farm history by zone: sessions, time, total and gold per hour, the best places first. Hover a zone to see its best session and its best items.

## v0.21.50-beta

- **Gold Farm Tracker: sessions start and end by themselves.** No need to press Start: the first loot worth gold starts a session, and 5 minutes without loot worth gold ends it (those 5 minutes do not count in your gold per hour). It always counts, live.
- **New: farm history.** Every finished session is kept on your PC, in the addon's saved file: the zone (dungeons are marked), when it started, how long it took, the total and the gold per hour. Hover a session to see its best items. Totals for the last 7 days and for all sessions are at the bottom. The last 100 sessions of each character are kept.
- **New buttons:** End closes the session now and keeps it; Pause ends it and stops counting until Resume; Reset throws the session away. With no session going on, the window shows your last session.

## v0.21.49-beta

- **Fixed: no prices in OneForAll (and other addons) with Auctionator ticked but not loaded.** Addons that read Auctionator's or TradeSkillMaster's prices get ours while those two are off. With Auctionator still ticked in the addon list but not loaded by the game (a copy made for another version of the game, a missing part), nobody answered: OneForAll said "Auctionator is not installed" and showed no auction house prices. Now, once the login is over, a ticked addon that never loaded counts as not there, and our prices go out. With the real Auctionator or TradeSkillMaster running, nothing changes: ours stays away.

## v0.21.48-beta

- **New: Gold Farm Tracker.** Right-click the minimap button (Shift + right click opens the menu), or type `/adeto farm`. Press Start and farm: it counts the gold you loot and every item you pick up, and shows your real gold per hour, with each item at the best of the auction house (after the cut) or a vendor. Pause, resume and reset whenever you want; a /reload or a logout keeps the session. The "-" button folds it to a small bar.
- **Tooltips:** the disenchant materials (and the materials in the Profit view) now show a small icon next to their name.
- **Smoother auction house on slow PCs.** A scan now saves its prices a little at a time, so the game no longer freezes for a moment on each page of the scan. The addon's screens are built quietly a few seconds after you log in, so opening the auction house no longer stops the game while they are made.
- **New: a performance log.** Type `/adeto perf on`, play as usual, then `/adeto perf report`: it shows how much memory the addon uses, how long it took to load, and its heaviest moments. `/adeto perf off` stops it. It is off by default and costs nothing when off.

## v0.21.47-beta

- **Tooltip: the "Best" line no longer promises more than the auction house pays.** It counted what the item sold for in the past, even when others sell it much cheaper right now: an item with others at 9g 70s said "sell at the auction house" for 22g 91s. Now the auction house value is never over the cheapest price on sale, because those sell first. A bait (a few units far under what the item sells for) still does not count, as on the Sell screen. The Goblin Workshop, the Vendor Goblin and the Profit view judge the same way.

## v0.21.46-beta

- **My Auctions: "Ahead" counts the auctions at your price that sell before yours.** The game lists the auctions at one price in the order they sell, and the ones above yours go first. "Ahead" only counted the cheaper ones: an auction with 4 others listed above it at the same price said 0 (thanks Kerpeth). The rows also keep the game's order now.
- **Selling:** the time-to-sell estimate counts the auctions already at your price as ahead of a new one (a new auction goes behind them).
- **WoW UI look with a UI addon: no more wide bands.** With our window open, the game's auction house and mail windows were shrunk to almost nothing, and an addon that draws thin lines drew them a thousand times too thick. The game's window now keeps its size and simply goes off the screen.

## v0.21.45-beta

- **Sniper with a list: the deal shows at once.** A price at or under your target now goes on the deals list right away, marked "checking", while the addon reads the item's real auctions. You can buy it already. When the check says it is real, the mark goes and the sound plays; a price that was not really on sale leaves the list. Before, the List panel showed the price in green while the deals list stayed empty.
- **Sniper with a list: a check never stays stuck.** If the auction house closed while an item was being checked, that item's deal did not show again until a /reload. Fixed. A check also waits less for its answer (5 seconds, it was 12).
- **Sniper with a list: real auctions every round.** Each round, a few items of your list get a search of their own, in turn, like a refresh of the game's window. A cheap auction no longer hides behind an old answer of the market, and a deal someone else bought leaves in the next round.
- **List panel:** a price that is still being checked says "checking" instead of showing green.

## v0.21.44-beta

- **Disenchant is worth what the materials pay after the auction house cut.** You sell the dust and essences there afterwards, so the Sniper's Worth and Off for a DE deal, and the Disenchant line of the tooltip, now take the 5% cut out (10s 43c of materials is 9s 91c; a deal that showed 16% off now shows 12%). Which deals pay did not change: that part already counted the cut.
- **Mail: click one item of a letter to take only that item.** The rest stays in the mailbox. Collect still takes the whole letter. Never a COD letter (pay it in the game's mailbox).

## v0.21.43-beta

- **Professions: nothing overlaps in the Profit view.** The small "v" button of Level up no longer shows in the Profit view, where it sat between "All professions" and Refresh. The views (Level up, Profit, Cooldowns, Recipes) now have a row of their own at the top, and the controls of each view sit under it, so "Price: market value" no longer covers "Level up". Thanks, Furi3nt!
- **The version in the window.** The addon's version shows small in the bottom corner of the Auction Detonator window.

## v0.21.42-beta

- **Buttons fit their text again.** In the Profit view, "All professions" ran under the Refresh button. A button now measures its text again when the font or the text size changes, so nothing overlaps.

## v0.21.41-beta

- **Level route: the cost is named.** Each color's title now says "cost per craft" over the numbers on the right, and a recipe's tooltip has a line "One craft costs (materials at auction house price)". The number was taken for the sale price; the sale price is still in the item's tooltip.

## v0.21.40-beta

- **Sniper: one right-click buys.** With Fast buy on, a stack (cloth, ore, herbs...) is bought on the first right-click, also before its listings were read. Only at the price on the list or less: a higher price is never bought. A single item uses listings read up to 30 seconds before (it was 3), so a second click is rarely needed.
- **Sniper: never more than your gold pays for.** "Buy up to" can be large (3430 Silk Cloth); the purchase now asks only for the units your gold pays for. Without gold for one, it says so and sends nothing (before: "Internal auction error").
- **Sniper: no more purchase stuck on "checking".** An error while the price is asked ends the purchase at once (it waited 20 seconds). A check after a failure that gets no answer says so after 8 seconds and lets you buy again.

## v0.21.39-beta

Ideas from Furi3nt for the Profit view. Thank you!

- **Profit: choose how you sell.** Over the table: **AH**, **Vendor** and **Disenchant**. Turn a way off and the profit and the best exit use only the ways that are on. One way always stays on.
- **Profit: "Only what pays".** Hides the recipes that lose gold.
- **Profit: the profit is the one of the best exit.** When a vendor or disenchanting pays more than the auction house, the profit column says that profit, next to its exit.
- **Recipe names in your game's language.** A recipe saved while the game was in another language now shows its name in the language you play.

## v0.21.38-beta

- **Themes for the Auction Detonator windows.** A new **Theme** button on top of the window: **Classic** (the addon's own look, as before), **WoW UI** (the game's classic art: red buttons, carved panels, the game's fonts and frame), **Dark** (a warm dark look) and **Light** (soft light colors, easy on the eyes). The new theme shows after a reload; the addon asks for it.
- **"Blizzard AH"** on top of the window shows the game's own auction house window, as the game made it (this button was called "WoW UI"). The Auction Detonator UI button next to it brings ours back. In the mail window the same button is now "Blizzard UI".

## v0.21.37-beta

A big one: what the best profession, auction and mail addons do, in Auction Detonator.

**Professions**
- **Recipe card.** Click a recipe in the profession window: the craft panel shows its color and chance of a point, what is missing, the cost of one craft, the profit, where to learn it, and "+ Queue".
- **Targets 75, 150, 225 and 300.** A menu next to the target skill. The route goes past your cap and says when to visit the trainer (and the level it asks); after you open a trainer once, its cost shows too. "Full route" lists every step and sends it to the Goblin Workshop.
- **Recipes view.** Every recipe of the profession: known, missing or favorites, a search by recipe or material, where to learn it (trainer, vendor with a map pin, or a drop), and who of your account knows it. "Ask my guild" asks who in your guild can make it (only when you click).
- **What your alts have** shows on every shopping line ("alts: 46"). "Use what my alts have" takes it off the list.
- **Profit** sells at what the item really sold for, with the best exit (auction house, disenchant or vendor) and the units sold a day.
- **Goblin Workshop.** Intermediates come with a recipe when making them is cheaper than buying. Each recipe has its own rules (a small gear: minimum profit, most per run). Cooldowns can be crafted from their list and show what each one is worth.

**Tooltips**
- **One line says what pays the most** for an item: auction house, vendor, disenchant (or which alt to mail it to), or keep it (your queue needs it), and by how much it beats the next best. "About the same" when it is close. Shift shows every option. Never in combat or in an instance.
- **Used in**, the craft cost, and your own average cost with the break-even price. The item count includes what waits in the mailbox.

**Auction house**
- **Your prices for other addons.** With Auctionator and TradeSkillMaster off, addons that read prices from them get ours.
- **Post my bags from a list,** with rules per list, a preview that posts nothing, and a result card. The button stands out now.
- **Searches saved with a name**, alerts "at or over" a price, and **Ending bids** works.
- **Import a list exported by Auctionator.**

**Mail, vendor and more**
- **Mail rules per item:** keep N, send at most M, fill the alt up to N, full stacks only.
- **Inbox:** keep N bag slots free while collecting, a summary of the collect, your last 5 recipients.
- **Auto repair at vendors** (off by default; guild money is its own option).
- **Goblin Vault: a Ledger view** (bought, sold, profit, expenses by day, best buyers).
- **Goblin Inventory:** every character's bags, bank, mail and auctions in one window, with a search over the whole account. A bag on the top bar, the minimap menu, `/adeto inventory`, or a key in Key Bindings.

## v0.21.36-beta

Furi3nt's ideas, all of them. Thank you!

- **One window for the level route and the Goblin Workshop.** They were two windows side by side. Now it is one window with two tabs, "Level route" and "Workshop". It opens next to your profession window, on the tab you used last. `/adeto workshop` and the minimap menu open the same window on the Workshop tab, with or without a profession window.
- **The Workshop tab stays open** when the profession window closes: its button opens the next profession by itself. The "Workshop" button at the bottom of the craft route is gone: it is the tab now.
- **Controller: a question gives the controller back.** After "+" asks how many, the controller returns to the window that asked, on the same button. Before, it stayed on the closed question.
- **Goblin Workshop: your recipes under a title per profession.** Alchemy, Cooking, and so on, each with its recipes together; the items to disenchant have their own title.
- **Craft route: how many crafts with one recipe.** Every recipe of the list says how many crafts it takes, with that recipe alone, to reach the target skill, or that it turns grey first.
- **Craft route: choose the quantity.** Over the Craft button: "1", a number you type, or "Maximum" (all your bags allow). The button crafts the recipe you picked. If you touch nothing, it follows the route step by step, as before.
- **"+" asks how many.** The number of the route is written already; OK sends that many to the Goblin Workshop.

## v0.21.35-beta

- **One place for your crafts: the Goblin Workshop.** The "+" of a recipe sends it to the Goblin Workshop, and only there. The Queue view of the Professions tab and the Queue tab of the craft panel are gone: they showed the same list a second and a third time. Thank you, Furi3nt, for the idea.
- **The Workshop does what those views did.** Click a recipe to say how many you want, "x" takes it out, "Buy materials" buys what is missing (with the auction house open, one click per line), "Clear all" asks first, and "Only when it pays" holds the crafts that lose gold. A recipe with nothing to craft stays in sight.

## v0.21.34-beta

- **Professions: the level list shows only this profession's recipes.** Since v0.21.33 the list could show recipes of your other professions (bandages under Blacksmithing). The game lists every profession's recipes in any profession window; a recipe now counts by its own profession. Sorry for that one.
- **Professions: the chance of a skill point, next to each color.** "Yellow Level Up 62-88%": the chance of a point from one craft, for the recipes of that color. With ranks in the Legacy perk Working Overtime, its bonus shows on top of the list.
- **A character you deleted can leave the addon.** `/adeto forget <character>` takes a deleted character out of every list of the addon (alts, mail, inventory). The Companion's new "Remove" button does the same at your next /reload.
- **Deleted characters no longer come back from the cloud copy.** A character you removed stays removed, also when the copy of another PC still has it. Log in on it again and it comes back by itself.

## v0.21.33-beta

- **Professions: the level list shows your recipes again.** In some professions (Leatherworking) the game gives your recipes another skill line than the open window, and the addon left all of them out: the list "Recipes that give points" was empty, and the route asked you to learn at the trainer recipes you already had. Now every recipe you know counts, also before you open its window. The Profit view had the same fault and is fixed too. Thank you, Burzum, for the report.

## v0.21.32-beta

- **Sales and purchases are no longer counted twice.** With the mailbox left open, the same auction house letter could be counted again a few seconds later. Your ledger, the "sold" numbers and the Companion's income and expenses came out too high. From this version on, each letter counts once.
- What was already counted twice stays in your history for now.

## v0.21.31-beta

- **Sniper: no more freezing when you click its buttons.** With the Sniper stopped, every click on a type (AH, NPC, DE) or a margin read the whole market's saved prices again, all at once, and the game could freeze for 7 to 8 seconds. The list is now kept, and a big market is read a little at a time, without freezing; the list says "Reading the last scan" meanwhile. Thank you, Furi3nt, for finding it and for your fix.

## v0.21.30-beta

- **Sniper: much lighter on a big auction house.** The AH, NPC and DE buttons used to only hide deals: every round still judged all three types for every item of the market, and the game got slow after a while. Now only the types that are on are judged (NPC only is almost free), an item that did not change since the last round is not judged again, and an item's price history is read once instead of five times. Thank you, Burzum, for insisting!
- **New "All types" box in the Sniper.** On, it works as before: every item is judged for AH, NPC and DE, and the buttons of the types that are off count their deals too. It can slow the game on a big auction house. Off (the default), only the types that are on are judged.

## v0.21.29-beta

- **Sniper lists: your price, or the margin. Never both.** An item of your watched list with a target price shows only at that price or under; the margin buttons play no part for it. An item with no target price shows by the margin, like any deal. Before, every item of the list that was on sale showed, also over your target, and stayed on the list.
- **Sniper lists: you pay your target at most.** With a target price, the Buy button never goes over it, even when the margin would allow more.
- **Sniper lists: no more jumping prices.** The auction house's answer for many items at once can be old: Wool Cloth went from 1s 15c to 39c and back, and the 39c came and went as a deal. A price at or under your target is now checked with a search of the item before it shows or rings. Thank you, Cmdr Clueless, for the video and the clear report.
- **A purchase after "Internal auction error" is no longer called a failure.** The game can show that error and then say "You won an auction": the item was bought, but the addon said the purchase did not work. Now, after an error, it waits a moment for the game's notice or for the gold to leave your bags.

## v0.21.28-beta

- **Professions, Queue: you can clear the queue again.** The list showed only the picked profession, but the materials, the Buy button and the Goblin Workshop count every profession. Recipes of another profession stayed in the queue, out of sight, and "Clear queue" could not take them out. The list now shows the whole queue, the picked profession first, and each recipe of another profession says which one.
- **Two Clear buttons: "Clear profession" and "Clear all".** Both ask first. When you say yes, the purchase of the queue's materials stops, so the next Enter does not buy for recipes you took out. Thank you, Furi3nt, for the fix and the idea.

## v0.21.27-beta

- **Sniper: your list rings only for a deal.** An item of your watched list that is only on sale (no profit in a type that is on, over your target price) still shows, and no longer rings the sound. At or under your target price it rings, as before. Thank you again, Furi3nt, for the idea.
- **Sniper: the target tooltip says what it does.** At your target price or under, the item always shows as a deal, and when you press Buy you pay that price at most. The Sniper never buys by itself.

## v0.21.26-beta

- **Sniper: the sound only rings for deals you would see.** With only NPC on (AH and DE off), the sound went off for every new auction house deal. It now follows the types that are on and your margin. Thank you, Furi3nt, for the report and the pointer to the cause.
- **Gold you mail to an alt is no longer saved as postage.** The Companion showed it as an expense of the same amount. The postage is the postage alone now.
- **Trainer gold is counted once.** The gold of a trainer could be filed as mail gold when the game never said the mailbox had closed, and the Companion then counted the training twice.
- **A purchase that did not happen is not saved.** A skill the trainer refused (not enough gold, not the level) could be confirmed by the next gold that left, for anything else.

## v0.21.25-beta

- **A much smaller saved file.** The price history of every item was saved one number per line: with a scan every day the addon's file grew by about 100,000 lines a day. It is now kept as short text, in the file and in memory: about 5 times fewer lines today, 30 times fewer after a month of scans, and half the memory. Nothing is lost: your history is converted by itself, a few items at a time after you log in.
- **Shopping lists never buy the same units twice.** What you buy at the auction house waits in your mailbox, and the lists (Level up, Queue, Profit crafts) only counted your bags and bank: a list made again asked for the same materials again. Now what you bought, and what your mailbox already holds, counts as yours. The Level up route says how many units wait in your mailbox.
- **Enter buys the list in sight.** Level up, Queue and Profit crafts each have their own shopping run. Before, Enter on another recipe could buy the next line of the list made for the recipe before.
- **A price over your limit needs a real yes.** When a line costs more than the plan allows, the Enter you press right after is ignored for 2 seconds: the rhythm of the list never pays the higher price.
- **Workshop: an item you unticked stays unticked** after the bags are sorted or the item moves.
- **The Never sell shelf also holds at vendors.** A grey item on it is no longer sold as junk, and the "vendor pays more" list leaves it out. That list now judges an item with a random bonus by its own price.
- **Vendor prices by faction.** An item only the other faction's vendors sell (some pets, for example) no longer has its value cut down to the vendor's price.
- **Two fast searches no longer swap their results** when the auction house is busy.
- **Neutral auction house sales** are saved at their real price, in the neutral market.
- **Mail: a letter never goes to a character whose surname the addon does not know yet.** Log in on that character once.
- Auctions: the Lowest column no longer shows the auction house's market price before **Check my auctions**. A cancel the game dropped no longer leaves the row on "Cancelling".
- Nothing of ours is inside the vendor window any more (the "Buy here" button of the vendor route sits next to it).

## v0.21.24-beta

- **Goblin Mail: send excess gold to your bank character.** Pick one character as the bank. On every other character, tick **Send excess gold** and type the amount it keeps (gold, silver, copper). At the mailbox, what the character has over that amount goes to the bank in one more letter, with **Send to all**. The postage is counted, so the character ends with exactly the amount you typed.
- Each character has its own amount. A new character starts with the last amount you typed, switched off.
- The gold shows first in **Ready to send**, and on the bank's row. The **x** skips it for this mailbox visit. Nothing leaves without your click.
- The bank can be one of your characters or a character you added with **+ Character** (another WoW account).
- **No more /reload question when you close the auction house.** After a scan the addon asked for a /reload to send the new prices to the Companion. The Companion now brings the auction house's own prices of every hour, and your scans reach it at your next logout. The question, the automatic reload and their setting are gone.
- **Auctions: a new Ahead column.** After **Check my auctions**, it says how many units other sellers ask less for than you: they sell before yours. Red with the number when you were undercut, a green 0 when nobody is under your price. The tooltip of the row says in how many listings they are. A click on the column title sorts by it.

## v0.21.23-beta

- **Sniper: no more deals stuck under your margin.** With only some types on (AH, NPC, DE), an item could stay on the list under the margin you chose: for example "9% off" with a 30% margin and only DE on. The margin looked at the auction price, the list showed the disenchant value. Now the margin, the Worth and Off columns, the order of the list and the numbers on the type buttons all go by the types you switched on.
- **Sniper: the buy limit follows the type too.** With only DE on, a purchase never pays more than the disenchant value less your margin. Before, it could buy units up to the auction price margin.
- **Sniper: a deal that was bought does not come back for a moment.** An item the game loaded late could bring an old auction back to the list until the round ended.
- A click on a margin button with the Sniper stopped is instant on a big market.

## v0.21.22-beta

- **Goblin Workshop: the items to disenchant come ticked.** Every green (or lower) item in your bags is ticked from the start, also the bound ones and the ones the auction house pays more for. Blue and better items still wait for your tick, so the wheel never eats one by mistake.
- **Two buttons under the list: Tick all and Untick all.** One click ticks everything (the blue and better items too), one click clears it.
- **Mastercraft compatibility mode: the mailbox opens in the Auction Detonator window again.** The mode kept the game's mailbox window, with our Goblin Inbox and Goblin Mail next to it. Now our mail window opens, as it does without Mastercraft. Mastercraft's mail panel sits on the game's mailbox window: the **WoW UI** button of our mail window shows it, and **Auction Detonator UI** brings ours back.

## v0.21.21-beta

- **The real cause of "AuctionDetonator has been blocked from an action only available to the Blizzard UI" is gone.** In WoW: Forever our tabs lived inside the game's auction house window. That alone could block the next item you used from your bags (the Hearthstone, a fishing book) until a /reload, even if you never clicked our tabs. The addon now always opens in its own Auction Detonator window, and nothing of ours is inside a game window any more.
- **WoW UI is the game's own window, untouched.** The WoW UI button still shows the game's auction house window, now exactly as the game made it. The Auction Detonator UI button next to it brings our window back. No /reload.
- **Gamepad UI: the controller works in every Auction Detonator window.** D-pad moves, A selects, X is the other click, B goes back, LB/RB switch screens, LT/RT scroll, and R3 gives the controller to the game's window and back. A line at the bottom of the window shows the buttons. The "tried to call the protected function SetPreferredGamepadInteractTarget()" errors are gone.
- With the Gamepad UI the addon uses its own menus and puts nothing on the world map.
- Closing the auction house or the mailbox from our window now asks the game to close it, so the game closes your bags in its own code.
- The automatic test that keeps this kind of problem away now checks many more cases.

## v0.21.20-beta

- **The "7 days" price matches the chart.** With the Companion's market history, the "7 days" value of an item (in Buy, in Sell and in the search results) is now the market's average of the last 7 days: the same number as the dashed line of the chart. Before, it still came from what sold in your own scans, so the two could be far apart. Without that history, nothing changes.

## v0.21.19-beta

- **The market price of the last 30 days, in the price chart.** With the Companion (0.18.0 or newer), the chart of an item shows its market price at your auction house: hour by hour for the last 24 hours, and day by day up to 30 days, with each day's lowest and highest price. The Companion brings this for every item of the auction house, not only the ones you scanned. It loads at login and at /reload.
- **The history starts on 10 November 2026.** The full list of each auction house has been read every hour since that day; the days before show the prices of your own scans. Without the Companion, or in 100% local mode, the chart shows what sold in your own scans, as before.
- **No reload question after a scan** when the prices of your auction house already come through the Companion.
- At the auction house, the chat line about old prices now waits until they are two and a half hours old (a newer list is then waiting for a /reload).

## v0.21.18-beta

- **Sort any list by a column.** Click a column title (Price, Item, Available, Profit...) to sort by it, click again to reverse. An orange arrow shows the column and the direction, and the addon remembers your choice. A search now starts from the cheapest; the Sniper keeps the best profit first until you click a title. Works in Buy, shopping lists, Sniper, My auctions, Ending bids, Opportunities, Profit, the Professions shopping list and Recycle.
- **Yes reloads again.** WoW: Forever only lets the game's own window reload the interface, so the reload question (after a scan, or after turning a screen on or off) uses it again: **Enter** or **Yes** reloads. Every other question stays in the addon's own window.
- If you answer **No**, the chat tells you that /reload fixes any game window that fails until then (like buying a bank slot), and says it again if the game blocks something.

## v0.21.17-beta

- **No more "AuctionDetonator has been blocked from an action only available to the Blizzard UI".** With the auction house open in the WoW UI look, a right-click on a bag item that cannot be auctioned (the Hearthstone, a soulbound item) was blocked. Our tabs now switch screens without touching the game's own code.
- **The addon keeps its hands off the game's chat box.** When the game turns a reload down, a chat line tells you to type /reload.
- The whole addon was checked for this kind of problem, and a new automatic test keeps it from coming back.

## v0.21.16-beta

- **The reload after a scan works again.** On "Send the new prices to the Companion now?", press **Enter** (or click Yes) and the interface reloads. If the game still says no, the addon writes `/reload` in your chat box: one more Enter does it. No more "Interface action failed" every time.
- **"Auto" reloads when you close the auction house** with Escape or its X. Closed another way, the question shows.
- **Blocked actions are named.** `/adeto errors` now lists any action of the addon the game blocked.

## v0.21.15-beta

- **Mastercraft shows our prices.** With the Mastercraft compatibility mode on (and Auctionator off), Mastercraft reads Auction Detonator's auction house prices, and its "Search all missing" fills a Goblin List and searches it in our Buy screen.
- **Trainer recipes only when you can learn them.** The Craft route and the Professions tab no longer offer a trainer recipe before its level (the Aquadynamic Fish Attractor showed at 145, it is taught at 150). Open a trainer once and the addon learns the exact levels.

## v0.21.14-beta

- **Mastercraft compatibility mode.** With Mastercraft on, Auction Detonator asks once (and the switch is in `/adeto config`). Then the two work side by side:
  - the Craft route sits to the right of Mastercraft's mini guide, not under it;
  - the minimap buttons move apart;
  - the mailbox stays the game's window, so Mastercraft's "send materials to an alt" panel works;
  - the junk is sold once, and only one full scan runs when the auction house opens;
  - a search from Mastercraft's tracker opens in our Buy screen;
  - Shift-click a material in the Craft route to put it in Mastercraft's tracker.

## v0.21.13-beta

- **Ready to collect shows the real gold.** A sold stack was counted once per unit on top of its full price, so a 2g sale could show as 52g. Now each sale counts once.
- **The minimap icon sits in the middle of its ring.**

## v0.21.12-beta

- **The addon's settings open again.** Settings on the minimap button and `/adeto config` open the Auction Detonator page in the game's AddOns tab again.
- **The "+" button no longer covers the numbers.** In the Craft route and the Professions tab, the cost and the color levels sit left of "+".

## v0.21.11-beta

- **Your account on a new PC.** With Companion 0.17.0 and the shared mode, the Companion brings your account from its cloud copy and, after a /reload, the addon adds your characters, alts, prices, lists and settings. Nothing already on that PC is replaced. A chat line says what came.

## v0.21.10-beta

- **Leveling by color.** The Craft route next to the profession window and the Professions tab (Level up) list the recipes that give points now under **Orange**, **Yellow** and **Green Level Up**, with the game's arrows. Each color goes from the cheapest craft to the most expensive, and each recipe shows the skill where it turns yellow, green and grey.
- **"+" sends a recipe to the queue.** Choose how many in the Queue. A craft for leveling is never held back for its profit.
- **The Craft route stays where you put it.** One place for every profession, also when you switch profession. The first time it opens past the profession tabs.
- **The /reload after a scan works again.** Yes on "Send the new prices to the Companion now?" reloads, and so do Reload now and the Auctionator/TSM question.
- **Mail Send: pick an alt from a list.** Many alts no longer run out of the window: one button with an arrow lists them in their class color. The last one you picked and sent to comes back next time.
- **A clean read.** No more "~" in front of names and prices, also in the tooltips.

## v0.21.9-beta

- **Suggested is what the item really sold for.** It is no longer cut down to a vendor's price (Herb Pouch: you sold it for 14s and 15s, Suggested said 10s). The vendor warning only shows when the item has no real sales yet.
- **The Sniper's disenchant filter follows WoW: Forever.** In WoW: Forever any enchanter can disenchant any item, so the filter no longer hides items above your Enchanting skill.

## v0.21.8-beta

- **Buying a bank slot works with the addon on.** The addon's questions now use a small window of their own, so the game's window shows the price and buys the slot.
- **Your price starts at the cheapest on sale.** The Sell tab has **Cheapest** (the default), **Suggested** (what the item really sold for) and **My price**. The chart shows what is on sale: click a price to use it. A warning shows when the cheapest is far from what the item usually sells for.
- **Post my bags uses the cheapest too.** An item far from its usual price waits with "Check it" until you mark it.
- **No more 1s for an 85c market.** Items under 1 silver post at the cheapest price, never above it.
- **Profession profit is clearer.** The cost is per item and says how many one craft makes (Heavy Dynamite: 3 in WoW: Forever). The shopping list says for how many crafts and items.
- **Queue: pick how many.** "+" asks how many to make, and the Workshop button sits at the top of every Professions view.

## v0.21.7-beta

- **Goblin Mail: add a character by hand.** Click **+ Character** and type a name, for example a character on another WoW account. It shows with your alts: click it to write to it, give it items with "...", and Send to all mails them. The **x** takes it off the list.
- **Gamepad UI: the mailbox no longer freezes the controller.** With the Gamepad UI of WoW: Forever on, the addon keeps the game's own mail and auction house windows in sight, with its screens in their tabs or next to them. Its questions use a small window of its own.
- **Keys never get stuck.** In combat the addon's screens let every key and controller button go to the game, and after Enter the next key goes on to the game at once. A hidden mail box no longer keeps the keyboard after a letter.

## v0.21.6-beta

- **Buying works when the auction house is busy.** While a purchase waits for its answer, the addon sends nothing else (no scan, no Sniper, no search), so the game answers your purchase first. When the game puts it in its queue, the addon waits longer and says so.
- **Someone was faster? The next one is ready.** The item page searches again, and the next one at your price (or less) waits for your next Enter or Confirm.
- **WoW UI:** the Auctions tab now has exactly the color and highlight of the other tabs.

## v0.21.5-beta

- **Every sale counts.** Several sales of the same item at the same price within 3 hours counted as one. Now each letter counts once, so your history and your 7-day net are right.
- **The right lost deposit.** A cancelled or expired auction now costs the deposit of that auction only, not of the whole post.
- **The Sniper finds deals on a new server.** It waited for sales on two different days. Now one day with enough sales counts too, and never over the prices of the last hours.
- **NPC To AH is easier to read.** The list no longer has the cities: pick an item and the right side shows the city, the NPC and the price. An item sold in several cities lets you pick the city. The map gets a pin only when you click Show on the map.
- **WoW UI:** the game's Buy tab is gone (Buy / Invest does its job), and the Auctions tab has the same color as ours.

## v0.21.4-beta

- **The deposit is never under 1 silver.** In WoW: Forever every auction costs at least 1s. The Sell tab now shows that, and each copy of gear counts as its own auction (4 bags: at least 4s).
- **Your price is the same as the cheapest.** The WoW: Forever auction house works like Retail: an auction at the same price sells as well. The addon no longer posts 1 copper under.
- **Auto picks 24 hours when it costs the same.** When 2h, 8h and 24h have the same deposit, the longer post is free, so Auto takes it.
- **WoW UI looks like the game.** In the game's auction house window, our screens use the game's red buttons, borders and backgrounds. The window gets the same room as the Auction Detonator window, and our texts keep their size, so nothing sits on top of something else.
- **The tabs under the auction house no longer sit on top of each other.**
- **Move any window by its top.** Every window of the addon opens again where you left it. The game's auction house window too.

## v0.21.3-beta

- Fixed a bug that made the game crash when you closed the auction house.

## v0.21.2-beta

- Fixed a bug that made the game crash on /reload.

## v0.21.1-beta

- **Coin icons.** Prices show the game's gold, silver and copper icons instead of g, s and c.
- **Search works in Russian and Chinese.** Item names in those languages were read as empty, so a search did nothing.
- **First searches find everything.** An item the game had not loaded yet was left out, and the screen said "No results".
- **Safer prices on a new market.** With no sales seen yet, a cheap bait next to a much higher price no longer sets your price: you type it. Post my bags no longer marks a guess from the vendor price to post by itself.
- **Sell: Enter waits for the search.** It could post at the price from before the search. The rest of a pile keeps the price you typed.
- **Not enough gold is said at once** when you post or buy, instead of a long wait and a wrong message.
- **A lost answer from the server no longer hangs the screen.** Searches and scans end with a message, and the queue asks the server again by itself.
- **A purchase the game wants by hand no longer moves the addon to the docked window for good.** It asks for one more key press.
- **A new install no longer says "Last scan: 20761 days ago".**
- **Tooltip:** "Stack value" only shows over your bags. It showed wrong numbers on merchant items, equipment and loot.
- **Someone's profession link** no longer replaces your own skill and recipes.
- **Mail:** if our mail window fails to open, the game's own mailbox comes back.
- **A smaller download:** about 20 MB of files that are not part of the addon are gone.

## v0.21.0-beta

- **Shared or 100% local: you choose.** At your first auction house scan the addon asks how its prices work. **Share:** with the Companion, your scan prices (no names) go to the community and everyone's prices come in every hour. **100% local:** only your own scans, nothing goes to the internet and nothing comes from it. Change it any time in Settings ("Share and get auction house prices with the Companion").
- If you said yes to sharing before, nothing changes for you. If you said no, the addon asks again with the new choice.

## v0.20.0-beta

- **Community prices for everyone with the Companion.** The addon asks once whether you want to share your scans with the community. Your answer is saved; change it any time in Settings.
- **Prices before your first scan.** The addon tells the Companion which auction house each character uses, so community prices arrive even for a character that never scanned.
- **TBC Anniversary and Classic Era** now get community prices too, for each realm and faction.
- **A short notice at the auction house** when the community prices are old or missing. New prices come in on your next /reload.
- **Neutral auction houses** (Booty Bay, Gadgetzan, Everlook) keep their own prices, apart from your faction's.
- **Every region** (US, EU, KR, TW, CN) is now named right in the prices you share.

## v0.19.0-beta

- **New: Feature Toggle.** Game Menu > Options > AddOns > Auction Detonator > Feature Toggle. Pick what the addon shows: each auction house screen, the mail windows, the Goblin Vendor, the profession panel, the Goblin Workshop, the Vault, the tooltip lines, Goblin Gossip and the minimap button. Prefer another mail addon? Turn our mail off and use yours. Everything is on by default. Also with `/adeto features` and from the minimap menu.
- **TradeSkillMaster:** like Auctionator, the addon now asks to turn TradeSkillMaster off when both are on, because the two cannot run together. You can say "Not now" or "Don't ask again".

## v0.18.1-beta

- **Shorter help texts about the Companion** in the Manual and in Settings, in every language.

## v0.18.0-beta

- **A new Manual.** It has the look of the addon's window, with short steps and small pictures.
- **Sniper, TBC and Classic Era: many more deals.** An item no longer counts as "does not sell" after only a few minutes of watching. It takes hours of watching with no sale seen.
- **Sniper, TBC and Classic Era: no more false "no longer on sale".** Items with a random bonus ("of the Eagle") were searched by the wrong name, and could show twice. Picking a deal that is really gone now takes it off the list.
- **Sell opens with nothing picked.** "Posted" stays in sight, deposits are right on TBC and Classic Era, and the 24 hour charts go hour by hour.
- **The Sales Cart is gone.** Post my bags does its job. Ending bids is marked as coming soon while we finish it.
- **Mail: collecting no longer shows red errors** or takes the same letter twice.
- **Lists: a target price button**, and Stop works when the Sniper is watching a list.
- **Settings: the page stays inside the game's frame**, and scrolls only when a long text needs it.
- **A cleaner look.** Windows apart from the auction house take the addon's look, table titles stand right over their values, and fixes in Mail, Workshop, Alerts and Professions for overlaps and small wording.

## v0.17.4-beta

- **Safer shared prices.** Prices from your guild (Share with guild) and from the Companion's community prices are kept apart from your own scans and marked as theirs. A shared price never replaces a newer price you saw yourself, and a guild price never replaces a community one.
- **A purchase at a shared price always waits for your key press.** The shopping list no longer confirms by itself when the price came from someone else.
- **New option: "Use prices shared by my guild".** On by default. Turn it off to ignore what your guild shares.
- **Limits on shared data.** A guild message or an imported file can no longer fill your saved prices with thousands of items, odd item numbers or impossible prices.

## v0.17.3-beta

- **Sniper: the Buy button buys again.** Only Enter and right-click worked; a click on the button did nothing.
- **Sniper: purchase mode.** When you press Buy, sniffing pauses. The item is searched and bought at your price, and sniffing resumes when the purchase ends: bought, gone, error or timeout. Esc, picking another row or Stop also end it.
- **Sniper: a purchase that does not go through is checked again.** If the item is still on sale at your price, the next Enter buys it. If it is gone, it leaves the list and stays off, unless it comes back cheaper.
- **Sniper, TBC and Classic Era: nothing replaces the item's page while you buy.** A stack over your limit buys in one key press, and a full-market read no longer blocks a purchase.
- **Sniper, WoW: Forever: the progress bar.** Each round shows how many items it has read and for how long, of about how many when the market size is known, and when the next round starts. The list no longer empties when you press Start, sold items leave the stopped list, NPC and disenchant deals show in the same round, and rounds run back to back.
- **A crazy price from one seller no longer sets the price.** For example, 700g for wood a vendor sells for 45s. Sell suggests at most the vendor's price, or asks you to type yours.
- **Cancelled or relisted auctions no longer count as sales**, so "Last sold", "7 days" and the market value stay at what really sold. A single unconfirmed sale is marked as unconfirmed. Old saved sales that were clearly a troll are cleaned up once.
- **"Chance to sell: High" now needs items that really sell at a trusted price.**
- **TBC and Classic Era: the Sniper's Worth is never more than what really sold.** When someone buys the cheap ones and lists them again high, the auctions on sale are a wall of high prices. Before, that wall became the Worth: a Jade that sold at 40s was "worth 15g", and one at 4g showed as 75% off. Now one day of sales is enough to cap it.
- **TBC and Classic Era: a progress bar for the Sniper.** It sits at the bottom right, next to the status line. While the server sends the whole auction house it counts the seconds. While the addon reads it, it shows the percent. After that, it shows the round and fills up to the next full read, which the game allows every 15 minutes. While it reads, it also shows how many auctions it has read, of how many, and for how many seconds. After the read, it shows how many items the market has. Its tooltip says why the first round is slow and the next ones are fast.
- **Sniper: the search box filters the list.** Type part of a name and only those deals show, as you type. Before, the box set the name the Sniper watched, and only when you pressed Start. Pressing Enter even stopped a running Sniper, so typing "silk" seemed to do nothing. The Watch menu still says what the Sniper watches.
- **Sniper: no "Too late" for a purchase you never tried.** The best deal is picked by itself. When it turns out to be no longer on sale, the line now says "no longer on sale: taken off the list". "Too late: someone bought it first" stays for a purchase you did try.
- **TBC and Classic Era: sales are seen auction by auction.** An auction of another player that was in one full read and is gone from the next one counts as sold. An auction that could have run out of time in between (its time left was "short") does not count, because an expired auction is no sale. Your own auctions are left out too: the mail says what happened to them. Before, every unit that went down between two scans counted as a sale, even with the scans up to 26 hours apart, so expired auctions inflated Sold/24h and the sold prices. A cancelled auction still looks like a sale, because the game does not tell the two apart. The new count needs two full reads, about 15 minutes at the auction house, and it is kept across a /reload.
- **TBC and Classic Era: no old deals after a relog.** With the Sniper stopped, the list shows the deals of the last full read only while that read is under 20 minutes old. Before, prices up to 2 hours old showed as deals that were long gone.
- **Disenchants by hand are no longer lost.** A cast that was cancelled (you moved, or it was interrupted) used to stay behind, and every later disenchant by hand was lost. It no longer blocks anything. The item is also found when the game has not taken it from your bags yet at the moment the loot window opens.
- **The Goblin Workshop takes the loot of its disenchants.** The materials go straight to your bags, even with the game's auto loot off. Disenchants by hand still leave the loot window to you.
- **Goblin Workshop: "Disenchant with wheel".** While the Workshop is open, each turn of the mouse wheel presses its button: one disenchant or craft per turn, and the loot goes to your bags. Keep turning to go down the list. The game still wants one click or key per disenchant, and a turn of the wheel counts as one. The wheel goes back to zooming the camera when you close the window or a fight starts. A box over the button turns it off, and its tooltip explains it.
- **Goblin Workshop: "Tick all" and "Untick all"** over the button, for the whole disenchant list.

## v0.17.2-beta

- **TBC and Classic Era: Professions' "Buy the whole list" no longer gets stuck.** A purchase's search now goes first, and every other search waits until it is done (clicking a cart line, Live prices, the Sniper). Before, another search could take its place: the price never came and Enter did nothing until the auction house was closed.
- **TBC and Classic Era: a cart line no longer fails because the page changed.** When the game shows another page by the time you confirm, the item is searched again and the next Enter buys it.
- **TBC and Classic Era: no answer, no hang.** A price that does not come within 20 seconds ends the purchase. The same line is tried again with the next Enter (up to 3 times), and the bottom line says so. Pressing Enter while the item is searched says "Searching...", not "Buying...".
- **TBC and Classic Era: the cart's automatic confirm is right.** It confirms by itself only inside your key press. The rule existed but was never on, so the game blocked those confirms, and every line then took two Enters. When the game takes only some stacks of one key press, the next Enter buys the rest.

## v0.17.1-beta

- **A new look for the whole window.** The screens move to a menu on the left, under our torpedo, with the market's health below it: is the auction house open, and how old the last full scan is (it says "stale" after an hour). Every page has a title and a line saying what it is for. Deep blue-black panels, orange for the main action, gold for money, green for a gain, red for a loss, amber for old data, always with a word too. Numbers you can trust sit in small cards; what is not known shows a dash or "Unknown", never a 0 that was not measured; empty lists say why and what to do.
- **Sniper, rebuilt.** On top: what it watches, the AH, NPC and DE buttons with how many deals each has, the minimum discount and Start. The table has Item, Price, Worth, Off (how much under its worth), Sold/24h, On sale and Type; the picked deal has a thin orange outline. On the right, Quick buy: the item with its quality and type, the current price, the estimated worth and discount, how many to buy, Buy (Enter), Item page, Add to list, Fast buy and Sound. Enter never buys while you type in a box.
- **Sniper: "My DE only".** On (the default): DE deals only for items one of your enchanters can disenchant. Off: every DE deal.
- **Buy:** Search has a toolbar, a results table with the 7-day price and an empty card that says why; Lists has three panes (your lists, the items with target and market price and a status word, the list's settings, with Rename); Ending bids shows the full read's state next to its button and a card for each empty case.
- **Sell:** cards on top (7-day net, items to sell, active auctions, to collect), your items on the left, the market price in the middle (cheapest listing, last sold and suggested price apart; the chart only when the item sold), the auction on the right with the proceeds you get. Post my bags shows each item's state in words, the rules of the picked one and a progress bar that always agrees with the counts. The Sales cart lets you change each line's quantity, price and duration and shows gross, cut, deposit and what you get. Recycle has the same look.
- **My auctions, Alerts, NPC to AH:** cards on top (active, if all sell, to collect, undercut; active alerts, at target, triggered), status chips with words, prices from an old scan marked "~". Alerts keep what you typed when you pick another one. NPC to AH shows sold per day as clearly as the price, and a card with the vendor's city, prices and the route buttons.
- **Professions:** a top card with the profession, your skill, the target and a skill bar. Level up: the crafting plan (the material cost says "estimate" when prices are old) and Next actions; Profit: a recipe table and a recipe analysis panel; Queue: a recipe search and the workshop queue with what to buy; Cooldowns: cards and a table, or how to fill it.
- **Professions: gear to disenchant.** Leveling Enchanting: click a dust, essence or shard line of the cart, and a card shows the gear of the last scan your skill can disenchant that gives it cheaper than buying it (its other materials counted for what they sell for). A click opens the item's page.
- **TBC and Classic Era: Professions' Buy no longer sticks on "Buying...".** The game's answer came before the line was marked as buying and was lost. A line whose item was not searched yet is searched first, then Enter confirms; a big line can take a few Enter presses (one per page of auctions) and shows how many came. Every answer shows (bought, failed, confirm). "Find the cheapest route" has a tooltip.
- **TBC and Classic Era: buy while the Sniper runs.** Clicking a deal no longer hangs on "Searching...": a search waiting in the queue was dropped when the full scan stopped, and the Sniper's quick looks could stand in front of it for 30 seconds. Buy is no longer grey after Stop.
- **TBC and Classic Era: one Sniper list.** While sniffing the whole market, the list also shows the deals of the last full scan, so Start no longer empties it and Stop no longer brings "a lot more".
- **TBC and Classic Era: no more absurd prices.** The Sniper's looks at the newest auctions (and item searches that read only the cheapest page) were saved as if they were every auction of the item: a troll auction of 700g became an item's price, and the units not seen counted as sales. They are no longer saved. The price history the scans built in TBC and Classic Era is cleared once (your own sales and purchases from the mail stay); the next full scans build it again. A "worth" above the middle price on sale now gives way to it.
- **Icons at once.** Items the game had not loaded show their icon right away (and their name when it comes), instead of a red "?" for a second or two.
- **Sell: Max for stacks.** A small "Max" next to the stacks box posts every stack of that size you have. The quantity "Max" is small too.
- **TBC and Classic Era: "worth" ignores troll auctions.** An item's worth on sale now is the average of its cheapest units (the cheapest 15% to 30%), not the middle auction: a few auctions at 700g no longer make a 1g item "worth 700g" (or a jackpot).
- **TBC and Classic Era: AH deals right after a /reload.** What things are worth on sale now is saved with your prices (for 3 hours), so the Sniper no longer waits up to 15 minutes for the next full read to show AH deals.
- **TBC and Classic Era: fewer odd AH deals.** A deal by the price on sale now needs at least 5 auctions of the item, and none when the scans saw no unit of it leave in 24 hours (it does not sell).
- **Disenchant deals only when you can disenchant.** The DE type counts an item only when one of your characters (this one, or one you can mail) has Enchanting with skill enough for it.
- **TBC and Classic Era: Professions shows what you learn.** TBC Anniversary has the newer professions function but it gives nothing, so the old skill list is read then (Enchanting learned in TBC never showed). A profession is also found by its name, and the tab updates as soon as you learn one. Dropdowns there use the same arrow as the others.
- **TBC and Classic Era: the Sniper's "Buy all of them" works.** The purchase now goes out in your click; a moment later the game refused it ("The purchase did not work").

## v0.17.0-beta

- **Profit by character.** In Professions > Profit, pick a character, or all characters of your account, and a profession, or all of them. Each recipe shows who can make it, the cost to make one, the auction house price now (the last sale when nothing is on sale) and the profit. Pick a recipe and say how many: the shopping list counts what the crafter has too, and "Buy" buys the materials for that many.
- **The Goblin Workshop** (new window: `/adeto workshop`, the minimap menu, the craft panel or Professions > Queue). One list and one button: it crafts every recipe of your queue (it opens the right profession window first), then disenchants the items of your bags you tick. Green items that pay more as materials are ticked for you; blue and bound items wait for your tick. The game asks for one click per craft and per disenchant, so you keep clicking the same button: it moves on by itself, and it waits while a cast or a loot window is going.
- **Several recipes at once.** The "+" on each Profit recipe (or "Add to Workshop") puts it in the crafting queue. Professions > Queue now has "Buy materials (Enter)": it buys at the auction house what the whole queue still needs, minus what you have.
- **Disenchanting checks your skill** (TBC): an item that needs more Enchanting than you have is left off the list.
- Works in WoW: Forever, TBC Anniversary and Classic Era.

## v0.16.6-beta

- **TBC and Classic Era: searches go at once.** A search no longer waits for the full scan of the auction house. If the full scan's answer has not come yet, it is dropped and starts again by itself later. If it is already being read (a second or two), the search goes right after it, and its prices are kept.
- **TBC and Classic Era: a full scan that never answers ends** after two minutes, instead of staying "running".

## v0.16.5-beta

- **TBC and Classic Era: only the Auction Detonator window.** The auction house no longer opens the game's window next to ours. A blocked action, or the docked window picked before, no longer brings it back. `/adeto window` now brings our window back. "WoW UI" still shows the game's window when you want it.
- **TBC and Classic Era: searches answer.** A search made while the auction house is read whole (once every 15 minutes, when it opens) now waits for that read and then answers, instead of throwing the read away. The screen says so. A newer search no longer shows "The search did not answer" for the one it replaced, and the Sniper never cuts in on your search.

## v0.16.4-beta

- **TBC and Classic Era: disenchanting works.** Each item now knows its own disenchant (materials, chances and amounts) from the CMaNGOS world database (thank you, CMaNGOS): 6,648 items in Classic Era and 11,025 in TBC. TBC had no disenchant at all before.
- **Disenchant deals from day one.** On a new realm no sales have been seen yet, so the materials are priced by the middle price of what is on sale now (a few baits do not move it). The DE column of the Sniper, the GREAT DEAL tooltip and the disenchant value in tooltips now fill in.

## v0.16.3-beta

- **TBC and Classic Era: posts go out like the game's own.** The post goes out already confirmed, so a post can no longer hang on "the server asks you to confirm". The sell slot is emptied first, every time. While a post, a cancel or a purchase waits for the game's answer, no search goes out (a search in the middle could leave your auctions list stuck).
- **TBC and Classic Era: a stack of several stacks.** If one stack fails, the stacks already posted still count. Damaged gear is not offered for sale (the game wants it repaired first).
- **TBC and Classic Era: steadier searches.** A page is read once the game has sent all of it, sellers included (a seller came a moment later, and your own auctions could look like someone else's). Your own searches read the cheapest first. Items with a random bonus ("of the Owl") are found again.
- **TBC and Classic Era: the full scan without freezes.** While the whole auction house is read, the game's own window does not redraw it, and no other search can take its answer.
- **TBC and Classic Era: buying several stacks.** Each stack is counted once ("Bid accepted." or "You won"), a stack that fails no longer ends the whole purchase, and a stack that moved on the page is found again.
- **TBC and Classic Era: cancelling.** Your auctions list stays up to date, an auction is found again after another cancel moved the list (Enter cancels the next one again), several cancels in a row are followed, and a cancel with a bid shows what it costs.

## v0.16.2-beta

- **TBC and Classic Era: posting works again.** The item goes into the sell slot the way the game's own button puts it there, and an item left in the slot after a failed post goes back to your bags. When a post fails, the message now says why.
- **TBC and Classic Era: post in stacks.** On the Sell tab, pick the stack size and how many stacks: "Stack size 20 / 20, Stacks 3 / 3" posts three auctions of 20 in one click. A stack is never bigger than the game stacks that item.
- **TBC and Classic Era: one screen at a time.** The Buy screen no longer shows under Alerts, and empty Sniper rows no longer draw a yellow block.
- **Sales counts are more honest.** Your own cancelled and expired auctions no longer count as sales. Your own sales and purchases (from the mail) replace the drop the scans saw for them, so they count once, at their real price, and weigh twice in the market price. The "sold" tooltips now say what the scan numbers are: units that left the auction house (sales, but also auctions others cancelled or let expire).

## v0.16.1-beta

- **TBC and Classic Era: the full scan no longer freezes the game.** The whole auction house is read a little each frame, then each item is judged once, with all its auctions (before, the same item was judged again every 1,000 auctions). The Sniper shows how far the read is.
- **TBC and Classic Era: buying works while the Sniper runs.** The game can only buy from the page it has in hand, and the Sniper replaced it twice a second, so every purchase failed. Now an item's page is held for 30 seconds after its search (or until you buy or leave it) and the Sniper waits meanwhile. If the page changed anyway, the message says so and the item is searched again: click Buy again.
- **TBC and Classic Era: buy a stack, whole.** The item page lists each stack with its size and stack price; Buy on a stack buys exactly that stack. The amount box counts whole stacks too.
- **TBC and Classic Era: faster item searches.** An item is searched sorted by price per unit: the cheapest stacks come in one query, and they are the ones you can buy right away.
- **Goblin Vendor: buy here, sell on the auction house.** Under the items to sell, a list of what this vendor sells for less than the auction house pays (after the cut), per unit, with the profit. Click buys one, Shift-click a whole stack.
- **Goblin Vendor: more about each item.** Both lists show how many are on sale; hover a row for the cheapest price on sale (and how old it is), the median on sale, units on sale, sold a day, the last sale and what a vendor pays.
- **TBC and Classic Era: deals come in bit by bit.** The Sniper judges the auction house while the full scan reads it, so deals show along the read instead of all at once at its end (also during the scan made when the auction house opens). At the end of the read every deal is checked again against the whole market. The deal sound plays at most once a second.

## v0.16.0-beta

- **TBC Anniversary and Classic Era: the Professions tab.** Level up and Profit work there as in WoW: Forever, with the game's own recipes of each game.
  - **Level up:** the cheapest route to the skill you pick, with the prices of your own auction house: what to craft, how many, and what to buy.
  - **Profit:** every recipe you know, what it costs to make, what it sells for, and a shopping list in one click.
  - Open your profession once: the addon reads it, and its panel docks next to the profession window (also Enchanting's).
- **Goblin Vendor: a list before you sell.** No more Restock. "Vendor pays more" now shows each item first: what the NPC pays, the auction house price and how many sell a day, per unit. Uncheck what you want to keep.
- **TBC and Classic Era: deals from day one.** With no price history yet, an auction is judged against the median price of the same item on sale now. Vendor deals also count items the game had not loaded yet.
- **The Sniper knows the new auctions:** between two full reads (one every 15 minutes) it looks only at the auctions posted since, about twice a second, from its very first round.
- **The Sniper tells what it reads:** each round shows how many items it read so far, and how many the last round read.
- **The Sniper never hangs on a lost answer:** a round that hears nothing for 30 seconds starts again.
- **TBC and Classic Era: the Sniper on a shopping list and list searches work** (they did not on the old auction house).

## v0.15.0-beta

- **Classic Era and TBC Anniversary: only the Auction Detonator window.** The auction house now opens in our own Auction Detonator window, the same one as in WoW: Forever. The old Blizzard window stays out of sight ("WoW UI" on top brings it back).
- **Much faster scans in Classic:** the full scan reads the whole auction house in one go (the game's full scan), instead of 50 auctions a page. The game allows that once every 15 minutes: when it is not allowed yet, the scan says how long and starts by itself. While the auction house stays open, a new full scan runs every 15 minutes.
- **Sniper in Classic:** its rounds read the whole market when the game allows it, and only the newest auctions in between, so a round takes seconds instead of never ending. Pressing Start during a full scan no longer cuts the scan off.
- Deals under the vendor price show from the first scan. Auction house deals and NPC To AH need some scans over time (prices from 2 days, and sales seen between scans).

## v0.14.0-beta

- **New: Classic Era, Hardcore and Season of Discovery (first test version).** The same download now also runs in WoW Classic Era (1.15), on its old-style auction house, as in TBC Anniversary.
  - Search, the full market scan, prices, the Sniper, posting, your auctions and cancelling work there.
  - Buying takes whole stacks: the Classic auction house cannot split a stack.
  - Listings last 2, 8 or 24 hours. Your prices and settings are kept apart per realm and faction, so a Hardcore realm never mixes with a normal one.
  - Vendor prices and disenchant values work, as in WoW: Forever (the same 1.12 world).
  - A Self-Found character gets a short note: the game keeps it out of the auction house and the mail.
  - The Professions tab is hidden in Classic Era for now.

## v0.13.0-beta

- **New: TBC Anniversary (first test version).** The same download now also runs in WoW Classic: TBC Anniversary, on its old-style auction house.
  - Search, the full market scan, prices, the Sniper, posting, your auctions and cancelling work there.
  - Buying takes whole stacks: the TBC auction house cannot split a stack.
  - Listings last 12, 24 or 48 hours. Your TBC prices and settings are kept apart, per realm and faction.
  - The Professions tab is hidden in TBC for now.
- **Retail is gone:** the Retail support of v0.12.0-beta was removed. In Retail the addon no longer loads.
- The better Professions route and the faster Sniper of v0.12.0-beta stay in WoW: Forever.

## v0.12.0-beta

- **Auction Detonator now runs in Retail (Midnight) too**, with the same download as WoW: Forever.
  - In Retail one auction house serves both factions (your connected realms), listings last 12, 24 or 48 hours and prices are in whole silver.
  - Your Retail prices and settings are kept apart from WoW: Forever.
- **Retail gear and pets get their own prices:** each item level of a sword has its own price, and each pet species has its own.
- **Sniper, faster in Retail:** NPC deals show while it sniffs, the list no longer stutters on a big auction house, and a stopped Sniper shows its list at once.
- **Disenchant in Retail:** what greens, blues and epics give from Warlords of Draenor to Midnight, plus TBC and Wrath greens and blues. You see it in the tooltip, the Sniper (DE) and NPC To AH.
  - Disenchant deals show once the materials have about 2 days of sales.
- **Professions in Retail:** the recipes come from the game's own data, each expansion on its own skill.
  - Open your profession on the expansion you want to level, then pick the route in the Professions tab.
- **Professions route, better (both games):**
  - No more "how much to invest": the route finds the cheapest way to the skill you pick, and says where it stops if no recipe goes further.
  - Recipes with a cooldown (daily research, transmutes) are used at most once, never while on cooldown.
  - **New "Sell what you craft" box:** the route counts what the crafted items really sell for, so crafts that pay for themselves come first.

## v0.11.1-beta

- Small clean-up after the new name: Auction Detonator everywhere.

## v0.11.0-beta

- **New name: Auction Detonator.** The addon folder is now **AuctionDetonator** and the command is **/adeto**.
- Settings and price history start fresh with the new name (the game is not out yet, so nothing is lost).
- **Our own icon** (the orange torpedo) in the addon list and on the minimap button.
- The "Auction Detonator UI" buttons are a bit wider for the new name.

## v0.10.8-beta

- **Mail "Collect" takes everything:** collecting everything now presses the game's own Open All (the same collecting as the game's mailbox). When it stops half way, it goes on by itself, quietly, until nothing is left; if the game's one stalls, ours takes over. With a filter (sold, bought...) our own collecting does the same.
- It no longer ends when the mailbox looks empty for a moment while it updates, and with more than 50 letters it gets the next ones from the server and goes on.

## v0.10.7-beta

- **Mail "Collect" works like the game's Open All:** one thing at a time (a letter's gold, then each item), as fast as the server allows, and it takes everything. An item the game refuses (a unique one you already have) stays in its letter, and collecting goes on with the rest: it no longer stops after a few letters.
- **Auctions: a "Cheapest" column** next to your price: the cheapest listing of someone else for the same item. Red when someone sells under you, green when yours is the cheapest ("Check my auctions" gets the price of now).
- **Fast buy is saved:** it stays on, also after closing the auction house, until you untick the box.
- **Fast buy, faster:** the listings of the deal under your mouse now come first (moving the mouse over many deals no longer queues a search for each), so "Getting the listings..." no longer hangs.
- **Fast buy only pays the price on the list:** a right-click buys at that price or less. If someone bought it first, nothing is bought (never the next, dearer one) and the list updates. A stack whose real price went up is cancelled, not bought.
- **Two quick right-clicks** no longer open the item page: you stay on the Sniper.
- **After every purchase** the item is searched again and the list shows what is left.
- **Worth follows the types you switched on:** with only NPC on, Worth is what an NPC pays (even when disenchanting pays more); with NPC and DE on, it is the more profitable of the two. The tooltip is the same as before.

## v0.10.6-beta

- **Fixed: an item page with no listings** although many are on sale. The game sometimes answers a search in parts, and the first part can be empty: the addon now waits for the rest, and when the page still comes back empty for an item on sale, it searches again by itself (up to 3 times).
- **Fast buy, easier:** the box is now on top, next to Sound. With it on, a right-click on a deal buys the cheapest at once, and one click on Buy in an item's listings buys it at once, with no confirm. It stays on in the item pages of Buy / Invest and turns off when you leave Buy / Invest or close the auction house.
- **Fixed: a purchase stuck on "Buying..."** (and every other Buy doing nothing) in both windows. When the auction house does not answer, is too busy and drops the purchase, or only says "You won an auction", the purchase now ends: it says why, searches the item again, and Buy works at once. A second Buy while one is still on its way says "One moment" instead of nothing.

## v0.10.5-beta

- **Sniper (Buy / Invest), cleaner:** the columns are now Item, Price, On sale, Worth, **Sold/24h** and Type. Off and Profit are gone (the margin buttons still filter, and the best deals still come first) and the "[$$$]" tag is gone (a very cheap one is the green row). VENDOR is now **NPC**, and AH, NPC and DE stand apart, in their colors.
- **Only real prices:** the disenchant worth now uses what the dust and essences really **sold** for. A bait listing (one dust posted at 99g) no longer makes a cheap green worth 186g.
- **Tabs in a new order:** Buy / Invest, Sell, Auctions, Alerts, Professions, **NPC To AH** (the old Opportunities), in the Auction Detonator window and in the game's window.
- **NPC To AH:** Item, NPC price, On sale, AH price, Sold/day and the **cities** whose NPCs sell it (each NPC by its closest city). Only items seen selling are listed, and the AH price is what really sold. Click a row: map pins, as before.
- **Fixed:** the crafting queue now lists every recipe your character knows, even before you open the profession window.

## v0.10.4-beta

- **Mail:** "Collect all" no longer stops after 2 or 3 letters. Shift+click a letter to take it, like in the game's mailbox. "WoW UI" in the mail window no longer makes the mailbox disappear.
- **Buy:** Search now sits on its own, then Sniper, Lists and Ending bids ("Offers" is now "Sniper"). Shift+click an item in your bags to search for it.
- **Tables:** columns no longer run into each other with big prices, in every screen. Big amounts are shorter in the Sniper and the search (186g 30s).
- **Filters:** the Filter panel now opens on top, with a solid background, in both windows.
- **Sell:** the "My auctions" button is gone (your auctions have their own Auctions tab).

## v0.10.3-beta

- **New price chart, three views** (the pills under the chart): **Classic** (each day's average, a bar from the lowest to the highest sale, green sell zone over the dashed average, red buy zone under it), **Candle** (each day went up or down, with the same average line) and **Selling ATM** (what is on sale at the last search: one bar per price, yours in orange).
- **Smooth lines** in every chart, at any range (24h, 7d, 14d, 30d) and any UI scale. A legend says what each color means.
- The Sell tab's "On sale now" list is now the Selling ATM view of the chart.
- **The addon keeps 30 days** of your account (sales, Vault, net worth, Sniper and disenchant books, gossip). The Companion app keeps your whole history.

## v0.10.2-beta

- **Price charts fixed and all alike:** in the Sell tab, on the item page and in Alerts (and the Vault chart), the chart now fills its space in the Auction Detonator window and in the game's window, and draws again when the window, the scale or the text size changes. Same look everywhere: dark rounded panel, orange 24h / 7d / 14d / 30d pills, our font.
- The title and the last price no longer run into the range buttons, and the "?" example button sits under the "no sales" message.

## v0.10.1-beta

- **The Auction Detonator window is now the default** for the auction house and the mailbox (also if you used the game's windows before). "WoW UI" still brings the game's window back, and that choice is kept.
- **New Auctions screen** in the Auction Detonator window: every auction you have on sale, its time left and status, and what you get if all sells. Click one to cancel it; Enter cancels the next undercut one.
- **Goblin Mail tab** in the mail window: your alts, the letters ready for them and the items that always go to each one, right there (no extra window). "Send to all alts" shows each letter being filled and sent, and a list of every letter with how it went.
- **Fixed:** the game's mailbox no longer shows up behind our mail window.
- The ATP tab is gone.

## v0.10.0-beta

Big update from Jamil's ideas and tests. Thank you, Jamil!

- **Auction Detonator window:** one click on "Auction Detonator UI" puts our own clean window over the auction house. "WoW UI" gives the game's window back at once, no /reload. Lost? Type /apedo wowui.
- **Buy screen:** Offers (the Sniper), Search and Lists in one tab. With the Sniper stopped, Offers shows the deals of your last scan; deals that are gone leave the list.
- **Post my bags (Sell tab):** every item of your bags in one list, the price of each one and why. Your rules per item: never below, never above, hold back N, post at most N. Enter posts the next one.
- **Recycle:** also finds the auctions you sell too cheap and offers to post them again higher (only when the gain beats the two deposits; never one with a bid). That one has its own button: Enter only cancels undercut auctions.
- **Ending bids (Buy screen):** reads the whole auction house (once every 15 minutes) and lists the auctions that end soon and take a bid. Two clicks to bid.
- **Mail window:** open a letter, collect all, Shift+click takes a letter, and a Send form with your alts, gold and COD.
- **Goblin Lists:** one window to manage every list (new, rename, delete, export, import, quantity, target price).
- **New look:** orange tabs, rounded buttons, a clean font in our window. "Invest" is now "Buy / Invest". One "?" next to the gear opens the screen's manual chapter.
- **Searches pause the Sniper** for a moment and it goes on by itself. Opportunities ignores old AH prices.

### Fixes

- **Price boxes:** "40g 50s" typed in the gold box is 40g 50s again (it became 4050 gold).
- Random bonus items keep their own price after a search; only your own auctions left says so; no error on the example chart; the Alerts "?" opens its own chapter.

## v0.9.6-beta

Simpler screens and fixes from Jamil's tests. Thank you, Jamil!

- **Sell is simple now:** price, quantity, total and a bigger Post button. "Details" opens the rest (chart, duration, deposit, listings); the lock keeps them open.
- **A "?" on each of our screens** opens its chapter of the manual.
- **Prices in gold, silver and copper boxes** in the Sales Cart, alerts, bids and Sniper targets.
- **Items with a random bonus** ("of the Owl", "of the Champion") have their own prices and their own rows in KABOOM, and the tooltip shows the bonus's stats.
- **KABOOM:** a deal that is not on sale anymore leaves the list.
- **Sales Cart:** your bags stay next to the cart; one click adds an item.
- **Chance to sell** follows the price you type and the real sales.
- **Price chart:** the tooltip goes to the point nearest the mouse.
- **Invest item page:** no more text over text; the facts sit in labelled columns.
- **Lists:** "Add to list" opens a menu with your lists and "New list...".
- **Sniper:** one button (click: start or stop; right-click: one round now). "Normal" is now "Worth", in the color of the deal's type.

## v0.9.5-beta

- **Opportunities:** a clean top. The title is now "Flip from vendors, get rich!" (hover it to see how many vendors are known). The three boxes (Only what sells, Only unlimited stock, Only this city) are one tidy column: no more text on top of text.

## v0.9.4-beta

Fixes from our first tester's report. Thank you, Jamil!

- **Price chart:** no fake example over an empty chart ("?" shows one). SELL/BUY ZONE moved to a legend below.
- **Posting:** a red server error ("Internal auction error") shows at once, in the server's words. If the auction appears a moment later, it counts as posted.
- **Top left corner:** the portrait no longer covers our tabs.
- **Invest:** AH SOLD, VENDOR SOLD and DE SOLD in one straight column. "Scan AH" works while the Sniper runs; an empty search scans the whole market.
- **Sieve is now Filter**, in every language.
- **Sniper: "Buy up to".** One key no longer buys 128 Linen Cloth.
- **Alerts:** the tab explains how alerts work. New: alerts for every item of a list in one click.
- **Lists from the Companion** come into the game on the next /reload. With a list picked, the Sniper and Invest show every item of it on sale.
- **After a scan**, closing the auction house can ask for a /reload so the Companion gets the new prices (ask, auto, off).
- **Opportunities:** "Only items seen selling" (on). The profit uses the price it really sold for.
- **Net worth:** soulbound items no longer count. Items waiting in your mail are saved too.

## v0.9.3-beta

- **Sales and purchases of materials are saved with their real price:** on WoW: Forever the auction mail of a material (ore, herbs, cloth) has its price in another field. The addon saved a sale as minus the auction house cut (8 Iron Ore: -2s 28c) and a purchase as 1 copper each. Now it reads the right field. Your sold prices (market value) no longer get those wrong numbers.

## v0.9.2-beta

- **Professions > Profit works again, and shows more:** every recipe your character can make, with the cost to make one (materials at the auction house or a vendor, the cheaper), the price it last SOLD for, how many are on sale now and the profit in %. Best profit first; a recipe with no sale yet shows "?" instead of being hidden. Before you open your profession window once, it shows the recipes your skill allows.
- **Make N, buy everything:** pick a recipe, set how many to make (with - and +), and see the shopping list: each material, how many to buy and where. "Buy materials" makes a list in the Buy tab and buys the auction house lines (one key per line). "Mark vendors on the map" pins the vendors that sell the rest, in walking order; at each vendor one click buys what the recipe needs.

## v0.9.1-beta

- **Prices are what really SOLD:** the market value, the price chart (24 hours, 7, 14 and 30 days), the Sniper's normal price, the KABOOM deals and the alerts now use the price items sold at, never a price that is only listed. A mount listed at 30x that nobody buys is no longer its price. Sales come from your scans (units that left the auction house, at the cheapest price) and from your own sales and purchases in the mail. New tooltip line "Sold (14 days)". After updating, the sold prices fill in with your next scans.
- **Sniper: On sale column.** You see how many are on sale. A resale deal needs them to sell within 14 days at the real pace: a flooded market is no deal.
- **WoW: Forever only:** Auction Detonator is now made just for WoW: Forever. It no longer loads in Retail, Mists of Pandaria Classic, Cataclysm Classic, Wrath, TBC Anniversary or Classic Era.
- **Goblin Inbox:** a window next to the mailbox with every letter: what is in it, its gold (or COD price) and its days left. The gold adds up in the corner. "Collect" takes every letter, or only the sold, bought, expired, cancelled or other ones. COD letters stay, and it stops when your bags are full.
- **Mail expiry warning:** the Goblin Gossip says "WARNING: <alt> mailing expiring in 2 days", with the alt in its class color. Set the days in the options.
- **Disenchant items to your enchanter:** in Goblin Mail, open an alt's list and tick "Disenchant items": every item that can be disenchanted goes to that alt.
- **New ATP tab** with three tools:
  - **What I Have:** the materials of your crafting queue, from your bags, bank and alts, what is missing, and where to get it (vendor with a map pin, or the auction house, one key per line).
  - **Disenchant:** one button disenchants the next item, and the disenchant book of the whole account shows each item, what you paid (or FOUND), the materials, what they really sold for, and the real profit.
  - **Ledger:** sales, purchases, resale (profit and sale rate), failed auctions (deposits lost) and expenses by day, for every character, with time and character filters.
- **Professions tab, two new sub-tabs:**
  - **Queue:** say how many of an item you want to have (the whole account counts); the addon crafts the rest, only when it pays. The craft panel next to the profession window crafts the queue.
  - **Cooldowns:** Mooncloth, transmutes and other profession cooldowns of every alt; the Goblin Gossip says when one is ready.
- **Goblin Vendor:** a window next to every vendor: buy back all, sell what a vendor pays more for than the auction house, and restock (type how many you want in your bags, one click buys the rest).
- **Buy tab search:** "linen cloth/x40/2s" (how many, the most per item), item level (i20-30), required level (10-25), quality (uncommon), usable and exact. Favorite (star) and recent searches.
- **Gold Nose removed:** its "79 sell on AH (8h)" looked like "79 sold in 8 hours", and the AH, Vendor and Sales lines already tell you the same.
- **Tooltip:** your own history of the item (sold, bought, sale rate, expired since the last sale), and Shift shows every price for the whole stack.
- **Ready for the Auction Detonator Companion (free PC app):** with the app installed, the addon keeps your new sales, purchases and news until the app has read them, and brings community prices into the game (marked as imported; your own newer prices always win). New option "Share my prices with the community" (off by default, prices only, no names). Without the app nothing changes.

## v0.8.7-beta

- **1 copper under, also for whole silver prices:** an item on sale at 19s 0c now gets 18s 99c (it got 18s). WoW: Forever takes copper in prices, for materials and for gear. Only if a copper post gets no answer from the server, the addon uses whole silver for that kind of item for a few days.

## v0.8.6-beta

- **The price is 1 under the cheapest, really:** Iron Ore at 6s 90c now gets 6s 89c (it got 23s 11c). The market value no longer jumps when the cheap listings are bought for a moment and only a dear one is left: it is now the typical price of each day, not its highest.
- **No false baits:** a price that 5 or more units sit at is the real price (10 auctions at 4s are not a bait). Only a few units far under the market are skipped.
- **The vendor never raises the price:** when a vendor pays more (Lesser Moonstone), the suggestion still goes 1 under the cheapest, with a red warning. Sell and the Sales Cart ask for a second press before posting under the vendor price.
- **Better price chart:** the middle line is always halfway between the lowest and the highest price, so you see at once if the price falls or rises. The left side shows the highest, the middle and the lowest price; next to the title is the cheapest price now.

## v0.8.5-beta

- **1c under the cheapest:** when the auction house shows prices with copper (like Leaded Vial at 74c), the suggestion is now 1c under the cheapest (73c), not 1s. The addon learns from the live listings when the server takes copper.
- **Your price is the price:** a price you type in the Sell tab (like 87c) is posted exactly as typed. It is no longer changed to 1s.
- **No false bait:** cheap listings with many units (74c on an 89c market) are no longer ignored as bait.
- **Real Sniper prices for items with random bonuses:** "of Healing", "of the Bear" and the other bonuses each have their own normal price now. Before, every Medicine Staff showed the 80g of the dearest bonus, and the Sniper found thousands of false deals.
- **Faster Sniper:** deals show while the round still reads the auction house, rounds come one after the other, and items that are not on sale anymore leave the list.
- **Sieve that works:** a new Sieve category (or name) counts from the next round, and "Sniff now" starts a new search with it at once. The Sieve's Search button no longer stops the Sniper.
- **Sieve layout:** nothing sits on top of the Clear and Search buttons anymore.
- **Craft route works when you open a profession:** on WoW: Forever the profession window reported 0/0 for its own line, so the craft panel found no route. It now reads the real level (like Tailoring 46/75).
- **The craft route is always there:** the panel next to the profession window shows the whole route, even before you buy the materials. Each step has the recipe icon, what one craft uses (as icons), ready / total, and up to which skill you craft it.
- **Recipe on hover:** hover a step to see the item, the materials with what is in your bags, from which skill to which you craft it, and the recipe's orange, yellow and green levels.

## v0.8.4-beta

- **Posting cost for every duration:** the Sell tab and the Sales Cart show the deposit for 2h, 8h and 24h (your pick in gold). The cart shows the total for the whole cart, and each line shows its own cost.
- **Map pins that work:** a click on an Opportunities item puts gold pins on the world map for every vendor of that item in your city (or the best vendor's map) and opens the map. The shopping route shows one numbered pin per stop. TomTom gets the pins too, when installed.
- **Only this city:** a new Opportunities filter shows only items sold by vendors on the map you are on.
- **Vendor resale in the tooltip:** hover an item at a vendor or in your bags: the cheapest NPC price and shop, the AH resale price, the profit and %, and GREAT DEAL when it pays.
- **Sell page after the cart:** after the whole Sales Cart is posted, the Sell page comes back clean (the cart and the item details no longer overlap).
- **Goblin Mail closes with the mailbox:** walking away from the mailbox now closes the panel too.
- **Profession levels of your alts stay right:** right after login the game can report 0/0 for a while, and that replaced the real levels (Goblin Mail showed 0/0). A known level is now never replaced by 0/0, and the addon reads the levels again a few seconds after login.

## v0.8.3-beta

- **Correct prices for stacked items (critical):** for items like Shredder Operating Manual pages, the listing price was divided by the number of auctions (1s for 11 auctions showed as 9c). The Sell tab, the Sales Cart, "On sale now" and the history now use the real price of one.
- **Wrong prices removed:** the impossible prices saved by that bug (with copper, which WoW: Forever does not allow) are cleaned once from your price history.
- **Always whole silver on WoW: Forever:** prices like 66c no longer appear; the addon rounds to silver like the game's own sell window.

## v0.8.2-beta

- **Sell tab shows every sellable item:** items with no vendor price (like Large Glimmering Shard and some reagents) were hidden from the Sell tab. They now show, and the reagent bag counts too.

## v0.8.1-beta

- **Gear posts fixed:** with 3 copies of an item (like 3 wands), one click now posts 3 auctions, each at the price of one. A server error ("Internal auction error") now shows at once instead of a long wait.
- **No more false disenchant deals:** items the game marks "Cannot be disenchanted" (crafted wands and others) no longer show a disenchant value, a DE deal or a GREAT DEAL for disenchanting.

## v0.8.0-beta

- **Sales speed:** "Sells ~12/day, post 4" on the Sell tab, in tooltips, in Invest and in Opportunities. Click it to post that many.
- **24h price chart:** every scan of the day, a middle line, a red BUY ZONE and a green SELL ZONE.
- **Junk:** grey items sell by themselves at any vendor (you can turn it off).
- **Net worth:** the Goblin Vault shows gold + items on all alts + auctions, day by day.
- **Shopping route:** Opportunities groups the best vendor items by vendor, in a short walk, with a map pin and one-click buying at each stop.
- **Professions:** vendor patterns join the level-up route; a new Profit mode shows what your recipes make for profit and buys the materials; a new craft panel next to the profession window crafts the route step by step.
- **Duration:** Auto or 2h/8h/24h; your last pick stays, and the picked button is gold.
- **Size:** auction house size and text size in the settings.
- **New manual:** 12 short pages in 6 sections, with a better scroll bar.

## v0.7.2-beta

- **Opportunities without visiting vendors:** the vendor list of the whole 1.12 world comes with the addon (thanks to CMaNGOS). A vendor you open is confirmed.
- The addon is now **GPL-3.0**, and its name is **Auction Detonator**.

## v0.7.1-beta

- **New Opportunities tab:** vendor items that sell for more on the auction house, best profit in % first, with the cheapest vendor, its city and its distance to the auction house. Click a row: map pin on the vendor.

## v0.7.0-beta

- **Invest is now KABOOM Opportunities:** the whole auction house, best profit first, in three types (AH, VENDOR, DE), with a scan button.
- **Tooltip:** disenchant materials for every item, and a GREAT DEAL mark for AH, vendor and disenchant.
- **Sniper:** profit and type columns, item tooltips, and an optional one right-click fast buy.
- **Professions:** target skill, your bags and bank used first, and a cart with prices and listings.
- **Goblin Mail:** full names (with the Forever surname), one button per alt and "Send to all alts".
- Our Sell tab takes the place of Blizzard's, and the Auctions tab shows what you get if everything sells.
