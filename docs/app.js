// Shared Supabase setup + helpers for every page.
import { createClient } from "https://cdn.jsdelivr.net/npm/@supabase/supabase-js@2.45.4/+esm";
import { SUPABASE_URL, SUPABASE_KEY, TAGLINE } from "./config.js";
export { TAGLINE };

export const sb = createClient(SUPABASE_URL, SUPABASE_KEY);
export const MAX_VOTES = 3;
// The site's own address (works on GitHub Pages sub-folders like user.github.io/starvoice/)
export const SITE = new URL("./", location.href).href;

export async function rpc(name, args) {
  const { data, error } = await sb.rpc(name, args);
  if (error) throw error;
  return data;
}

export const esc = (s) => String(s ?? "").replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
export const initials = (n) => String(n || "?").split(/[\s&+,]+|\band\b/i).filter(Boolean).map((w) => w[0]).slice(0, 2).join("").toUpperCase() || "?";
// Card colours taken from the poster: neon pink, Christmas red & green, cyan, gold, violet
const PAL = [["#ff2e88", "#3a0a3a"], ["#e8304f", "#3a0614"], ["#1fbf5f", "#06301a"], ["#2fb8ff", "#0a1f4a"], ["#ffb020", "#4a2a06"], ["#8c5bff", "#1e0f4a"]];
export const colours = (p, i) => PAL[(+p.num || i) % PAL.length];
export const byNum = (list) => [...list].sort((a, b) => (+a.num || 0) - (+b.num || 0));

let tt;
export function toast(msg) {
  let t = document.getElementById("toast");
  if (!t) { t = document.createElement("div"); t.id = "toast"; t.className = "toast"; t.setAttribute("role", "status"); document.body.append(t); }
  t.textContent = msg; t.classList.add("show");
  clearTimeout(tt); tt = setTimeout(() => t.classList.remove("show"), 2800);
}
export const errMsg = (e) => (e && e.message && !/fetch|network/i.test(e.message) ? e.message : "Connection problem. Check your internet and try again.");

// Runs fn now and then every `ms`, pausing while the tab is hidden. Returns a "refresh now" function.
export function poll(fn, ms) {
  let timer, running = false;
  const tick = async () => {
    clearTimeout(timer);
    if (!running) { running = true; try { await fn(); } catch (e) { console.warn(e); } running = false; }
    if (!document.hidden) timer = setTimeout(tick, ms);
  };
  document.addEventListener("visibilitychange", () => { if (!document.hidden) tick(); });
  tick();
  return tick;
}

// Results bars, shared by the results screen and admin
export function barsHTML(contestants, counts) {
  counts = counts || {};
  const list = [...contestants].sort((a, b) => (counts[b.id] || 0) - (counts[a.id] || 0));
  if (!list.length) return `<div class="empty">No contestants yet.</div>`;
  const top = Math.max(1, ...list.map((p) => counts[p.id] || 0));
  const total = list.reduce((a, p) => a + (counts[p.id] || 0), 0);
  return list.map((p, i) => {
    const v = counts[p.id] || 0, pct = total ? Math.round((v / total) * 100) : 0;
    return `<div class="row${v && i === 0 ? " lead" : ""}"><div class="n">${esc(p.num)}</div><div class="who">${esc(p.name)}</div><div class="v">${v} · ${pct}%</div><div></div><div class="track"><div class="fill" style="width:${(v / top) * 100}%"></div></div></div>`;
  }).join("");
}
export const sumCounts = (contestants, counts) => contestants.reduce((a, p) => a + ((counts || {})[p.id] || 0), 0);

// Hangs coloured Christmas lights along the header's wire
export function lights() {
  const wire = document.getElementById("wire"), g = document.querySelector(".bulbs");
  if (!wire || !g || !wire.getTotalLength) return;
  const cols = ["#ff2e88", "#ffd23f", "#2bd96b", "#3fd0ff", "#e8304f"], len = wire.getTotalLength();
  let html = "";
  for (let i = 1, n = 30; i < n; i++) {
    const p = wire.getPointAtLength((len * i) / n), c = cols[i % cols.length];
    html += `<g transform="translate(${p.x.toFixed(1)} ${(p.y + 9).toFixed(1)})"><rect x="-3" y="-11" width="6" height="5" fill="#2a3a20"/><ellipse rx="6" ry="9" fill="${c}" class="bulb" style="animation-delay:${(i % 5) * 0.4}s"/><ellipse rx="14" ry="16" fill="${c}" opacity=".18"/></g>`;
  }
  g.innerHTML = html;
}

// SHA-256 (hex) of a lowercased email, done in the browser so real emails never leave this computer
export async function hashEmail(e) {
  const buf = await crypto.subtle.digest("SHA-256", new TextEncoder().encode(String(e).trim().toLowerCase()));
  return [...new Uint8Array(buf)].map((b) => b.toString(16).padStart(2, "0")).join("");
}

// Small CSV reader (handles quotes, commas and new lines inside quotes, ; or tab separated files)
export function parseCSV(text) {
  text = text.replace(/^\uFEFF/, "");
  const first = text.split(/\r?\n/, 1)[0] || "";
  const sep = [",", ";", "\t"].sort((a, b) => first.split(b).length - first.split(a).length)[0];
  const rows = []; let row = [], f = "", q = false;
  for (let i = 0; i < text.length; i++) {
    const c = text[i];
    if (q) { if (c === '"') { if (text[i + 1] === '"') { f += '"'; i++; } else q = false; } else f += c; }
    else if (c === '"') q = true;
    else if (c === sep) { row.push(f); f = ""; }
    else if (c === "\n" || c === "\r") { if (c === "\r" && text[i + 1] === "\n") i++; row.push(f); rows.push(row); row = []; f = ""; }
    else f += c;
  }
  if (f !== "" || row.length) { row.push(f); rows.push(row); }
  return rows.filter((r) => r.some((x) => x.trim() !== ""));
}

// Do these ticket numbers look easy to guess? (short, or mostly numbers in a run)
export function looksGuessable(codes) {
  const norm = codes.map((c) => String(c).toUpperCase().replace(/[^A-Z0-9]/g, "")).filter(Boolean);
  if (!norm.length) return false;
  const short = norm.filter((c) => c.length < 7).length / norm.length > 0.3;
  const nums = norm.map((c) => c.match(/(\d+)$/)?.[1]).filter(Boolean).map(Number).sort((a, b) => a - b);
  let close = 0;
  for (let i = 1; i < nums.length; i++) if (nums[i] - nums[i - 1] <= 3) close++;
  const sequential = nums.length > 5 && close / (nums.length - 1) > 0.5;
  return short || sequential;
}
