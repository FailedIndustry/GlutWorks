# Datanet

The city's computers, as things in the world: devices you can stand at, cables you can follow
and cut, data that lives somewhere and goes stale, and cards whose authority comes from a key
that sits in a particular box. It answers issue #81 ("Computer Systems") and supersedes the
`network` stack (#73, #74, #80), whose terminal screen it adapts.

It holds to two rules the project already has:

- **Secured by the world, never by a minigame.** Every way in is something a person does in the
  world: steal a card, talk a PIN out of someone, cut a cable so a door can't ask, carry a stick
  to a box nobody watches, take a key out of a machine with tools and time. Every way in leaves
  a trail somewhere, and where that trail ends up depends on the network too.
- **Nothing is drawn in screen space.** Devices show state with their lamps, their glass and the
  cables between them. Terminals are the exception the UI rule already names: their screen is
  drawn on the terminal's own glass, and anyone close enough reads it over your shoulder. Device
  options are `ix.worldui` text rows. Refusals and results are one private chat line.

It is built in five layers, each a pull request on the one before:

| Layer | Plugin | What it adds |
|---|---|---|
| 1 Fabric | `datanet` | Devices, cables, radio relays, segments, the console (screens on glass), terminals |
| 2 Data | `datanet` | Datasets, replicas on hubs, modules and sticks, live sync within a segment, merge on reconnect, sneakernet |
| 3 Authority | `datanet` | Keys held by devices, scoped certificates on cards, PINs, trust stores, revocation, readers on locks and fields, per-node fallback, taking keys |
| 4 Records | `civilrecords` | The regime's records, entries and access log as datasets; replaces `datafile` and `/ViewData` |
| 5 Sabotage and the city | `datanet`, `cityeconomy` | Taps, jammers, damage and repair, tamper alarms, the city's machines read cards and publish their stock |

## 1. Fabric

### Devices

A device is an entity whose class is registered as a device kind (`ix.datanet.RegisterKind`). The
registry, not the base class, makes it a device, so existing entities (`ix_combinelock`,
`ix_forcefield`) join without changing their base.

```lua
ix.datanet.RegisterKind("ix_dnet_terminal", {
	kind = "terminal",      -- what it is, shown in listings
	prefix = "T",           -- node IDs: T-4F21
	name = "Terminal",
	ports = 2,              -- how many cables can plug into it
	radio = nil,            -- range in units if it links by radio
	screen = true,          -- it has a console (layer 1)
	slots = {"usb"},        -- what can be fitted (layer 2 adds module, layer 5 tap)
	item = "dnet_terminal", -- what it packs into when unbolted
})
```

Every device has a **node ID** (`T-4F21`, persisted, `ent:GetNodeID()`), a **place** (the Helix
area it stands in) and a **state** table on the server (`ent.dnet`): settings, fitted items, keys
and trust (later layers). Devices are saved by `datanet` itself (`PLUGIN:SetData`, keyed by node
ID; they set `bNoPersist`). A map's Combine lock keeps its node ID in the schema's lock save.

**Placing and taking.** A packed device is an item (base `base_dnet_device`) whose data carries the
device's state, node ID included: placing it (the item's Place) puts the same node back where you
aim. Anyone can unbolt a device: hold Use, "Unbolt", several seconds of noise, and the device is an
item in your hands with everything it held. Its cables come off and stay on the floor as lost.
Stealing a box is a thing people do; whether anybody notices depends on the network (layer 5:
tamper alarms).

**Lamps.** A device shows its link on a lamp placed from its bounding box (so no model needs
measuring): dark when off or broken, slow red when it has no link, amber when linked but with no
hub to answer for it, steady blue when a hub answers (layer 2). Reading a lamp from across a room
is how you learn a door is cut off.

### Links

- **Cable.** Carry `cable_spool` (it is sold and counted in meters through `ix.stack`), hold Use on
  a device: "Run cable from here". The cable is now plugged in at that end and pays out from the
  spool in your hand as you walk, drawn for everyone from the port to your hand:
  - Carried past a corner, a door frame or a crate, it bends round it (on the floor below the bend
    when it can lie there) and comes off the bend again if you carry it back.
  - Tap Use on a wall, the floor or the ceiling within reach to clip it there; tap the clip you just
    put up to take it off again. A clip is never pulled off by walking on. This is how a cable goes
    up a wall, along a ceiling or round the edge of a room instead of across the floor.
  - At the end of what you carry (or of one cable's 30 m) it goes taut and holds you back; pull on
    past that and it comes out of the port it started at, still all on your spool.
  - Hold Use on another device: "Connect cable (12.4 m)". The length is the route it was laid
    along (port, bends and clips, port) plus a sag allowance, taken from your spools. Hold Use on
    the device you started from to reel it back in.

  A device has a few ports; a hub many. A laid cable keeps the route it was laid along (it is
  saved with it) and each stretch between two of its points sags on its own.
  - Either end, hold Use: "Pull cable to H-2A10" takes it out and gives you back what's left of it.
  - Shooting a cable cuts it. The meters are lost.
- **Radio.** A relay links to every other relay within its range that it can see (a world trace
  between their tops). Walls and the city's buildings decide what reaches. Jammers (layer 5)
  silence relays near them.

A device's **segment** is everything it reaches through cables and radio links. Segments are
recomputed at the end of any tick that changed a link, and `DatanetTopologyChanged` fires with the
devices whose segment changed. `DatanetCanLink(a, b, kind)` lets a plugin forbid a link (a
jammer); returning false is a decision.

### The console

A device with a screen draws a 64 by 16 character screen on its own glass, composed on the
server and sent to everyone near enough to read it (adapted from Oebelysk's terminal in #73). Tap
Use to step up: the view eases onto the glass and the keyboard goes to it. Escape steps away.
Pages are registered (`ix.datanet.RegisterPage`); a terminal's main menu lists the apps
(`ix.datanet.RegisterApp`) the session may open. Row 1 is the bar (realm, node, place, time), row 2
who's logged in, rows 3-14 the page, row 15 the message line, row 16 the keys.

Layer 1 apps: **NETWORK** (every device on this segment: node, kind, place, how it's linked) and
**THIS NODE** (its links: cable to whom and how long, radio to whom and how clear).

## 2. Data

### Datasets

A dataset is a named table of rows, registered by code:

```lua
ix.datanet.RegisterDataset("revocations", {
	title = "REVOCATIONS",
	columns = {"serial", "kind", "reason", "by", "time"},
	read = "net.read", write = "keys.revoke",   -- scopes (layer 3), nil = anyone on the realm
	limit = 2000,                               -- rows kept, oldest dropped first (append-only sets)
})
```

A **replica** holds some datasets for one realm. Each row has a key, a stamp (one counter for the
whole server, so the newest write is always known) and its origin; a deleted row keeps a
tombstone. Two replicas merge row by row, newest stamp wins. Replicas live in two tables
(`ix_dnet_replicas`, `ix_dnet_rows`) and in memory.

Replicas are held by things:

- **Hub** (`ix_dnet_hub`): a replica of every dataset of its realm. It answers for every device on
  its segment. Two hubs of one realm on one segment are one store (they merge when they meet,
  and every write goes to both). This is the peering the issue asks for.
- **Module** (`dnet_module` item, fitted into a device's module slot): a replica of the datasets
  that device needs. It answers for that device alone, without any network.
- **Stick** (`dnet_stick` item): a replica in your pocket.

### Live and stale

Every replica that a device on a segment holds (hubs, modules fitted to networked devices) is
**online**. A write made on a segment goes to every online replica of that realm on it. When a
link joins two segments, their replicas of each realm merge. When a link breaks, each side carries
on with what it has, and the two drift apart until something joins them again.

Each replica keeps, per dataset, when it last merged with a hub (`syncedAt`). Screens and module
lamps show how stale it is.

### Where a device asks

Each device has a **source** setting, set on THIS NODE at the device itself or from a console on its segment, by
whoever may configure it (from layer 3, a card with `net.configure` of the device's realm):

| Source | Answers from |
|---|---|
| HUB | a hub of its realm on its segment, or nothing |
| LOCAL | its fitted module, or nothing |
| HUB, ELSE LOCAL | the hub when one answers, else its module |

`ix.datanet.View(device, dataset)` returns the replica a device reads, and where it came from
(`"hub"`, `"local"` or nil). What a device does when the answer is nothing is its **fallback**
(layer 3).

### Sticks: sneakernet

Fit a stick to a terminal (hold Use, "Insert data stick") and its DATA STICK page offers, per
dataset the session may read or write: COPY FROM NETWORK, SEND TO NETWORK, ERASE. A device without
a screen (a lock with a module) merges its module with a stick of its realm as the stick goes in:
this is how an unnetworked door hears about a revoked card. A stick does not care who carries it.

## 3. Authority

### Keys

A **key** signs. It is a secret the server keeps (`ix_dnet_keys`; never sent to a client) and
names: its realm, its parent and the scopes it may grant. Keys are held by things, and holding a
key is the authority:

- A **root** key founds a realm. FOUND AUTHORITY at any terminal that holds no key makes one,
  sealed in that terminal, and issues the founder an administration card. The regime's root,
  CIVIL AUTHORITY, is made on first start and sealed in no terminal until staff seal it into one
  (`/DatanetSealKey`).
- An **issuing** key is signed by a root (or another issuing key) and limited to a set of scopes.
  The root's terminal makes one onto a stick; the stick installs it into another terminal, which
  becomes an issuing device. Stealing an issuing device compromises that key alone, and the root
  can revoke it.

Signatures are HMAC-SHA256 under the key's secret, over a canonical encoding of the claims. Only
the server can sign or check one; a card can be forged only by something that holds a key.

### Certificates and cards

A card is a `cid` (the regime's papers) or a `dnet_card` (a blank card anyone can make). It holds
one certificate in its data:

```
serial   C-7Q2M41          subject  {char, name, number}
issuer   K-CIVREG          chain    the issuing key's own certificate up to the root
scopes   {"login", "records.own", "door.civic"}
tier     1                 issued, expires
sig      HMAC(issuer secret, canonical claims)
```

Checking a card needs no network: the chain ends at a root the device trusts, every signature
holds, every scope is within what its issuer may grant, and it hasn't expired. What needs data is
whether it has since been **revoked** (dataset `revocations`) and, where a device asks for it,
whether its issue was **recorded** (dataset `issued`: a card a stolen key made off the books has
no row there).

**Scopes** are dotted names, matched exactly or by a trailing `*` (`door.*`). A tier is a named
preset of scopes for issuing (CITIZEN, UNIT, COMMAND, ADMINISTRATION for the regime; MEMBER, CELL
LEADER for a new realm), and decides whose cards Personnel may touch: only lower tiers.

**PINs** live on the card, like a smartcard's: set at first use, three wrong tries hold the card,
and only an issuing device with the card present frees it. Terminals ask for a PIN; doors don't.

### Trust

Each device trusts a set of roots (its **trust store**). A device the regime placed trusts CIVIL
AUTHORITY. A trust update is a row in dataset `trust` signed by a root the device already trusts
(rotating a root, adding a partner realm), so it reaches devices the way any data does: live on a
hub, or on a stick.

### Readers and fallback

Combine locks, forcefield posts and (layer 5) the city's machines read the cards you carry, with
no PIN. Each reader has a requirement (a scope: `door.civic`, `field.units`) and a **fallback**,
chosen per node by whoever configures it (scope `net.configure`):

| Fallback | When the device's source answers nothing |
|---|---|
| CLOSED | no one passes |
| SIGNATURE | any card that checks out passes, revoked or not |
| OPEN | everyone passes |

The Combine choose. OPEN on a back door means cutting its cable opens it; CLOSED on the front means
cutting it locks your own units out. A dead card presented to an online reader tells every Combine
visor. An offline reader can't tell anyone: its log lines go to its module, or to its outbox when it
has none, and its alarms wait until it next reaches a hub, then are raised as EARLIER.

A lock or field no authority has claimed (one a player just fitted to a door) pairs with the first
good card shown to it and joins that card's realm. Locks and fields that stood in the map before the
datanet belong to the regime.

### Taking a key

1. **Steal the issuing device.** Unbolt it and carry it off. It still holds its key; using it still
   needs a login with the right scopes, or the next way.
2. **Export it.** Logged in with `keys.export` at the device, with a stick fitted: KEYS, COPY TO
   STICK. Logged.
3. **Pull it from the hardware.** With a toolkit, hold Use on the device: "Open casing" (long, loud;
   an online device reports its casing opened), then with a stick fitted, "Dump key store" (longer).
   No login needed. Cut its cable first, or do it somewhere else after (1).

A stick holding a key is the authority: at any terminal, its KEYS page can issue cards and install
the key. A forged card passes every device that trusts the realm and doesn't check the record of
issue; hub-backed devices with LEDGER on catch it.

The regime's answers: revoke the issuing key (live on hubs, by stick elsewhere), or rotate the
root, which strands every card under the old one until it is issued again and every offline device
until someone carries it the update.

### Other realms

Nothing here belongs to the Combine. Anyone can craft terminals, hubs, relays, modules, sticks and
blank cards, found an authority at their own terminal and run a network the regime can't read. Two
realms share no data unless a device trusts both, and a device trusts a new root only by a signed
update or by someone who opened its casing: a terminal's TRUST page then adds roots from a stick with
no card asked, and a stick pushed into an open door teaches it the roots and keys the stick carries.
Planting your root in a Combine door is how its door comes to open for your cards.

## 4. Records

The regime's records (`records`, `entries`) and the access log (`audit`) are datasets of the CIVIL
AUTHORITY realm, so a terminal cut off from its hub can't read them, and a module can carry a copy
(and lose it to whoever takes the module). Apps: MY RECORD, CITIZEN RECORDS, PERSONNEL, ACCESS LOG.
The third-party `datafile` plugin and `/ViewData` are removed, their rows moved into records once.

## 5. Sabotage and the city

- **Damage**: devices take damage and break: a dark lamp, no links, nothing answered. A toolkit and two lots
  of electronic components repair one (hold Use, "Repair it").
- **Jammer**: switched on with a tap of Use, it silences every relay within its reach; its lamp blinks while
  it jams.
- **Tap**: clipped onto a hub's, junction box's or terminal's cable port, it keeps a copy of every row written
  across that segment, whatever the realm. Unclipped and plugged into a terminal's stick port, it reads like
  a stick (DATA STICK, [R]). Only Examine shows one is there.
- **Tamper**: unbolting a networked device, or starting on its casing, tells the visors where (layer 3).
- **Rotating a root** (KEYS, [O] twice, with `keys.admin` at the device the root is sealed in): a new root
  takes the old one's place, the regime's registry is made again under it, and an update signed by the old
  root goes into dataset `trust`. A device switches its trust when it reads that update, through its hub or
  on a stick pushed into it. From then on cards under the old root are dead there; devices that never hear
  it keep the old trust (the thief's cards with it) and refuse the new cards. The realm's data carries over:
  the server keeps that the two roots are one realm. Postings and papers are signed again at their next load.
- **The city's machines**: the city safe, ration stations and depot pads are reader kinds. Who opens the safe
  or operates a station or pad is decided by the cards carried (`econ.safe`, `econ.ration`, `econ.depot`), with
  each node's fallback. One that reaches a hub writes what it holds to dataset `stores` once a minute, read on
  a terminal's CITY STORES; one cut off goes quiet, and the screen shows how long since it was heard.
