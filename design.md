# No se que hay en la heladerApp

An app that remembers for you what needs to be bought for the house!

 
## 1. Requirements
 
### Functional
 
- **Shopping list**
  - Add products.
  - Edit product names after creation.
  - Each product has a "lifetime" (`lasts_days`); when it expires it shows up as *missing* automatically.
  - Mark a product as bought (one tap).
  - Mark a product as empty (one tap).
  - View the shopping list (what is missing).

### Home screen

- Show products as stickers placed freely on a board that scrolls vertically.
  The board is a notebook page with a tab for each list. Its lines and holes scroll
  with the stickers.
  Each one has its name below, always upright. Do not draw a card or square
  background around them. Use a placeholder icon when there is no saved image.
- Stickers and names never overlap each other. Collisions use a convex outline
  of the drawing with its white border, so notches count as filled.
- **Acomodar**, or **Mover o girar** in a product's menu, starts arranging: drag
  to move. The curved arrow at the top left turns the sticker, the straight one
  at the top right resizes it, and two fingers do both. A sticker slides along
  the ones in its way and is outlined in red while it can't follow the finger.
  Taps don't change status until **Listo**.
- A held sticker rises over a shadow, shakes as it is carried and presses back
  when released. This is only visual: collisions ignore it, and stickers at rest
  have no shadow. It doesn't shake when the system asks for reduced motion.
- The board is always 400 units wide and scales to the screen, names included,
  so an arrangement stays free of overlaps on any phone.
- Dragging the background scrolls the board, with a mouse too. The scrollbar is
  always visible when there is more to see and has its own strip at the side.
- New products take the first gap from the top, four per row. If a longer name
  or a new drawing no longer fits, that sticker moves to the nearest gap.
- Products don't change place with their status. **Para comprar** hides the rest
  and closes the empty bands between stickers, without saving that change.
- The arrangement belongs to each phone and is not synced.
- Show available/bought product images in full color. Show products that need
  buying in grayscale.
- A short tap toggles status: a product that needs buying is marked bought;
  an available product is marked empty. Use the existing repository operations
  so changes persist and sync as before.
- A long press opens the product actions: **Cambiar nombre**,
  **Cambiar duración**, **Cambiar dibujo**, **Mover o girar**, and **Eliminar**.
- Keep the **Todo / Para comprar** filter, **Agregar** flow, and household and
  people management button available on the home screen.
- The look is a cozy café: cream, caramel and coffee-brown outlines, with green
  for the main action. Colors are in `cafe_theme.dart`, for the whole app.
  `CafeButton` has an edge below and sinks when pressed; the chosen filter stays
  down.
- **Tu hogar** has the same sign, and a card (`CafePanel`) for each topic: people,
  sync and reminders. **Personas** shows everyone in the household, starting with the
  person of the phone, with a drawing each makes of themselves in the sticker editor,
  or their initial. Tapping someone else offers to take them off the list, for those
  who left: each phone that joins is a new person, and nobody tells when one leaves.
  It doesn't disconnect a phone. If it is still in the household, it puts itself back
  on the list the next time it syncs. Dialogs, menus and forms get their outlines from the theme.
- The name of the app is on a sign, with the household's on a tag. **Acomodar**,
  **Agregar** and **Hogar** are on a bar at the bottom, outside the board, which
  shows the instructions and **Listo** while arranging.

### Stickers

- A product's image is a sticker drawn in the app and stored as SVG, so it stays
  sharp at any size. `StickerDrawing` is the shared model: an ordered list of
  shapes on a 300×300 canvas.
- Drawing tools: **Relleno** closes the outline when the finger lifts and fills
  it with the outline color; **Línea** draws strokes without fill; **Borrador**
  removes the whole topmost shape that is tapped. Undo and redo cover erasing
  and clearing too.
- Files contain only the drawing. The plain white cut-out border is added when
  displaying it (`sticker_painter.dart`), so its look can change, and effects can
  be layered on top, without touching or re-syncing saved stickers.
- **Glitter** and **Brillo**, above **Usar dibujo**, add each effect to the
  sticker and show it on the drawing right away. Glitter can be gold, silver,
  pink or light blue, and the shine glossy or matte, which spreads the light
  without a sharp glint. New drawings start with both.
  The choice is saved in the SVG (`data-effects`), so it syncs with the drawing.
  Stickers without that attribute, and PNG drawings, have both in their first
  variety: gold and glossy.
- With **Brillo**, stickers shine like plastic: a glint runs along the inside of
  their outline, and a reflection crosses them while they are carried. The lamp
  is fixed at the top left of the screen, so the glint moves around a sticker as
  it turns. A faint shade on the far edge shows the relief on white stickers.
- With **Glitter**, they have flakes under that coating lit by the same lamp. Each flake leans
  its own way and flashes when it catches the light, more where the coating
  glows. It twinkles when a sticker moves, turns or shakes and when the board
  scrolls, unless the system asks for reduced motion, and never by itself. Every
  color goes from almost white to a deeper tone. On products that need buying it
  is always silver, so their grayscale still stands out.
- Glitter and shine are one fragment shader (`sticker_shine.frag`) over the drawing. It uses
  a map of the way and distance to the nearest edge (`StickerSurface`), computed
  once per drawing in the background. It is never saved or synced, and stickers
  are shown plain until it is ready or if the device can't run the shader.
- The app reads only the SVG subset it writes: `<path>` elements with absolute
  `M`/`L`/`Q`/`Z` commands. Anything else shows the placeholder icon.
- PNG drawings from earlier versions are still displayed, with the same border.
  They can be replaced but not edited.

### App background

- Use a shared decorative background across the app, behind screen content.
- The base color is warm beige (`#f5f0df`) with scattered kitchen-style SVG
  icons in gold (`#eec364`): spoon, fork, mug, heart, and star. Do not use
  knives or other sharp utensils; preserve the mug and spoon's white highlights.
- Scatter icons deterministically for each screen size, with a minimum gap
  between their bounding circles. Allow icons to be cropped at screen edges.
- Fade the icons toward the center with an elliptical radial mask: about 6%
  opacity in the center, ramping to full visibility near the edges. Keep the
  mask on the icons only so the base color remains solid.
- Add a subtle, static paper grain over the base and icon layers, beneath screen
  content. The texture must not intercept input or distract from the UI.
- Keep the base background color in the app theme. Icon color is baked into the
  SVG fills, so update those fills when changing the icon palette. Ensure the
  background does not intercept input or draw over screen content.

- **Sync with other people in the household**
  - Over local WiFi / LAN, with no server and no third parties.
  - From anywhere, through our server, for homes with the paid plan (see
    [Server](#16-server-in-progress)).
  - Consolidates the lists of everyone in the house.

### Non-functional
 
- Its id is `com.heladerapp`, on Android and iOS. It can't change once it is published.
- On the phone it is **HeladerApp**, with a happy fridge that is a placeholder until there
  is a logo. The drawing is `assets/icon/icon.svg`, and `assets/icon/play-store-512.png`
  is the one for Google Play. A new logo replaces the `ic_launcher*` and `ic_notification`
  files in `android/app/src/main/res`, and the `AppIcon` ones in `ios/`.
- Android first, iOS later (sisters have iPhones). Flutter, one codebase. iOS is on hold
  until there is a paid Apple account and a Mac, which can also be rented by the minute.
  Its code stays, so nothing new may depend on Android alone.
- Scale: 2 people now, designed for up to ~10 per household.
- Easy pairing: QR code, then automatic discovery.
- **CAP**: we choose Availability + Partition tolerance. The app always works offline; consistency is eventual. If an item gets bought twice, that's not a problem.
- **Zero friction**: every action is a tap. No quantities, no confirmation dialogs, no typing amounts.
- Only someone holding the household secret can join or sync (see [Security](#6-pairing-and-security)).

### Non-goals (v1)
 
- Quantities. A product lasts `lasts_days` whether you bought 1 or 20.
- Purchase history / analytics.
- Syncing when not on the same network, without the paid plan.
- Real admin roles (nothing central can enforce them).


## 2. Architecture
 
Each phone is fully self-contained and works offline. Two phones sync directly when
they can reach each other on the same network. The server is one more device to sync
with, always on and without a screen.

```mermaid
flowchart LR
  subgraph A["Phone A"]
    UI["Flutter UI"] -->|"plain Dart calls"| Repo["Repositories"]
    Repo --> DBA[("SQLite<br/>and drawings")]
    Wifi["SyncService<br/>finds phones, answers them"]
    SyncA["heladera_sync<br/>SyncClient asks<br/>SyncHost answers"]
    Wifi --> SyncA --> DBA
  end
  subgraph B["Phone B, the same"]
    SyncB["heladera_sync"] --> DBB[("SQLite<br/>and drawings")]
  end
  subgraph S["Server"]
    Http["HeladeraServer"] --> Reg["Registry<br/>who can come in"]
    Http --> SyncS["heladera_sync<br/>SyncHost answers"]
    SyncS --> DBS[("a folder per home:<br/>SQLite and drawings")]
    Reg --> Central[("central.sqlite")]
  end
  SyncA <-->|"Wi-Fi, signed with the household secret"| SyncB
  SyncA -->|"internet, with the phone's key"| Http
```

There are three Dart projects in this repository:

| Where | What it has | Needs Flutter |
|---|---|---|
| `lib/` | The app: screens, repositories, reminders, and finding phones on the network | Yes |
| `packages/heladera_sync/` | What phones and the server must do the same way: tables, merge rules and messages | No |
| `server/` | Who can come in, and a folder per home | No |

What is in `heladera_sync`:

| Piece | What it does |
|---|---|
| `HouseholdDatabase` | The tables and their migrations. `AppDatabase` is the phone's |
| `SyncMergeEngine` | The merge rules ([§4](#4-merge-rules)) |
| `SyncStore` | Reads what the other one doesn't know, checks and merges what arrives, and remembers how far each one got |
| `SyncClient` | The half of a sync that asks |
| `SyncHost` | The half that answers. It is all the server needs |
| `SyncPeer` | How `SyncClient` reaches the other end: `WifiSyncPeer` (in the app) or `ServerSyncPeer` |
| `SyncSignature` | How phones on the same network prove who they are |
| `DrawingStore` | Drawings by the hash of their contents |

Key points:

1. **UI → backend is not HTTP.** UI and logic live in the same process, so the "API" is a Dart repository class. It stays that way with the server: a change is saved on the phone first and synced later. The network-reachable endpoints are sync and image transfer.
2. **The rules exist once.** If phones and the server merged differently, they would never agree, so neither has its own version.
3. **mDNS is discovery only.** It returns `ip:port` of peers in the household. The actual sync is a direct HTTP request to that address.
4. **Sync triggers**: app comes to foreground, a peer appears via mDNS, and after a local write (debounced). iOS can't sync in the background, and that's fine.

## 3. Data model

These tables are in `HouseholdDatabase`, on each phone and in each home of the server. What the server keeps besides them is in [Server](#16-server-in-progress).

All ids are **UUIDs generated on the device** (no auto-increment ids, so offline devices never collide). Times are UTC epoch milliseconds.
 
```sql
CREATE TABLE household (
  id          TEXT PRIMARY KEY,
  name        TEXT NOT NULL
);
 
CREATE TABLE member (
  id            TEXT PRIMARY KEY,           -- also the device/install identity
  household_id  TEXT NOT NULL REFERENCES household(id),
  name          TEXT NOT NULL,
  updated_at    INTEGER NOT NULL,
  deleted_at    INTEGER,                    -- taken off the list of people
  seq           INTEGER NOT NULL,           -- local sync sequence, see §5
  image_src     TEXT,                       -- their own drawing, like a product's
  image_updated_at INTEGER
);
 
CREATE TABLE product (
  id               TEXT PRIMARY KEY,
  list_id          TEXT,                    -- the list says who sees the product
  household_id     TEXT,                    -- unused since v6
  name             TEXT NOT NULL,
  lasts_days       INTEGER NOT NULL,
  last_bought_at   INTEGER,                 -- NULL = never bought
  last_emptied_at  INTEGER,                 -- NULL = never marked empty
  updated_at       INTEGER NOT NULL,        -- covers name, lasts_days, deleted_at
  deleted_at       INTEGER,                 -- soft delete
  seq              INTEGER NOT NULL,
  image_src        TEXT,                    -- drawings/<sha256>.svg (or .png), nullable
  image_updated_at INTEGER,                 -- when image_src was set; NULL = before v4
  last_writer_member_id TEXT NOT NULL DEFAULT '' -- breaks ties, see §4
);
 
-- Local only, never synced
CREATE TABLE peer (
  member_id    TEXT PRIMARY KEY,            -- or the id of the server's copy
  pull_cursor  INTEGER NOT NULL DEFAULT 0,  -- highest of THEIR seq I have received
  push_cursor  INTEGER NOT NULL DEFAULT 0,  -- highest of MY seq I have sent them
  address      TEXT                         -- where it was last time, only a hint
);
 
CREATE TABLE list (
  id            TEXT PRIMARY KEY,
  household_id  TEXT,                       -- NULL = private to this phone
  name          TEXT NOT NULL,
  color         TEXT NOT NULL,              -- of the paper: pink, mint, blue…
  restocks      INTEGER NOT NULL,           -- 0 = its products are bought once
  created_at    INTEGER NOT NULL,           -- order of the tabs
  updated_at    INTEGER NOT NULL,
  deleted_at    INTEGER,
  seq           INTEGER NOT NULL,
  last_writer_member_id TEXT NOT NULL DEFAULT ''
);

-- Local only, never synced: always empty on the server
CREATE TABLE sticker_placement (
  product_id   TEXT PRIMARY KEY,            -- no foreign key: sync replaces product rows
  x            REAL NOT NULL,               -- center, in board units (board width = 400)
  y            REAL NOT NULL,
  scale        REAL NOT NULL,
  rotation     REAL NOT NULL                -- clockwise radians
);

CREATE TABLE reminder_schedule (             -- local only too, see §14
  id        TEXT PRIMARY KEY,
  weekdays  INTEGER NOT NULL,               -- a bit per day, from Monday
  hour      INTEGER NOT NULL,
  minute    INTEGER NOT NULL
);

CREATE TABLE local_state (
  key    TEXT PRIMARY KEY,                  -- 'seq_counter', 'household_secret', ...
  value  TEXT NOT NULL
);
```

A product belongs to a list, and the list says who sees it: its household, or
only this phone when it has none. See [Lists](#15-lists).
Schema version 2 adds nullable `product.image_src`; version 1 installs are
migrated in place. Schema version 4 adds nullable `product.image_updated_at`.
Version 5 adds the local `sticker_placement` table. Version 6 adds `list` and
`product.list_id`, and moves the household's products to its first list and any
others to a private one. Version 7 adds the drawings of people, and forgets how far
each sync got: the previous version ignored the ones it received, so syncing from
zero, once, brings them.
Sticker files live under the app documents directory in `drawings/`, named by
their SHA-256: SVG for stickers, PNG for drawings made by earlier versions.
Product rows store only the relative path.
 
```mermaid
erDiagram
  HOUSEHOLD ||--o{ MEMBER : has
  HOUSEHOLD |o--o{ LIST : shares
  LIST ||--o{ PRODUCT : has
  PRODUCT ||--o| STICKER_PLACEMENT : "is placed at, on each phone"
  HOUSEHOLD {
    text id PK
    text name
  }
  MEMBER {
    text id PK
    text household_id FK
    text name
    text image_src
  }
  LIST {
    text id PK
    text household_id FK "null if private"
    text name
    text color
    int restocks
  }
  PRODUCT {
    text id PK
    text list_id FK
    text name
    int lasts_days
    int last_bought_at
    int last_emptied_at
    text image_src
  }
  STICKER_PLACEMENT {
    text product_id PK
    real x
    real y
    real scale
    real rotation
  }
```

`member`, `list` and `product` also have `updated_at`, `deleted_at` and `seq`.

### Derived status (never stored)
 
There is no `in_fridge` column. It's computed when displaying:
 
```
needs_buying(p) =
     p.last_bought_at IS NULL
  OR p.last_emptied_at > p.last_bought_at
  OR (p.list.restocks AND now >= p.last_bought_at + p.lasts_days * 1 day)
```
 
- Tap **Bought** → `last_bought_at = now`. That is later than any earlier `last_emptied_at`, so the product is no longer missing.
- Tap **Empty** → `last_emptied_at = now`. The product shows as missing immediately.
- No background job is needed to flip products to "missing", because the status is computed on read.
### Sync identity
 
- `member.id` doubles as the device id. One install = one member.
- Users are minimal: `id` + display name.

## 4. Merge rules
 
Merging is per row, when an incoming row `r` meets a local row `l` with the same id. These rules are **commutative, associative and idempotent**, so it doesn't matter in what order or how many times rows are applied.
 
| Field | Rule |
|---|---|
| `last_bought_at` | `max(l, r)` (NULL counts as smallest) |
| `last_emptied_at` | `max(l, r)` |
| `name`, `lasts_days`, `deleted_at` | take the whole group from the row with the greater `updated_at`; tie-break by the greater `member_id` of the last writer |
| whole `list` row | take it from the row with the greater `updated_at`; tie-break by the greater `last_writer_member_id` |
| `product.list_id` | never changes |
| `image_src`, `image_updated_at`, of products and people | take both from the row with the greater `image_updated_at` (NULL counts as 0); tie-break by the greater `image_src`. A row without an image never replaces one that has it |
 
Consequences:
 
- Two people both buy milk offline: both timestamps arrive, the later one wins, and one purchase is "dropped". **This is accepted by design.**
- Buy and empty happen on different phones: both timestamps are kept, and the status is derived from the two. No lost update.
- Delete vs. edit: whoever has the later `updated_at` wins. It's a grocery list, so that's fine.
- Clock drift between phones can make a timestamp slightly wrong. Worst case is a product showing as missing a bit early or late. If it ever matters, upgrade `updated_at` to a hybrid logical clock; the schema doesn't change.


## 5. Sync protocol

A sync is always the same four questions: who are you, what do we each lack, here are
the drawings, now save it. `SyncClient` asks them and `SyncHost` answers. Only the way
to get there changes:

| | Between phones | With the server |
|---|---|---|
| How it is found | mDNS, or a typed IP | A fixed address |
| Who starts | Either one | Always the phone |
| Who are you | `POST /sync/verify` with a nonce | `GET /sync` |
| How a phone proves it | Signs everything with the household secret | Sends its own key |
| How the other one proves it | Signs its answers with the same secret | HTTPS |
| Private on the way | No | Yes, with the HTTPS that the hosting adds (step 5) |
| `/sync/manifest`, `/sync/images/…`, `/sync` | The same | The same |

The rest of this section is about phones on the same network. For the server, see
[§16](#16-server-in-progress).

```mermaid
sequenceDiagram
  participant A as Phone A
  participant LAN as Local network (mDNS/DNS-SD)
  participant B as Phone B HTTP server
  Note over A,B: Both apps are open, in the same LAN, and have a household
  A->>A: Bind HTTP server on 0.0.0.0:47622
  B->>B: Bind HTTP server on 0.0.0.0:47622
  A->>LAN: Advertise _groceries._tcp + port + TXT metadata
  B->>LAN: Advertise _groceries._tcp + port + TXT metadata
  A->>LAN: Browse for _groceries._tcp
  LAN-->>A: Resolved service: addresses, port, version, household hash, member ID
  A->>A: Reject unsupported version, other household, self, or unusable endpoint
  Note over A,B: Discovery gives a route, not proof of identity#59; no list rows are sent yet
  A->>B: POST /sync/verify + timestamped HMAC + random nonce
  B->>B: Validate HMAC, timestamp, household and request identity
  B-->>A: Signed member ID, household hash, version 4 and echoed nonce
  A->>A: Validate signature, nonce and advertised member ID
  A->>A: Read cursors and select bounded outgoing changes
  A->>B: POST /sync/manifest {cursors, changes, available hashes}
  B->>B: Read-only snapshot of bounded rows in both directions
  B-->>A: Signed snapshot token, changes and missing image hashes
  A->>B: POST /sync/images/<hash> (signed raw SVG or PNG)
  A->>B: GET /sync/images/<hash> (signed request)
  B-->>A: Signed raw SVG or PNG
  A->>B: POST /sync {snapshot token, same changes} + HMAC
  B->>B: Verify all negotiated files, transactionally merge rows/cursors
  B-->>A: Signed {member_id, changes, cursor}
  A->>A: Validate response and transactionally merge rows/update cursors
```
 
### Discovery, servers, and data exchange

Each phone runs the same two network roles at once:

- **HTTP server:** while the app has a household, it binds an HTTP server to
  all IPv4 interfaces (`0.0.0.0`) on port `47622`. This lets another device on
  the local network reach it. The server exposes `POST /sync/verify`,
  `POST /sync/manifest`, `POST /sync`, and authenticated binary
  `GET`/`POST /sync/images/<sha256>` routes.
- **mDNS/DNS-SD advertiser and browser:** each phone registers and searches for
  the service type `_groceries._tcp`. Its DNS-SD TXT metadata contains `v`
  (protocol version), `hh` (SHA-256 hash of the household ID), and `mid` (the
  stable member/device ID). It does not publish the household secret or grocery
  rows.

mDNS/DNS-SD is local-network service discovery: it lets a device ask which
nearby devices offer a named service and resolves those services to reachable
addresses and a port. It avoids guessing or scanning IP ranges. Image sync
requires protocol version `4`, a matching household hash, a different member
ID, a valid port, and usable resolved addresses. Version 3 added SVG stickers,
which version 2 rejects, and version 4 added lists. Older advertisements are
recognized so the app can explain that both phones need the update.
The stable member ID identifies a peer; its IP address is only a replaceable
route and may change.

Discovery metadata is not trusted authentication. Another device can observe
or forge an advertisement, so the app first sends `POST /sync/verify` with no
list data. That request and its response are signed with the household's shared
secret using HMAC-SHA256 and a timestamp. The client also includes a fresh
random nonce; the response must echo it, identify the same member ID that
mDNS advertised, and declare protocol version 4. Older peers are rejected
with an explicit update-both-devices error.

Before row exchange, the initiator sends an authenticated, read-only manifest
request. It snapshots the exact bounded cursor range for both directions,
reports missing content-addressed image hashes, and does not update rows or
cursors. The devices transfer only those files as raw bytes in separate
signed requests. The existing `/sync` exchange then applies product rows and
updates peer cursors transactionally. If any required transfer fails, `/sync`
is not sent. Hashes are verified on upload and temporary files are renamed into
place atomically. A missing local file is omitted from that exchange's image
reference, which never replaces an image the other phone has. The row merge
rules are described in [§4](#4-merge-rules).

Automatic sync begins when a matching peer is discovered, after a local change
(debounced by 700 ms), when the user selects **Sync now**, or when the app
returns to the foreground. Repeated triggers are coalesced to one in-flight
sync per peer. Transient connection, timeout, and server errors are retried up
to four attempts with 1, 2, and 4 second waits. Discovery pauses while the app
is paused and refreshes when it resumes; background sync while the app is
suspended or closed is not part of v1. If discovery is unavailable, manual IP
entry remains a troubleshooting fallback.
 
All HTTP requests use the same signed household headers:
 
```
POST /sync/verify
Headers: X-Household: <hash of household id>
         X-Member:    <sender member id>
         X-Time:      <sender unix ms>
         X-Signature: HMAC-SHA256(secret, X-Time + "\n" + body)
 
Request body:
{
  "member_id":      <sender member id>,
  "household_hash": <household hash>,
  "nonce":          <random one-time value>
}
Response body:
{
  "member_id":      <responder member id>,
  "household_hash": <household hash>,
  "nonce":          <same one-time value>,
  "protocol_version": 4
}

POST /sync/manifest
Request body: the ordinary `since`, `cursor`, and bounded `changes`, plus
`image_hashes` listing valid files currently held by the requester. The signed
response contains a `snapshot_id`, remote bounded `changes` and `cursor`, and
`upload_to_server` / `upload_to_client` lists. This step is read-only.

POST /sync
Request body:
{
  "member_id":      <sender member id>,
  "household_hash": <household hash>,
  "since":          <number>,        // my pull_cursor for you: send me your rows with seq > this
  "cursor":         <number>,        // my current max local seq
  "changes":        [ <row>, ... ],  // my rows with seq > my push_cursor for you
  "image_hashes":   [ <sha256>, ... ],
  "snapshot_id":    <manifest snapshot token>
}
 
Response body:
{
  "member_id":      <responder member id>,
  "household_hash": <household hash>,
  "changes":        [ <row>, ... ],  // your rows with seq > request.since
  "cursor":         <number>         // your current max seq
}
```
 
Each `row` is tagged with its table (`list` / `product` / `member`) and carries all of its columns except the sender's local `seq`.
Image requests transfer raw SVG or PNG bytes, never base64 JSON. The receiver
tells them apart by their contents. Their
timestamped HMAC signatures cover the exact binary body (or an empty body for
downloads). Product rows carry only a nullable relative `image_src` path.
Uploads are checked against the path hash, written atomically, and are
idempotent.
 
### Why a local `seq` and not `updated_at` as the cursor
 
With more than two people, changes relay: A → B, then B → C. A relayed row still has its *old* `updated_at`, so a timestamp cursor on C's side would skip it. Instead, every device has a counter that increments **whenever a row is written locally or applied from a peer**, and stamps that row's `seq`. Cursors are per-peer positions in *the other device's* `seq` space.
 
### Algorithm (one side)
 
1. Discover peer via mDNS (or manual IP).
2. Send a signed `/sync/verify` request with a fresh nonce; verify the signed
   response, its echoed nonce, household hash, and remote member ID.
3. Snapshot `since = peer.pull_cursor`, `cursor`, and
   `changes = rows where seq > peer.push_cursor`.
4. Exchange a signed, read-only `/sync/manifest`; upload/download its missing
   raw image files before sending any product rows.
5. Send `/sync` with the same bounded request plus the manifest snapshot token;
   the server applies changes and advances cursors transactionally.
6. Verify the signed response, apply its bounded changes with the merge rules,
   assigning each changed row a new local `seq`.
7. In one transaction, update peer cursors to the snapshot positions. The
   server side does the symmetric steps when it receives a sync request.

### Keeping it small

What a sync sends depends on what changed, not on how much there is. Without news it
takes less than 1 KB.

- **`image_hashes` has only the drawings of the changes being sent.** The answer may then
  offer drawings the phone already has, and it fetches the ones it lacks.
- **What just arrived doesn't go back.** If nothing else was written since the sync began,
  both sides know the same, and the cursors move past the new rows (`known_through` says
  it to the one who asked). A row that ended up different from how it was sent does go
  back: that is how a lost drawing returns.
- **Big households travel in parts** of about 500 rows (`max_rows`, and `more` in the
  answer), each with its own negotiation. If the connection drops, the parts that arrived
  stay. Lists never wait for their turn, since a product is refused without its list.
- Older versions don't know these fields and still sync, just not as small.
- **Drawings of people** are only offered to who says `member_images`. An older version
  would take one for a mistake and stop the sync.

**A cursor only moves when the other side confirmed it.** An answer can get lost, so
having sent something is not enough: `since`, in the next question, says how far the
other one really got.
 
## 6. Pairing and security
 
- **Household secret**: 32 random bytes created when the household is created.
- **Joining**: the existing member shows a QR code containing an `nsqhelh://household?v=1&id=...&name=...&secret=...` invite URI. The `id` and `name` identify the household; the 32-byte secret is also required to authenticate sync. Query parameters are URI-encoded. The app accepts legacy v1 JSON QR payloads so existing invitations continue to work.
- **QR launch and confirmation**: Android and iOS register the `nsqhelh` scheme so a compatible camera app can open the app. The app then displays the household name and ID and requires confirmation before asking for the joining member's name and accepting the invite. Built-in camera apps do not consistently open custom URI schemes on every device; users can scan inside the app or paste the invitation URI instead.
- **Already a member**: before presenting the join confirmation or asking for a member name, compare the invite household ID with the current household ID. If they match, do nothing: do not call the join operation, change the member identity, or replace local household state. This check applies to QR scans, pasted invites, and links opened by external camera apps, and must happen before joining/sync setup.
- **Verified camera-app launch**: scanning the generated QR with Google Lens has successfully opened the app on a tested device. This counts as a successful custom-scheme launch path for that setup; it does not guarantee identical behavior from every camera app or device.
- **HTTPS links**: the invite parser also accepts `https://<domain>/household?...` to support future Android App Links and iOS Universal Links. Activating those requires a domain controlled by the project, platform association files, and host registration; until then new QR codes use the custom scheme.
- **Camera fallback**: the scanner reports camera startup/permission errors instead of leaving a blank preview, and offers a paste-invite action. The join screen also provides a paste option when scanning is unavailable.
- **Membership model**: anyone holding the secret is a member. There are **no admin roles** in v1 because nothing central could enforce them. Any `admin` concept would only be a UI label.
- **Discovery**: advertise the mDNS service `_groceries._tcp` with TXT records containing a protocol version, `hash(household_id)`, and the stable member ID; never include the secret. Phones only attempt preflight with peers advertising their own household hash. Matching advertisements are not trusted until the preflight response is authenticated.
- **Authentication**: every request is signed with HMAC-SHA256 using the secret. Reject if the timestamp is more than ±5 minutes off (replay protection).
- **Known limitation**: v1 traffic is authenticated but **not encrypted**. Someone on your WiFi could read (not modify) list contents. Fine for groceries; if wanted later, add TLS with pinned certificates derived at pairing time.
- **With the server**, each phone has its own key. The household secret is only sent when the home has an owner, to bring it back on a new phone. Whoever runs the server could then pass for a phone, but only from your own network. See [§16](#16-server-in-progress).
- **Home WiFi (SSID)** is not used. Android requires location permission to read it, iOS requires entitlements, and SSIDs are not unique. The secret is what gates access, not the network name.

## 7. Repository API
 
```dart
import 'dart:typed_data';

abstract class GroceryRepository {
  Stream<List<Product>> watchProducts(String listId);
  Stream<List<Product>> watchHouseholdProducts(); // of shared lists, for reminders
  Future<Product> addProduct(
    String listId,
    String name,
    int lastsDays, {
    Uint8List? stickerSvg,
  });
  Future<void> updateProduct(String id, {String? name, int? lastsDays});
  Future<void> updateSticker(String id, Uint8List stickerSvg);
  Future<void> markBought(String id);             // last_bought_at = now
  Future<void> markEmpty(String id);              // last_emptied_at = now
  Future<void> deleteProduct(String id);          // soft delete
}
 
abstract class HouseholdRepository {
  Future<Household> createHousehold(String name, String myName);
  Future<Household?> current();
  Future<String> inviteQrPayload();               // household id + name + secret
  Future<void> joinFromQr(String payload, String myName);
  Stream<List<Member>> watchMembers();
}
```
 
Every write sets `updated_at = now` (for name/lasts/delete changes) or the relevant timestamp, and a new local `seq`.

Without a household the app works with private lists.

## 8. Stack (Flutter)
 
| Concern | Package |
|---|---|
| SQLite | `sqflite` |
| Drawing canvas | Own `CustomPaint` canvas (`StickerDrawing`, `StickerPainter`) |
| App documents directory | `path_provider` |
| HTTP server / client | Dart `dart:io` (`HttpServer`, `HttpClient`) |
| mDNS discovery | `nsd` |
| QR | `qr_flutter` (show), `mobile_scanner` (scan), `app_links` (open invite links) |
| IDs | `uuid` |
| HMAC | `crypto` |
| Server: requests | `shelf` |
| Server: SQLite | `sqflite_common_ffi`, with the same API as `sqflite` |
| State management | `riverpod` (or whatever you prefer) |
 
**Android**: mDNS via the `nsd` plugin needs `INTERNET` and `CHANGE_WIFI_MULTICAST_STATE`; QR scanning needs `CAMERA`. The `nsqhelh://household` scheme is registered as a browsable activity intent.
**iOS (later)**: `NSLocalNetworkUsageDescription`, `NSBonjourServices` (`_groceries._tcp`), and `NSCameraUsageDescription`. The `nsqhelh` URL scheme is registered for invite launch. Building needs a Mac. A free Apple ID is enough to test on your own device (the app expires after 7 days); TestFlight/App Store distribution needs the $99/yr developer account.

### QR pairing verification

- Test invite URI encoding/decoding with IDs and names containing reserved URL characters.
- Reject malformed invite URIs, missing fields, and secrets that are not 32 bytes.
- Preserve compatibility with previously generated v1 JSON invitations.
- Verify the household page renders a QR widget using the invite URI as its contents.
- Verify that scan, paste, and incoming app links all pass through the same household-review confirmation before joining.
- Verify that an invite matching the current household ID is a no-op and does not prompt for confirmation/name or run the join operation.
 
## 9. Build order
 
1. **Schema + repository**. No UI, no network.
2. **Merge logic**: `getChangesSince(cursor)` and `applyChanges(rows)`. Unit-test with two in-memory DBs, including these cases:
   - same product edited on both sides
   - buy on A, empty on B
   - delete vs. edit
   - relay A → B → C
   - applying the same batch twice (idempotency)
3. **Minimal UI**: product list, add, bought/empty taps, shopping list view.
4. **Household + QR pairing.**
5. **Sync server + signed requests**, tested between two emulators or one emulator and one phone.
6. **mDNS discovery** and sync on foreground / on peer found.
7. **Polish**: peer status indicator, manual-IP fallback, error handling.
8. **iOS**: permissions, test on a real iPhone.
9. **Server**: its steps are in [§16](#16-server-in-progress).

## 10. Open questions
 
- Should `lasts_days` have sensible defaults or suggestions per product name? at the bare minimum, the interface should suggest 3 days, 5 days, a week, or an input to type in days.
- Do we want a "last synced with X" indicator in the UI? (Probably yes: otherwise sync failures are invisible.)
- What happens if someone leaves the household? With a shared secret, the only real answer is rotating it and re-pairing everyone. Probably fine to ignore in v1. With the server each phone has its own key, so one can be removed alone; the app will do it in step 6.

## 11. Future versions

- **v2: Multiple households per user/device.** v1 supports one current household;
  lists that aren't shared with it are private,
  v2 should let a user belong to multiple households, switch the active household,
  and keep each household's products and sync credentials/state scoped to that
  household. Consider optional onboarding that asks the user to create or join a
  household before entering the main screen.

## 12. Technical compatibility to keep in mind

- **Flutter built-in Kotlin migration:** The current `mobile_scanner` and
  `nsd_android` dependencies apply the Kotlin Gradle Plugin (KGP), which newer
  Flutter tooling warns may prevent builds in a future Flutter version. The
  current Android debug build succeeds. When upgrading, check both plugin
  changelogs for releases that support Flutter's built-in Kotlin, update
  dependency constraints if compatible releases require it, and verify Android
  debug/release builds, QR scanning, and local-network discovery. If no
  compatible release is available, track or report the issue with the plugins
  rather than hiding the warning in the app's Gradle configuration.

## 13. Automatic local-network sync (implementation)

The initial implementation is in place: mDNS advertisement and discovery,
household filtering, a signed nonce preflight before sending list rows, automatic
sync triggers, bounded network retries, lifecycle refresh, persistent last-sync
time, and manual-IP fallback. The remaining acceptance test is end-to-end
verification on two physical phones, including iOS local-network permission.

### Goal and v1 boundary

When two phones belonging to the same household have the app open on the same
local network, they should discover one
another and exchange list changes without asking the user to copy or type an
IP address. The existing manual-IP action remains available as a troubleshooting
fallback.

This does not promise sync while the app is closed or suspended. Mobile operating
systems limit background execution and local-network access, especially on iOS.
Background sync is a separate future decision; v1 syncs while the app is active
and retries when it returns to the foreground.

### Discovery and peer identity

1. Sync has no switch. `AutoSync` starts it when the app opens with a household,
   right after creating or joining one, and again if the household changes. That
   starts the HTTP sync server on the configured port and mDNS advertisement and
   browsing. Both stop when there is no household or the service is disposed.
   If the server can't start, or this phone can't be announced or browse, it
   tries again after 5 seconds, doubling up to a minute, and as soon as the app
   returns to the foreground. Coming back also restarts the server if the system
   closed it.
2. Advertise the existing DNS-SD service type, `_groceries._tcp`, with the
   server port and only the metadata needed for discovery: protocol version,
   household hash, and stable local member ID. Never advertise the household
   secret, household name, product data, or any invite payload.
3. Resolve advertised services through DNS-SD to their reachable host
   addresses. Do not construct a range from the phone's IP, probe `.1` through
   `.254`, or assume that two devices' addresses share a particular prefix.
4. Ignore services with an unsupported protocol version, invalid endpoint, or
   a household hash that does not match the current household. A matching hash
   is a discovery filter, not proof of identity; the existing signed sync
   exchange remains the authority.
5. Key a discovered peer and its sync cursors by stable member ID, not by IP
   address. IP addresses can change as DHCP leases change. Refresh the resolved
   endpoint on every discovery and verify that the authenticated response
   identifies the member ID that was advertised. Manual-IP sync must continue
   to work when there is no discovery metadata.
6. Treat duplicate service-found events and multiple resolved addresses for one
   peer as one candidate. Avoid persisting a discovered endpoint as trusted
   identity; it is a replaceable route to that peer.

Household hashes and member IDs are identifiers, not credentials. A device on
the same network may observe them or advertise a forged service. It must not
receive or change household data unless the existing HMAC, timestamp,
household, and response checks all succeed. Discovery data should not include
the secret or other unnecessary personal information.

### Automatic sync triggers and retry behavior

- **Peer appears:** as soon as a matching peer is resolved, start a sync with
  it. This covers the usual order where one phone is already advertising when
  the other phone activates sync.
- **The app opens or connectivity is restored:** browse immediately and
  attempt eligible discovered peers. A peer found before its server is ready
  should be retried rather than treated as a permanent failure.
- **App returns to the foreground:** refresh the browse/resolve state and sync
  with currently reachable matching peers.
- **Local data changes:** schedule a debounced sync with known, reachable peers.
  Change notifications caused by applying remote rows must not continually
  trigger another sync; distinguish local writes from remote application or
  otherwise suppress remote-apply notifications as sync triggers.
- **Duplicate triggers:** allow at most one in-flight sync per peer per device.
  Coalesce repeated discovery, lifecycle, and local-write triggers while that
  sync is running. Both phones may initiate at once; the protocol and database
  updates must remain safe under simultaneous requests.
- **Failure:** report the failure in the UI and retry transient network or
  server-not-ready errors with bounded backoff. Do not retry authentication,
  household-mismatch, or malformed-protocol failures indefinitely. Stop retrying
  when there is no household, the app is disposed, or the peer is no longer
  discoverable; a later discovery or foreground event can try again.

Use the existing signed `/sync` request and merge/cursor protocol rather than
introducing a second data path. Keep cursor updates transactional and idempotent.
Discovery must not bypass response signature verification or household checks.

### User experience

- Don't ask the user to turn sync on. Explain that both phones need the app open
  and access to the same local network.
- Show clear states such as **Starting**, **Searching for household phones**,
  **Syncing**, **Up to date**, and **Could not sync**. Show the peer's member
  name only after an authenticated sync response; before that, use a neutral
  label.
- Provide a useful last-successful-sync time and a concise error when a
  discovered peer cannot be reached or authenticated. Do not show a success
  state just because a service was discovered.
- Keep **Sync now** as a manual retry. Keep manual IPv4 entry available under
  an advanced/troubleshooting affordance, and explain that it is not the normal
  pairing flow.
- Report the current discovery/permission failure explicitly, with platform
  guidance where possible. Do not silently fall back to scanning IP addresses.

### Platform and implementation work

1. Confirm a maintained Flutter mDNS/DNS-SD implementation that supports the
   project's Android and iOS targets and can advertise, browse, resolve, and
   stop services reliably. Keep the discovery API behind a small sync-layer
   interface so the existing HTTP protocol does not depend on a plugin API.
2. Check the chosen plugin's current platform requirements before changing
   manifests. Add only required Android permissions/configuration. For iOS,
   add the local-network usage description and Bonjour service declaration,
   and verify the prompt and discovery behavior on a real device. Do not assume
   emulator networking is equivalent to two phones on Wi-Fi.
3. Handle plugin errors and permission denial explicitly. Starting the HTTP
   server without working discovery may remain useful for manual-IP fallback,
   but the UI must say that automatic discovery is unavailable.
4. Keep the HTTP server and discovery lifecycle coordinated so repeated enable,
   disable, navigation, and disposal cannot leak listeners or leave stale
   advertisements behind.

### Verification and acceptance criteria

- Unit-test service metadata creation/parsing, household-hash filtering,
  protocol-version rejection, invalid endpoints, address refresh, duplicate
  event coalescing, and cancellation/disposal.
- Test peer cursor continuity when the peer's resolved IP changes; a changed IP
  must not cause its stable member identity to be treated as a new peer.
- Test authentication failure, a peer from a different household, an invalid
  signed response, and a forged matching advertisement. None may apply changes
  or show a successful-sync state.
- Test concurrent sync triggers and simultaneous requests from both phones.
  Changes must converge, cursor updates must not regress, and repeated sync
  must be safe.
- Test that local writes trigger a debounced sync, while rows applied from a
  peer do not create an unbounded sync loop.
- On two physical Android phones on the same Wi-Fi: open the app in either
  order, verify automatic discovery and bidirectional sync without entering
  addresses, then verify recovery after one phone temporarily becomes
  unreachable.
- Repeat the end-to-end test on iOS when available, including the local-network
  permission prompt. Also verify that manual-IP sync still works when discovery
  is unavailable.
- Acceptance for v1: with both apps active on the same LAN, without turning
  anything on, matching household phones discover and sync automatically; different
  households are ignored; no address-range scanning is performed; errors are
  visible; and no sync is claimed complete until the authenticated exchange
  succeeds.

## 14. Local shopping reminders

- Each app installation may save any number of reminders. A reminder contains
  a non-empty set of weekdays (Monday through Sunday) and a local wall-clock
  time. Reminder rows are local-only SQLite data; they are not products,
  household members, or sync rows and have no sync sequence.
- At each scheduled occurrence, the notification body is the comma-separated
  names of products whose derived `needs_buying` status is true at that
  occurrence. Do not schedule an occurrence when that list is empty.
- Choose a title pseudorandomly from the configured title pool for each
  occurrence. Keep that title stable when rebuilding the same pending
  occurrence.
- Rebuild pending notifications after reminder/product changes and on app
  startup or foreground resume. Use the existing derived product status and
  predict expiry from `last_bought_at` and `lasts_days`; never persist missing
  status separately.
- Local notifications contain a snapshot because the operating system cannot
  query the app's SQLite database at delivery time. Household sync is not
  guaranteed while the app is closed, so changes from another phone can only
  update pending notifications after this app resumes.
- iOS limits pending local notifications. Keep a rolling queue of at most 60
  upcoming occurrences across all reminders and rebuild it when the app opens
  or resumes. Users can save unlimited reminder settings, but the next pending
  occurrences are replenished when the app runs.
- Request notification permission when the user saves a reminder. Surface
  denied permission and scheduling failures; do not report a reminder as active
  when the OS rejected scheduling.
- Verify weekday/time persistence, timezone and daylight-saving behavior,
  random-title stability, empty-list skipping, expiry-derived status, product
  refresh after local and sync changes, schema migration, and that reminder
  rows never enter sync.

## 15. Lists

- A household is *who* shares and a list is *what* they share. A list has a
  household or is private, and nobody else has to know that a private one exists.
- Every household starts with **Súper**. Each phone creates it on its own with an
  id derived from the household's, as never edited (`updated_at = 0`), so they all
  have the same one and any real change to it wins.
- **Nobody else sees a private list.** Sync starts from the lists of the
  household and then takes their products, so private ones aren't filtered out:
  they are never read. Not even the hashes of their drawings are sent. A change
  received for a private list or its products is rejected, and private products
  are left out of reminders, which show up on the lock screen. There is no other
  copy of a private list, unless its owner saves them in their account, encrypted. See
  [§16](#private-lists-in-the-account).
- A private list can be shared later, after confirming. It becomes another list, with new
  ids for it and its products: a phone of the same person that still has the private one
  refuses anything that comes from the home for it. A shared list can't be made private
  again, as the others already have it.
- Joining or creating a household never gives it what is on the phone. Lists of
  the previous household stay as private copies with new ids. With the old ids,
  coming back to it would mix the copies with its lists.
- In lists that don't restock, like gifts, products are bought once: they don't
  expire or have a duration.
- Deleting a shared list keeps its row (`deleted_at`) so the others hear about it.
  Deleting a private one erases its products, placements and drawings.
- The tabs follow the order in which lists were created. Tapping the open one, or
  holding any, shows its options. The last open list is remembered on each phone.
- The color of the paper is chosen when making a list, which suggests the least
  used one, and can be changed later. It is part of the list, so shared lists look
  the same on every phone.
- Drawings are read and checked against their hash once per launch, since
  checking thousands for every sync takes seconds.

## Smoothness while a keyboard opens

Android moves the keyboard in step with the app, so whatever the app does on each frame of
that animation slows the keyboard down too.

- **The background is drawn once**, into a picture (`SnapshotWidget`), and again only when
  the size of the screen changes. It has dozens of icons, a fade over them and thousands of
  grains of paper, which were drawn again on every frame of any animation.
- **Pages where nothing is typed don't make room for the keyboard**
  (`resizeToAvoidBottomInset: false`), or they would be laid out again on every frame,
  behind whatever is being typed in. **Tu hogar** does it only for its own fields.
- **The sheet to add a product is moved, not rebuilt.** A new page with a keyboard over it
  should do the same: read `MediaQuery.viewInsetsOf` in a small widget around the rest.

To measure it on a phone, use a profile or release build (`flutter run --profile`): a debug
build is several times slower whatever the app does.

## 16. Server (in progress)

For homes with the paid plan, so they sync from anywhere. The app only uses it when it
is built with `--dart-define=HELADERA_SERVER=https://…`.

- **It is one more phone.** It answers the same messages and merges with the same
  code, in `packages/heladera_sync`. It has no say of its own: the newest change wins,
  wherever it comes from. It never starts a sync.
- **Every phone has its own key**, which it makes up, instead of the household secret.
  Repeating a request whose answer got lost is then harmless. The server keeps only
  fingerprints of keys and invite codes. Invites work once, for a day.
- **One folder per home**, with the same tables as a phone, so nothing in the code can
  look into two homes at once. A central database knows who can come in.
- **Each copy of a home has a random name** that backups leave out. Phones remember how
  far they got with each name, so they send everything again to a restored copy.
- **A phone whose clock is more than five minutes off is refused**, as between phones.
- Private lists don't leave the phone here either, but whoever runs the server can read
  the shared ones: it has to, in order to merge them.
- The log has no names, products, keys, drawings or emails.

### What it keeps

- **In each home's folder**, named after the hash of its id: the same database as a
  phone, the drawings, and `copy-id`, the random name of this copy.
- **In `central.sqlite`**, who can come in:
  - **Homes:** their id and when they were created. With an owner, also which account
    it is, their name, and their wifi secret.
  - **Accounts:** their email and when they were created, and a fingerprint of the key of
    each phone where they are signed in, with which phone of which home it is. What they
    have paid, until when, and the token of what they bought.
  - **Sign-in codes:** the fingerprint of the last one for each email, when it was sent,
    how many times it was tried, and how many were sent that day.
  - **Phones:** which home and member each one is, the fingerprint of its key, and when
    it was added, last seen (to the hour) and removed.
  - **Private lists:** for each account that saves them, one locked box, its version and
    when it changed, and its locked drawings. What is inside is unknown.
  - **Invites:** the fingerprint of the code, which home and who made it, when it
    expires, and when and with which key it was used.

### Accounts

Only who connects a household needs one. The others join with an invite.

- **There are no passwords.** Whoever can read the emails sent to an address is its owner,
  and proves it with a 6-digit code, good for 10 minutes and 5 tries. Asking for another
  one ends the one before.
- **Nobody can find out who has an account.** A wrong code, an expired one and one that
  was never asked for get the same answer.
- **Each phone has its own session**, with a key that it makes up, as with the server's
  key. It goes in `X-Session`, apart from the key of the phone, since linking a home
  needs both: being signed in, and being a phone of that home.
- **Emails are limited**: one a minute and 10 a day for each address, and 20 every 10
  minutes from each network. They cost money, and get to people who didn't ask.
- **A home has one owner**, or none if it is from before accounts. An account can have 5.
  The server also keeps its name and its wifi secret, to bring it back whole on another
  phone. It can already read the shared lists, and the secret is only good on their wifi.
- **Coming back on a new phone is an invite to oneself.** The owner asks for their home
  and gets what an invite has: its name, its wifi secret and a code for the server. From
  there on it is joining, so they are someone new for the household, and take the old
  person off the list. Private lists come back apart, with a recovery code.
- **The phones know whether their home has an owner**, not who it is, so that nobody thinks
  they need an account when someone already has one.
- **The owner can take someone out of their home**, in Personas. It closes every way back
  at once: the key of that phone, the invites nobody used, the account of the owner if it
  was open there (as in a lost phone), and the wifi secret. The phone keeps its lists.
  - The server makes up the new secret and tells the rest to sync, and each answer to
    `GET /sync` says which one to use. A phone that was off gets it the next time it
    reaches the server. Until then it can't sync over wifi with the ones that have it.
  - A phone that only syncs over wifi is left out too, and needs a new invite.
  - Someone who isn't the owner can only take people off the list.
  - If Android copied the app to a new phone, both have the same key and go out together.
- **Deleting the account deletes its homes** from the server, and ends the sync of all
  their phones. Each one keeps its lists, and wifi sync goes on.

### Private lists in the account

So that a new phone also gets the private lists back. Only if their owner asks for it.

- **The server can't read them.** They are locked on the phone with a key that never
  leaves it. What the server sees: that there is a box, when it changes, how big it is in
  steps of 4 KB, and how many drawings it has. Not how many lists there are.
- **The recovery code is the key**, 128 random bits written as 28 letters and numbers, the
  last ones to notice typos. It is the only way to open the box on another phone. We can't
  recover it: without it, one can only start over with what is on the phone.
- **How it is locked:** XChaCha20-Poly1305 from libsodium, which hides and signs in one
  step, with a new random nonce each time. The app calls the library directly, in
  `sodium.dart`. The first byte is the version: 2 now, and 1 is what was saved before
  libsodium, with HMAC-SHA256, which is only read and can be deleted once none is left.
  A drawing goes under a name made with the key, or the server would notice that a home has
  the same one.
- **The key on the phone** is locked with a key of the Android Keystore, which never leaves
  the phone and no backup copies. If Android copies the app to a new phone, it can't open
  it, and asks for the recovery code. On a computer it is saved as it is.
- **libsodium comes with the Android app** (version 1.0.18, from Maven Central, in
  `android/app/build.gradle.kts`). A computer needs it installed to run the tests. iOS, on
  hold, would need it added to its project.
- **The phones do the merging**, since the server can't. Each time, a phone brings the box,
  merges it with the same rules as in a home, and sends all of it back. The server only
  refuses to write over a version that the phone hasn't seen, and then it starts again.
- **Deleted lists leave an empty row** while this is on, or another phone would bring them
  back. If another phone changes one later without knowing, it comes back as it is there.
- **Turning it off erases the box**, and the server remembers that it was erased. Otherwise
  the other phones would think that it got lost, as after restoring a backup, and would
  save it again. All of them keep their lists.
- **Signing out stops it, and the key stays** on the phone, which has the lists anyway. The
  same person can go on without the code. Another account doesn't get them by itself: the
  screen names the lists and the account before saving, and if someone else was saving
  them, asks first. Deleting the account forgets the key.
- **On the screen** it is **Mis listas privadas**, in Mi cuenta. It only shows to who can
  use it, nothing is saved until they ask, and the code can be seen again at any time.
- **Only for accounts with a plan**, up to 50 MB. Getting them back is always possible.

### Limits

- Per home: 20 phones, 20 invites at once, 5,000 products and 200 MB. A full home can
  still change and delete what it has.
- Creating a home needs an account with a plan, or the setup code, that only we know.
- 20 wrong codes from the same address stop it from trying more for 10 minutes. Old keys
  don't count: a removed phone would block the others on its network.
- A message can have up to 1 MB and a drawing up to 10 MB, as between phones. Big homes
  travel in parts.

### Steps

| Step | What | State |
|---|---|---|
| 1 | Shared code in `heladera_sync` | Done |
| 2a | One exchange for both paths | Done |
| 2b | Server: homes, invites and keys | Done |
| 2c | Server: syncing | Done |
| 3a | Small syncs, in parts, that survive dropped connections | Done |
| | The app syncs with the server | Done |
| 3b | Connecting the home from its screen | Done |
| 4 | The server tells open phones that something changed | Done |
| 5 | Online, for our home | Ready to deploy, see `server/DEPLOY.md` |
| 6a | Accounts on the server | Done |
| 6b | Signing in from the app | Done |
| 6c | Getting a home back on another phone | Done |
| 6d | Private lists saved in the account | Done |
| 6e | Removing a phone | Done |
| 6f | Google on Android | Needs a Google Cloud project |
| 7a | The server knows what is paid | Done |
| 7b | The server checks what is bought in Google Play | Done, not tried with the real one |
| 7c | Buying it in the app, with a pretend store | Done |
| 7d | The app opens the real Google Play | Needs a Google Play account |

### Payments

The server knows what each account has paid. Buying it in the app comes next.

- **It is the account that is paid, and until when.** It covers up to 5 homes, and everyone
  in them. A home whose owner has no plan doesn't sync through the server.
- **Kinds:** a gift, the free trial, a month or a year. A gift may have no end.
- **The setup code gives a gift**, so our home stays free. With a plan it isn't asked for.
  Accounts that had a home before there were plans got the gift too, since they needed the
  code to connect it. Homes without an owner are from then as well: they keep syncing, and
  whoever puts one in their name gets the gift.
- **When it ends there are 7 days** in which everything works, to renew it. After that, the
  sync through the server stops, and so does saving private lists. The phones keep
  everything, sync over Wi-Fi goes on, and the owner can still bring their homes and their
  private lists back, remove people and delete the account. Paying again is enough.
- **The app is never the one that says it is paid**, and there is no code that could be
  shared.
- `server.dart plan EMAIL …` shows or changes it by hand, to give it to someone or to try
  what happens when it ends.

**Buying** goes through a store, which is who charges. The server has Google Play, and a
pretend one to try it without money.

- **The app says who buys, and the server asks the store.** When it opens the store, the
  app gives it the account's tag, a hash that doesn't say who it is. The store gives the app
  a token, the app passes it on, and the server asks the store what it is of, until when,
  and for which tag. Nothing that the phone says is believed.
- **It is accepted only once it is saved.** A purchase that nobody accepts is given back by
  the store after some days, so a failure halfway never keeps someone's money. The same
  goes for who buys something that they already have as a gift.
- **The server asks again once a day**, when someone in the home syncs, or every hour once
  it ended. That is how it finds out about renewals, cancellations and refunds, without the
  store having to reach it. If the store fails or says that it doesn't know the purchase,
  nothing is taken away before its time.
- **In the app**, `PlanPurchases` takes what is bought to the server. A purchase isn't
  finished in the store until the server has it, so closing the app or losing the
  connection in between loses nothing: the store says it again the next time. What the
  server refuses isn't finished either, and the store gives the money back.
- **`PlanStore` is who charges**, seen from the app. There is a pretend one, with
  `--dart-define=HELADERA_STORE=pretend`. The real one is what is missing: one more class
  like `PretendStore`, with the `in_app_purchase` package, in `planStoreProvider`. Without
  a store in the app or in the server, nothing about prices shows.
- **Prices, and how much the year saves, come from the store.** None is written here.
- **There are no card numbers or names here**: only the token, the kind, until when, and
  whether it renews.
- **Without anyone in between.** With a single store, a service that joins several has
  nothing to add. Adding Apple later is one more that can say it, and someone who paid on
  Android is also covered on an iPhone.

### In the app

`ServerSync` decides when to sync and what to do when it doesn't work.

- **When:** on opening the app or coming back to it, 0.3 seconds after a change, and when
  the server says that something changed. Also every minute while it can't hear the
  server, and every ten when it can, just in case. After a failure, in 5 seconds, then
  10, up to a minute. In the background it rests.
- **News:** the phone keeps a request open, `GET /sync/news`, that never ends. The server
  writes `!` in it when someone else saved something, and `.` every 25 seconds so that
  nobody in between closes it. It never says what changed. If a minute goes by without
  hearing anything, the phone opens it again.
- **Two phones can be the same member**: Android copies the app to a new one, key included.
  Both hear the news, up to 3 requests for each member, and both hear what either does,
  since there is no telling them apart.
- **What the phone saves** is in `local_state`: its key, the household it got into, and
  the invite code while it hasn't been used. Changing household deletes them. The key is
  saved before asking, so losing the answer doesn't lock the phone out.
- **When the server says no:** a wrong clock or a full home is shown and tried again
  later. A version that is too old isn't tried again. A phone that was removed
  disconnects and keeps its list.
- **Getting in** is done from **Tu hogar**. The first phone signs in, and connects the
  household with the setup code, in the name of that account. From then on its invites also carry a code for the server, in `code`,
  which older versions ignore. Someone new joins the household and the server with one
  scan, and someone who was already in the household only joins the server. Without a
  connection to make a code, the invite says that it is only good for the same network.
- **The account is apart from the sync**, in `AccountSync`. It saves its key and email in
  `local_state`, under other names, so changing household doesn't sign out, and signing
  out stops no sync. A session that the server ended is forgotten the next time it is
  used.
- **Mi cuenta is its own page**, at the top of **Tu hogar**: the drawing of the person in
  the middle, and below it their email, plan and homes, and the private lists. When the
  home is connected but isn't of anyone, it has a button to put it in their name. Only the
  first one can. The card that opens it also says if the session or the plan ended, so
  that nobody has to go in to find out.
- **Changing household in the middle of a sync** stops it: reading what to send and saving
  what arrives both check that the household is still the same.
- Sync over Wi-Fi stays on too, and both can run at once. Each one remembers when it
  last worked. On the screen they are **Sincronización automágica** and **Sincronización
  por wifi**, which say where each one works.

### Online

- **A container with one disk**, on Fly.io, which adds the HTTPS. There is only one
  machine on purpose: SQLite lives on its disk. `server/DEPLOY.md` has the steps.
- **Building it runs `check`**, which opens a database. A server that can't work never
  gets to replace the one that does.
- **The proxy says who is asking**, in a header that is only trusted when
  `HELADERA_ADDRESS_HEADER` names it. Otherwise everyone would share one address, and
  someone guessing codes would block the rest.
- **Backups are the daily copies of the disk.** They include the names of the copies, so
  after restoring one, `restored` gives them new ones. Every phone has all of its
  household, so what only the server knows is who can come in.

### When a sync gets interrupted

- **Changing household forgets how far each sync got.** The lists it was about are gone
  from the phone, so coming back starts from zero, once. Deleted products arrive marked
  as deleted, so they don't show up again.
- **Exchanges go one at a time** in each home, and check first that every drawing they
  mention is still there. Two products can share a drawing, and deleting one must not
  take it from the other.
- **If something changed halfway, nothing is saved** and the answer is "try again" (503).
  Starting the sync again works.

`sync_simulation_test.dart` plays people using the app at random, with connections that
drop and someone who leaves and comes back, and checks that everyone ends up the same.

### Joining

```mermaid
sequenceDiagram
  participant A as Ana's phone
  participant S as Server
  participant B as Beto's phone
  A->>S: POST /account/code {email}
  S-->>A: OK, and the code goes to Ana's email
  A->>A: Makes up a session key
  A->>S: POST /account/sign-in {email, code, session key}
  S-->>A: {email}
  A->>A: Makes up its key
  A->>S: POST /homes {home, who I am, my key, name, wifi secret} + setup code + session key
  S-->>A: OK
  A->>S: POST /invites + Ana's key
  S-->>A: {code, expires in a day}
  A->>B: Shows the code as a QR
  B->>B: Makes up its key
  B->>S: POST /invites/accept {code, who I am, my key}
  S-->>B: {home}
```

### One sync

```mermaid
sequenceDiagram
  participant A as Phone
  participant S as Server
  Note over A,S: Every request has the phone's key, its time and the version of the messages
  A->>S: GET /sync
  S-->>A: {id of this copy of the home}
  A->>A: Looks up how far it got with that copy
  A->>S: POST /sync/manifest {since, my changes, their drawings}
  S-->>A: {its changes, which drawings to send, which ones they need}
  Note over A,S: Nothing has been saved yet
  A->>S: POST /sync/images/... (only the ones the server lacks)
  S-->>A: OK
  A->>S: GET /sync/images/... (only the ones the phone lacks)
  S-->>A: The drawing
  A->>S: POST /sync {the same changes}
  S->>S: Merges them
  S-->>A: {its changes, how far they go}
  A->>A: Merges them and remembers how far it got
  Note over A,S: If something was left for another part, again from the manifest
```

### How one finds out what the other did

```mermaid
sequenceDiagram
  participant A as Ana's phone
  participant S as Server
  participant B as Beto's phone
  B->>S: GET /sync/news
  S-->>B: . (still here, every 25 seconds)
  A->>A: Buys milk, and waits 0.3 seconds for more
  A->>S: One sync
  S->>S: Merges it
  S-->>B: ! (something changed)
  B->>S: One sync
  S-->>B: The milk
```

### Two phones adding something at once

The numbers are simplified: lists and people count as changes too.

```mermaid
sequenceDiagram
  participant A as Ana's phone
  participant S as Server
  participant B as Beto's phone
  Note over A: Adds milk
  Note over B: Adds bread
  A->>S: manifest {milk}
  S-->>A: nothing new
  B->>S: manifest {bread}
  S-->>B: nothing new
  A->>S: sync {milk}
  S->>S: Saves milk as change 1
  S-->>A: done, you are at 1
  B->>S: sync {bread}
  S->>S: Saves bread as change 2
  S-->>B: done, you are still at 0
  Note over S,B: The milk got in before Beto's bread, so he can't be at 2 yet
  A->>S: next sync, since 1
  S-->>A: bread
  B->>S: next sync, since 0
  S-->>B: milk, bread
```
