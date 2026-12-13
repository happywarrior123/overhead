// A working copy of Overhead's notch for the website. Sizes are the app's own, in points, on a
// 1470 × 956 point MacBook Air screen (camera housing 179 × 32): closed 229 × 32 with the cover and
// waveform beside the camera, open 340 × 149 for the player. Each mount's font-size is one point,
// so every size below is in em. The open/close spring uses the app's tuning (NotchSpring).

const CAMERA = { w: 179, h: 32 };
const CLOSED = { w: 229, h: 32, shoulder: 5, radius: 32 * 0.36 };
const OPEN = { w: 340, shoulder: 12, shoulderHeight: 20, radius: 29 };
const PAGES = [
  { id: "player", h: 149 },
  { id: "weather", h: 282, img: "overhead-notch-weather.png", alt: "Weather page: current conditions, the hourly forecast and the next five days" },
  { id: "calendar", h: 200, img: "overhead-notch-calendar.png", alt: "Calendar page: today’s and tomorrow’s events, with a Join button for a call" },
  { id: "shelf", h: 149, img: "overhead-notch-shelf.png", alt: "Shelf page holding four files" },
];
const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");

// The app's own sample lyrics (used in its tests), repeated through a sample track.
function sampleLyrics(duration) {
  const lines = ["The horizon fades behind us", "In the quiet between the lights", "We can hear the city breathe",
    "There is time before the morning", "Let the moment stay"];
  const out = [];
  for (let at = 2, i = 0; at < duration - 2; at += 4, i++) out.push({ at, text: lines[i % lines.length] });
  return out;
}

// ---- Playback, shared by every notch and screen on the page ----
const player = {
  tracks: [
    { title: "Flower in a Hurricane", artist: "Justice, Tame Impala, SZA & King Gizzard & The Lizard Wizard", duration: 224,
      cover: "url(overhead-cover.jpg)", tint: "138,63,209", lyrics: [{ at: 40, text: "Like a flower in a hurricane" }] },
    { title: "Evening Session", artist: "Sample artist", duration: 149, cover: "linear-gradient(135deg,#ff6a3d,#c3189b 55%,#6a2bd9)", tint: "194,65,47", lyrics: sampleLyrics(149) },
    { title: "Morning Light", artist: "Sample artist", duration: 201, cover: "linear-gradient(135deg,#3fb6ff,#33d6b0 55%,#c6f36b)", tint: "47,150,160", lyrics: sampleLyrics(201) },
  ],
  index: 0,
  position: 47,
  playing: true,
  shuffle: false,
  get track() { return this.tracks[this.index]; },
  step(dt) {
    if (!this.playing) return;
    this.position += dt;
    if (this.position >= this.track.duration) this.next();
  },
  next() {
    this.index = this.shuffle && this.tracks.length > 2
      ? (this.index + 1 + Math.floor(Math.random() * (this.tracks.length - 1))) % this.tracks.length
      : (this.index + 1) % this.tracks.length;
    this.position = 0;
  },
  previous() {
    if (this.position > 3) { this.position = 0; return; }
    this.index = (this.index + this.tracks.length - 1) % this.tracks.length;
    this.position = 0;
  },
};

const time = (s) => `${Math.floor(s / 60)}:${String(Math.floor(s % 60)).padStart(2, "0")}`;
const smooth = (t) => t * t * (3 - 2 * t);
const clamp = (v, lo = 0, hi = 1) => Math.min(hi, Math.max(lo, v));

// The notch outline (AttachedPlayerShape in the app).
function shellPath(w, h, shoulder, shoulderHeight, radius) {
  const s = Math.min(shoulder, w / 10), r = Math.min(radius, h / 2, w / 5);
  const sh = Math.min(shoulderHeight, h - r), c = Math.min(2, sh / 4);
  return `M0 0Q${s} ${c} ${s} ${sh}L${s} ${h - r}Q${s} ${h} ${s + r} ${h}L${w - s - r} ${h}Q${w - s} ${h} ${w - s} ${h - r}` +
    `L${w - s} ${sh}Q${w - s} ${c} ${w} 0Z`;
}

// A damped spring from 0 (closed) to 1 (open), integrated in small fixed steps like the app's.
class Spring {
  constructor(value, tune) { this.value = value; this.target = value; this.velocity = 0; this.tune = tune; }
  set(target) {
    if (target === this.target) return;
    this.target = target;
    [this.response, this.damping] = this.tune(target > this.value);
  }
  advance(elapsed) {
    if (this.settled) return;
    if (reduceMotion.matches) { this.value = this.target; this.velocity = 0; return; }
    const k = (2 * Math.PI / this.response) ** 2, f = 4 * Math.PI * this.damping / this.response;
    const steps = Math.max(1, Math.ceil(elapsed / (1 / 480))), dt = elapsed / steps;
    for (let i = 0; i < steps; i++) {
      this.velocity += (-k * (this.value - this.target) - f * this.velocity) * dt;
      this.value += this.velocity * dt;
    }
  }
  get settled() { return Math.abs(this.value - this.target) < 0.002 && Math.abs(this.velocity) < 0.02; }
}

const icon = {
  shuffle: '<svg viewBox="0 0 20 16"><path d="M1 4h3.2c1.4 0 2.4.6 3.2 1.8l3.8 5.4c.8 1.2 1.8 1.8 3.2 1.8H17M1 12h3.2c1.4 0 2.4-.6 3.2-1.8M11.2 5.8C12 4.6 13 4 14.4 4H17" fill="none" stroke="currentColor" stroke-width="1.9" stroke-linecap="round"/><path d="M15.6 1.3 18.6 4l-3 2.7zM15.6 10.3l3 2.7-3 2.7z" fill="currentColor"/></svg>',
  previous: '<svg viewBox="0 0 26 16"><path d="M12.2 2.2v11.6c0 .8-.9 1.3-1.6.8L2.4 9a1.2 1.2 0 0 1 0-2l8.2-5.6c.7-.5 1.6 0 1.6.8zm12 0v11.6c0 .8-.9 1.3-1.6.8L14.4 9a1.2 1.2 0 0 1 0-2l8.2-5.6c.7-.5 1.6 0 1.6.8z" fill="currentColor"/></svg>',
  next: '<svg viewBox="0 0 26 16"><path d="M13.8 2.2v11.6c0 .8.9 1.3 1.6.8L23.6 9a1.2 1.2 0 0 0 0-2l-8.2-5.6c-.7-.5-1.6 0-1.6.8zm-12 0v11.6c0 .8.9 1.3 1.6.8L11.6 9a1.2 1.2 0 0 0 0-2L3.4 1.4c-.7-.5-1.6 0-1.6.8z" fill="currentColor"/></svg>',
  play: '<svg viewBox="0 0 18 22"><path d="M2 2.4v17.2c0 1 1.1 1.6 1.9 1.1l13.4-8.6c.8-.5.8-1.7 0-2.2L3.9 1.3C3.1.8 2 1.4 2 2.4z" fill="currentColor"/></svg>',
  pause: '<svg viewBox="0 0 18 22"><rect x="1.5" y="1" width="5.4" height="20" rx="1.4" fill="currentColor"/><rect x="11.1" y="1" width="5.4" height="20" rx="1.4" fill="currentColor"/></svg>',
  heart: '<svg viewBox="0 0 20 18"><path d="M10 16.6S1.6 11.6 1.6 6.1A4.4 4.4 0 0 1 10 4.2a4.4 4.4 0 0 1 8.4 1.9c0 5.5-8.4 10.5-8.4 10.5z" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/></svg>',
  heartFill: '<svg viewBox="0 0 20 18"><path d="M10 16.6S1.6 11.6 1.6 6.1A4.4 4.4 0 0 1 10 4.2a4.4 4.4 0 0 1 8.4 1.9c0 5.5-8.4 10.5-8.4 10.5z" fill="currentColor" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/></svg>',
  lyrics: '<svg viewBox="0 0 20 18"><path d="M3.6 1.5h12.8c1.2 0 2.1.9 2.1 2.1v8c0 1.2-.9 2.1-2.1 2.1H9.2l-4.3 3v-3H3.6c-1.2 0-2.1-.9-2.1-2.1v-8c0-1.2.9-2.1 2.1-2.1z" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M6.4 6.2h2.4v2.3c0 1.1-.5 1.8-1.6 2.2M11.2 6.2h2.4v2.3c0 1.1-.5 1.8-1.6 2.2" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round"/></svg>',
  lyricsFill: '<svg viewBox="0 0 20 18"><path d="M3.6 1.5h12.8c1.2 0 2.1.9 2.1 2.1v8c0 1.2-.9 2.1-2.1 2.1H9.2l-4.3 3v-3H3.6c-1.2 0-2.1-.9-2.1-2.1v-8c0-1.2.9-2.1 2.1-2.1z" fill="currentColor" stroke="currentColor" stroke-width="1.6" stroke-linejoin="round"/><path d="M6.4 6.2h2.4v2.3c0 1.1-.5 1.8-1.6 2.2M11.2 6.2h2.4v2.3c0 1.1-.5 1.8-1.6 2.2" fill="none" stroke="#111" stroke-width="1.5" stroke-linecap="round"/></svg>',
  more: '<svg viewBox="0 0 20 6"><circle cx="3" cy="3" r="1.9" fill="currentColor"/><circle cx="10" cy="3" r="1.9" fill="currentColor"/><circle cx="17" cy="3" r="1.9" fill="currentColor"/></svg>',
  speaker: '<svg viewBox="0 0 22 18"><path d="M2 6.2h3.4L10 2.4v13.2l-4.6-3.8H2z" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linejoin="round"/><path d="M13.6 6a4.2 4.2 0 0 1 0 6M16.4 3.4a8 8 0 0 1 0 11.2" fill="none" stroke="currentColor" stroke-width="1.7" stroke-linecap="round"/></svg>',
  camera: '<svg viewBox="0 0 16 18"><circle cx="8" cy="7" r="5.6" fill="none" stroke="currentColor" stroke-width="1.5"/><circle cx="8" cy="7" r="2" fill="currentColor"/><path d="M5 13.4 4.2 16.5h7.6L11 13.4" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linejoin="round"/></svg>',
};

function meterBars(el, playing, phase, moving) {
  // Paused: four dots. Playing: four bars rising and falling (NotchMeter).
  el.querySelectorAll("i").forEach((bar, i) => {
    const wave = (1 + Math.sin(phase + i * 1.3)) / 2;
    const h = !playing ? 2 : moving ? 4 + wave * 10 : 4 + (i % 2) * 3;
    bar.style.height = `${h}em`;
    bar.style.top = `${(16 - h) / 2}em`;
  });
}

class Notch {
  constructor(mount) {
    this.mount = mount;
    this.pinned = mount.dataset.notch === "open";
    this.hovering = false;
    this.focused = false;
    this.page = 0;
    this.progress = new Spring(this.pinned ? 1 : 0, (opening) => opening ? [0.38, 0.74] : [0.30, 0.90]);
    this.height = new Spring(PAGES[0].h, () => [0.42, 0.84]);
    this.build();
    this.bind();
  }

  build() {
    const el = document.createElement("div");
    el.className = "ov-notch";
    el.tabIndex = 0;
    el.setAttribute("role", "group");
    el.setAttribute("aria-roledescription", "notch");
    el.setAttribute("aria-label", "Overhead notch. Hover or click to open; left and right arrow keys change pages.");
    el.innerHTML = `
      <svg class="ov-shell" aria-hidden="true"><path/></svg>
      <div class="ov-clip">
      <div class="ov-compact" aria-hidden="true">
        <span class="ov-mini-cover"></span>
        <span class="ov-meter ov-mini-meter"><i></i><i></i><i></i><i></i></span>
      </div>
      <div class="ov-open">
        <div class="ov-page ov-player" data-page="player">
          <span class="ov-mirror" aria-hidden="true">${icon.camera}</span>
          <span class="ov-cover" role="img"></span>
          <span class="ov-title"></span>
          <span class="ov-artist"></span>
          <span class="ov-meter ov-big-meter" aria-hidden="true"><i></i><i></i><i></i><i></i></span>
          <span class="ov-time ov-elapsed"></span>
          <span class="ov-scrub" role="slider" tabindex="-1" aria-label="Playback position"><span class="ov-fill"></span></span>
          <span class="ov-time ov-total"></span>
          <button class="ov-btn ov-shuffle" type="button" aria-label="Shuffle" aria-pressed="false">${icon.shuffle}</button>
          <button class="ov-btn ov-prev" type="button" aria-label="Previous track">${icon.previous}</button>
          <button class="ov-btn ov-play" type="button" aria-label="Pause"></button>
          <button class="ov-btn ov-next" type="button" aria-label="Next track">${icon.next}</button>
        </div>
        ${PAGES.filter((p) => p.img).map((p) => `<img class="ov-page" data-page="${p.id}" src="${p.img}" alt="${p.alt}" draggable="false" loading="lazy">`).join("")}
      </div>
      </div>`;
    this.mount.append(el);
    this.el = el;
    const $ = (s) => el.querySelector(s);
    this.parts = {
      path: $(".ov-shell path"), shell: $(".ov-shell"), clip: $(".ov-clip"), compact: $(".ov-compact"), open: $(".ov-open"),
      miniCover: $(".ov-mini-cover"), miniMeter: $(".ov-mini-meter"), bigMeter: $(".ov-big-meter"),
      cover: $(".ov-cover"), title: $(".ov-title"), artist: $(".ov-artist"),
      elapsed: $(".ov-elapsed"), total: $(".ov-total"), scrub: $(".ov-scrub"), fill: $(".ov-fill"),
      play: $(".ov-play"), shuffle: $(".ov-shuffle"), pages: [...el.querySelectorAll(".ov-page")],
    };
  }

  get isOpen() { return this.pinned || this.hovering || this.focused; }

  bind() {
    const { el, parts } = this;
    let hoverTimer;
    el.addEventListener("pointerenter", (e) => {
      if (e.pointerType === "touch") return;
      clearTimeout(hoverTimer);
      hoverTimer = setTimeout(() => { this.hovering = true; }, 45);   // the app waits 45 ms
    });
    el.addEventListener("pointerleave", (e) => {
      if (e.pointerType === "touch") return;
      clearTimeout(hoverTimer);
      hoverTimer = setTimeout(() => { this.hovering = false; }, 150);  // and 150 ms before closing
    });
    // Keyboard focus opens it (a mouse click on a button doesn't count, so it still closes on leave).
    const keyFocus = () => el.matches(":focus-visible") || !!el.querySelector(":focus-visible");
    el.addEventListener("focusin", () => { this.focused = keyFocus(); });
    el.addEventListener("focusout", () => { setTimeout(() => { this.focused = keyFocus(); }, 0); });

    // A click on the notch itself (not a button) keeps it open, or lets it close again.
    el.addEventListener("click", (e) => {
      if (e.target.closest(".ov-btn, .ov-scrub") || this.dragged) return;
      this.pinned = !(this.pinned && this.progress.target === 1);
      if (!this.pinned) { this.hovering = false; this.focused = false; el.blur(); }
      else if (e.pointerType === "touch" || e.detail === 0) this.hovering = false;
    });
    document.addEventListener("pointerdown", (e) => {
      if (!el.contains(e.target) && e.pointerType === "touch") this.pinned = false;
    });

    parts.play.addEventListener("click", () => { player.playing = !player.playing; });
    el.querySelector(".ov-next").addEventListener("click", () => player.next());
    el.querySelector(".ov-prev").addEventListener("click", () => player.previous());
    parts.shuffle.addEventListener("click", () => { player.shuffle = !player.shuffle; });

    // Scrubbing: drag along the bar to seek.
    const seek = (e) => {
      const r = parts.scrub.getBoundingClientRect();
      player.position = clamp((e.clientX - r.left) / r.width) * player.track.duration;
    };
    parts.scrub.addEventListener("pointerdown", (e) => {
      e.stopPropagation();
      parts.scrub.setPointerCapture(e.pointerId);
      this.scrubbing = true; seek(e);
    });
    parts.scrub.addEventListener("pointermove", (e) => { if (this.scrubbing) seek(e); });
    parts.scrub.addEventListener("pointerup", () => { this.scrubbing = false; });

    // Swiping sideways over the open notch changes the page, like a trackpad swipe in the app.
    let wheel = 0, wheelLock = 0;
    el.addEventListener("wheel", (e) => {
      if (this.progress.target !== 1 || Math.abs(e.deltaX) <= Math.abs(e.deltaY)) return;
      e.preventDefault();
      const now = performance.now();
      if (now < wheelLock) return;
      wheel += e.deltaX;
      if (Math.abs(wheel) > 28) { this.turn(Math.sign(wheel)); wheel = 0; wheelLock = now + 450; }
    }, { passive: false });
    let start = null;
    el.addEventListener("pointerdown", (e) => { start = { x: e.clientX, y: e.clientY }; this.dragged = false; });
    el.addEventListener("pointerup", (e) => {
      if (!start || this.scrubbing) return;
      const dx = e.clientX - start.x, dy = e.clientY - start.y;
      if (Math.abs(dx) > 36 && Math.abs(dx) > Math.abs(dy) * 1.4 && this.progress.target === 1) {
        this.turn(dx < 0 ? 1 : -1); this.dragged = true;
        setTimeout(() => { this.dragged = false; }, 0);
      }
      start = null;
    });
    el.addEventListener("keydown", (e) => {
      if (e.key === "ArrowRight" || e.key === "ArrowLeft") { this.pinned = true; this.turn(e.key === "ArrowRight" ? 1 : -1); e.preventDefault(); }
      if (e.key === "Escape") { this.pinned = false; this.hovering = false; this.focused = false; el.blur(); }
      if ((e.key === "Enter" || e.key === " ") && e.target === el) { this.pinned = !this.pinned; e.preventDefault(); }
    });
  }

  turn(direction) { this.show((this.page + direction + PAGES.length) % PAGES.length); }

  show(index) {
    this.direction = index > this.page ? 1 : -1;
    this.page = index;
    this.mount.dispatchEvent(new CustomEvent("notchpage", { detail: PAGES[index].id, bubbles: true }));
  }

  frame(dt, phase) {
    const { parts } = this;
    this.progress.set(this.isOpen ? 1 : 0);
    this.progress.advance(dt);
    this.height.set(PAGES[this.page].h);
    this.height.advance(dt);

    const raw = Math.max(0, this.progress.value), p = clamp(raw);
    const openH = this.height.value;
    const w = CLOSED.w + (OPEN.w - CLOSED.w) * raw;
    const h = Math.max(CAMERA.h, CLOSED.h + (openH - CLOSED.h) * raw);
    const shoulder = CLOSED.shoulder + (OPEN.shoulder - CLOSED.shoulder) * p;
    const shoulderHeight = CLOSED.shoulder + (OPEN.shoulderHeight - CLOSED.shoulder) * p;
    const radius = CLOSED.radius + (OPEN.radius - CLOSED.radius) * p;

    this.el.style.width = `${w}em`;
    this.el.style.height = `${h}em`;
    parts.shell.setAttribute("viewBox", `0 0 ${w} ${h}`);
    parts.path.setAttribute("d", shellPath(w, h, shoulder, shoulderHeight, radius));
    const clip = `inset(0 ${shoulder}em 0 ${shoulder}em round 0 0 ${radius}em ${radius}em)`;

    // Closed content fades and blurs away as the notch grows; the player fades in behind it.
    const fade = Math.min(1, p * 3.1);
    parts.compact.style.opacity = 1 - smooth(fade);
    parts.compact.style.transform = `translateX(-50%) scale(${1 + 0.12 * p})`;
    parts.compact.style.filter = p > 0.01 ? `blur(${5 * p}em)` : "none";
    parts.compact.style.visibility = p >= 1 ? "hidden" : "visible";
    const reveal = smooth(clamp((p - 0.12) / 0.58));
    parts.open.style.opacity = reveal;
    parts.open.style.transform = `translateX(-50%) scale(${0.9 + 0.1 * reveal})`;
    parts.open.style.filter = reveal < 0.99 ? `blur(${7 * (1 - reveal)}em)` : "none";
    parts.open.style.visibility = p <= 0 ? "hidden" : "visible";
    parts.open.style.height = `${openH}em`;
    parts.clip.style.clipPath = clip;
    parts.open.inert = p <= 0.75;
    this.el.classList.toggle("is-open", this.progress.target === 1);

    // Pages: the current one shows, sliding in from the side it came from.
    parts.pages.forEach((page) => {
      const on = page.dataset.page === PAGES[this.page].id;
      page.classList.toggle("is-current", on);
      page.style.setProperty("--from", `${(this.direction || 1) * 18}em`);
    });

    // Playback.
    const t = player.track, moving = !reduceMotion.matches;
    parts.miniCover.style.backgroundImage = parts.cover.style.backgroundImage = t.cover;
    parts.cover.setAttribute("aria-label", `${t.title} artwork`);
    if (parts.title.textContent !== t.title) parts.title.textContent = t.title;
    if (parts.artist.textContent !== t.artist) parts.artist.textContent = t.artist;
    parts.elapsed.textContent = time(player.position);
    parts.total.textContent = time(t.duration);
    const done = clamp(player.position / t.duration);
    parts.fill.style.width = `${done * 100}%`;
    parts.scrub.setAttribute("aria-valuenow", Math.round(player.position));
    parts.scrub.setAttribute("aria-valuemax", t.duration);
    parts.scrub.setAttribute("aria-valuetext", `${time(player.position)} of ${time(t.duration)}`);
    if (parts.play.dataset.state !== String(player.playing)) {
      parts.play.dataset.state = String(player.playing);
      parts.play.innerHTML = player.playing ? icon.pause : icon.play;
      parts.play.setAttribute("aria-label", player.playing ? "Pause" : "Play");
    }
    parts.shuffle.classList.toggle("is-on", player.shuffle);
    parts.shuffle.setAttribute("aria-pressed", String(player.shuffle));
    meterBars(parts.miniMeter, player.playing, phase, moving);
    if (p > 0) meterBars(parts.bigMeter, player.playing, phase, moving);
  }
}

const notches = [...document.querySelectorAll("[data-notch]")].map((m) => new Notch(m));

// Page buttons outside the notch (the "Try it" section).
document.querySelectorAll("[data-notch-page]").forEach((button) => {
  const notch = notches.find((n) => n.mount.id === button.dataset.for);
  if (!notch) return;
  button.addEventListener("click", () => {
    notch.pinned = true;
    notch.show(PAGES.findIndex((p) => p.id === button.dataset.notchPage));
  });
});
document.addEventListener("notchpage", (e) => {
  const id = e.target.id;
  document.querySelectorAll(`[data-for="${id}"]`).forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.notchPage === e.detail)));
  document.querySelectorAll(`[data-caption-for="${id}"]`).forEach((c) => { c.hidden = c.dataset.page !== e.detail; });
});

// Only notches on screen are drawn.
const visible = new Set();
const io = new IntersectionObserver((entries) => entries.forEach((en) => {
  const n = notches.find((x) => x.mount === en.target);
  if (en.isIntersecting) visible.add(n); else visible.delete(n);
}));
notches.forEach((n) => io.observe(n.mount));

let last = performance.now();
function loop(now) {
  const dt = Math.min(0.05, (now - last) / 1000);
  last = now;
  player.step(dt);
  const phase = (now / 1000) * 5;
  for (const n of visible) if (n.mount.offsetParent) n.frame(dt, phase);
  requestAnimationFrame(loop);
}
notches.forEach((n) => n.frame(0, 0));
requestAnimationFrame(loop);

// The menu bar clock shows the visitor's own time.
const clocks = document.querySelectorAll("[data-clock]");
function tick() {
  const d = new Date();
  const text = d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }).replace(",", "") +
    " " + d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit" });
  clocks.forEach((c) => { c.textContent = text; });
}
tick();
setInterval(tick, 15000);

export { player, time, icon, meterBars, clamp, notches };
