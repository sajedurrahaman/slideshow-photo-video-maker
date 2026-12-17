import 'dart:math' as math;
import 'dart:ui';

/// Presets are applied before manual corrections. Channel offsets use 8-bit units.
enum VideoLook {
  normal('Normal'),
  blackWhite('B&W', saturation: 0),
  sepia(
    'Sepia',
    saturation: 0,
    red: 1.15,
    green: 1.02,
    blue: .79,
    tint: (14, 5, 0),
  ),
  vintage(
    'Vintage',
    saturation: .68,
    contrast: .88,
    blue: .82,
    tint: (15, 4, 3),
  ),
  sweet('Sweet', saturation: .91, contrast: .93, tint: (22, 7, 13)),
  cinematicDream(
    "Cinematic Dream",
    saturation: 0.75,
    contrast: 1.12,
    tint: (9, 4, 12),
  ),
  greenLake("Green Lake", saturation: 1.46, contrast: 1.18, tint: (-5, 12, -8)),
  noirFlash("Noir Flash", saturation: 0.0, contrast: 1.56, tint: (7, 7, 7)),
  brightPastel(
    "Bright Pastel",
    saturation: 1.19,
    contrast: 0.86,
    tint: (24, 23, 28),
  ),
  vividPicnic(
    "Vivid Picnic",
    saturation: 1.37,
    contrast: 1.09,
    tint: (18, 16, 9),
  ),
  hdUpscale("HD Upscale", saturation: 1.06, contrast: 1.21, tint: (7, 7, 5)),
  glow("Glow", saturation: 1.04, contrast: 0.91, tint: (24, 13, 7)),
  renoir("Renoir", saturation: 0.69, contrast: 1.19, tint: (-15, -3, -2)),
  tropicalMonsoon("热带季风", saturation: 1.38, contrast: 1.17, tint: (-1, 9, 10)),
  hdCam2("HD Cam 2", saturation: 1.21, contrast: 1.23, tint: (12, 1, 5)),
  summerShine(
    "Summer Shine",
    saturation: 0.97,
    contrast: 1.05,
    tint: (15, 22, 30),
  ),
  sapphireSummer(
    "Sapphire Summer",
    saturation: 1.53,
    contrast: 1.11,
    tint: (4, 9, 26),
  ),
  nightView("Night-view", saturation: 1.61, contrast: 1.35, tint: (-18, -8, 8)),
  crystalTouch(
    "Crystal Touch",
    saturation: 1.26,
    contrast: 1.16,
    tint: (0, 9, 11),
  ),
  crystalTouchPortrait(
    "Crystal Touch Portrait",
    saturation: 1.03,
    contrast: 1.12,
    tint: (16, 3, 4),
  ),
  radiant("鲜亮", saturation: 0.64, contrast: 0.93, tint: (28, 27, 24)),
  fourK("4K", saturation: 1.32, contrast: 1.32, tint: (2, 3, 0)),
  sakuraSeason(
    "Sakura Season",
    saturation: 1.01,
    contrast: 0.86,
    tint: (27, 8, 20),
  ),
  bluestWonder(
    "Bluest Wonder",
    saturation: 1.44,
    contrast: 1.09,
    tint: (-11, 5, 24),
  ),
  springGlow(
    "Spring Glow",
    saturation: 1.39,
    contrast: 0.98,
    tint: (29, 22, 13),
  ),
  freshenUp("Freshen Up", saturation: 1.2, contrast: 0.96, tint: (20, 13, 3)),
  fresh("Fresh", saturation: 1.32, contrast: 1.12, tint: (5, 5, 9)),
  freshLime("Fresh Lime", saturation: 1.45, contrast: 1.21, tint: (-6, 16, 4)),
  maldives("Maldives", saturation: 1.49, contrast: 1.13, tint: (-14, 5, 17)),
  clear("Clear", saturation: 1.18, contrast: 0.99, tint: (17, 12, 1)),
  gotham("哥谭", saturation: 0.59, contrast: 1.41, tint: (-12, -7, 0)),
  mangaVision(
    "Manga Vision",
    saturation: 1.36,
    contrast: 1.57,
    tint: (14, 14, 4),
  ),
  humble("Humble", saturation: 0.6, contrast: 1.17, tint: (-29, -30, -26)),
  flamingoOcean(
    "Flamingo Ocean",
    saturation: 1.48,
    contrast: 1.14,
    tint: (19, -2, 1),
  ),
  brightClear(
    "Bright Clear",
    saturation: 1.38,
    contrast: 1.18,
    tint: (11, 10, 15),
  ),
  universalSunset(
    "Universal Sunset",
    saturation: 1.36,
    contrast: 1.12,
    tint: (24, 0, -14),
  ),
  colorfulUniverse(
    "Colorful Universe",
    saturation: 1.58,
    contrast: 1.1,
    tint: (16, 9, 8),
  ),
  lightBoost(
    "Light Boost",
    saturation: 1.43,
    contrast: 0.91,
    tint: (13, 20, 27),
  ),
  cloudlessSky(
    "Cloudless Sky",
    saturation: 1.1,
    contrast: 0.97,
    tint: (12, 16, 25),
  ),
  passionFruit(
    "Passion Fruit",
    saturation: 1.25,
    contrast: 1.35,
    tint: (12, 7, -10),
  ),
  blueNight(
    "Blue Night",
    saturation: 0.77,
    contrast: 1.32,
    tint: (-29, -20, -2),
  ),
  oppenheimer(
    "Oppenheimer",
    saturation: 0.66,
    contrast: 1.27,
    tint: (-5, -6, -14),
  ),
  greenOrange(
    "Green Orange",
    saturation: 1.3,
    contrast: 1.41,
    tint: (4, 9, -9),
  ),
  goldenSunset(
    "Golden Sunset",
    saturation: 1.47,
    contrast: 1.3,
    tint: (28, 1, -29),
  ),
  coldNight(
    "Cold Night",
    saturation: 0.84,
    contrast: 1.24,
    tint: (-21, -11, 4),
  ),
  oldBW("Old B&W", saturation: 0.0, contrast: 0.92, tint: (-14, -14, -14)),
  springScene(
    "Spring Scene",
    saturation: 0.91,
    contrast: 1.06,
    tint: (14, 16, 17),
  ),
  gourmetI("Gourmet I", saturation: 1.51, contrast: 1.19, tint: (14, 0, -8)),
  tropicalHues(
    "Tropical Hues",
    saturation: 1.42,
    contrast: 0.96,
    tint: (21, 9, -1),
  ),
  snowyMist("Snowy Mist", saturation: 1.06, contrast: 0.84, tint: (8, 13, 25)),
  oneDay("One Day", saturation: 1.29, contrast: 1.25, tint: (5, 3, -8)),
  coolBlack(
    "Cool Black",
    saturation: 0.15,
    contrast: 1.38,
    tint: (-15, -8, -9),
  ),
  sweetTooth(
    "Sweet Tooth",
    saturation: 1.31,
    contrast: 0.92,
    tint: (29, 22, 0),
  ),
  native("Native", saturation: 0.79, contrast: 0.95, tint: (8, 4, 1)),
  blackGold(
    "Black Gold",
    saturation: 0.22,
    contrast: 1.46,
    tint: (-4, -7, -15),
  ),
  clearSky("Clear Sky", saturation: 1.24, contrast: 1.09, tint: (11, 14, 22)),
  clearTransparent(
    "Clear Transparent",
    saturation: 0.91,
    contrast: 1.19,
    tint: (14, 8, 20),
  ),
  physiqueI("Physique I", saturation: 0.87, contrast: 1.3, tint: (-4, -8, -9)),
  dracula("Dracula", saturation: 0.44, contrast: 1.51, tint: (-9, -19, -16)),
  latteFlash(
    "Latte Flash",
    saturation: 1.22,
    contrast: 1.18,
    tint: (28, 12, 11),
  ),
  fruitPop("Fruit Pop", saturation: 1.47, contrast: 1.01, tint: (17, 6, 1)),
  lemony("Lemony", saturation: 1.3, contrast: 0.9, tint: (24, 21, -12)),
  goldenFoliage(
    "Golden Foliage",
    saturation: 1.58,
    contrast: 1.23,
    tint: (24, 6, -19),
  ),
  clearNeon("Clear Neon", saturation: 1.4, contrast: 1.28, tint: (8, 9, 0)),
  cream("Cream", saturation: 0.86, contrast: 0.89, tint: (24, 11, 6)),
  qualityRestore(
    "Quality Restore",
    saturation: 1.17,
    contrast: 1.24,
    tint: (6, 2, 2),
  ),
  hdLight("HD Light", saturation: 0.88, contrast: 1.21, tint: (1, 9, 12)),
  creamyFurball(
    "Creamy Furball",
    saturation: 0.66,
    contrast: 0.88,
    tint: (24, 20, 16),
  ),
  deYellow("De-yellow", saturation: 0.83, contrast: 1.01, tint: (9, 6, 23)),
  warmVivid("Warm Vivid", saturation: 1.36, contrast: 1.09, tint: (18, 4, -7)),
  goldenNight(
    "Golden Night",
    saturation: 0.29,
    contrast: 1.49,
    tint: (8, 6, -16),
  ),
  pearlyWhite(
    "Pearly White",
    saturation: 0.81,
    contrast: 1.16,
    tint: (24, 20, 22),
  ),
  cuteFortune(
    "Cute Fortune",
    saturation: 0.97,
    contrast: 1.14,
    tint: (15, 5, 5),
  ),
  iceWhite("Ice White", saturation: 0.52, contrast: 0.91, tint: (13, 18, 28)),
  porcelain("Porcelain", saturation: 0.77, contrast: 1.05, tint: (19, 8, 18)),
  moodyVibe(
    "Moody Vibe",
    saturation: 0.69,
    contrast: 1.34,
    tint: (-19, -21, -22),
  ),
  sunlitVista(
    "Sunlit Vista",
    saturation: 0.96,
    contrast: 1.06,
    tint: (12, 9, 0),
  ),
  fairySMeadow(
    "Fairy's Meadow",
    saturation: 1.23,
    contrast: 1.19,
    tint: (12, 15, 4),
  ),
  pinkPop("Pink Pop", saturation: 1.48, contrast: 1.13, tint: (22, 4, 12)),
  sicily("Sicily", saturation: 0.81, contrast: 1.32, tint: (21, 6, -26)),
  hdDark("HD Dark", saturation: 1.14, contrast: 1.49, tint: (-20, -14, -8)),
  apricotHarvest(
    "Apricot Harvest",
    saturation: 1.45,
    contrast: 1.16,
    tint: (22, 4, -15),
  ),
  liftGlow("Lift Glow", saturation: 1.05, contrast: 0.92, tint: (34, 22, 11)),
  lightPastel(
    "Light Pastel",
    saturation: 0.77,
    contrast: 0.84,
    tint: (21, 22, 23),
  ),
  almond("Almond", saturation: 0.59, contrast: 0.98, tint: (17, 13, 10)),
  sunnyGreen(
    "Sunny Green",
    saturation: 1.35,
    contrast: 1.34,
    tint: (-1, 17, -6),
  ),
  clearCold("Clear Cold", saturation: 1.19, contrast: 1.19, tint: (-8, 8, 18)),
  candyCane("Candy Cane", saturation: 1.06, contrast: 0.89, tint: (13, -5, 3)),
  orangeBlue(
    "Orange Blue",
    saturation: 1.47,
    contrast: 1.19,
    tint: (11, -8, 11),
  ),
  bold('Bold Saturation', saturation: 1.65, contrast: 1.16, tint: (9, 3, 0)),
  lakeFoam(
    'Lake-foam',
    saturation: .88,
    red: .86,
    green: 1.08,
    tint: (1, 14, 19),
  ),
  brighten('Brighten', saturation: 1.08, contrast: 1.04, tint: (28, 28, 30)),
  darkPurple(
    'Dark Purple',
    contrast: 1.16,
    red: 1.04,
    green: .78,
    blue: 1.15,
    tint: (8, -9, 20),
  ),
  pinkSoft('Pink Soft', saturation: .83, contrast: .86, tint: (23, 2, 16)),
  playground('Playground', saturation: 1.34, contrast: .95, tint: (15, 9, 29)),
  pinkHaze(
    'Pink Haze',
    saturation: .72,
    contrast: .78,
    red: 1.08,
    tint: (28, 5, 15),
  ),
  crystal(
    'Crystal',
    saturation: 1.14,
    contrast: 1.19,
    blue: 1.07,
    tint: (4, 9, 12),
  ),
  chilly(
    'Chilly Film',
    saturation: .62,
    contrast: 1.08,
    red: .84,
    tint: (-13, -6, 7),
  ),
  sunnyDay('Sunny Day', saturation: 1.22, contrast: 1.09, tint: (24, 11, -7)),
  loveCity(
    'Love City 2',
    saturation: .84,
    contrast: 1.17,
    blue: .78,
    tint: (19, 7, 6),
  ),
  umber(
    'Glossy Umber',
    saturation: .66,
    contrast: 1.26,
    green: .88,
    blue: .8,
    tint: (1, -9, -7),
  ),
  focus('Focus', saturation: 1.12, contrast: 1.32, tint: (0, -5, 8)),
  skyBlues(
    'Sky Blues',
    saturation: 1.29,
    red: .94,
    blue: 1.16,
    tint: (1, 7, 17),
  ),
  sweetPaws(
    'Sweet Paws',
    saturation: 1.15,
    green: 1.09,
    blue: .89,
    tint: (10, 6, 2),
  ),
  hazel(
    'Hazel Fall',
    saturation: .79,
    contrast: .96,
    red: 1.06,
    blue: .86,
    tint: (14, 1, -4),
  ),
  kiss(
    "Nature's Kiss",
    saturation: 1.03,
    contrast: .92,
    green: 1.06,
    blue: .93,
    tint: (14, 12, 5),
  ),
  sunnyStreet(
    'Sunny Street',
    saturation: 1.38,
    contrast: 1.11,
    tint: (21, 14, 12),
  ),
  elegant('Elegant B&W', saturation: 0, contrast: 1.46, tint: (-9, -9, -9)),
  furry(
    'Furry Clarity',
    saturation: 1.11,
    contrast: 1.22,
    blue: .9,
    tint: (19, 13, 6),
  ),
  nature('Nature', saturation: 1.18, contrast: 1.07, green: 1.04, blue: 1.03),
  sunlight(
    'HD Sunlight',
    contrast: 1.23,
    red: 1.1,
    blue: .84,
    tint: (14, 7, -3),
  ),
  peach(
    'Peach Fuzz',
    saturation: .98,
    contrast: 1.07,
    red: 1.11,
    tint: (18, 1, 3),
  ),
  ginger(
    'Gingerbread',
    saturation: .65,
    contrast: 1.19,
    blue: .84,
    tint: (10, 0, -8),
  ),
  luminous(
    'Luminous Sky',
    saturation: .94,
    contrast: .9,
    red: .95,
    tint: (12, 22, 30),
  ),
  silky(
    'Silky Complexion',
    saturation: .82,
    contrast: .88,
    red: 1.06,
    tint: (17, 5, 1),
  ),
  portrait(
    'Brighten Portrait',
    saturation: 1.18,
    contrast: 1.12,
    tint: (31, 15, 18),
  ),
  charcoal(
    'Charcoal Firing',
    saturation: .75,
    contrast: .94,
    green: .96,
    blue: .77,
    tint: (17, 10, 4),
  ),
  amber(
    'Rich Amber',
    saturation: .92,
    contrast: 1.15,
    red: 1.14,
    blue: .78,
    tint: (17, 4, -8),
  ),
  beach(
    'Sunny Beach',
    saturation: .82,
    contrast: .85,
    blue: 1.06,
    tint: (11, 18, 15),
  ),
  lowKey('Low-key', saturation: .64, contrast: 1.24, tint: (-36, -37, -32)),
  print('Soft Print', saturation: .7, contrast: .8, blue: .9, tint: (13, 8, 6)),
  warm('Warm', red: 1.1, blue: .9, tint: (8, 4, 0)),
  cool('Cool', red: .9, blue: 1.15, tint: (0, 0, 10)),
  mono('Mono', saturation: 0, contrast: 1.1),
  vivid('Vivid', red: 1.2, green: 1.15, blue: 1.1);

  const VideoLook(
    this.label, {
    this.saturation = 1,
    this.contrast = 1,
    this.red = 1,
    this.green = 1,
    this.blue = 1,
    this.tint = (0, 0, 0),
  });
  final String label;
  final double saturation, contrast, red, green, blue;
  final (int, int, int) tint;

  List<double> get matrix => _tone(
    saturation,
    contrast,
    0,
    gains: [red, green, blue],
    offsets: [tint.$1, tint.$2, tint.$3],
  );
}

enum VideoAdjustment {
  auto('Auto adjust', positive: true),
  match('Color match', positive: true),
  correct('Color correction', positive: true),
  brightness('Brightness'),
  contrast('Contrast'),
  saturation('Saturation'),
  brilliance('Brilliance'),
  sharpen('Sharpen', positive: true),
  clarity('Clarity', positive: true),
  hsl('HSL'),
  graphs('Graphs'),
  wheel('Color wheel'),
  highlights('Highlights'),
  shadows('Shadows'),
  whites('Whites'),
  blacks('Blacks'),
  temp('Temp'),
  hue('Hue'),
  fade('Fade', positive: true),
  vignette('Vignette'),
  grain('Grain', positive: true);

  const VideoAdjustment(this.label, {this.positive = false});
  final String label;
  final bool positive;
  bool get smart => index < brightness.index;
}

/// Statistics from a small decoded video frame or reference photo.
class FrameStats {
  const FrameStats(this.rgb, this.deviation);
  final List<double> rgb;
  final double deviation;
  double get light => .213 * rgb[0] + .715 * rgb[1] + .072 * rgb[2];

  static FrameStats fromRgba(List<int> pixels) {
    final sum = <double>[0, 0, 0];
    var lum = 0.0, squares = 0.0;
    final count = pixels.length ~/ 4;
    if (count == 0) throw const FormatException('Empty image');
    for (var i = 0; i < count * 4; i += 4) {
      for (var k = 0; k < 3; k++) {
        sum[k] += pixels[i + k];
      }
      final y = .213 * pixels[i] + .715 * pixels[i + 1] + .072 * pixels[i + 2];
      lum += y;
      squares += y * y;
    }
    return FrameStats([
      for (final v in sum) v / count,
    ], math.sqrt(math.max(0, squares / count - math.pow(lum / count, 2))));
  }
}

class VideoGrade {
  const VideoGrade({
    this.look = VideoLook.normal,
    this.strength = 1,
    this.adjustments = const {},
    this.source,
    this.reference,
    this.curve = const [0, 0, 0],
    this.wheel = Offset.zero,
  });
  final VideoLook look;
  final double strength;
  final Map<VideoAdjustment, double> adjustments;
  final FrameStats? source, reference;
  final List<double> curve;
  final Offset wheel;

  VideoGrade copyWith({
    VideoLook? look,
    double? strength,
    Map<VideoAdjustment, double>? adjustments,
    FrameStats? source,
    FrameStats? reference,
    List<double>? curve,
    Offset? wheel,
  }) => VideoGrade(
    look: look ?? this.look,
    strength: strength ?? this.strength,
    adjustments: adjustments ?? this.adjustments,
    source: source ?? this.source,
    reference: reference ?? this.reference,
    curve: curve ?? this.curve,
    wheel: wheel ?? this.wheel,
  );

  VideoGrade select(VideoLook preset) =>
      copyWith(look: preset, strength: strength == 0 ? 1 : strength);
  VideoGrade withStrength(double value) => copyWith(strength: value);
  VideoGrade resetAdjustments() => VideoGrade(look: look, strength: strength);
  double value(VideoAdjustment key) => adjustments[key] ?? 0;
  VideoGrade adjust(VideoAdjustment key, double amount) => copyWith(
    adjustments: Map.unmodifiable({
      ...adjustments,
      key: amount.clamp(key.positive ? 0.0 : -1.0, 1.0),
    }),
  );

  bool modified(VideoAdjustment item) => switch (item) {
    VideoAdjustment.graphs => curve.any((v) => v != 0),
    VideoAdjustment.wheel => wheel != Offset.zero,
    VideoAdjustment.hsl =>
      value(item) != 0 ||
          value(VideoAdjustment.hue) != 0 ||
          value(VideoAdjustment.saturation) != 0,
    _ => value(item) != 0,
  };

  /// 4×5 color matrix (0–255 inputs), same values [colorFilter] applies.
  List<double> get colorMatrix {
    var brightness = value(VideoAdjustment.brightness) * 128;
    var contrast = 1 + value(VideoAdjustment.contrast);
    var saturation = 1 + value(VideoAdjustment.saturation);
    final hue = value(VideoAdjustment.hue);
    final temp = value(VideoAdjustment.temp);
    final fade = value(VideoAdjustment.fade);
    final lightness = value(VideoAdjustment.hsl);
    final brilliance = value(VideoAdjustment.brilliance);
    brightness += brilliance * 19;
    saturation *= 1 + .24 * brilliance;
    contrast *= 1 + .11 * brilliance;
    final tint = <double>[temp * 44, temp * 4, -temp * 44];
    for (var i = 0; i < 3; i++) {
      final angle = i * math.pi * 2 / 3;
      tint[i] += 52 * (wheel.dx * math.cos(angle) + wheel.dy * math.sin(angle));
    }
    final frame = source;
    if (frame != null) {
      final auto = value(VideoAdjustment.auto);
      brightness += (126 - frame.light).clamp(-54, 54) * auto;
      contrast *= 1 + auto * ((56 - frame.deviation) / 100).clamp(-.18, .35);
      saturation *= 1 + .12 * auto;
      final target = reference;
      final match = value(VideoAdjustment.match);
      final balance = value(VideoAdjustment.correct);
      if (target != null) {
        contrast *=
            1 +
            match *
                ((target.deviation + 10) / (frame.deviation + 10) - 1).clamp(
                  -.5,
                  .6,
                );
      }
      for (var i = 0; i < 3; i++) {
        tint[i] += (frame.light - frame.rgb[i]).clamp(-55, 55) * balance;
        if (target != null) {
          tint[i] += match * (target.rgb[i] - frame.rgb[i]).clamp(-100, 100);
        }
      }
    }
    var matrix = look.matrix;
    final base = VideoLook.normal.matrix;
    if (strength < 1) {
      matrix = List<double>.generate(
        20,
        (i) => base[i] + (matrix[i] - base[i]) * strength,
      );
    }
    if (hue != 0) matrix = _compose(_hue(hue * math.pi), matrix);
    if (brightness != 0 ||
        contrast != 1 ||
        saturation != 1 ||
        tint.any((v) => v != 0)) {
      matrix = _compose(
        _tone(saturation, contrast, brightness, offsets: tint),
        matrix,
      );
    }
    if (fade != 0 || lightness != 0) {
      final gain = (1 - .42 * fade) * (1 - lightness.abs());
      final lift = fade * 68 + math.max(0.0, lightness) * 255;
      matrix = _compose(_tone(1, 1, lift, gains: [gain, gain, gain]), matrix);
    }
    return matrix;
  }

  ColorFilter? get colorFilter {
    final matrix = colorMatrix;
    final base = VideoLook.normal.matrix;
    for (var i = 0; i < 20; i++) {
      if (matrix[i] != base[i]) return ColorFilter.matrix(matrix);
    }
    return null;
  }
}

List<double> _tone(
  double saturation,
  double contrast,
  double brightness, {
  List<double> gains = const [1, 1, 1],
  List<num> offsets = const [0, 0, 0],
}) {
  const luma = [.213, .715, .072];
  return [
    for (var row = 0; row < 3; row++) ...[
      for (var col = 0; col < 3; col++)
        contrast *
            gains[row] *
            ((row == col ? saturation : 0) + (1 - saturation) * luma[col]),
      0,
      128 * (1 - contrast) + brightness + offsets[row],
    ],
    0,
    0,
    0,
    1,
    0,
  ];
}

// Luminance-preserving hue rotation.
List<double> _hue(double radians) {
  final c = math.cos(radians), s = math.sin(radians);
  return [
    .213 + .787 * c - .213 * s,
    .715 - .715 * c - .715 * s,
    .072 - .072 * c + .928 * s,
    0,
    0,
    .213 - .213 * c + .143 * s,
    .715 + .285 * c + .140 * s,
    .072 - .072 * c - .283 * s,
    0,
    0,
    .213 - .213 * c - .787 * s,
    .715 - .715 * c + .715 * s,
    .072 + .928 * c + .072 * s,
    0,
    0,
    0,
    0,
    0,
    1,
    0,
  ];
}

// Multiply affine 4x5 matrices so the player needs a single color pass.
List<double> _compose(List<double> outer, List<double> inner) =>
    List.generate(20, (i) {
      final row = i ~/ 5 * 5, col = i % 5;
      var sum = col == 4 ? outer[i] : 0.0;
      for (var k = 0; k < 4; k++) {
        sum += outer[row + k] * inner[5 * k + col];
      }
      return sum;
    });
