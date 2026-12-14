# Remote FX, effects and stickers

See **[SETUP_GUIDE.md](SETUP_GUIDE.md)** for the full process.  
Canonical Firestore fields: **[FIRESTORE_SEED.md](FIRESTORE_SEED.md)**

| Piece | Where |
|-------|--------|
| Videos and sticker PNGs | `hosting_public/` → Firebase Hosting (free) |
| Catalog list | Cloud Firestore `fx_in` / `fx_out` / `effects` / `stickers` |
| App load | Firestore → select → download URL → preview |

Obsolete Storage JSON catalogs were removed — app uses Firestore only.
