/* =====================================================================
   Nous · Country Language Menu (Vanilla JS + Canvas + Web Animations)
   Adapted from uilibrary.dev/lab?open=countries for Nous 10-language UI:
   - Expanding LangReel pill (7-row masked scroll list + spring checkmark)
   - 360° 3D meridian Globe spinner
   - 10-country layered diorama rising from the divider for 2 seconds
   - Letter-by-letter TurningWord & cascading icon choreography
   ===================================================================== */
(() => {
  const LANGS = window.AG_LANGS || ["en", "zh", "ja", "de", "es", "fr", "pt", "tr", "ar", "hi"];
  const LANG_NAMES = window.AG_LANG_NAMES || {};
  const LANG_TAGS = window.AG_LANG_TAGS || {};

  /* Segment a word into independently animatable units:
     Arabic whole words (joined cursive), Devanagari consonant+matra clusters, or single code points. */
  function lettersOf(word) {
    return (
      String(word || "").match(
        /[\u0600-\u06ff]+|(?:[\u0915-\u0939\u0958-\u095f]\u093c?\u094d)*[\u0915-\u0939\u0958-\u095f]\u093c?[\u0900-\u0903\u093e-\u094d]*|[\u0904-\u0914][\u0900-\u0903]*|./gu
      ) || []
    );
  }

  const reducedMotion = () => window.matchMedia("(prefers-reduced-motion: reduce)").matches;
  const at = (lang, name) => `assets/countries/${lang}/${name}.webp`;

  /* ---------- 10-Country Diorama Layer Definitions (232 × 124) ---------- */
  const LANDS = {
    zh: [
      { src: at("zh", "lantern2"), kind: "float", late: 0.24, sway: 1.3 },
      { src: at("zh", "hills"), kind: "rise", late: 0 },
      { src: at("zh", "temple"), kind: "rise", late: 0.07 },
      { src: at("zh", "front"), kind: "rise", late: 0.13 },
      { src: at("zh", "lantern1"), kind: "float", late: 0.2, sway: 2.4 },
      { src: at("zh", "lantern3"), kind: "float", late: 0.16, sway: 0.7 },
      { src: at("zh", "lantern0"), kind: "float", late: 0.12, sway: 0 },
    ],
    en: [
      { src: at("en", "towers"), kind: "rise", late: 0 },
      { src: at("en", "street"), kind: "rise", late: 0.08 },
      { src: at("en", "liberty"), kind: "rise", late: 0.14 },
      { src: at("en", "road"), kind: "lay", late: 0 },
      { src: at("en", "cab2"), kind: "cross", late: 0.1, from: 122, to: -96, takes: 1.9, bob: 0.15 },
      { src: at("en", "cab1"), kind: "cross", late: 0, from: -134, to: 92, takes: 1.95, bob: 0.15 },
      {
        src: at("en", "pigeon"),
        kind: "birds",
        late: 0,
        frames: 16,
        flock: [
          { from: [-14, 40], to: [190, 26], late: 0.1, takes: 1.8, size: 13, beat: 4.2, lift: 10 },
          { from: [-24, 48], to: [182, 32], late: 0.14, takes: 1.8, size: 12, beat: 4.6, lift: 11 },
          { from: [-20, 28], to: [186, 16], late: 0.2, takes: 1.8, size: 11, beat: 4.4, lift: 9 },
          { from: [-36, 38], to: [172, 24], late: 0.16, takes: 1.8, size: 12, beat: 4.1, lift: 12 },
          { from: [-40, 56], to: [168, 42], late: 0.22, takes: 1.8, size: 10, beat: 4.8, lift: 10 },
        ],
      },
    ],
    ja: [
      { src: at("ja", "fuji"), kind: "rise", late: 0 },
      { src: at("ja", "trees"), kind: "rise", late: 0.06 },
      { src: at("ja", "pagoda"), kind: "rise", late: 0.1 },
      { src: at("ja", "torii"), kind: "rise", late: 0.15 },
      { src: at("ja", "sakura"), kind: "rise", late: 0.18 },
      { src: at("ja", "track"), kind: "lay", late: 0 },
      { src: at("ja", "train"), kind: "cross", late: 0.05, from: -190, to: 40, takes: 1.95, bob: 0 },
      { src: at("ja", "petal"), kind: "petals", late: 0.1, frames: 24, count: 46 },
    ],
    de: [
      { src: at("de", "alps"), kind: "rise", late: 0 },
      { src: at("de", "valley"), kind: "rise", late: 0.03 },
      { src: at("de", "train"), kind: "cross", late: 0.46, from: 172, to: -122, takes: 1.95, bob: 0 },
      { src: at("de", "village"), kind: "rise", late: 0.08 },
      { src: at("de", "hill"), kind: "rise", late: 0.06 },
      { src: at("de", "castle"), kind: "rise", late: 0.1 },
      { src: at("de", "road"), kind: "lay", late: 0 },
      { src: at("de", "beetle"), kind: "cross", late: 0, from: -132, to: 70, takes: 1.95, bob: 0.25 },
      { src: at("de", "leaf"), kind: "petals", late: 0.1, frames: 24, count: 30 },
    ],
    es: [
      { src: at("es", "sagrada"), kind: "rise", late: 0 },
      { src: at("es", "land"), kind: "rise", late: 0.06 },
      { src: at("es", "mills"), kind: "rise", late: 0.06 },
      { src: at("es", "sails1"), kind: "spin", late: 0.06, x: 171, y: 102.6, speed: 95 },
      { src: at("es", "sails0"), kind: "spin", late: 0.06, x: 157.5, y: 97.3, speed: 80 },
      { src: at("es", "rose"), kind: "petals", late: 0.1, frames: 24, count: 34 },
    ],
    fr: [
      { src: at("fr", "fields"), kind: "rise", late: 0.08 },
      { src: at("fr", "park"), kind: "rise", late: 0.12 },
      { src: at("fr", "tower"), kind: "rise", late: 0 },
      { src: at("fr", "hill"), kind: "rise", late: 0.04 },
      { src: at("fr", "houses"), kind: "rise", late: 0.1 },
      { src: at("fr", "place"), kind: "rise", late: 0.08 },
      { src: at("fr", "road"), kind: "lay", late: 0 },
      {
        src: at("fr", "riders"),
        kind: "birds",
        late: 0,
        frames: 40,
        flock: [{ from: [-30, 102.6], to: [262, 102.6], late: 0, takes: 2.0, size: 54, beat: 1.5, lift: 0 }],
      },
      {
        src: at("fr", "smoke"),
        kind: "smoke",
        late: 0.12,
        from: -238,
        to: 236,
        takes: 1.75,
        frames: 24,
        planes: [-3, -2, -1, 0, 1, 2, 3].map((k) => ({
          x: 219.4 - Math.abs(k) * 7.6,
          y: 10.6 - k * 2.48,
          colour: k > 1 ? 0 : k < -1 ? 2 : 1,
        })),
      },
      { src: at("fr", "jets"), kind: "cross", late: 0.12, from: -238, to: 236, takes: 1.75, bob: 0 },
    ],
    pt: [
      { src: at("pt", "sugarloaf"), kind: "rise", late: 0.04 },
      { src: at("pt", "car"), kind: "cross", late: 0.04, from: 0, to: 12, takes: 2, bob: 0, climb: 19 },
      { src: at("tr", "sea"), kind: "sea", late: 0, frames: 24, high: 8.27 },
      { src: at("pt", "corcovado"), kind: "rise", late: 0 },
      { src: at("pt", "christ"), kind: "rise", late: 0 },
      { src: at("pt", "town"), kind: "rise", late: 0.12 },
      { src: at("pt", "palms"), kind: "rise", late: 0.17 },
      {
        src: at("pt", "macaw"),
        kind: "birds",
        late: 0,
        frames: 16,
        flock: [
          { from: [-16, 70], to: [206, 20], late: 0.04, takes: 1.95, size: 25, beat: 2.8, lift: 10 },
          { from: [-26, 92], to: [180, 38], late: 0.16, takes: 1.95, size: 20, beat: 3.1, lift: 12 },
          { from: [-18, 40], to: [190, 6], late: 0.28, takes: 1.95, size: 16, beat: 3.3, lift: 6 },
        ],
      },
    ],
    tr: [
      { src: at("tr", "sea"), kind: "sea", late: 0, frames: 24, high: 8.27 },
      { src: at("tr", "balloon2"), kind: "float", late: 0.26, sway: 1.3 },
      { src: at("tr", "balloon3"), kind: "float", late: 0.22, sway: 2.6 },
      { src: at("tr", "back"), kind: "rise", late: 0 },
      { src: at("tr", "mosque"), kind: "rise", late: 0.04 },
      { src: at("tr", "balloon1"), kind: "float", late: 0.18, sway: 0 },
      { src: at("tr", "tower"), kind: "rise", late: 0.1 },
      { src: at("tr", "houses"), kind: "rise", late: 0.15 },
      { src: at("tr", "ferry"), kind: "cross", late: 0, from: -118, to: 6, takes: 2.1, bob: 0.4 },
      {
        src: at("tr", "gull"),
        kind: "birds",
        late: 0,
        frames: 16,
        flock: [
          { from: [-16, 74], to: [214, 14], late: 0.02, takes: 2.0, size: 25, beat: 2.3, lift: 12 },
          { from: [-20, 100], to: [176, 44], late: 0.16, takes: 2.0, size: 19, beat: 2.7, lift: 10 },
          { from: [-14, 50], to: [196, 2], late: 0.28, takes: 2.0, size: 15, beat: 3.0, lift: 6 },
          { from: [40, 128], to: [250, 52], late: 0.1, takes: 1.9, size: 21, beat: 2.5, lift: 16 },
          { from: [-24, 30], to: [150, 12], late: 0.4, takes: 2.0, size: 12, beat: 3.2, lift: 4 },
        ],
      },
    ],
    ar: [
      {
        kind: "fireworks",
        late: 0.5,
        bursts: [
          { x: 178, y: 33, r: 19, late: 0, colour: "#d8961a" },
          { x: 224, y: 26, r: 17, late: 0.2, colour: "#c9772b" },
          { x: 184, y: 14, r: 12, late: 0.44, colour: "#e3ae3c" },
          { x: 163, y: 50, r: 13, late: 0.62, colour: "#c9772b" },
          { x: 217, y: 14, r: 14, late: 0.8, colour: "#d8961a" },
          { x: 175, y: 28, r: 16, late: 1.0, colour: "#e3ae3c" },
        ],
      },
      { src: at("ar", "oldtown"), kind: "rise", late: 0.04 },
      { src: at("ar", "creek"), kind: "rise", late: 0.04 },
      { src: at("ar", "dhow"), kind: "cross", late: 0.56, from: 60, to: 26, takes: 1.95, bob: 0.3 },
      { src: at("ar", "abra"), kind: "cross", late: 0.6, from: -52, to: -16, takes: 1.95, bob: 0.25 },
      { src: at("ar", "skyline"), kind: "rise", late: 0 },
      { src: at("ar", "burj"), kind: "rise", late: 0.05 },
      { src: at("ar", "lines-lit"), kind: "lights", late: 0.05, show: "lines" },
      { src: at("ar", "lamps-lit"), kind: "lights", late: 0.05, show: "lamps" },
      { src: at("ar", "sail"), kind: "rise", late: 0.1 },
      { src: at("ar", "front"), kind: "rise", late: 0.15 },
      { src: at("ar", "fountain"), kind: "rise", late: 0.34 },
      { src: at("ar", "road"), kind: "lay", late: 0 },
      { src: at("ar", "car"), kind: "cross", late: 0.05, from: -134, to: 72, takes: 1.8, bob: 0.1 },
      {
        src: at("ar", "falcon"),
        kind: "birds",
        late: 0,
        frames: 32,
        flock: [
          { from: [-18, 74], to: [216, 16], late: 0.06, takes: 1.9, size: 28, beat: 1.9, lift: 14 },
          { from: [-24, 44], to: [170, 8], late: 0.24, takes: 1.95, size: 17, beat: 2.3, lift: 8 },
        ],
      },
    ],
    hi: [
      { src: at("hi", "bazaar"), kind: "rise", late: 0.06 },
      { src: at("hi", "taj"), kind: "rise", late: 0 },
      { src: at("hi", "gates"), kind: "rise", late: 0.07 },
      { src: at("hi", "garden"), kind: "rise", late: 0.13 },
      { src: at("hi", "kite0"), kind: "float", late: 0.16, sway: 0 },
      { src: at("hi", "kite1"), kind: "float", late: 0.22, sway: 1.7 },
      { src: at("hi", "road"), kind: "lay", late: 0 },
      { src: at("hi", "truck"), kind: "cross", late: 0, from: 150, to: -28, takes: 1.95, bob: 0.25 },
      { src: at("hi", "tuk3"), kind: "cross", late: 0, from: 118, to: -78, takes: 1.95, bob: 0.35 },
      { src: at("hi", "tuk4"), kind: "cross", late: 0, from: 196, to: 22, takes: 1.95, bob: 0.35 },
      { src: at("hi", "tuk1"), kind: "cross", late: 0, from: -164, to: 22, takes: 1.95, bob: 0.3 },
      { src: at("hi", "tuk0"), kind: "cross", late: 0, from: -132, to: 62, takes: 1.95, bob: 0.35 },
      { src: at("hi", "tuk2"), kind: "cross", late: 0, from: -196, to: -14, takes: 1.95, bob: 0.35 },
      {
        src: at("hi", "parakeet"),
        kind: "birds",
        late: 0,
        frames: 16,
        flock: [
          { from: [-16, 62], to: [206, 18], late: 0.06, takes: 1.85, size: 19, beat: 3.4, lift: 12 },
          { from: [-26, 78], to: [186, 32], late: 0.16, takes: 1.85, size: 16, beat: 3.7, lift: 13 },
          { from: [-18, 38], to: [192, 6], late: 0.26, takes: 1.85, size: 13, beat: 3.9, lift: 8 },
        ],
      },
      { src: at("hi", "marigold"), kind: "petals", late: 0.1, frames: 24, count: 34 },
    ],
  };

  /* ---------- Math & Diorama Canvas Helpers ---------- */
  const smooth = (a, b, v) => {
    const t = Math.min(1, Math.max(0, (v - a) / (b - a)));
    return t * t * (3 - 2 * t);
  };
  const glide = (t) => (t <= 0 ? 0 : 1 - (1 + t * 7.5) * Math.exp(-t * 7.5));
  const STAY = 1.8, AWAY = 0.56, WAIT = 0.1;
  const WIDE = 232, TALL = 124;

  const chance = (i, k) => {
    const v = Math.sin(i * 127.1 + k * 311.7) * 43758.5453;
    return v - Math.floor(v);
  };

  function cleanCanvas(canvas) {
    const pen = canvas.getContext("2d");
    if (!pen) return null;
    const rectW = canvas.getBoundingClientRect().width || WIDE;
    const w = Math.round(WIDE * Math.max(1, Math.min(8, (rectW / WIDE) * (window.devicePixelRatio || 1))));
    if (!canvas.width || Math.abs(canvas.width / w - 1) > 0.08) {
      canvas.width = w;
      canvas.height = Math.round((w * TALL) / WIDE);
    }
    const sharp = canvas.width / WIDE;
    pen.setTransform(1, 0, 0, 1, 0, 0);
    pen.clearRect(0, 0, canvas.width, canvas.height);
    pen.setTransform(sharp, 0, 0, sharp, 0, 0);
    pen.imageSmoothingQuality = "high";
    return pen;
  }

  function paperCanvas(canvas) {
    const sheet = canvas.previousElementSibling;
    const pen = sheet && sheet.complete && sheet.naturalWidth ? cleanCanvas(canvas) : null;
    return pen ? { pen, sheet } : null;
  }

  const BURJ = { x: 203, left: 179, top: 6, wide: 48, high: 118 };
  let lampField = null;

  function drawLamps(pen, sheet, t) {
    if (t <= 0) return;
    const { x: middle, left, top, wide, high } = BURJ;
    if (!lampField) {
      const small = document.createElement("canvas");
      small.width = wide;
      small.height = high;
      const ink = small.getContext("2d");
      if (!ink) return;
      lampField = { pen: ink, image: ink.createImageData(wide, high) };
    }
    const { data } = lampField.image;
    const front = smooth(0, 0.6, t) * 1.15;
    for (let i = 0; i < wide * high; i++) {
      const x = i % wide, h = 1 - Math.floor(i / wide) / high, seed = chance(i, 1);
      const wave = (0.5 + 0.5 * Math.sin((h * 1.7 - t * 1.25) * Math.PI * 2)) ** 5;
      const turn = (0.5 + 0.5 * Math.sin((h * 2.6 + (x / wide) * 1.3 - t * 0.9) * Math.PI * 2)) ** 8;
      const beat = (t * (1.1 + chance(i, 2) * 1.7) + seed) % 1;
      const flash = beat < 0.34 ? Math.sin((beat / 0.34) * Math.PI) ** 2 : 0;
      const bright = Math.min(1, wave * 0.85 + flash);
      data[i * 4] = 255;
      data[i * 4 + 1] = 196 + 52 * bright;
      data[i * 4 + 2] = 104 + 126 * bright;
      data[i * 4 + 3] = 255 * smooth(0, 0.1, front - h) * Math.min(1, 0.2 + wave * 0.95 + turn * 0.45 + flash);
    }
    lampField.pen.putImageData(lampField.image, 0, 0);
    pen.imageSmoothingEnabled = false;
    pen.drawImage(lampField.pen.canvas, left, top, wide, high);
    pen.imageSmoothingEnabled = true;
    pen.globalCompositeOperation = "destination-in";
    pen.drawImage(sheet, 0, 0, WIDE, TALL);
    pen.globalCompositeOperation = "source-over";
    for (let i = 0; i < 9; i++) {
      const own = t * 2.1 + i / 9, round = Math.floor(own), u = own - round;
      const h = 0.06 + chance(i, round + 21) * 0.86;
      if (h > front - 0.1) continue;
      const x = middle + (chance(i, round + 41) - 0.5) * 2 * ((1 - h) * 10 + 0.6);
      const y = top + (1 - h) * high;
      const shine = Math.sin(u * Math.PI) ** 2;
      const r = 2.2 + chance(i, round + 61) * 2.2;
      const bloom = pen.createRadialGradient(x, y, 0, x, y, r);
      bloom.addColorStop(0, "rgb(255 244 214)");
      bloom.addColorStop(0.25, "rgb(255 214 130 / .6)");
      bloom.addColorStop(1, "rgb(255 190 80 / 0)");
      pen.globalAlpha = shine;
      pen.fillStyle = bloom;
      pen.fillRect(x - r, y - r, r * 2, r * 2);
      pen.strokeStyle = "#fffaf0";
      pen.lineWidth = 0.28;
      pen.beginPath();
      pen.moveTo(x - r * 0.9 * shine, y);
      pen.lineTo(x + r * 0.9 * shine, y);
      pen.moveTo(x, y - r * 1.2 * shine);
      pen.lineTo(x, y + r * 1.2 * shine);
      pen.stroke();
    }
    pen.globalAlpha = 1;
  }

  function drawLines(pen, sheet, t) {
    if (t <= 0) return;
    const front = TALL - smooth(0, 0.6, t) * (TALL + 24);
    const glow = pen.createLinearGradient(0, front, 0, front + 22);
    glow.addColorStop(0, "rgb(255 236 190 / 0)");
    glow.addColorStop(0.35, "rgb(255 246 224)");
    glow.addColorStop(1, "rgb(255 205 120 / .62)");
    pen.fillStyle = glow;
    pen.fillRect(0, front, WIDE, TALL - front + 1);
    for (let i = 0; i < 2; i++) {
      const y = TALL + 24 - (((t - 0.55) * 130 + i * 86) % 172);
      if (t < 0.55 || y < front) continue;
      const run = pen.createLinearGradient(0, y - 5, 0, y + 24);
      run.addColorStop(0, "rgb(255 250 236 / 0)");
      run.addColorStop(0.2, "rgb(255 250 236)");
      run.addColorStop(1, "rgb(255 250 236 / 0)");
      pen.fillStyle = run;
      pen.fillRect(0, y - 5, WIDE, 29);
    }
    pen.globalCompositeOperation = "destination-in";
    pen.drawImage(sheet, 0, 0, WIDE, TALL);
    pen.globalCompositeOperation = "source-over";
  }

  function drawTrail(pen, sheet, part, t, out) {
    const side = sheet.naturalHeight, speed = (part.to - part.from) / part.takes, STEP = 2.1, each = part.frames / 3;
    const sorted = [...part.planes.entries()].sort((a, b) => Math.abs(b[0] - 3) - Math.abs(a[0] - 3));
    for (const [n, plane] of sorted) {
      for (let j = 0; j < 120; j++) {
        const atX = -10 + (j + chance(j, n + 40) * 0.7) * STEP;
        const age = t - (atX - plane.x - part.from) / speed;
        if (age <= 0) continue;
        const own = chance(j, n + 50), swell = 1 - Math.exp(-age * 1.9);
        const size = 1.4 + swell * (4.6 + own * 3.4), long = 1 + 1.9 * Math.exp(-age * 9);
        const stir = Math.min(1, age * 1.15) ** 1.4;
        const wave = Math.sin(atX * 0.085 + n * 1.7 + t * 0.8) * 1.5 + Math.sin(atX * 0.23 + n * 2.9 - t * 1.6) * 0.8 + (chance(j, n + 60) - 0.5) * 2.2;
        const x = atX + 5.5 * (1 - Math.exp(-age * 7)) + age * 2.5 + (chance(j, n + 70) - 0.5) * stir * 3;
        const y = plane.y + wave * stir - age * age * 0.5 - out * 5;
        pen.globalAlpha = smooth(0, 0.03, age) * (0.95 - 0.72 * smooth(0.1, 1.6, age)) * (plane.colour === 1 ? 0.8 : 1) * (1 - out);
        pen.save();
        pen.translate(x, y);
        pen.scale(long, 1);
        pen.rotate(own * 6.28 + (chance(j, n + 80) - 0.5) * age * 1.6);
        pen.drawImage(sheet, (plane.colour * each + Math.floor(chance(j, n + 90) * each)) * side, 0, side, side, -size / 2, -size / 2, size, size);
        pen.restore();
      }
    }
    pen.globalAlpha = 1;
  }

  function drawBurst(pen, { x, y, r, colour }, t, n) {
    const UP = 0.2, LIFE = 1.05;
    if (t <= 0 || t >= UP + LIFE) return;
    pen.strokeStyle = pen.fillStyle = colour;
    pen.lineCap = "round";
    if (t < UP) {
      const u = t / UP, atY = y + 34 * (1 - u) ** 2;
      for (let i = 0; i < 5; i++) {
        pen.globalAlpha = u * (1 - i / 5);
        pen.lineWidth = 0.7 - i * 0.1;
        pen.beginPath();
        pen.moveTo(x, atY + i * 2.4 * (1.2 - u));
        pen.lineTo(x, atY + (i + 1) * 2.4 * (1.2 - u));
        pen.stroke();
      }
      pen.globalAlpha = 1;
      return;
    }
    const u = (t - UP) / LIFE;
    const reach = (v) => 1 - Math.exp(-4.6 * Math.max(0, v));
    const drop = (v) => r * 0.42 * Math.max(0, v) ** 2;
    if (u < 0.16) {
      const flash = pen.createRadialGradient(x, y, 0, x, y, r * 0.5);
      flash.addColorStop(0, colour);
      flash.addColorStop(1, "rgb(255 255 255 / 0)");
      pen.globalAlpha = 0.5 * (1 - u / 0.16);
      pen.fillStyle = flash;
      pen.fillRect(x - r, y - r, r * 2, r * 2);
      pen.fillStyle = colour;
    }
    for (let i = 0; i < 84; i++) {
      const up = 1 - (2 * (i + 0.5)) / 84, round = Math.sqrt(1 - up * up), a = i * 2.39996 + n;
      const own = 0.84 + chance(i, n + 3) * 0.2, dx = Math.cos(a) * round * r * own, dy = up * r * own;
      const life = u / (0.72 + chance(i, n + 5) * 0.28);
      if (life >= 1) continue;
      const near = 0.5 + (Math.sin(a) * round + 1) * 0.25;
      const fade = (1 - smooth(0.5, 1, life)) * near;
      const spark = life > 0.4 ? Math.max(0, Math.sin(t * (13 + chance(i, 8) * 9) + i * 1.9)) ** 2 * smooth(0.4, 0.55, life) * (1 - smooth(0.8, 1, life)) : 0;
      for (let k = 0; k < 3; k++) {
        const p = u - k * 0.035, q = p - 0.035;
        if (q < -0.01) break;
        pen.globalAlpha = fade * (1 - k * 0.32);
        pen.lineWidth = (0.62 - k * 0.15) * near;
        pen.beginPath();
        pen.moveTo(x + dx * reach(p), y + dy * reach(p) + drop(p));
        pen.lineTo(x + dx * reach(q), y + dy * reach(q) + drop(q));
        pen.stroke();
      }
      if (spark > 0.02) {
        pen.globalAlpha = spark;
        pen.beginPath();
        pen.arc(x + dx * reach(u), y + dy * reach(u) + drop(u), 0.42, 0, 7);
        pen.fill();
      }
    }
    pen.globalAlpha = 1;
  }

  function runStrip(node, t, leaving) {
    const head = smooth(0, 0.8, t) * 135;
    const tail = leaving < 0 ? -35 : smooth(0, 0.54, leaving) * 135 - 35;
    const mask =
      head >= 135 && leaving < 0
        ? "none"
        : `linear-gradient(90deg, transparent ${tail.toFixed(2)}%, #000 ${(tail + 35).toFixed(2)}%, #000 ${Math.max(tail + 35, head - 35).toFixed(2)}%, transparent ${Math.max(tail + 35, head).toFixed(2)}%)`;
    node.style.maskImage = mask;
    node.style.setProperty("-webkit-mask-image", mask);
  }

  function poseCountry(parts, nodes, since, leaving) {
    parts.forEach((part, i) => {
      const node = nodes[i];
      if (!node) return;
      const t = since - part.late;
      const out = leaving < 0 ? 0 : Math.pow(smooth(0, 0.44, leaving - Math.max(0, 0.16 - part.late) * 0.7), 1.2);
      if (part.kind === "rise" || part.kind === "spin") {
        const down = (1 - glide(t)) * 104 + out * 104;
        node.style.opacity = String(smooth(0, 0.4, t));
        if (part.kind === "rise") {
          node.style.transform = `translateY(${down.toFixed(3)}%)`;
        } else {
          node.style.transformOrigin = `${part.x}px ${part.y}px`;
          node.style.transform = `translateY(${(down * 1.24).toFixed(3)}px) rotate(${(since * part.speed).toFixed(2)}deg)`;
        }
      } else if (part.kind === "lay") {
        runStrip(node, t, leaving);
      } else if (part.kind === "float") {
        const y = (1 - smooth(0, 1, t)) * 24 - since * 1.6 - out * 14;
        const x = Math.sin(since * 0.9 + part.sway * 2) * 1.6;
        node.style.transform = `translate(${x.toFixed(3)}px, ${y.toFixed(3)}px)`;
        node.style.opacity = String(smooth(0, 0.55, t) * (1 - out));
      } else if (part.kind === "fall") {
        node.style.transform = `translate(${(-Math.max(0, t) * part.x + Math.sin(since * 3) * 1.5).toFixed(3)}px, ${(Math.max(0, t) * part.y).toFixed(3)}px)`;
        node.style.opacity = String(smooth(0, 0.3, t) * (1 - out));
      } else if (part.kind === "cross") {
        const u = Math.max(0, t) / part.takes;
        const ty = Math.sin(since * 5) * part.bob - (part.climb || 0) * u + (part.climb ? out * 130 + (1 - glide(t)) * 130 : 0);
        node.style.transform = `translate(${(part.from + (part.to - part.from) * u).toFixed(3)}px, ${ty.toFixed(3)}px)`;
        node.style.opacity = String(smooth(0, 0.35, t));
        node.style.clipPath = part.climb ? "" : `inset(0 0 ${(out * 100).toFixed(1)}% 0)`;
      } else if (part.kind === "birds") {
        const page = paperCanvas(node);
        if (!page) return;
        const { pen, sheet } = page, side = sheet.naturalWidth / part.frames;
        for (const bird of part.flock) {
          const u = (since - bird.late) / bird.takes;
          if (u <= 0 || u >= 1) continue;
          const f = Math.floor(((u * bird.takes * bird.beat + bird.late * 7) % 1) * part.frames);
          const x = bird.from[0] + (bird.to[0] - bird.from[0]) * u;
          const y = bird.from[1] + (bird.to[1] - bird.from[1]) * u - Math.sin(u * Math.PI) * bird.lift;
          pen.globalAlpha = 1 - out;
          pen.drawImage(sheet, f * side, 0, side, side, x - bird.size / 2, y - bird.size / 2 - out * 20, bird.size, bird.size);
        }
      } else if (part.kind === "petals") {
        const page = paperCanvas(node);
        if (!page || t <= 0) return;
        const { pen, sheet } = page, side = sheet.naturalWidth / part.frames;
        for (let n = 0; n < part.count; n++) {
          const near = chance(n, 1), size = 3.2 + near * near * 5.2, fall = 30 + near * 42, drift = 20 + near * 30;
          const begin = chance(n, 2) * 1.1 - 0.35, own = t - Math.max(0, begin);
          if (own <= 0) continue;
          const x = chance(n, 3) * (WIDE + 60) - drift * own + Math.sin(own * (2.6 + chance(n, 4) * 2) + n) * (2 + near * 3);
          const y = -8 + Math.max(0, -begin) * 210 * chance(n, 5) + fall * own * (1 + own * 0.12) + Math.cos(own * 3.4 + n) * 1.6;
          const f = Math.floor(((own * (0.7 + chance(n, 6) * 0.9) + chance(n, 7)) % 1) * part.frames);
          pen.save();
          pen.globalAlpha = smooth(0, 0.4, own) * (1 - out);
          pen.translate(x, y);
          pen.rotate(chance(n, 8) * 6.28 + own * (chance(n, 9) - 0.5) * 3);
          pen.drawImage(sheet, f * side, 0, side, side, -size / 2, -size / 2, size, size);
          pen.restore();
        }
      } else if (part.kind === "lights") {
        const page = paperCanvas(node);
        if (!page) return;
        node.style.transform = `translateY(${((1 - glide(t)) * 104 + out * 104).toFixed(3)}%)`;
        node.style.opacity = String(1 - out);
        (part.show === "lamps" ? drawLamps : drawLines)(page.pen, page.sheet, t - 0.3);
      } else if (part.kind === "smoke") {
        const page = paperCanvas(node);
        if (page && t > 0) drawTrail(page.pen, page.sheet, part, t, out);
      } else if (part.kind === "fireworks") {
        const pen = cleanCanvas(node);
        if (!pen) return;
        node.style.opacity = String(1 - out);
        part.bursts.forEach((one, n) => drawBurst(pen, one, t - one.late, n));
      } else if (part.kind === "sea") {
        const canvas = node, sheet = canvas.previousElementSibling, pen = canvas.getContext("2d");
        if (!pen || !sheet || !sheet.complete || !sheet.naturalWidth) return;
        const w = sheet.naturalWidth, h = sheet.naturalHeight / part.frames;
        const f = (Math.max(0, since) * 9) % part.frames, a = Math.floor(f), b = (a + 1) % part.frames;
        if (canvas.width !== w) {
          canvas.width = w;
          canvas.height = h;
        }
        pen.globalAlpha = 1;
        pen.globalCompositeOperation = "copy";
        pen.drawImage(sheet, 0, a * h, w, h, 0, 0, w, h);
        pen.globalCompositeOperation = "source-over";
        pen.globalAlpha = f - a;
        pen.drawImage(sheet, 0, b * h, w, h, 0, 0, w, h);
        runStrip(canvas.parentElement, t, leaving);
      }
    });
  }

  /* ---------- 3D Meridian Globe Controller ---------- */
  const GLOBE_LINES = [25, -25, 155, 205];
  function meridian(longitude, turnDeg) {
    const angle = ((longitude + turnDeg) * Math.PI) / 180, x = Math.sin(angle);
    return {
      d: `M12 3A${Math.max(0.01, Math.abs(x) * 9).toFixed(3)} 9 0 0 ${x > 0 ? 1 : 0} 12 21`,
      near: Math.cos(angle) > 0,
    };
  }

  function createGlobe(className = "") {
    const ns = "http://www.w3.org/2000/svg";
    const svg = document.createElementNS(ns, "svg");
    svg.setAttribute("width", "14");
    svg.setAttribute("height", "14");
    svg.setAttribute("viewBox", "0 0 24 24");
    svg.setAttribute("fill", "none");
    svg.setAttribute("stroke", "currentColor");
    svg.setAttribute("stroke-width", "2");
    svg.setAttribute("stroke-linecap", "round");
    svg.setAttribute("aria-hidden", "true");
    if (className) svg.setAttribute("class", className);

    const circle = document.createElementNS(ns, "circle");
    circle.setAttribute("cx", "12");
    circle.setAttribute("cy", "12");
    circle.setAttribute("r", "9");
    const eq = document.createElementNS(ns, "path");
    eq.setAttribute("d", "M3 12h18");
    svg.append(circle, eq);

    const paths = GLOBE_LINES.map((lon) => {
      const p = document.createElementNS(ns, "path");
      const line = meridian(lon, 0);
      p.setAttribute("d", line.d);
      p.setAttribute("opacity", line.near ? "1" : ".28");
      svg.appendChild(p);
      return p;
    });

    let raf = 0;
    function spin() {
      if (reducedMotion()) return;
      cancelAnimationFrame(raf);
      let start = 0;
      const draw = (time) => {
        if (!start) start = time;
        const t = Math.min(1, (time - start) / 1500);
        const round =
          360 * (t < 0.3 ? (t * t) / 0.51 : 1 - ((1 - t) ** 3 * (1 - 0.09 / 0.51)) / 0.343);
        GLOBE_LINES.forEach((lon, i) => {
          const line = meridian(lon, t < 1 ? round : 0);
          paths[i].setAttribute("d", line.d);
          paths[i].setAttribute("opacity", line.near ? "1" : ".28");
        });
        if (t < 1) raf = requestAnimationFrame(draw);
      };
      raf = requestAnimationFrame(draw);
    }

    return { el: svg, spin };
  }

  /* ---------- Icon Micro-Animation Choreography ---------- */
  const SOFT_EASE = "cubic-bezier(.45, 0, .2, 1)";
  const MOVES = {
    bar: { frames: [{ transform: "none" }, { transform: "scaleY(.35)", offset: 0.35 }, { transform: "scaleY(1.12)", offset: 0.7 }, { transform: "none" }], takes: 620, late: 90, step: 70 },
    rays: { frames: [{ transform: "none" }, { transform: "rotate(90deg) scale(.72)", offset: 0.5 }, { transform: "rotate(180deg)" }], takes: 950, late: 150 },
    moon: { frames: [{ transform: "none" }, { transform: "rotate(-32deg)", offset: 0.35 }, { transform: "rotate(12deg)", offset: 0.7 }, { transform: "none" }], takes: 850, late: 190 },
    x: { frames: [{ transform: "perspective(60px) rotateY(0deg)" }, { transform: "perspective(60px) rotateY(360deg)" }], takes: 950, late: 230 },
    bubble: { frames: [{ transform: "none" }, { transform: "rotate(-9deg) scale(1.1)", offset: 0.3 }, { transform: "rotate(4deg)", offset: 0.62 }, { transform: "none" }], takes: 760, late: 290 },
    dot: { frames: [{ opacity: 0, transform: "translateY(2px)" }, { opacity: 1, transform: "translateY(-1.5px)", offset: 0.22 }, { opacity: 1, transform: "none", offset: 0.4 }, { opacity: 1, transform: "none", offset: 0.78 }, { opacity: 0, transform: "none" }], takes: 1150, late: 340, step: 110 },
    star: { frames: [{ transform: "none" }, { transform: "rotate(90deg) scale(.45)", offset: 0.42 }, { transform: "rotate(180deg) scale(1.16)", offset: 0.78 }, { transform: "rotate(180deg)" }], takes: 1000, late: 360 },
    ring: { frames: [{ strokeDashoffset: 0 }, { strokeDashoffset: -57 }], takes: 1000, late: 360 },
    line: { frames: [{ transform: "none" }, { transform: "scaleX(.4)", offset: 0.4 }, { transform: "none" }], takes: 640, late: 420, step: 90 },
  };

  function moveIcons(root) {
    if (!root || reducedMotion() || typeof Element.prototype.animate !== "function") return [];
    return Object.entries(MOVES).flatMap(([name, { frames, takes, late, step = 0 }]) =>
      Array.from(root.querySelectorAll(`[data-move="${name}"]`), (node, i) =>
        node.animate(frames, { duration: takes, delay: late + i * step, easing: SOFT_EASE })
      )
    );
  }

  /* ---------- Letter-by-Letter TurningWord ---------- */
  function createTurningWord(hostEl, { late = 0, fit = false, initialText = "", initialLang = "en" } = {}) {
    hostEl.classList.add("cm-word");
    hostEl.dataset.cmTurning = "1";
    hostEl.style.setProperty("--late", `${late}ms`);
    hostEl.textContent = "";

    const said = document.createElement("span");
    said.className = "cm-said";
    said.textContent = initialText;
    hostEl.appendChild(said);

    let currentText = initialText;
    let currentLang = initialLang;
    let cleanupTimer = 0;
    let ro = null;

    function buildLettersSpan(text, lang, isNew) {
      const wrap = document.createElement("span");
      wrap.className = "cm-letters";
      wrap.setAttribute("aria-hidden", "true");
      wrap.setAttribute("lang", LANG_TAGS[lang] || lang);
      if (lang === "ar") wrap.setAttribute("dir", "rtl");
      if (isNew) wrap.dataset.new = "true";
      lettersOf(text).forEach((ch, idx) => {
        const s = document.createElement("span");
        s.style.setProperty("--i", String(idx));
        s.textContent = ch;
        wrap.appendChild(s);
      });
      return wrap;
    }

    function watchFit(target) {
      if (!fit) return;
      if (ro) ro.disconnect();
      const sync = () => {
        if (target.offsetWidth > 0) hostEl.style.width = `${target.offsetWidth}px`;
      };
      sync();
      if (typeof ResizeObserver !== "undefined") {
        ro = new ResizeObserver(sync);
        ro.observe(target);
      }
    }

    let activeLayer = buildLettersSpan(initialText, initialLang, false);
    hostEl.appendChild(activeLayer);
    watchFit(activeLayer);

    function set(nextText, nextLang, animate = true) {
      if (nextText === currentText) {
        currentLang = nextLang;
        return;
      }
      currentText = nextText;
      currentLang = nextLang;
      said.textContent = nextText;

      clearTimeout(cleanupTimer);
      if (!animate || reducedMotion()) {
        Array.from(hostEl.querySelectorAll(".cm-letters")).forEach((n) => n.remove());
        activeLayer = buildLettersSpan(nextText, nextLang, false);
        hostEl.appendChild(activeLayer);
        watchFit(activeLayer);
        return;
      }

      Array.from(hostEl.querySelectorAll(".cm-letters")).forEach((n) => {
        n.dataset.out = "true";
        delete n.dataset.new;
      });

      const incoming = buildLettersSpan(nextText, nextLang, true);
      hostEl.appendChild(incoming);
      activeLayer = incoming;
      watchFit(incoming);

      cleanupTimer = window.setTimeout(() => {
        Array.from(hostEl.querySelectorAll(".cm-letters")).forEach((n) => {
          if (n !== activeLayer) n.remove();
        });
      }, 920 + late);
    }

    return { el: hostEl, set };
  }

  /* ---------- Diorama Stage Controller ---------- */
  function createLandStage() {
    const stage = document.createElement("div");
    stage.className = "cm-land";
    stage.setAttribute("aria-hidden", "true");

    const built = new Map();
    let wanted = null;
    let shown = null;
    let nodes = [];
    let since = 0;
    let leaving = -1;
    let lastTime = 0;
    let frame = 0;
    let previewCleanup = null;

    function ensureCountryDOM(code) {
      if (built.has(code)) return built.get(code);
      const parts = LANDS[code];
      if (!parts) return null;
      const box = document.createElement("div");
      box.dataset.land = code;
      box.style.visibility = "hidden";

      for (const part of parts) {
        if (part.kind === "fireworks") {
          const run = document.createElement("span");
          run.className = "cm-run";
          const c = document.createElement("canvas");
          c.dataset.part = "1";
          run.appendChild(c);
          box.appendChild(run);
        } else if (part.kind === "birds" || part.kind === "petals" || part.kind === "lights" || part.kind === "smoke") {
          const run = document.createElement("span");
          run.className = "cm-run";
          const img = document.createElement("img");
          img.src = part.src;
          img.alt = "";
          const c = document.createElement("canvas");
          c.dataset.part = "1";
          run.append(img, c);
          box.appendChild(run);
        } else if (part.kind === "sea") {
          const sea = document.createElement("span");
          sea.className = "cm-sea";
          const img = document.createElement("img");
          img.src = part.src;
          img.alt = "";
          const c = document.createElement("canvas");
          c.dataset.part = "1";
          c.style.height = `${part.high}px`;
          sea.append(img, c);
          box.appendChild(sea);
        } else {
          const img = document.createElement("img");
          img.src = part.src;
          img.alt = "";
          img.dataset.part = "1";
          box.appendChild(img);
        }
      }
      stage.appendChild(box);
      built.set(code, box);
      return box;
    }

    function preload(code) {
      if (previewCleanup) {
        previewCleanup();
        previewCleanup = null;
      }
      if (!code || !LANDS[code]) return;
      const land = ensureCountryDOM(code);
      if (!land || land.style.visibility === "visible") return;
      for (const p of land.querySelectorAll("img, canvas, span")) {
        for (const k of ["transform", "opacity", "clip-path", "mask-image", "-webkit-mask-image"]) {
          p.style.removeProperty(k);
        }
      }
      land.style.visibility = "visible";
      land.style.opacity = ".001";
      previewCleanup = () => {
        if (land.style.opacity === "0.001" || land.style.opacity === ".001") {
          land.style.opacity = "";
          if (shown !== code) land.style.visibility = "hidden";
        }
      };
    }

    function show(code) {
      shown = code;
      leaving = -1;
      for (const [k, box] of built.entries()) {
        if (k === code) {
          box.style.visibility = "visible";
          box.style.opacity = "";
        } else if (!box.style.opacity) {
          box.style.visibility = "hidden";
        }
      }
      nodes = code && built.get(code) ? Array.from(built.get(code).querySelectorAll("[data-part]")) : [];
    }

    function draw(time) {
      const passed = Math.min(0.05, (time - (lastTime || time)) / 1000);
      lastTime = time;
      since += passed;
      if (leaving < 0 && since > STAY) leaving = 0;
      if (leaving >= 0 && (leaving += shown === wanted ? passed : passed * 2) > AWAY) {
        const gone = shown;
        show(null);
        if (wanted && wanted !== gone) call(wanted);
        return;
      }
      if (shown && LANDS[shown]) {
        poseCountry(LANDS[shown], nodes, since, leaving);
        frame = requestAnimationFrame(draw);
      }
    }

    async function call(code, from = -WAIT) {
      const land = ensureCountryDOM(code);
      const asked = performance.now();
      if (!land) return;
      await Promise.all(Array.from(land.querySelectorAll("img"), (img) => (img.decode ? img.decode().catch(() => {}) : Promise.resolve())));
      if (shown || wanted !== code || performance.now() - asked > 2500) return;
      show(code);
      since = from;
      lastTime = 0;
      cancelAnimationFrame(frame);
      frame = requestAnimationFrame(draw);
    }

    function play(code) {
      wanted = code;
      if (reducedMotion()) return;
      if (!shown) {
        call(code);
      } else if (shown !== code && leaving < 0) {
        leaving = 0;
      } else if (shown === code) {
        // Replay cleanly if same language is explicitly re-triggered
        since = 0;
        leaving = -1;
      }
    }

    return { el: stage, preload, play };
  }

  /* ---------- Self-Expanding LangReel Pill ---------- */
  const ROW = 32, PAD = 4, ROWS = 7;

  function createLangReel({ initialLang, getLabel, onHoverLang, onPickLang }) {
    const rows = Math.min(LANGS.length, ROWS);
    const end = (LANGS.length - rows) * ROW;
    const tall = rows * ROW + PAD * 2;

    let lang = initialLang;
    let open = false;
    let atIdx = Math.max(0, LANGS.indexOf(lang));
    let overIdx = atIdx;
    let top = Math.min(end, Math.max(0, (atIdx - rows + 1) * ROW));
    let wide = 88;

    const root = document.createElement("span");
    root.className = "cm-reel";
    root.setAttribute("role", "combobox");
    root.setAttribute("tabindex", "0");
    root.setAttribute("aria-haspopup", "listbox");
    root.setAttribute("aria-expanded", "false");
    root.setAttribute("aria-controls", "cm-lang-listbox");
    root.setAttribute("aria-label", getLabel());

    const list = document.createElement("span");
    list.id = "cm-lang-listbox";
    list.className = "cm-names";
    list.setAttribute("role", "listbox");
    list.setAttribute("tabindex", "-1");
    list.style.height = `${tall}px`;

    const overEl = document.createElement("span");
    overEl.className = "cm-over";
    overEl.setAttribute("aria-hidden", "true");
    list.appendChild(overEl);

    const nameSpans = [];
    const optionEls = LANGS.map((code, i) => {
      const opt = document.createElement("span");
      opt.id = `cm-lang-opt-${code}`;
      opt.className = "cm-name";
      opt.dataset.lang = code;
      opt.setAttribute("role", "option");
      opt.setAttribute("lang", LANG_TAGS[code] || code);

      const txt = document.createElement("span");
      txt.textContent = LANG_NAMES[code] || code;
      nameSpans.push(txt);

      const check = document.createElementNS("http://www.w3.org/2000/svg", "svg");
      check.setAttribute("width", "16");
      check.setAttribute("height", "16");
      check.setAttribute("viewBox", "0 0 24 24");
      check.setAttribute("fill", "none");
      check.setAttribute("stroke", "currentColor");
      check.setAttribute("stroke-width", "2");
      check.setAttribute("stroke-linecap", "round");
      check.setAttribute("stroke-linejoin", "round");
      check.setAttribute("aria-hidden", "true");
      const p = document.createElementNS("http://www.w3.org/2000/svg", "path");
      p.setAttribute("d", "m5 12.5 4.5 4.5L19 7.5");
      check.appendChild(p);

      opt.append(txt, check);

      opt.addEventListener("pointerdown", () => {
        if (open) setOver(i);
      });
      opt.addEventListener("pointermove", () => {
        if (open && overIdx !== i) setOver(i);
      });
      opt.addEventListener("click", (ev) => {
        if (open) {
          ev.stopPropagation();
          pick(i);
        }
      });

      list.appendChild(opt);
      return opt;
    });

    const globe = createGlobe("cm-globe");
    root.append(list, globe.el);

    function measureActiveWidth() {
      const node = nameSpans[atIdx];
      if (!node) return;
      const w = node.offsetWidth;
      if (w > 0) {
        wide = Math.max(66, Math.ceil(w + 40));
        syncGeometry();
      }
    }

    function syncGeometry() {
      root.dataset.open = open ? "true" : "";
      if (!open) delete root.dataset.open;
      root.setAttribute("aria-expanded", String(open));
      root.setAttribute("aria-label", getLabel());
      list.setAttribute("aria-label", getLabel());
      if (open) {
        root.setAttribute("aria-activedescendant", `cm-lang-opt-${LANGS[overIdx]}`);
      } else {
        root.removeAttribute("aria-activedescendant");
      }

      root.style.width = `${open ? 148 : wide}px`;
      root.style.height = `${open ? tall : 28}px`;

      const shift = open ? "none" : `translateY(${14 - (atIdx * ROW - top + ROW / 2 + PAD)}px)`;
      list.style.transform = shift;
      if (open && top > 1) list.dataset.above = "true";
      else delete list.dataset.above;
      if (open && top < end - 1) list.dataset.below = "true";
      else delete list.dataset.below;

      overEl.style.transform = `translateY(${overIdx * ROW}px)`;
      optionEls.forEach((opt, i) => {
        const active = i === atIdx;
        opt.setAttribute("aria-selected", String(active));
        if (active) opt.dataset.on = "true";
        else delete opt.dataset.on;
      });
    }

    function setOver(next) {
      overIdx = next;
      overEl.style.transform = `translateY(${overIdx * ROW}px)`;
      if (open) root.setAttribute("aria-activedescendant", `cm-lang-opt-${LANGS[overIdx]}`);
      onHoverLang(open && overIdx !== atIdx ? LANGS[overIdx] : null);
    }

    function reveal(index) {
      const target = Math.min(index * ROW, Math.max(list.scrollTop, (index - rows + 1) * ROW));
      list.scrollTop = target;
      top = list.scrollTop;
      syncGeometry();
    }

    function setOpen(next) {
      if (open === next) return;
      open = next;
      if (open) {
        overIdx = atIdx;
        list.scrollTop = top;
      }
      onHoverLang(open && overIdx !== atIdx ? LANGS[overIdx] : null);
      syncGeometry();
      if (open) requestAnimationFrame(() => reveal(atIdx));
    }

    function pick(index) {
      const chosen = LANGS[index];
      const changed = index !== atIdx;
      setOpen(false);
      overIdx = index;
      if (changed) {
        onPickLang(chosen);
      }
      root.focus({ preventScroll: true });
    }

    list.addEventListener("scroll", () => {
      top = list.scrollTop;
      syncGeometry();
    });

    root.addEventListener("click", (ev) => {
      if (!open) {
        ev.stopPropagation();
        setOpen(true);
      }
    });

    root.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape") {
        if (open) {
          ev.preventDefault();
          ev.stopPropagation();
          setOpen(false);
        }
        return;
      }
      if (ev.key === "ArrowDown" || ev.key === "ArrowUp") {
        ev.preventDefault();
        if (!open) {
          setOpen(true);
        } else {
          const next = (overIdx + (ev.key === "ArrowDown" ? 1 : -1) + LANGS.length) % LANGS.length;
          setOver(next);
          reveal(next);
        }
      } else if (ev.key === "Enter" || ev.key === " ") {
        ev.preventDefault();
        if (open) pick(overIdx);
        else setOpen(true);
      } else if (ev.key === "Tab") {
        setOpen(false);
      }
    });

    document.addEventListener("pointerdown", (ev) => {
      if (open && !root.contains(ev.target)) {
        setOpen(false);
      }
    });

    if (typeof ResizeObserver !== "undefined") {
      const ro = new ResizeObserver(() => measureActiveWidth());
      nameSpans.forEach((s) => ro.observe(s));
    }

    function setLanguage(nextLang, animate = false) {
      lang = nextLang;
      atIdx = Math.max(0, LANGS.indexOf(nextLang));
      overIdx = atIdx;
      top = Math.min(end, Math.max(0, (atIdx - rows + 1) * ROW));
      list.scrollTop = top;
      requestAnimationFrame(() => measureActiveWidth());
      syncGeometry();
      if (animate) globe.spin();
    }

    syncGeometry();
    requestAnimationFrame(() => {
      list.scrollTop = top;
      measureActiveWidth();
    });

    return {
      el: root,
      isOpen: () => open,
      openReel: () => setOpen(true),
      closeReel: () => setOpen(false),
      setLanguage,
      measure: measureActiveWidth,
    };
  }

  /* ---------- Full CountryMenu Mount & Navbar Integration ---------- */
  window.initNousCountryMenu = function initNousCountryMenu({
    initialLang,
    t,
    onSelectLanguage,
    getCurrency,
    onSetCurrency,
  }) {
    const triggerBtn = document.getElementById("navLangTrigger");
    const triggerLabelEl = document.getElementById("navLangTriggerLabel");
    const triggerGlobeSlot = document.getElementById("navLangTriggerGlobe");
    const popWrap = document.getElementById("navCountryPop");
    if (!triggerBtn || !triggerLabelEl || !popWrap) return null;

    let currentLang = initialLang || "en";
    let menuOpen = false;
    let menuDark = false;
    let activeAnims = [];

    // 1. Trigger Pill (TurningWord + 3D Meridian Globe)
    const triggerWord = createTurningWord(triggerLabelEl, {
      late: 125,
      fit: true,
      initialText: LANG_NAMES[currentLang] || "English",
      initialLang: currentLang,
    });
    const triggerGlobe = createGlobe("cm-trig-globe");
    if (triggerGlobeSlot) {
      triggerGlobeSlot.replaceWith(triggerGlobe.el);
    }

    // 2. Upgrade Top Navbar Links + Download CTA into TurningWord for staggered wave morph
    const navTurning = [];
    document.querySelectorAll(".nav-links a[data-i18n]").forEach((link, idx) => {
      const key = link.dataset.i18n;
      const w = createTurningWord(link, {
        late: 135 + idx * 14,
        fit: false,
        initialText: t(key),
        initialLang: currentLang,
      });
      navTurning.push({ key, word: w });
    });
    const navDlSpan = document.querySelector('.nav-actions [data-download] span[data-i18n="nav.download"]');
    if (navDlSpan) {
      const w = createTurningWord(navDlSpan, {
        late: 235,
        fit: true,
        initialText: t("nav.download"),
        initialLang: currentLang,
      });
      navTurning.push({ key: "nav.download", word: w });
    }

    // 3. Build Hanging CountryMenu Card (232px wide, 124px upper diorama horizon)
    const setEl = document.createElement("div");
    setEl.className = "cm-set";

    const menuCard = document.createElement("div");
    menuCard.className = "cm-menu";

    const landStage = createLandStage();
    menuCard.appendChild(landStage.el);

    const menuWords = [];
    function makeActionRow(svgHTML, i18nKey, lateMs, onClick) {
      const btn = document.createElement("button");
      btn.type = "button";
      btn.className = "cm-item";
      btn.dataset.cmRow = "1";
      btn.innerHTML = svgHTML;
      const lbl = document.createElement("span");
      const tw = createTurningWord(lbl, {
        late: lateMs,
        fit: false,
        initialText: t(i18nKey),
        initialLang: currentLang,
      });
      menuWords.push({ key: i18nKey, word: tw });
      btn.appendChild(lbl);
      btn.addEventListener("click", onClick);
      return btn;
    }

    // Row 1: Liquid Lab (sparkle + dashed ring)
    const rowLab = makeActionRow(
      `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle data-move="ring" cx="12" cy="12" r="9" stroke-dasharray="57 0"></circle><path data-move="star" d="M12 7.5c.4 2.6 1.9 4.1 4.5 4.5-2.6.4-4.1 1.9-4.5 4.5-.4-2.6-1.9-4.1-4.5-4.5 2.6-.4 4.1-1.9 4.5-4.5Z"></path></svg>`,
      "cm.lab",
      115,
      () => {
        setMenuOpen(false);
        document.getElementById("lab")?.scrollIntoView({ behavior: "smooth" });
      }
    );

    // Row 2: Changelog (speech/release card + animated dots)
    const rowChangelog = makeActionRow(
      `<svg width="18" height="18" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" data-move="bubble"><path d="M4 5.5h16v10H9l-5 4z"></path><circle data-move="dot" cx="8.4" cy="10.5" r="1.15" fill="currentColor" stroke="none" opacity="0"></circle><circle data-move="dot" cx="12" cy="10.5" r="1.15" fill="currentColor" stroke="none" opacity="0"></circle><circle data-move="dot" cx="15.6" cy="10.5" r="1.15" fill="currentColor" stroke="none" opacity="0"></circle></svg>`,
      "cm.changelog",
      90,
      () => {
        setMenuOpen(false);
        document.getElementById("changelog")?.scrollIntoView({ behavior: "smooth" });
      }
    );

    // Row 3: GitHub (3D flip mark)
    const rowGitHub = makeActionRow(
      `<span class="cm-mark" data-move="x"><svg width="16" height="16" viewBox="0 0 16 16" fill="currentColor" aria-hidden="true"><path d="M8 0C3.58 0 0 3.58 0 8c0 3.54 2.29 6.53 5.47 7.59.4.07.55-.17.55-.38 0-.19-.01-.82-.01-1.49-2.01.37-2.53-.49-2.69-.94-.09-.23-.48-.94-.82-1.13-.28-.15-.68-.52-.01-.53.63-.01 1.08.58 1.23.82.72 1.21 1.87.87 2.33.66.07-.52.28-.87.51-1.07-1.78-.2-3.64-.89-3.64-3.95 0-.87.31-1.59.82-2.15-.08-.2-.36-1.02.08-2.12 0 0 .67-.21 2.2.82.64-.18 1.32-.27 2-.27s1.36.09 2 .27c1.53-1.04 2.2-.82 2.2-.82.44 1.1.16 1.92.08 2.12.51.56.82 1.27.82 2.15 0 3.07-1.87 3.75-3.65 3.95.29.25.54.73.54 1.48 0 1.07-.01 1.93-.01 2.2 0 .21.15.46.55.38A8.01 8.01 0 0 0 16 8c0-4.42-3.58-8-8-8Z"></path></svg></span>`,
      "cm.github",
      68,
      () => {
        setMenuOpen(false);
        window.open(window.AG_CONFIG?.repoUrl || "https://github.com/HazelKahlil/AgentGauge", "_blank", "noopener,noreferrer");
      }
    );

    const rule = document.createElement("div");
    rule.className = "cm-rule";

    // Setting 1: Menu Theme (Light / Dark)
    const themeRow = document.createElement("div");
    themeRow.className = "cm-setting";
    themeRow.dataset.cmRow = "1";
    const themeLbl = document.createElement("span");
    menuWords.push({
      key: "cm.theme",
      word: createTurningWord(themeLbl, { late: 48, initialText: t("cm.theme"), initialLang: currentLang }),
    });
    const themeSeg = document.createElement("span");
    themeSeg.className = "cm-seg cm-theme";
    themeSeg.setAttribute("role", "group");
    themeSeg.innerHTML = `
      <span class="cm-thumb" aria-hidden="true"></span>
      <button type="button" data-mode="light" aria-label="Light">
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><circle cx="12" cy="12" r="4"></circle><path data-move="rays" d="M12 2v2M12 20v2M4.9 4.9l1.4 1.4M17.7 17.7l1.4 1.4M2 12h2M20 12h2M4.9 19.1l1.4-1.4M17.7 6.3l1.4-1.4"></path></svg>
      </button>
      <button type="button" data-mode="dark" aria-label="Dark">
        <svg width="16" height="16" viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="1.75" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true" data-move="moon"><path d="M20 14.5A8 8 0 0 1 9.5 4a8 8 0 1 0 10.5 10.5Z"></path></svg>
      </button>`;
    themeSeg.querySelector('[data-mode="light"]').addEventListener("click", () => {
      menuDark = false;
      delete menuCard.dataset.dark;
    });
    themeSeg.querySelector('[data-mode="dark"]').addEventListener("click", () => {
      menuDark = true;
      menuCard.dataset.dark = "true";
    });
    themeRow.append(themeLbl, themeSeg);

    // Setting 2: Interactive Spend Demo Currency ($ / ¥)
    const curRow = document.createElement("div");
    curRow.className = "cm-setting";
    curRow.dataset.cmRow = "1";
    const curLbl = document.createElement("span");
    menuWords.push({
      key: "cm.currency",
      word: createTurningWord(curLbl, { late: 28, initialText: t("cm.currency"), initialLang: currentLang }),
    });
    const curSeg = document.createElement("span");
    curSeg.className = "cm-seg cm-cur";
    curSeg.setAttribute("role", "group");
    const curThumb = document.createElement("span");
    curThumb.className = "cm-thumb";
    curThumb.setAttribute("aria-hidden", "true");
    const btnUsd = document.createElement("button");
    btnUsd.type = "button";
    btnUsd.innerHTML = `<span class="cm-cur-sym" data-move="bar">$</span>`;
    btnUsd.setAttribute("aria-label", "USD");
    const btnCny = document.createElement("button");
    btnCny.type = "button";
    btnCny.innerHTML = `<span class="cm-cur-sym" data-move="bar">¥</span>`;
    btnCny.setAttribute("aria-label", "CNY");

    function syncCurrencyUI() {
      const c = (getCurrency ? getCurrency() : "usd") === "cny" ? "cny" : "usd";
      curThumb.style.transform = c === "cny" ? "translateX(100%)" : "";
      if (c === "usd") {
        btnUsd.dataset.on = "true";
        delete btnCny.dataset.on;
      } else {
        btnCny.dataset.on = "true";
        delete btnUsd.dataset.on;
      }
    }
    btnUsd.addEventListener("click", () => {
      if (onSetCurrency) onSetCurrency("usd");
      syncCurrencyUI();
    });
    btnCny.addEventListener("click", () => {
      if (onSetCurrency) onSetCurrency("cny");
      syncCurrencyUI();
    });
    curSeg.append(curThumb, btnUsd, btnCny);
    curRow.append(curLbl, curSeg);
    syncCurrencyUI();

    // Setting 3: Language + Self-Expanding LangReel
    const langRow = document.createElement("div");
    langRow.className = "cm-setting";
    langRow.dataset.cmRow = "1";
    const langLbl = document.createElement("span");
    menuWords.push({
      key: "cm.language",
      word: createTurningWord(langLbl, { late: 10, initialText: t("cm.language"), initialLang: currentLang }),
    });

    const reel = createLangReel({
      initialLang: currentLang,
      getLabel: () => t("cm.language"),
      onHoverLang: (soonCode) => landStage.preload(soonCode),
      onPickLang: (nextCode) => handleLanguageChoice(nextCode, true),
    });
    langRow.append(langLbl, reel.el);

    menuCard.append(rowLab, rowChangelog, rowGitHub, rule, themeRow, curRow, langRow);
    setEl.appendChild(menuCard);
    popWrap.appendChild(setEl);

    function playCardChoreography() {
      activeAnims.forEach((a) => a.cancel());
      activeAnims = [];
      if (reducedMotion() || typeof Element.prototype.animate !== "function") return;
      activeAnims.push(
        menuCard.animate(
          [
            { transform: "none" },
            { transform: "scale(.982)", offset: 0.28 },
            { transform: "scale(1.005)", offset: 0.66 },
            { transform: "none" },
          ],
          { duration: 720, easing: "ease-in-out" }
        )
      );
      Array.from(menuCard.querySelectorAll("[data-cm-row]"))
        .reverse()
        .forEach((row, i) => {
          activeAnims.push(
            row.animate(
              [{ transform: "none" }, { transform: "translateY(-3px)", offset: 0.38 }, { transform: "none" }],
              { duration: 560, delay: 60 + i * 45, easing: "ease-in-out" }
            )
          );
        });
      activeAnims.push(...moveIcons(setEl));
    }

    function handleLanguageChoice(nextCode, animate) {
      if (!LANGS.includes(nextCode)) return;
      currentLang = nextCode;
      onSelectLanguage(nextCode, animate);

      reel.setLanguage(nextCode, animate);
      triggerWord.set(LANG_NAMES[nextCode] || nextCode, nextCode, animate);
      if (animate) triggerGlobe.spin();

      menuWords.forEach(({ key, word }) => word.set(t(key), nextCode, animate));
      navTurning.forEach(({ key, word }) => word.set(t(key), nextCode, animate));

      // Update footer language label if present
      document.querySelectorAll("[data-footer-lang-label]").forEach((el) => {
        el.textContent = LANG_NAMES[nextCode] || nextCode;
      });

      if (animate) {
        playCardChoreography();
        landStage.play(nextCode);
      }
    }

    function setMenuOpen(next, autoOpenReel = false) {
      menuOpen = next;
      if (menuOpen) {
        popWrap.hidden = false;
        syncCurrencyUI();
        void popWrap.offsetWidth;
        popWrap.dataset.open = "true";
        triggerBtn.setAttribute("aria-expanded", "true");
        reel.measure();
        if (autoOpenReel) {
          setTimeout(() => reel.openReel(), 50);
        }
      } else {
        reel.closeReel();
        delete popWrap.dataset.open;
        triggerBtn.setAttribute("aria-expanded", "false");
      }
    }

    triggerBtn.addEventListener("click", (ev) => {
      ev.stopPropagation();
      setMenuOpen(!menuOpen, false);
    });

    document.querySelectorAll("[data-lang-open]").forEach((btn) => {
      btn.addEventListener("click", (ev) => {
        ev.preventDefault();
        ev.stopPropagation();
        setMenuOpen(true, true);
      });
    });

    document.addEventListener("pointerdown", (ev) => {
      if (!menuOpen) return;
      if (!popWrap.contains(ev.target) && !triggerBtn.contains(ev.target)) {
        setMenuOpen(false);
      }
    });

    document.addEventListener("keydown", (ev) => {
      if (ev.key === "Escape" && menuOpen && !reel.isOpen()) {
        setMenuOpen(false);
        triggerBtn.focus({ preventScroll: true });
      }
    });

    // Ensure initial non-animated sync
    handleLanguageChoice(currentLang, false);

    return {
      setLanguage: (code, animate = false) => handleLanguageChoice(code, animate),
      syncCurrency: syncCurrencyUI,
      open: (withReel = false) => setMenuOpen(true, withReel),
      close: () => setMenuOpen(false),
    };
  };
})();
