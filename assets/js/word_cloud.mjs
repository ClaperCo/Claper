// Word cloud drawn in the browser. Words are placed on a spiral from the
// centre, each inside its own bounding box, some turned 90 degrees, and the
// whole cloud is scaled down until every word fits the element. Font size
// grows with the square root of the count, so the area of a word follows how
// often it was sent. Every word gets a colour that differs from the words
// around it. Colours and halo come from the CSS variables --word-cloud-colors
// and --word-cloud-halo, so presenter themes can change them.
//
// Every word arrives with the server's match key as id (no crypto.randomUUID,
// which browsers leave out on plain HTTP).

const DEFAULT_PALETTE = [
  "#FFB3BA", // pink
  "#FFD8A8", // apricot
  "#FFF3A3", // lemon
  "#C1F0B2", // mint
  "#A8E6E2", // aqua
  "#AFCBFF", // sky
  "#C9B8FF", // lavender
  "#F5B8EC", // orchid
  "#D9F2A6", // lime
  "#FFC8A2", // peach
];

const MAX_WORDS = 150;
const MIN_RATIO = 0.22; // smallest word relative to the largest
const ROTATE_SHARE = 3; // about one word in three is turned
const PAD = 0.1; // free space around a word, relative to its font size
const FIT_ATTEMPTS = 18;
const SHRINK = 0.9;

function readWords(el) {
  return JSON.parse(el.dataset.words);
}

function readPalette(el) {
  const colours = getComputedStyle(el)
    .getPropertyValue("--word-cloud-colors")
    .split(",")
    .map((c) => c.trim())
    .filter((c) => c && CSS.supports("color", c));
  return colours.length ? colours : DEFAULT_PALETTE;
}

function hash(text) {
  let h = 2166136261;
  for (let i = 0; i < text.length; i++) {
    h ^= text.charCodeAt(i);
    h = Math.imul(h, 16777619);
  }
  return h >>> 0;
}

function overlaps(a, b) {
  return a.x < b.x + b.w && b.x < a.x + a.w && a.y < b.y + b.h && b.y < a.y + a.h;
}

function reducedMotion() {
  return window.matchMedia?.("(prefers-reduced-motion: reduce)").matches;
}

// Places words of the given sizes, largest first. Returns null as soon as one
// word does not fit, so the caller can retry with a smaller scale.
function place(items, width, height, scale, measure) {
  const placed = [];
  const cx = width / 2;
  const cy = height / 2;
  const stretch = width / height;
  const step = Math.max(2, Math.min(width, height) / 200);

  for (const item of items) {
    const size = Math.max(6, item.ratio * scale);
    const textWidth = measure(item.name, size);
    const pad = size * PAD;
    const horizontal = { w: textWidth + 2 * pad, h: size + 2 * pad, rotated: false };
    const vertical = { w: horizontal.h, h: horizontal.w, rotated: true };
    const orientations = item.rotate ? [vertical, horizontal] : [horizontal, vertical];

    let spot = null;
    // Archimedean spiral, stretched to the shape of the element.
    for (let t = 0; !spot && t < 4000; t++) {
      const angle = t * 0.35 + item.phase;
      const radius = step * t * 0.35;
      const px = cx + radius * Math.cos(angle) * Math.sqrt(stretch);
      const py = cy + (radius * Math.sin(angle)) / Math.sqrt(stretch);

      for (const o of orientations) {
        const box = { x: px - o.w / 2, y: py - o.h / 2, w: o.w, h: o.h };
        if (box.x < 0 || box.y < 0 || box.x + box.w > width || box.y + box.h > height) continue;
        if (placed.some((p) => overlaps(box, p.box))) continue;
        spot = { box, rotated: o.rotated };
        break;
      }
      if (radius > Math.hypot(width, height)) break;
    }

    if (!spot) return null;
    placed.push({ ...item, size, ...spot });
  }

  return placed;
}

// Gives each word a palette colour no word near it has, preferring the colour
// it had before so updates do not repaint the whole cloud.
function colour(placed, previous, palette) {
  for (const word of placed) {
    const reach = word.size * 0.6;
    const zone = {
      x: word.box.x - reach,
      y: word.box.y - reach,
      w: word.box.w + 2 * reach,
      h: word.box.h + 2 * reach,
    };
    const taken = new Set(
      placed.filter((o) => o !== word && o.colour && overlaps(zone, o.box)).map((o) => o.colour),
    );
    const before = previous.get(word.id);
    if (before && palette.includes(before) && !taken.has(before)) {
      word.colour = before;
      continue;
    }
    const start = hash(word.id) % palette.length;
    word.colour = palette[start];
    for (let i = 0; i < palette.length; i++) {
      const candidate = palette[(start + i) % palette.length];
      if (!taken.has(candidate)) {
        word.colour = candidate;
        break;
      }
    }
  }
}

class Cloud {
  constructor(el, words) {
    this.el = el;
    this.words = words;
    this.nodes = new Map();
    this.colours = new Map();
    this.counts = new Map(words.map((w) => [w.id, w.count]));

    el.style.position = "relative";
    this.list = document.createElement("div");
    this.list.setAttribute("role", "list");
    this.list.setAttribute("aria-label", "Word cloud");
    this.list.style.cssText = "position:absolute;inset:0;";
    el.replaceChildren(this.list);

    this.canvas = document.createElement("canvas").getContext("2d");
    this.frame = null;
    this.observer = new ResizeObserver(() => this.schedule());
    this.observer.observe(el);
    this.onTheme = () => this.schedule();
    window.addEventListener("claper:theme-loaded", this.onTheme);
    document.fonts?.ready.then(() => this.schedule());
    this.render();
  }

  schedule() {
    if (this.frame) return;
    this.frame = requestAnimationFrame(() => {
      this.frame = null;
      this.render();
    });
  }

  setWords(words) {
    const grew = words.filter((w) => (this.counts.get(w.id) ?? 0) < w.count).map((w) => w.id);
    this.words = words;
    this.counts = new Map(words.map((w) => [w.id, w.count]));
    this.render(new Set(grew));
  }

  measure(name, size) {
    this.canvas.font = `${this.weight} ${size}px ${this.family}`;
    return this.canvas.measureText(name).width;
  }

  layout(width, height) {
    const words = [...this.words]
      .sort((a, b) => b.count - a.count || a.name.localeCompare(b.name))
      .slice(0, MAX_WORDS);
    if (!words.length) return [];

    const max = words[0].count;
    const items = words.map((w, i) => ({
      ...w,
      ratio: Math.max(MIN_RATIO, Math.sqrt(w.count / max)),
      // Never turn the largest word; it anchors the cloud.
      rotate: i > 0 && hash(w.id) % ROTATE_SHARE === 0,
      phase: (hash(w.id) % 628) / 100,
    }));

    const measure = (name, size) => this.measure(name, size);
    const longest = measure(items[0].name, 100) / 100;
    let scale = Math.min(height * 0.32, (width * 0.8) / Math.max(longest, 0.5));

    for (let attempt = 0; attempt < FIT_ATTEMPTS; attempt++) {
      const placed = place(items, width, height, scale, measure);
      if (placed) return placed;
      scale *= SHRINK;
    }
    // Still too crowded: show what fits at the smallest scale.
    return items.reduce((placed, item) => {
      return place([...placed, item], width, height, scale, measure) ?? placed;
    }, []);
  }

  render(grew = new Set()) {
    const style = getComputedStyle(this.el);
    this.family = style.fontFamily || "sans-serif";
    this.weight = 700;

    const width = this.el.clientWidth;
    let height = this.el.clientHeight;
    if (height < 40) {
      height = Math.round(width / 2);
      this.el.style.height = `${height}px`;
    }
    if (!width || !height) return;

    const placed = this.layout(width, height);

    // Centre the cloud as a whole.
    let dx = 0;
    let dy = 0;
    if (placed.length) {
      const left = Math.min(...placed.map((p) => p.box.x));
      const top = Math.min(...placed.map((p) => p.box.y));
      const right = Math.max(...placed.map((p) => p.box.x + p.box.w));
      const bottom = Math.max(...placed.map((p) => p.box.y + p.box.h));
      dx = (width - (right - left)) / 2 - left;
      dy = (height - (bottom - top)) / 2 - top;
    }

    colour(placed, this.colours, readPalette(this.el));
    this.colours = new Map(placed.map((p) => [p.id, p.colour]));

    const animate = !reducedMotion();
    const seen = new Set();

    for (const word of placed) {
      seen.add(word.id);
      let node = this.nodes.get(word.id);
      const isNew = !node;
      if (isNew) {
        node = document.createElement("span");
        node.setAttribute("role", "listitem");
        node.className = "word-cloud-word";
        this.list.appendChild(node);
        this.nodes.set(word.id, node);
      }
      node.textContent = word.name;
      node.setAttribute("aria-label", `${word.name}, ${word.count}`);
      node.style.left = `${word.box.x + word.box.w / 2 + dx}px`;
      node.style.top = `${word.box.y + word.box.h / 2 + dy}px`;
      node.style.fontSize = `${word.size}px`;
      node.style.fontWeight = this.weight;
      node.style.color = word.colour;
      node.style.transform = `translate(-50%, -50%)${word.rotated ? " rotate(-90deg)" : ""}`;

      if (animate && isNew) {
        node.animate([{ opacity: 0, scale: 0.4 }, { opacity: 1, scale: 1 }], {
          duration: 450,
          easing: "cubic-bezier(.2,.9,.3,1.3)",
        });
      } else if (animate && grew.has(word.id)) {
        node.animate([{ scale: 1 }, { scale: 1.25 }, { scale: 1 }], {
          duration: 600,
          easing: "ease-out",
        });
      }
    }

    for (const [id, node] of this.nodes) {
      if (seen.has(id)) continue;
      node.remove();
      this.nodes.delete(id);
    }
  }

  destroy() {
    this.observer.disconnect();
    window.removeEventListener("claper:theme-loaded", this.onTheme);
    if (this.frame) cancelAnimationFrame(this.frame);
    this.el.replaceChildren();
  }
}

const WordCloud = {
  mounted() {
    this.cloud = new Cloud(this.el, readWords(this.el));
  },

  updated() {
    this.cloud.setWords(readWords(this.el));
  },

  destroyed() {
    this.cloud.destroy();
  },
};

export default WordCloud;
