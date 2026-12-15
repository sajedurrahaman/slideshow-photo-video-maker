/// Remote media catalogs via **Cloud Firestore** (Spark free).
///
/// Firebase project: `clipcraft-image-slider-maker`
/// Console: https://console.firebase.google.com/project/clipcraft-image-slider-maker/firestore
///
/// ## Collections (Database)
///
/// | Collection | App UI |
/// |------------|--------|
/// | `fx_in`    | Animation → In |
/// | `fx_out`   | Animation → Out |
/// | `effects`  | Effects tool |
/// | `stickers` | Video editor → Sticker |
/// | `emojis` | Video editor → Sticker → Emoji |
///
/// Document id = effect id (e.g. `fx_06`, `fx_out_07`, `effect_06`).
///
/// ### `fx_in` / `fx_out` fields
/// - `name` (string)
/// - `durationSec` (number)
/// - `colorUrl` (string) — public https link to color mp4
/// - `alphaUrl` (string) — public https link to alpha mp4
/// - `thumbUrl` (string) — public https link to thumb
/// - `order` (number, optional) — sort ascending
/// - `enabled` (bool, optional, default true)
///
/// ### `effects` fields
/// - `name`, `videoUrl`, `thumbUrl`, `blend` (`screen`|`chromaGreen`)
/// - `order`, `enabled`
///
/// ### `stickers` fields
/// - `category` (optional string matching a Sticker tab label)
/// - `name`, `imageUrl` (HTTPS PNG), optional `thumbUrl`
/// - `order`, `enabled`
///
/// ### `emojis` fields (one document per category)
/// - `name`, `order`, `enabled`, `packs`
/// - Each pack contains a Hosting URL and an ordered list of emoji IDs and names.
///
/// ## Important
/// Firestore stores **metadata + URLs only** — not the video bytes.
/// Host mp4/png for free on **Firebase Hosting** (Spark) or any public CDN,
/// then paste those https links into the Firestore fields.
class RemoteAssetApis {
  RemoteAssetApis._();

  static const fxInCollection = 'fx_in';
  static const fxOutCollection = 'fx_out';
  static const effectsCollection = 'effects';
  static const stickersCollection = 'stickers';
  static const emojisCollection = 'emojis';
}
