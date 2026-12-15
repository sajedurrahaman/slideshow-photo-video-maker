# Remote FX, effects, stickers and emojis

See **[SETUP_GUIDE.md](SETUP_GUIDE.md)** for the full process.  
Canonical Firestore fields: **[FIRESTORE_SEED.md](FIRESTORE_SEED.md)**

| Piece | Where |
|-------|--------|
| Videos, sticker PNGs and emoji packs | `hosting_public/` → Firebase Hosting (free) |
| Catalog list | Cloud Firestore `fx_in` / `fx_out` / `effects` / `stickers` / `emojis` |
| App load | Firestore → select → download URL → preview |

Obsolete Storage JSON catalogs were removed — app uses Firestore only.
