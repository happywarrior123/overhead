// Working copies of Overhead's full-screen views for the website: the Listening Display window,
// the lock screen player and the screen saver. Like notch.js, sizes are the app's own points on a
// 1470 × 956 point screen (one em is one point), and playback is shared with the notch.

import { player, time, icon, meterBars, clamp } from "./notch.js";

const reduceMotion = matchMedia("(prefers-reduced-motion: reduce)");
const h = (html) => { const t = document.createElement("template"); t.innerHTML = html.trim(); return t.content.firstElementChild; };
const liked = new Set();

// Lyrics around the playing line: the current index, or -1 before the first line.
function lyricAt(track, position) {
  let i = -1;
  track.lyrics.forEach((line, n) => { if (line.at <= position) i = n; });
  return i;
}
function lyricRows(track, position, before, after) {
  const i = lyricAt(track, position);
  const rows = [];
  for (let n = Math.max(0, i - before); n <= Math.min(track.lyrics.length - 1, Math.max(i, 0) + after); n++) {
    rows.push({ index: n, offset: n - i, ...track.lyrics[n] });
  }
  return rows;
}
// The app's song colors: soft blobs of the cover's colors over black.
function songColors(track) {
  const [a, b, c] = track.colors;
  return `radial-gradient(60% 70% at 20% 15%, ${a}, transparent 70%), radial-gradient(55% 65% at 85% 35%, ${b}, transparent 72%),` +
    ` radial-gradient(70% 60% at 60% 100%, ${c}, transparent 75%), #0b0710`;
}
const COLORS = [["#5b2a86", "#8a17a6", "#b0452f"], ["#b8382a", "#b0177f", "#5a26b8"], ["#1f7f96", "#25a989", "#2f6fd0"]];
player.tracks.forEach((t, i) => { t.colors = COLORS[i]; });

function clockText(d, opts) { return d.toLocaleTimeString("en-US", { hour: "numeric", minute: "2-digit", ...opts }); }
function bindTransport(root) {
  root.querySelectorAll("[data-act]").forEach((b) => b.addEventListener("click", (e) => {
    e.stopPropagation();
    const act = b.dataset.act;
    if (act === "play") player.playing = !player.playing;
    if (act === "next") player.next();
    if (act === "previous") player.previous();
    if (act === "shuffle") player.shuffle = !player.shuffle;
    if (act === "heart") { const k = player.track.title; liked.has(k) ? liked.delete(k) : liked.add(k); }
  }));
  root.querySelectorAll("[data-scrub]").forEach((bar) => {
    let dragging = false;
    const seek = (e) => { const r = bar.getBoundingClientRect(); player.position = clamp((e.clientX - r.left) / r.width) * player.track.duration; };
    bar.addEventListener("pointerdown", (e) => { e.stopPropagation(); dragging = true; bar.setPointerCapture(e.pointerId); seek(e); });
    bar.addEventListener("pointermove", (e) => { if (dragging) seek(e); });
    bar.addEventListener("pointerup", () => { dragging = false; });
    bar.addEventListener("click", (e) => e.stopPropagation());
  });
}
// Shared per-frame updates for the playback parts of any screen.
function paintTransport(root, phase) {
  const t = player.track;
  root.querySelectorAll("[data-cover]").forEach((c) => { if (c.dataset.src !== t.cover) { c.dataset.src = t.cover; c.style.backgroundImage = t.cover; } });
  root.querySelectorAll("[data-title]").forEach((x) => { if (x.textContent !== t.title) x.textContent = t.title; });
  root.querySelectorAll("[data-artist]").forEach((x) => { if (x.textContent !== t.artist) x.textContent = t.artist; });
  root.querySelectorAll("[data-elapsed]").forEach((x) => { x.textContent = time(player.position); });
  root.querySelectorAll("[data-total]").forEach((x) => { x.textContent = time(t.duration); });
  root.querySelectorAll("[data-left]").forEach((x) => { x.textContent = "-" + time(Math.max(0, t.duration - player.position)); });
  root.querySelectorAll("[data-fill]").forEach((x) => { x.style.width = `${clamp(player.position / t.duration) * 100}%`; });
  root.querySelectorAll("[data-scrub]").forEach((x) => {
    x.setAttribute("aria-valuenow", Math.round(player.position)); x.setAttribute("aria-valuemax", t.duration);
    x.setAttribute("aria-valuetext", `${time(player.position)} of ${time(t.duration)}`);
  });
  root.querySelectorAll('[data-act="play"]').forEach((b) => {
    if (b.dataset.state === String(player.playing)) return;
    b.dataset.state = String(player.playing);
    b.innerHTML = player.playing ? icon.pause : icon.play;
    b.setAttribute("aria-label", player.playing ? "Pause" : "Play");
  });
  root.querySelectorAll('[data-act="shuffle"]').forEach((b) => { b.classList.toggle("is-on", player.shuffle); b.setAttribute("aria-pressed", String(player.shuffle)); });
  root.querySelectorAll('[data-act="heart"]').forEach((b) => {
    const on = liked.has(t.title);
    if (b.dataset.on === String(on)) return;
    b.dataset.on = String(on); b.innerHTML = on ? icon.heartFill : icon.heart;
    b.classList.toggle("is-on", on); b.setAttribute("aria-pressed", String(on));
  });
  root.querySelectorAll(".ov-meter").forEach((m) => meterBars(m, player.playing, phase, !reduceMotion.matches));
}
// A column of synced lyrics; the playing line is bright, the others dim. Clicking a line seeks to it.
function paintLyrics(column, before, after, opacity) {
  const t = player.track, rows = lyricRows(t, player.position, before, after);
  const key = t.title + ":" + rows.map((r) => r.index + "/" + r.offset).join(",");
  if (column.dataset.key === key) return;
  column.dataset.key = key;
  column.replaceChildren(...rows.map((r) => {
    const b = h(`<button type="button" class="lyric${r.offset === 0 ? " is-now" : ""}"></button>`);
    b.textContent = r.text;
    b.style.opacity = opacity(r.offset);
    b.addEventListener("click", (e) => { e.stopPropagation(); player.position = r.at; });
    return b;
  }));
  if (!rows.length) column.append(h('<p class="lyric is-empty">No lyrics for this song</p>'));
}

// ---- Listening Display (a window, 860 × 630) ----
class ListeningDisplay {
  constructor(scene) {
    this.options = { ambient: true, widgets: true, split: true, lyrics: true };
    this.enlarged = false;
    this.el = h(`
      <div class="ld" data-split="true">
        <div class="ld-ambient" data-cover></div>
        <div class="ld-scroll">
          <div class="ld-clock"><span class="ld-date"></span><span class="ld-time"></span></div>
          <div class="ld-widgets">${battery()}<span>80% · Plugged in</span></div>
          <div class="ld-main">
            <div class="ld-left">
              <div class="ld-art" data-cover role="img" aria-label="Album artwork"></div>
              <div class="ld-card">
                <span class="ld-card-cover" data-cover></span>
                <span class="ld-card-title" data-title></span>
                <span class="ld-card-artist" data-artist></span>
                <span class="ov-meter ld-card-meter" aria-hidden="true"><i></i><i></i><i></i><i></i></span>
                <span class="ld-card-time" data-elapsed></span>
                <span class="ld-bar" data-scrub role="slider" tabindex="0" aria-label="Playback position"><span data-fill></span></span>
                <span class="ld-card-time ld-card-total" data-total></span>
                <button type="button" class="ld-btn ld-more" aria-label="Settings" title="Settings">${icon.more}</button>
                <button type="button" class="ld-btn ld-shuffle" data-act="shuffle" aria-label="Shuffle">${icon.shuffle}</button>
                <button type="button" class="ld-btn ld-prev" data-act="previous" aria-label="Previous track">${icon.previous}</button>
                <button type="button" class="ld-btn ld-play" data-act="play" aria-label="Pause"></button>
                <button type="button" class="ld-btn ld-next" data-act="next" aria-label="Next track">${icon.next}</button>
                <button type="button" class="ld-btn ld-volume" aria-label="Audio output" aria-haspopup="menu">${icon.speaker}</button>
                <div class="mac-menu ld-output" role="menu" hidden>
                  <button type="button" role="menuitemradio" aria-checked="true">MacBook Air Speakers</button>
                  <button type="button" role="menuitemradio" aria-checked="false">Headphones (sample)</button>
                </div>
              </div>
            </div>
            <div class="ld-lyrics" aria-live="off"></div>
          </div>
          <p class="ld-line" aria-live="off"></p>
          <div class="ld-actions">
            <button type="button" class="ld-pill ld-expand">Expand artwork</button>
            <span class="ld-menu-wrap">
              <button type="button" class="ld-pill ld-display" aria-haspopup="menu" aria-expanded="false">Display <svg viewBox="0 0 10 6" aria-hidden="true"><path d="M1 1l4 4 4-4" fill="none" stroke="currentColor" stroke-width="1.5" stroke-linecap="round" stroke-linejoin="round"/></svg></button>
              <div class="mac-menu ld-options" role="menu" hidden>
                <button type="button" role="menuitemcheckbox" data-option="ambient">Ambient artwork</button>
                <button type="button" role="menuitemcheckbox" data-option="widgets">Status widgets</button>
                <button type="button" role="menuitemcheckbox" data-option="split">Side-by-side lyrics</button>
                <button type="button" role="menuitemcheckbox" data-option="lyrics">Synchronized lyrics</button>
              </div>
            </span>
          </div>
        </div>
      </div>`);
    scene.querySelector(".mac-window img").replaceWith(this.el);
    const $ = (s) => this.el.querySelector(s);
    this.parts = { date: $(".ld-date"), time: $(".ld-time"), lyrics: $(".ld-lyrics"), line: $(".ld-line"), expand: $(".ld-expand") };
    bindTransport(this.el);
    const menu = $(".ld-options"), display = $(".ld-display"), output = $(".ld-output");
    const closeMenus = () => { menu.hidden = true; output.hidden = true; display.setAttribute("aria-expanded", "false"); };
    display.addEventListener("click", (e) => { e.stopPropagation(); const open = menu.hidden; closeMenus(); menu.hidden = !open; display.setAttribute("aria-expanded", String(open)); });
    $(".ld-volume").addEventListener("click", (e) => { e.stopPropagation(); const open = output.hidden; closeMenus(); output.hidden = !open; });
    output.querySelectorAll("button").forEach((b) => b.addEventListener("click", (e) => {
      e.stopPropagation(); output.querySelectorAll("button").forEach((x) => x.setAttribute("aria-checked", String(x === b))); closeMenus();
    }));
    menu.querySelectorAll("[data-option]").forEach((b) => b.addEventListener("click", (e) => {
      e.stopPropagation(); this.options[b.dataset.option] = !this.options[b.dataset.option]; this.apply(); closeMenus();
    }));
    document.addEventListener("click", closeMenus);
    this.el.addEventListener("keydown", (e) => { if (e.key === "Escape") closeMenus(); });
    this.parts.expand.addEventListener("click", (e) => { e.stopPropagation(); this.enlarged = !this.enlarged; this.apply(); });
    // "More" is the app's Settings button: here it jumps to the list of options.
    $(".ld-more").addEventListener("click", (e) => { e.stopPropagation(); document.querySelector("#options")?.scrollIntoView({ behavior: reduceMotion.matches ? "auto" : "smooth" }); });
    this.apply();
  }
  apply() {
    const o = this.options;
    this.el.dataset.ambient = o.ambient; this.el.dataset.widgets = o.widgets; this.el.dataset.split = o.split;
    this.el.dataset.lyrics = o.lyrics; this.el.dataset.enlarged = this.enlarged;
    this.el.querySelectorAll("[data-option]").forEach((b) => b.setAttribute("aria-checked", String(o[b.dataset.option])));
    this.parts.expand.textContent = this.enlarged ? "Shrink artwork" : "Expand artwork";
  }
  frame(now, phase) {
    const d = new Date();
    this.parts.date.textContent = d.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric" });
    this.parts.time.textContent = clockText(d);
    paintTransport(this.el, phase);
    if (this.options.split) paintLyrics(this.parts.lyrics, 2, 3, (o) => o === 0 ? 1 : o < 0 ? 0.3 : Math.max(0.28, 0.5 - o * 0.07));
    else {
      const i = lyricAt(player.track, player.position);
      const text = i < 0 ? "" : player.track.lyrics[i].text;
      if (this.parts.line.textContent !== text) this.parts.line.textContent = text;
    }
  }
}

function battery() {
  return '<svg class="battery" viewBox="0 0 26 13" aria-hidden="true"><rect x=".75" y=".75" width="21.5" height="11.5" rx="3.4" fill="none" stroke="currentColor" stroke-opacity=".6" stroke-width="1.3"/><rect x="2.6" y="2.6" width="14.6" height="7.8" rx="1.8" fill="currentColor"/><path d="M23.6 4.4v4.2c.8-.3 1.3-1.1 1.3-2.1s-.5-1.8-1.3-2.1z" fill="currentColor" fill-opacity=".6"/></svg>';
}

// ---- Lock screen: the pill, which opens to the artwork; the lyrics button stays on until pressed again ----
class LockScreen {
  constructor(scene) {
    this.enlarged = false;
    this.lyrics = false;
    this.background = "colors";
    this.clock = "system";
    this.el = h(`
      <div class="lock" data-enlarged="false" data-lyrics="false" data-background="colors" data-clock-style="system">
        <div class="lock-bg lock-bg-colors"></div>
        <div class="lock-bg lock-bg-cover" data-cover></div>
        <div class="lock-bg lock-bg-wallpaper"></div>
        <div class="lock-hit" aria-hidden="true"></div>
        <div class="lock-date"></div>
        <div class="lock-time"></div>
        <div class="lock-art" data-cover role="img" aria-label="Album artwork"></div>
        <div class="lock-lyrics"></div>
        <div class="lock-pill" role="button" tabindex="0" aria-label="Expand player">
          <span class="lock-pill-cover" data-cover></span>
          <span class="lock-pill-title" data-title></span>
          <span class="lock-pill-artist" data-artist></span>
          <span class="lock-pill-time" data-elapsed></span>
          <span class="lock-bar lock-pill-bar"><span data-fill></span></span>
          <span class="lock-pill-time lock-pill-left" data-left></span>
          <button type="button" class="lock-btn lock-pill-prev" data-act="previous" aria-label="Previous track">${icon.previous}</button>
          <button type="button" class="lock-btn lock-pill-play" data-act="play" aria-label="Pause"></button>
          <button type="button" class="lock-btn lock-pill-next" data-act="next" aria-label="Next track">${icon.next}</button>
        </div>
        <div class="lock-card">
          <span class="lock-card-title" data-title></span>
          <span class="lock-card-artist" data-artist></span>
          <span class="lock-card-time" data-elapsed></span>
          <span class="lock-bar lock-card-bar" data-scrub role="slider" tabindex="0" aria-label="Playback position"><span data-fill></span></span>
          <span class="lock-card-time lock-card-left" data-left></span>
          <button type="button" class="lock-btn lock-heart" data-act="heart" aria-label="Heart" aria-pressed="false"></button>
          <button type="button" class="lock-btn lock-prev" data-act="previous" aria-label="Previous track">${icon.previous}</button>
          <button type="button" class="lock-btn lock-play" data-act="play" aria-label="Pause"></button>
          <button type="button" class="lock-btn lock-next" data-act="next" aria-label="Next track">${icon.next}</button>
          <button type="button" class="lock-btn lock-lyrics-btn" aria-label="Show lyrics" aria-pressed="false">${icon.lyrics}</button>
        </div>
        <div class="lock-hint">Touch ID or type your password to unlock</div>
      </div>`);
    scene.querySelector("img").replaceWith(this.el);
    const $ = (s) => this.el.querySelector(s);
    this.parts = { date: $(".lock-date"), time: $(".lock-time"), lyrics: $(".lock-lyrics"), lyricsBtn: $(".lock-lyrics-btn"), colors: $(".lock-bg-colors") };
    bindTransport(this.el);
    const pill = $(".lock-pill");
    const expand = () => { this.enlarged = true; this.apply(); };
    pill.addEventListener("click", expand);
    pill.addEventListener("keydown", (e) => { if ((e.key === "Enter" || e.key === " ") && e.target === pill) { e.preventDefault(); expand(); } });
    // Clicking the background steps back: with lyrics on it stays, otherwise back to the pill.
    $(".lock-hit").addEventListener("click", () => { if (!this.lyrics) { this.enlarged = false; this.apply(); } });
    this.parts.lyricsBtn.addEventListener("click", (e) => { e.stopPropagation(); this.lyrics = !this.lyrics; this.apply(); });
    $(".lock-card").addEventListener("click", (e) => e.stopPropagation());
    this.apply();
  }
  set(key, value) { this[key] = value; this.apply(); }
  apply() {
    Object.assign(this.el.dataset, { enlarged: this.enlarged, lyrics: this.enlarged && this.lyrics, background: this.background, clockStyle: this.clock });
    this.parts.lyricsBtn.innerHTML = this.lyrics ? icon.lyricsFill : icon.lyrics;
    this.parts.lyricsBtn.classList.toggle("is-on", this.lyrics);
    this.parts.lyricsBtn.setAttribute("aria-pressed", String(this.lyrics));
    this.parts.lyricsBtn.setAttribute("aria-label", this.lyrics ? "Hide lyrics" : "Show lyrics");
    this.el.querySelector(".lock-pill").inert = this.enlarged;
    this.el.querySelector(".lock-card").inert = !this.enlarged;
  }
  frame(now, phase) {
    const d = new Date(), t = player.track;
    this.parts.date.textContent = d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" });
    this.parts.time.textContent = clockText(d).replace(/\s?[AP]M$/, "");
    if (this.parts.colors.dataset.track !== t.title) { this.parts.colors.dataset.track = t.title; this.parts.colors.style.background = songColors(t); }
    this.el.style.setProperty("--tint", t.tint);
    paintTransport(this.el, phase);
    if (this.enlarged && this.lyrics) paintLyrics(this.parts.lyrics, 2, 2, (o) => o === 0 ? 1 : o < 0 ? Math.max(0.22, 0.42 + (o + 1) * 0.07) : Math.max(0.3, 0.62 - o * 0.05));
  }
}

// ---- Screen saver: Artwork & Lyrics, Full-Screen Artwork, or Clock ----
class ScreenSaver {
  constructor(scene) {
    this.layout = "artworkAndLyrics";
    this.animate = true;
    this.el = h(`
      <div class="saver" data-layout="artworkAndLyrics" data-animate="true">
        <div class="saver-bg"></div>
        <div class="saver-full" data-cover></div>
        <div class="saver-corner"></div>
        <div class="saver-art" data-cover role="img" aria-label="Album artwork"></div>
        <div class="saver-lyric"></div>
        <div class="saver-card">
          <span class="saver-card-title" data-title></span>
          <span class="saver-card-artist" data-artist></span>
          <span class="saver-card-time" data-elapsed></span>
          <span class="lock-bar saver-card-bar" data-scrub role="slider" tabindex="0" aria-label="Playback position"><span data-fill></span></span>
          <span class="saver-card-time saver-card-left" data-left></span>
        </div>
        <div class="saver-clock"><span class="saver-clock-date"></span><span class="saver-clock-time"></span><span class="saver-clock-battery">80% · On battery</span></div>
      </div>`);
    scene.querySelector("img").replaceWith(this.el);
    const $ = (s) => this.el.querySelector(s);
    this.parts = { bg: $(".saver-bg"), corner: $(".saver-corner"), lyric: $(".saver-lyric"), date: $(".saver-clock-date"), time: $(".saver-clock-time") };
    bindTransport(this.el);
  }
  set(key, value) { this[key] = value; this.el.dataset.layout = this.layout; this.el.dataset.animate = this.animate; }
  frame(now, phase) {
    const d = new Date(), t = player.track;
    this.parts.corner.textContent = d.toLocaleDateString("en-US", { weekday: "short", month: "short", day: "numeric" }) + " " + clockText(d);
    this.parts.date.textContent = d.toLocaleDateString("en-US", { weekday: "long", month: "long", day: "numeric", year: "numeric" });
    this.parts.time.textContent = clockText(d);
    if (this.parts.bg.dataset.track !== t.title) { this.parts.bg.dataset.track = t.title; this.parts.bg.style.background = songColors(t); }
    const i = lyricAt(t, player.position), text = i < 0 ? "" : t.lyrics[i].text;
    if (this.parts.lyric.textContent !== text) this.parts.lyric.textContent = text;
    paintTransport(this.el, phase);
  }
}

// ---- Set up, the option chips under each screen, and the frame loop ----
const screens = {};
const show = (id) => document.querySelector(`.scene-${id}`);
if (show("display")) screens.display = new ListeningDisplay(show("display"));
if (show("lock")) screens.lock = new LockScreen(show("lock"));
if (show("saver")) screens.saver = new ScreenSaver(show("saver"));

document.querySelectorAll("[data-screen-option]").forEach((group) => {
  const target = screens[group.dataset.screen];
  if (!target) return;
  const key = group.dataset.screenOption;
  group.querySelectorAll("button").forEach((b) => b.addEventListener("click", () => {
    target.set(key, b.dataset.value === "true" ? true : b.dataset.value === "false" ? false : b.dataset.value);
    group.querySelectorAll("button").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
  }));
});
// The lock screen's own state changes (pill/artwork, lyrics) are reflected in its chips.
const syncLockChips = () => {
  const lock = screens.lock; if (!lock) return;
  document.querySelectorAll('[data-screen="lock"][data-screen-option]').forEach((g) => {
    const v = String(lock[g.dataset.screenOption]);
    g.querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.value === v)));
  });
};
screens.lock?.el.addEventListener("click", () => setTimeout(syncLockChips, 0));

// The notch screen: zoomed in on the notch, or at its actual size.
const showcase = document.querySelector(".showcase");
document.querySelectorAll("[data-zoom-to]").forEach((b) => b.addEventListener("click", () => {
  showcase.dataset.zoom = b.dataset.zoomTo;
  document.querySelectorAll("[data-zoom-to]").forEach((x) => x.setAttribute("aria-pressed", String(x === b)));
}));

const visible = new Set();
const io = new IntersectionObserver((entries) => entries.forEach((en) => { en.isIntersecting ? visible.add(en.target.screen) : visible.delete(en.target.screen); }));
Object.values(screens).forEach((s) => { s.el.screen = s; io.observe(s.el); s.frame(performance.now(), 0); });
function loop(now) {
  const phase = (now / 1000) * 5;
  for (const s of visible) if (s.el.offsetParent) s.frame(now, phase);
  requestAnimationFrame(loop);
}
requestAnimationFrame(loop);
