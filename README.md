# YGlOve
yugioh through LÖVE

## Playing

Run with LÖVE (`love .`). The title screen offers three ways to play:

- **Local Duel (hotseat)**: pick a `.ydk` deck for each player; both seats share one screen.
- **Host a Game**: pick your deck and a port (default 7911) and wait. Tell the other player your IP address and the port.
- **Join a Game**: pick your deck, enter the host's address and port, and connect.
- **Edit Decks**: create and manage your `.ydk` decks

The host runs the duel and is seated as player 1 or 2 at random; the client only receives the part of the
board its player may see (opponent hand, deck, and face-down cards are never sent). Both players need the same
`.cdb` files if they want card names; only the host needs the card scripts. On Windows, allow LÖVE through the
firewall on the host (and forward the port if you play over the internet).

| Folder | Contents |
| --- | --- |
| `assets/cards/` | `.cdb` card databases (subfolders are searched too) |
| `assets/scripts/` | EDOPro card scripts, found by file name in any subfolder |
| `assets/pics/` | Card art as `<code>.jpg`/`.png` in any subfolder (`field/` is skipped); text frames are used when missing |
| `assets/strings.conf` | Optional: EDOPro's `strings.conf`, for engine prompts and effect descriptions |
| `decks/` | `.ydk` decks |

Controls: click a highlighted card to see its available actions, click highlighted zones to place cards,
right/left click a graveyard, banish or your Extra Deck to browse it, `Esc` leaves the duel (forfeits a network duel).
Piles holding usable cards (Extra Deck summons, Graveyard/banish/Deck effects) are outlined in yellow: click the pile,
then the card, then pick its action. The "Chain: On/Off" button (or the `C` key, or "Chain Off" in a chain prompt)
toggles chain mode; when off, optional chain windows are skipped automatically, but forced chains are still prompted.
The setting is local to your client and is not saved between runs.
In hotseat play the screen hands over to the other player (with a "pass the controls" curtain) whenever the core asks them for input.

Developer flags: `love . --smoke [steps]` (headless autopilot duel), `love . --uisim [steps]`
(plays through the real UI with simulated clicks), `love . --nettest [steps]` (host + client over loopback TCP, also checks
that no hidden cards leak to the client), `love . --netshot [steps]` / `love . --shot <request kind> [n]` (screenshots to the save folder).

## Engine usage

```lua
local engine = require("src.engine.core")
engine.init()                                   -- opens assets/cards/*.cdb
local card = engine.db.getCard(89631139)        -- plain Lua table (name, atk, setcodes, ...)

local duel = engine.Duel.new()
duel:addDeck(0, mainCodes, extraCodes)
duel:addDeck(1, mainCodes, extraCodes)
duel:start()
local status, messages = duel:run()             -- messages = { { type, data }, ... }
duel:setResponse(0)
```

Higher level, `src/game/match.lua` runs a whole duel: it decodes core messages (`src/engine/protocol.lua`),
keeps a field snapshot (`src/engine/field.lua`), a log, and the pending `request`:

```lua
local match = Match.new({ decks = { deckA, deckB } })
match:start()
match.request                                   -- { kind = "idle", player = 0, summon = {...}, ... }
match:respond(protocol.command(0, 2))           -- e.g. Normal Summon the 3rd summonable card
```

`src/engine/ffi.lua` is the only file that declares C functions; use `engine.sqlite` and `engine.Duel` instead of calling the DLLs directly.