# CLAUDE.md

This file provides guidance to AI coding agents when working with code in this directory.

See the repo root `CLAUDE.md` for overall project context.

## Commands

```bash
uv sync
uv run fastapi dev
uv run pytest
# Docker build context must be the repo root (Dockerfile also copies sibling packages/):
(cd .. && docker build -f backend-map-management/Dockerfile -t backend-map-management .)
docker run -p 8000:80 --env-file .env backend-map-management
```

## What this service does

Backs the mobile app's admin view: creating/listing/editing/deleting anchor points (`anchor_points` table) and their photos (`anchor_point_photos` table), creating/listing/editing/deleting buildings and places (`buildings`/`places` tables), and now the walkability graph between anchor points (`anchor_point_connections` table — which points are directly reachable from which others, roughly how far apart). Uploading a photo's bytes (`POST /anchor-points/upload-image`, to a Storage bucket named `"anchor-points"`) is a separate step from recording it against an anchor point. Like the other CRUD-stub services, `app/main.py` talks straight to Supabase via `db.client.table(...)` — no business logic (no anchor-point verification workflow beyond a plain `status` field, no admin-role auth check, no map-tile serving, no pathfinding over the connection graph).

## Schema: anchor points vs. anchor point photos

One physical anchor point is captured with ~4-8 photos facing different directions (so the visual-matching pipeline has coverage regardless of which way a user is facing), so `anchor_points` and photos are two tables, not one:

- `anchor_points` — position/metadata only: `building_id`, `location_type_id`, `floor`, `latitude`, `longitude`, `altitude`, `location_description`, `status`, `metadata`. No `image_url`/`heading`/`captured_by`/`captured_at` anymore — those moved out.
- `anchor_point_photos` — one row per photo: `anchor_point_id` (FK, `ON DELETE CASCADE`), `image_url`, `heading`, `captured_by`, `captured_at`. Deleting an anchor point deletes all its photos automatically via the FK.

This was a live-data migration (see `db_schema/anchor_point_photos.sql` and the PR that introduced it for the exact `INSERT ... SELECT` + `ALTER TABLE ... DROP COLUMN` sequence) — not something this service applies itself, since `db_schema/` is hand-maintained, not a migration tool.

`AnchorPointResponse` (`app/models.py`) is deliberately *not* declared as `AnchorPointResponse(AnchorPointCreate)` like every other Create/Response pair in this file — `location_description` stays optional on the response model, so rows with a null description never 500. On create and update it is required only for *destination* location types (`DESTINATION_LOCATION_TYPE_IDS`: entrance, classroom, office, restroom, cafeteria, parking, lobby, auditorium, bus stop), since it's the name users pick and hear. In-between types (hallway, intersection…) may leave it empty, and a blank value is stored as null. `_require_description_for_destinations` enforces this with a 400 (not a pydantic 422) so the app shows its sentence as-is. `PATCH` checks the row as it will be after the change: setting only the type to "classroom" on an unnamed point is rejected too.

`anchor_points.metadata` (JSONB, `db_schema/anchor_points.sql`) holds capture-condition notes meant to help both an admin's review judgment and (eventually) the visual-matching pipeline's robustness — not currently consumed by `backend-ai-training`'s search, just recorded: `indoor` (bool), `lighting` (`"bright"`/`"moderate"`/`"dim"`, a Pydantic `Literal` so an invalid value 422s instead of silently landing in the DB), `surface` (a `str`: since 0.6.2 the app sends one of its list's keys, `lib/services/surface_types.dart`'s `kSurfaceTypes` such as `"tile"` or `"pavers"`, but older points hold free text, so the backend doesn't restrict it). `AnchorPointCreate`/`AnchorPointUpdate` type it as the strict `AnchorPointMetadata` submodel; `AnchorPointResponse` types it as a loose `dict` instead (same reasoning as `location_description` above — rows written before this field existed default to `{}`, and a strict submodel would 500 on any shape that doesn't conform). `create_anchor_point`/`update_anchor_point` need no code changes for this — both already do a generic `model_dump()`/`model_dump(exclude_unset=True)` insert/update, so a new model field flows through automatically.

## Schema: anchor point connections (walkability graph)

`anchor_point_connections` is a new, separate table (not a column on `anchor_points`) — an edge list: `anchor_point_a_id`, `anchor_point_b_id` (both FK `anchor_points(id)`, `ON DELETE CASCADE` — deleting either endpoint deletes the connection), `distance_meters`, `notes`, `created_by`, `created_at`. It's **undirected** (no `directed`/one-way column) and **not scoped to one building** (nothing stops connecting two anchor points in different buildings, e.g. an outdoor path between entrances) — this is deliberately just the graph, no pathfinding or `routes`-table integration yet; that's future work once the graph has real data in it.

Two things worth knowing before touching this table:
- **Id ordering is enforced at both layers.** The table has `CHECK (anchor_point_a_id::text < anchor_point_b_id::text)` plus `UNIQUE (anchor_point_a_id, anchor_point_b_id)` — together these guarantee a connection can only ever be stored once, regardless of which order the two points were tapped/selected in. `create_anchor_point_connection` (`app/main.py`) sorts the pair before every insert so it always satisfies the `CHECK`; if you add another write path to this table, it needs the same sort or inserts will fail the constraint (or silently create a duplicate reverse-order row, if the `CHECK` were ever loosened).
- **`distance_meters` is usually server-computed, not admin-entered.** If the caller omits it, `create_anchor_point_connection` looks up both anchor points' `latitude`/`longitude` and computes straight-line distance via `_haversine_meters` (a small helper in `app/main.py`, no new dependency). The app's map-tap flow relies on this — an admin isn't expected to type a distance for every connection. The dropdown-based `add_connection_screen.dart` lets an admin override it when the real walking distance differs meaningfully from straight-line (a bend in a corridor, a floor change via elevator/stairs).

## Storage cleanup on delete

Deleting an anchor point photo, anchor point, building, or place only ever removed the Postgres row(s) — the underlying image file `POST /anchor-points/upload-image` wrote to the `anchor-points` Storage bucket was never touched, so every photo ever captured accumulated in Storage forever, verified/rejected/deleted or not. All four delete endpoints now also clean up the file(s): each fetches the relevant `anchor_point_photos.image_url`(s) *before* its Postgres delete (once the row is gone — or cascaded away — it can no longer be queried), then calls `packages.supabase.SupaBase.delete_images_by_url("anchor-points", urls)` (`packages/src/packages/supabase.py` — the delete-side counterpart to `upload_image`, extracting each URL's last path segment since files are uploaded flat with no subdirectories) *after* the Postgres delete succeeds, via the module-level `_delete_photo_files` helper. This call is wrapped in `try/except Exception: logger.exception(...)` — Storage cleanup is best-effort and must never block or fail the primary delete (same philosophy as the Qdrant sync on anchor-point mutations, described in `backend-ai-training/CLAUDE.md`): a stray Storage hiccup shouldn't stop an admin from deleting a record they already confirmed.

Two small helpers avoid repeating the fan-out queries needed to find which photos are affected by a building/place delete: `_photo_urls_for_anchor_points(ids)` (`anchor_point_photos` where `anchor_point_id IN ids`) and `_anchor_point_ids_for_buildings(ids)` (`anchor_points` where `building_id IN ids`); `delete_place` additionally uses `_building_ids_for_place(id)` to walk `places → buildings → anchor_points → anchor_point_photos` down to the affected URLs before deleting the place row cascades all of it away in Postgres.

This is scoped strictly to the `anchor-points` bucket / `anchor_point_photos` table — `backend-data-collection`'s separate `Photo` bucket/table (raw user-walk photo uploads, unrelated to anchor points) has its own `dele_photo` cleanup already and isn't touched by this.

## How it connects to the rest of the system

There's no service-to-service HTTP call here — only shared-table relationships via `packages.supabase.SupaBase`:

- `buildings.place_id` → the `places` table, managed by this same service (`POST /places`, `GET /places`, `GET /places/{id}`, `PATCH /places/{id}`, `DELETE /places/{id}`) — an admin can create/edit/delete a place from the app (`AddPlaceScreen`/`EditPlaceScreen`) rather than seeding it by hand in Supabase.
- `anchor_points.location_type_id` → the `location_type` table, also unmanaged — it's a small static lookup (`entrance`, `intersection`, `elevator`, etc.) seeded directly in `db_schema/location_type.sql`, same pattern as `roles`. The app's `CaptureScreen` hardcodes this same list rather than fetching it.
- `anchor_point_photos.captured_by` → `profiles(id)`, owned by `backend-user-management`, and it's `NOT NULL` in `db_schema/anchor_point_photos.sql`. `AnchorPointPhotoCreate` (`app/models.py`) requires `captured_by: str` — the app's `capture_photo_screen.dart` sets it to the signed-in admin's Supabase Auth user id, once per photo.
- `anchor_points.id` is what `backend-navigation-management`'s `navigation_logs.anchor_match_id` points at - populated for real now by `backend-positioning`'s `POST /correct_position` via `NavigationScreen`'s correction tick (see `application/CLAUDE.md`), whenever a visual match is found. No code dependency between this service and that one, just the shared FK relationship.
- `anchor_point_photos.image_url` is populated by this service's own upload endpoint (`POST /anchor-points/upload-image`, via `packages.supabase.SupaBase.upload_image`) rather than requiring a pre-hosted URL from elsewhere — the app calls it, then `POST /anchor-points/{id}/photos` with the returned URL.
- `anchor_point_connections` is meant to eventually feed `backend-route-management`'s `routes` table (today `routes.start_anchor_id`/`end_anchor_id`/`waypoint_anchor_ids` are hand-specified, with no admin UI creating them and nothing validating the sequence is actually walkable) — no code dependency yet, this PR only builds the graph itself.

## Complete workflow

1. **`POST /anchor-points/upload-image`** — accepts a multipart `file`, uploads it to the `"anchor-points"` Storage bucket via `db.upload_image(...)` (`packages/src/packages/supabase.py`, a generic bucket-upload helper shared with any future service that needs one), and returns `{"url": <public URL>}`. The bucket itself isn't created by this service — it must already exist in the Supabase project. `upload_image` reads the `UploadFile`'s bytes (`file.read()`) before handing them to `storage3` — passing the raw `SpooledTemporaryFile` object directly used to crash (`storage3` only accepts `BufferedReader`/`bytes`/`FileIO`/`str`/`Path`, and silently tried `open()`-ing the file object as if it were a path).
2. **`POST /anchor-points`** — caller (the app's `CaptureScreen`) sends `AnchorPointCreate` (`building_id`, `location_type_id`, `floor`, `latitude`, `longitude`, `altitude`, `location_description` — required only for destination types, see above) → inserted into `anchor_points`. No photo yet at this point.
3. **`GET /anchor-points`** / **`GET /anchor-points/{id}`** — plain `select("*")` (list) / `.eq("id", id)` (single row via `result.data[0]`, 404 if not found — Supabase's client always returns a list from `.execute().data`, even filtered to one row). **`PATCH /anchor-points/{id}`** (`AnchorPointUpdate`, all fields optional, `exclude_unset=True` so unset fields aren't overwritten — same pattern as `backend-user-management`'s `update_profile`) covers editing the description, moving the position, and setting `status` (`pending`/`verified`/`rejected`, DB `CHECK`-enforced, no Pydantic enum). This is the *only* way to change `status` — there's no dedicated verify/reject endpoint, no role check (any caller can flip any anchor point's status the same way they'd rename it), and nothing here shows the point's photos before a status change, so "verification" today is just editing a field, not a moderation workflow. **`DELETE /anchor-points/{id}`** — same `.delete().eq("id", id).execute()` pattern as `backend-route-management`'s `delete_route`, returns `"ok"`, cascades to that point's photos in Postgres; before the delete it also fetches that point's photo `image_url`s and, after the delete, best-effort deletes those files from the `anchor-points` Storage bucket (see "Storage cleanup on delete" below).
4. **`POST /anchor-points/{id}/photos`** — `AnchorPointPhotoCreate` (`image_url` from step 1, `heading`, `captured_by`) with `anchor_point_id` taken from the URL path, not the body. **`GET /anchor-points/{id}/photos`** — one anchor point's photos. **`GET /anchor-point-photos`** — every photo, flat, so the app can fetch once and group client-side (same "fetch all" pattern every other list in this app uses). **`DELETE /anchor-point-photos/{id}`** — removes a single bad/duplicate photo without touching the anchor point itself; also best-effort deletes that photo's file from Storage.
5. **`GET /buildings`** / **`GET /buildings/{id}`** — same pattern over the `buildings` table. **`POST /buildings`** (`BuildingCreate`: `place_id`, `code`, `name`, `latitude`, `longitude`, plus optional `address`/`floors`/`has_elevator`/`has_stairs`) creates one under an existing place, via the app's `AddBuildingScreen`. **`PATCH /buildings/{id}`** / **`DELETE /buildings/{id}`** — edit/delete, same `exclude_unset` PATCH pattern; delete cascades to that building's anchor points (and their photos) in Postgres, and best-effort deletes those photos' files from Storage.
6. **`POST /places`** / **`GET /places`** / **`GET /places/{id}`** — same CRUD pattern over `places` (`PlaceCreate`: `code`, `name`, `latitude`, `longitude`, plus optional `address`), via the app's `AddPlaceScreen`. **`PATCH /places/{id}`** / **`DELETE /places/{id}`** — edit/delete; delete cascades through buildings all the way to anchor points, photos, and connections in Postgres (so the app warns with counts before calling it), and best-effort deletes every affected photo's file from Storage.
7. **`POST /anchor-point-connections`** — `AnchorPointConnectionCreate` (`anchor_point_a_id`, `anchor_point_b_id`, optional `distance_meters`, optional `notes`, `created_by`); 400s if the two ids are equal, normalizes their order, and computes `distance_meters` server-side when omitted (see the schema section above). **`GET /anchor-point-connections`** — every connection, flat, same "fetch all, join client-side" pattern as `anchor-point-photos`, via the app's Connections tab. **`GET /anchor-points/{id}/connections`** — connections touching one point (an `.or_()` filter, since the point could be on either side of the edge). **`DELETE /anchor-point-connections/{id}`** — no `PATCH`; fixing a wrong connection is delete-and-recreate (mirrors `backend-route-management`'s `routes`, which also has no `PATCH`).

## Building codes (C10)

- **Optional:** `BuildingCreate.code` is optional; the app no longer sends one.
- **Filled in:** `create_building` fills a missing code from the name in capitals (`_building_code`), adding a number when another building of the university has it. The column stays `NOT NULL` and unique per university, and voice search still matches it.
- **Older apps:** a code sent by an older app is kept.

## Names without their building

`POST`/`PATCH /anchor-points` remove a trailing building name from `location_description` (`app/names.py`, `name_without_building`): the whole name, a part of one like "Edificio N - Ingenierías", or a form without generic and campus words if it's 4+ letters. Whole words at the end only, and a name that's only the building or about it ("Escaleras hacia Biblioteca") stays. The app shows the building next to names (`anchorLabel`), and voice search counts the building's words. `scripts/strip_building_names.py` does the same to existing points; it only lists unless given `--apply`, and needs `SUPABASE_URL`/`SUPABASE_SERVICE_ROLE_KEY`.

## Connection warnings

`PATCH /anchor-point-connections/{id}` (admin) changes only `notes`, trimmed, blank → null (`AnchorPointConnectionUpdate`). The app speaks it to users as the "warning for users" when they start that leg ("Atención: tres escalones hacia abajo"), so it's written for them. Everything else about a connection is still delete-and-recreate.

## Mapping guardrails

Added after the Icesi test (2026-11-03), whose data had 36-76 m connections between buildings, points stacked on each other and a floor change between two hallways. Constants at the top of `app/main.py`; the app checks the same rules first (`application/lib/services/capture_checks.dart`), and both connection screens show these 400 `detail`s as-is, so older apps get readable refusals too.

- **Connections** (`_require_short_connection`, used by `create_anchor_point_connection`, which now always loads both points): refused over `MAX_CONNECTION_METERS` (30 m) straight-line, even with a typed `distance_meters`, and between floors unless one end is a `VERTICAL_LOCATION_TYPE_IDS` type (elevator 3, stairwell 4, ramp 11; `app/models.py`). A typed distance may be longer than the straight line, never more than 1 m shorter.
- **Moving a point or changing its floor/building** (`update_anchor_point` → `_require_connections_still_short`): refused if one of its connections would break the rule above.
- **New point** (`create_anchor_point`): 409 when another point of the same building and floor is under `DUPLICATE_POINT_METERS` (1 m), unless the body has `allow_nearby: true` (not stored, excluded from the insert); 400 when it's more than `MAX_POINT_TO_BUILDING_METERS` (300 m) from its building's pin (`_require_near_building`, skipped when the building has no position). The move check above applies the building distance too.
- `haversine_meters` now comes from `packages.geo`, shared with `backend-route-management`.

## Validation and integrity (CRUD audit)

- **Errors and validation:**
  - Database errors go through `packages`' `install_db_error_handlers`. Deleting something other data still uses is a 409 with a readable `detail`, a bad reference on a write is a 400, and a duplicate is a 409.
  - Since `db_schema/migrations/2026-10-22_delete_rules.sql`, deleting a point used by routes or trips works: routes cascade, and sessions and logs keep their rows with the reference set to null.
  - PATCH and DELETE on an unknown id return 404, not `[]`/`"ok"`.
  - Lat/lng are range-checked, and `status` is a `Literal`.
  - Creating a photo for a missing point is a 404.
  - `captured_by`/`created_by` in request bodies are optional and ignored (always the caller).
- **Verify needs a photo:** `PATCH` to `verified` returns 400 unless the point has at least one photo.
- **Moving a point:** `_recompute_connection_distances` updates the straight-line distance of its connections. It skips ones whose `distance_manual` is true, which is set when the distance was typed on create. `altitude` is settable, so a moved point can drop a stale GPS altitude.
- **Lists:** every list endpoint pages with `select_all` (Supabase returns at most 1000 rows per request). Photo and point lookups for cascade deletes send ids in chunks of 150, so a big university can't overflow the URL.
- **`is_active`:** it's part of `PlaceResponse`/`BuildingResponse`. Before, the API dropped it, so the app never saw a deactivation and saving an edit reactivated it.
- **`DELETE /anchor-points/upload-image?url=`:** removes an uploaded file whose photo record was never saved. It returns 409 if a photo row still uses the file, and is declared before `DELETE /anchor-points/{id}`.

**Endpoints are plain `def`, except `GET /`** (as in `backend-navigation-management` and `backend-ai-training`). As `async def`, each blocking Supabase call stopped the event loop, so requests ran one at a time: 3.8 s for a simple read during a trip (`docs/loadtest/baseline.md`). A test in `tests/test_main.py` fails if one goes back.

## Many admins at once (A5)

- **Conflicts:** `PATCH /anchor-points/{id}` takes an optional `expected`: each changed field's value as the admin saw it. The update filters on those values in the same statement (`.eq`, `.is_` for null), so nothing changes between the check and the write. If no row matches, it answers **409** with `detail: {message, fields, current}`, the point as it is now. `metadata` is compared just before the update, since JSON can't be filtered on. Coordinates (`latitude`, `longitude`, `altitude`) match within 1e-9° (`_COORDINATE_TOLERANCE`, about 0.1 mm), as a `gte`/`lte` range in the same statement: Postgres keeps a few more digits than it sends back (6.200428135106001 is read as 6.200428135106), so an exact `eq` made every move of a GPS-placed point look like a conflict. Found by `e2e/`. Expected values for fields not being changed, or not in `_EXPECTABLE_FIELDS`, are ignored, so unrelated edits by two admins both apply. Without `expected` (older apps) it behaves as before. A second verify of an already-verified point is a 409 on `status`.
- **`GET /changes?since=` (admin):** rows of places, buildings, points, photos and connections with `updated_at >= since`, and deleted ids from `map_deletions` (filled by triggers, cascades included), plus `next_since` to pass back. That's 10 s before now, since rows can commit a little after their `updated_at`, and merging a row twice is harmless. Over an hour back it answers `full: true`, and the app reloads everything. Each call removes deletion entries older than a day. Needs `db_schema/migrations/2026-11-07_map_changes.sql`; before it, the endpoint fails, and the app falls back to full reloads.
- Tests: `tests/test_many_admins.py`, with a fake table that applies the filters like PostgREST.
