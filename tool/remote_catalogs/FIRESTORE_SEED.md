# Firestore documents (copy into Console)

> **Status (2026-12-08):** Seeded into project `clipcraft-image-slider-maker`
> — `fx_in` (`fx_06`–`fx_11`), `fx_out` (`fx_out_06`), `effects` (`effect_06`–`effect_20`).
> You do **not** need to type these by hand unless you want to edit/add more.

Hosting base URL (after deploy):

`https://clipcraft-image-slider-maker.web.app`

If deploy uses a custom domain, replace the base.

---

## Collection `fx_in` (Animation → In)

### Document ID: `fx_06`
| Field | Type | Value |
|-------|------|-------|
| name | string | Fire Portal |
| durationSec | number | 2.4 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_06_fire_portal.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_06_fire_portal_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_06_fire_portal_thumb.png |
| order | number | 6 |
| enabled | boolean | true |

### Document ID: `fx_07`
| Field | Type | Value |
|-------|------|-------|
| name | string | Magic Heart |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_07_magic_heart.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_07_magic_heart_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_07_magic_heart_thumb.png |
| order | number | 7 |
| enabled | boolean | true |

### Document ID: `fx_08`
| Field | Type | Value |
|-------|------|-------|
| name | string | Fan Dance |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_08_fan_dance.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_08_fan_dance_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_08_fan_dance_thumb.png |
| order | number | 8 |
| enabled | boolean | true |

### Document ID: `fx_09`
| Field | Type | Value |
|-------|------|-------|
| name | string | Star Universe |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_09_star_universe.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_09_star_universe_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_09_star_universe_thumb.png |
| order | number | 9 |
| enabled | boolean | true |

### Document ID: `fx_10`
| Field | Type | Value |
|-------|------|-------|
| name | string | Fabric Swirl |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_10_fabric_swirl.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_10_fabric_swirl_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_10_fabric_swirl_thumb.png |
| order | number | 10 |
| enabled | boolean | true |

### Document ID: `fx_11`
| Field | Type | Value |
|-------|------|-------|
| name | string | Hexagon Reveal |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_11_hexagon_reveal.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_11_hexagon_reveal_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/in/fx_11_hexagon_reveal_thumb.png |
| order | number | 11 |
| enabled | boolean | true |

---

## Collection `effects`

The 2.1-second overlay pack uses [effect_28 through effect_37](effects_28_37.json).
Each top-level key is the document ID in `effects`. Each value contains
the six fields read by the app. Files live in `hosting_public/effects/`.
Run `python tool/generate_overlay_pack.py` with NumPy, Pillow and FFmpeg
(libvpx-vp9) to regenerate the pack locally. Pass a number such as `28`
to rebuild just one video and thumbnail. Rendering does not publish files.

### Document ID: `effect_06`
| Field | Type | Value |
|-------|------|-------|
| name | string | Flowers |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_06.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_06_thumb.jpg |
| blend | string | screen |
| order | number | 6 |
| enabled | boolean | true |

### Document ID: `effect_07`
| Field | Type | Value |
|-------|------|-------|
| name | string | Sparkles |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_07.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_07_thumb.jpg |
| blend | string | screen |
| order | number | 7 |
| enabled | boolean | true |

### Document ID: `effect_08`
| Field | Type | Value |
|-------|------|-------|
| name | string | Snow |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_08.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_08_thumb.jpg |
| blend | string | screen |
| order | number | 8 |
| enabled | boolean | true |

### Document ID: `effect_09`
| Field | Type | Value |
|-------|------|-------|
| name | string | Bubbles |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_09.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_09_thumb.jpg |
| blend | string | screen |
| order | number | 9 |
| enabled | boolean | true |

### Document ID: `effect_10`
| Field | Type | Value |
|-------|------|-------|
| name | string | Fireflies |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_10.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_10_thumb.jpg |
| blend | string | screen |
| order | number | 10 |
| enabled | boolean | true |

### Document ID: `effect_11`
| Field | Type | Value |
|-------|------|-------|
| name | string | Confetti |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_11.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_11_thumb.jpg |
| blend | string | screen |
| order | number | 11 |
| enabled | boolean | true |

### Document ID: `effect_12`
| Field | Type | Value |
|-------|------|-------|
| name | string | Sakura |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_12.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_12_thumb.jpg |
| blend | string | screen |
| order | number | 12 |
| enabled | boolean | true |

### Document ID: `effect_13`
| Field | Type | Value |
|-------|------|-------|
| name | string | Love Hearts |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_13.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_13_thumb.jpg |
| blend | string | screen |
| order | number | 13 |
| enabled | boolean | true |

### Document ID: `effect_14`
| Field | Type | Value |
|-------|------|-------|
| name | string | Gems |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_14.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_14_thumb.jpg |
| blend | string | screen |
| order | number | 14 |
| enabled | boolean | true |

### Document ID: `effect_15`
| Field | Type | Value |
|-------|------|-------|
| name | string | Coins |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_15.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_15_thumb.jpg |
| blend | string | screen |
| order | number | 15 |
| enabled | boolean | true |

### Document ID: `effect_16`
| Field | Type | Value |
|-------|------|-------|
| name | string | Rainbow Stars |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_16.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_16_thumb.jpg |
| blend | string | screen |
| order | number | 16 |
| enabled | boolean | true |

### Document ID: `effect_17`
| Field | Type | Value |
|-------|------|-------|
| name | string | Autumn Leaves |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_17.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_17_thumb.jpg |
| blend | string | screen |
| order | number | 17 |
| enabled | boolean | true |

### Document ID: `effect_18`
| Field | Type | Value |
|-------|------|-------|
| name | string | Soft Petals |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_18.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_18_thumb.jpg |
| blend | string | screen |
| order | number | 18 |
| enabled | boolean | true |

### Document ID: `effect_19`
| Field | Type | Value |
|-------|------|-------|
| name | string | Music Notes |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_19.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_19_thumb.jpg |
| blend | string | screen |
| order | number | 19 |
| enabled | boolean | true |

### Document ID: `effect_20`
| Field | Type | Value |
|-------|------|-------|
| name | string | Clovers |
| videoUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_20.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/effects/effect_20_thumb.jpg |
| blend | string | screen |
| order | number | 20 |
| enabled | boolean | true |

---

## Collection `fx_out` (Animation → Out)

> **Status:** Seeded. Local fallback = `fx_out_01`–`fx_out_05`. Remote = `fx_out_06`.

### Document ID: `fx_out_06`
| Field | Type | Value |
|-------|------|-------|
| name | string | Red Curtain |
| durationSec | number | 2.2 |
| colorUrl | string | https://clipcraft-image-slider-maker.web.app/fx/out/fx_out_06_silk_curtain.mp4 |
| alphaUrl | string | https://clipcraft-image-slider-maker.web.app/fx/out/fx_out_06_silk_curtain_alpha.mp4 |
| thumbUrl | string | https://clipcraft-image-slider-maker.web.app/fx/out/fx_out_06_silk_curtain_thumb.png |
| order | number | 6 |
| enabled | boolean | true |

---

## Collection `stickers` (Video editor → Sticker)

The 13 bundled stickers stay local. The app appends remote
stickers in ascending `order`, breaking ties by document ID. Android listens for
Firestore updates while the tab is open. When the SDK is unavailable, the tab
reads the same public collection over HTTPS when opened.

### New stickers by category

The [catalog snapshot](stickers.csv) contains all 113 Firestore documents
in display order. The first column is the document ID. The app reads Firestore
directly. The CSV and the previews are outside the Flutter asset bundle.

| Category | New document IDs | Added | Remote total | Bundled | In app |
|---|---|---:|---:|---:|---:|
| Cute Animals | `sticker_23` – `sticker_37` | 15 | 15 | 3 | 18 |
| Love & Hearts | `sticker_38` – `sticker_52` | 15 | 16 | 1 | 17 |
| Funny Expressions | `sticker_53` – `sticker_67` | 15 | 17 | 2 | 19 |
| Birthday & Celebration | `sticker_68` – `sticker_82` | 15 | 17 | 1 | 18 |
| Flowers & Nature | `sticker_83` – `sticker_97` | 15 | 16 | 4 | 20 |
| Neon & Aesthetic | `sticker_98` – `sticker_112` | 15 | 17 | 1 | 18 |
| Decorative Text | `sticker_113` – `sticker_127` | 15 | 15 | 1 | 16 |
| **Total** | | **105** | **113** | **13** | **126** |

![New stickers in the same order as the table](stickers_23_127.webp)

### Original remote stickers

![Remote sticker pack](stickers_preview.png)

| Document ID | name | order | category | Image file |
|---|---|---:|---|---|
| sticker_15 | Orbit | 15 | Neon & Aesthetic | sticker_15_orbit.png |
| sticker_16 | Love Mail | 16 | Love & Hearts | sticker_16_love_mail.png |
| sticker_17 | Instant Camera | 17 | Birthday & Celebration | sticker_17_instant_camera.png |
| sticker_18 | Bubble Tea | 18 | Funny Expressions | sticker_18_bubble_tea.png |
| sticker_19 | Rainbow Pals | 19 | Flowers & Nature | sticker_19_rainbow_pals.png |
| sticker_20 | Moon Nap | 20 | Neon & Aesthetic | sticker_20_moon_nap.png |
| sticker_21 | DJ Ghost | 21 | Birthday & Celebration | sticker_21_dj_ghost.png |
| sticker_22 | Berry Milk | 22 | Funny Expressions | sticker_22_berry_milk.png |

Use the exact tab name for the optional `category` string. The seven options
are `Cute Animals`, `Love & Hearts`, `Funny Expressions`, `Birthday & Celebration`,
`Flowers & Nature`, `Neon & Aesthetic` and `Decorative Text`. Stickers without
a recognized category are still available under All and in search.

Each document follows this example for `stickers/sticker_15`.

```json
{
  "name": "Orbit",
  "category": "Neon & Aesthetic",
  "order": 15,
  "enabled": true,
  "imageUrl": "https://clipcraft-image-slider-maker.web.app/stickers/sticker_15_orbit.png",
  "thumbUrl": "https://clipcraft-image-slider-maker.web.app/stickers/sticker_15_orbit_thumb.png"
}
```

To add a sticker, put a transparent PNG (512 × 512) and a thumbnail (160 × 160)
in `hosting_public/stickers/`. Run `npm run deploy:hosting` and verify the URLs
before creating a document in the [stickers collection](https://console.firebase.google.com/project/clipcraft-image-slider-maker/firestore/databases/-default-/data/~2Fstickers).
The app uses `imageUrl` if `thumbUrl` is absent. Use fresh filenames when
replacing images because Hosting and the app cache them by URL.
Set `enabled` to boolean `false` to hide a sticker. All catalog documents are
publicly readable, including hidden entries. Client writes are denied.

## Collection `emojis` (Video editor → Emoji)

[Firestore](https://console.firebase.google.com/project/clipcraft-image-slider-maker/firestore/databases/-default-/data/~2Femojis)
holds one document per category. The keys of the [catalog snapshot](emojis.json)
are the document IDs. The app fetches these documents when the Emoji tab first
opens. Recent keeps the last 32 selected IDs on the device.

- The categories in display order are `smileys`, `people`, `animals`, `food`,
  `travel`, `activities`, `objects`, `symbols`, `flags` and `classic`.
- Each document has a display `name`, numeric `order`, boolean `enabled` and
  ordered `packs`. Each pack has an HTTPS `url` and an ordered `items` array.
- Each item has a unique `id` (the emoji sequence or a Classic ID) and a
  searchable `name`. Set `base` to the parent ID to show a variant on long
  press. Set `enabled` to false on a category or an item to hide it.
- The 88 [Hosting packs](../../hosting_public/emojis/) map IDs to base64 PNGs,
  up to 48 per file. For a replacement pack, use a fresh filename, deploy
  Hosting, verify the URL and then update the Firestore document. The app
  downloads and caches packs by URL as needed.

The catalog contains 3,963 [Unicode 18 emoji sequences](https://unicode.org/Public/18.0.0/emoji/emoji-test.txt)
including 2,040 skin tone variants, plus 29 original Classic images. See the
[Noto Emoji and Unicode notices](../../hosting_public/emojis/NOTICE.txt).

![Emoji tab](emoji_preview.png)
