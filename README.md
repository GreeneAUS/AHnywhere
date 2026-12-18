# AHnywhere

AHnywhere is a Windows app and a World of Warcraft Forever addon. It downloads the Forever auction house you choose, once an hour, and lets you search those prices without standing at an auctioneer.

**[Download AHnywhere 1.3.2](https://github.com/GreeneAUS/AHnywhere/releases/tag/v1.3.2)**

The download is one file, `AHnywhere-1.3.2.exe`. Copy it to any Windows PC and run it. It does not need a separate .NET install.

## Made with AI

I don't do addon dev, AHnywhere is made with AI. Expect bugs.

If one shows up, open a [pull request](https://github.com/GreeneAUS/AHnywhere/pulls) or an [issue](https://github.com/GreeneAUS/AHnywhere/issues), or send a message to [@GreeneAUS](https://github.com/GreeneAUS).

## What you need

- Windows
- World of Warcraft Forever
- A free Battle.net API client, used only to download public auction data

## Setup

1. Download `AHnywhere-1.3.2.exe` from the [1.3.2 release](https://github.com/GreeneAUS/AHnywhere/releases/tag/v1.3.2) and run it.
2. Create a Battle.net client at [develop.battle.net/access/clients](https://develop.battle.net/access/clients). Set the redirect URL to `https://localhost`.
3. Paste the Client ID and Client Secret into AHnywhere.
4. Choose the Forever auction house to track, such as EU PvE Alliance or US RP PvP Horde.
5. Set the AddOns folder. Forever usually keeps addons in `World of Warcraft\_forever_\Interface\AddOns`. Browse can start at the game folder and will select `Interface\AddOns` when it finds it.
6. Click **Save**, then **Install addon**.
7. At the character screen, enable AHnywhere. In game, type `/reload` after prices update, then `/ah`.

An Undermine Exchange key is optional. Sign in with Patreon at [undermine.exchange](https://undermine.exchange), paste the free API key, and Save. Leave it blank to use Blizzard prices only.

## The Windows app

- Pick one Forever auction house. Prices update for that house only. The choices are US and EU, each with PvE, PvP, RP, and RP PvP, for Alliance and Horde.
- Battle.net client id and secret. The app uses that pair only to download public auction data.
- Optional Undermine Exchange key for extra prices. Stackables stay on the Blizzard snapshot when Undermine has no commodities file for that house.
- **Install addon** writes AHnywhere into the Forever AddOns folder.
- **Update now** downloads the current hour. The app keeps running and saves each new hour after that.
- **To tray** hides the window and leaves the red icon in the notification area. Closing the window does the same. The title-bar minimize button keeps AHnywhere on the taskbar. Right-click the tray icon to exit.
- **Start with Windows** launches the current `AHnywhere.exe` in the tray. Signing in follows the new exe, not an older copy.
- **Logs** shows what the updater last did.
- **How to get API keys** opens the same setup notes inside the app.

Blizzard updates auction prices once an hour. AHnywhere saves each new hour. In WoW, `/reload` loads them.

## In game

`/ah` and `/ahnywhere` open the auction house window filled with the hourly snapshot. You can do this anywhere, not only at an auctioneer.

- Search by item name or item id.
- Filter by category, level, quality, and usable, and sort the results.
- Each row shows min, median, average, quantity, listing count, and the Undermine price when you have a key.
- Click an item to see its price ladder.
- Shift-click an item in that window to put its link in the open text box, or in chat.
- Right-click a bag item while the price window is open. That click uses the item. It is not blocked.
- If the normal auction house window cannot load, AHnywhere opens its own list instead. That list has the same search and the same price columns.
- A red `/reload` button flashes on the price list when the loaded prices are more than an hour old.
- Chat can repeat that warning. In the app, choose off, once per session, or every 1, 2, 5, 10, or 30 minutes. Save, then `/reload`. The repeating chat line has a **Pause until next hour** link.
- When your character matches the tracked house, the snapshot is also written into Auctionator and Crafter's Journal. A newer Auctionator scan is kept. `/ah` still searches the hourly snapshot. A character on a different house can still search the tracked house with `/ah`, and those prices are left out of Auctionator and Crafter's Journal.
- Buying, selling, bidding, and your auctions need an auctioneer. The window away from the auction house is the last hourly scan.

While you are standing at the auction house, `/ah` is the live house.

## Source

| Path | What it is |
| --- | --- |
| `app/` | The Windows app (C#, .NET 8, Windows Forms) |
| `addon/AHnywhere/` | The in-game addon |
| `addon/AHnywhere_Data/` | The generated price snapshot the app installs |
| `update.ps1` | The same hourly updater, as a script |
| `addon/AHnywhere/CHANGELOG.md` | Version history |

`secrets.json` and `config.json` stay on your PC. Copy `secrets.example.json` and `config.example.json` if you run `update.ps1` yourself. The generated `Prices.lua` snapshot is not in this repo. **Install addon** or **Update now** writes it.

To build the single-file exe you need the .NET 8 SDK:

```powershell
dotnet publish app\AHnywhere.csproj -p:PublishProfile=Standalone
```

That profile is `app/Properties/PublishProfiles/Standalone.pubxml`: self-contained, single-file, Windows x64.
