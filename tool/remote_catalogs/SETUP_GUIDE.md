# Full setup: Hosting videos + Firestore catalog + App

Project: **clipcraft-image-slider-maker**

## How it works

```
Firebase Hosting (free)          Cloud Firestore (free)
  mp4 / png / jpg          →       documents with URLs
         ↑                              ↓
   deploy from CLI                  app reads list
                                         ↓
                              user taps FX → download → show
```

**Console-এ video drag-drop হয় না** (Hosting-এ)। ফাইল প্রজেক্টের `hosting_public/`-এ রেখে CLI দিয়ে deploy করতে হয়।  
Firestore Console-এ শুধু **নাম + URL** document বানাতে হয়।

---

## A) Video কোথায় রাখবে (Hosting)

প্রজেক্টে ইতিমধ্যে কপি করা আছে:

```
hosting_public/
  fx/in/        ← In FX (fx_06 … fx_11)
  fx/out/       ← Out FX (পরে যোগ)
  effects/      ← effect_06 … effect_10
```

### নতুন video যোগ
1. ফাইল কপি করো উপরের folder-এ
2. Terminal:

```bash
cd "/Users/mdsajedurrahman/App Development/ClipCraft-Slideshow-Flutter"
npm install
npx firebase login
npx firebase deploy --only hosting
```

অথবা: `npm run deploy:hosting` (login একবার করতে হবে)

3. Browser test:
   `https://clipcraft-image-slider-maker.web.app/fx/in/fx_06_fire_portal.mp4`

---

## B) Firestore-এ catalog (Console)

1. Rules publish করা আছে কিনা চেক করো (`fx_in` / `fx_out` / `effects` read:true)
2. **Data** → collection `fx_in` → প্রতিটি document: দেখো `FIRESTORE_SEED.md`
3. একইভাবে `effects` documents
4. `fx_out` optional (local out আছে)

Field name ভুললে app skip করবে। Exact names:  
`name`, `durationSec`, `colorUrl`, `alphaUrl`, `thumbUrl`, `order`, `enabled`  
Effects: `name`, `videoUrl`, `thumbUrl`, `blend`, `order`, `enabled`

---

## C) App-এ কীভাবে দেখাবে

1. Android-এ app চালাও (Firebase Android config আছে)
2. Video editor → clip select → **Animation**
   - **In** tab: local fx_01–05 + Firestore `fx_in`
   - **Out** tab: local fx_out_01–06 + Firestore `fx_out`
3. Remote item-এ cloud icon → tap → download → preview
4. **Effects** tool: local effect_01–05 + Firestore `effects`

---

## Checklist

- [ ] `firebase deploy --only hosting` success
- [ ] Browser-এ একটা mp4 URL খুলে চলে
- [ ] Firestore Rules publish
- [ ] `fx_in` documents (`FIRESTORE_SEED.md`)
- [ ] `effects` documents
- [ ] App run → Animation In → remote FX দেখা যায়
