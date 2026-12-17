#!/usr/bin/env node
// Scrolls real and local pages in a disposable, muted Brave and compares what Flux says with how far the page really moved.
// The pointer is put over each place first, because a video under it plays and changes the page. Only that browser is touched.
// Usage: node Scripts/dev/gym/scroll.mjs [name of a case…]
import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const root = resolve(import.meta.dirname, "../../..");
const flux = join(root, "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux");
// CHROME=1 runs the same in Google Chrome.
const [brave, bundle] = process.env.CHROME ? ["/Applications/Google Chrome.app/Contents/MacOS/Google Chrome", "com.google.Chrome"] : ["/Applications/Brave Browser.app/Contents/MacOS/Brave Browser", "com.brave.Browser"];
const folder = mkdtempSync(join(tmpdir(), "flux-scroll-"));
const port = 9377;
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const cua = (tool, args) => {
  const run = spawnSync("cua-driver", ["call", tool, JSON.stringify(args)], { encoding: "utf8", timeout: 15000 });
  try { return JSON.parse(run.stdout); } catch { return { raw: run.stdout + run.stderr }; }
};

const lines = (n) => Array.from({ length: n }, (_, i) => `<p>Linha ${i + 1} da página de treino.</p>`).join("");
// A video drawn by the page itself: it starts when the pointer is over it, like the previews on YouTube.
const video = (id, w, h) => `<video id=${id} width=${w} height=${h} muted loop playsinline style="background:#335;display:block"></video>`;
const film = `<script>for(const v of document.querySelectorAll('video')){const c=document.createElement('canvas');c.width=160;c.height=90;const x=c.getContext('2d');let n=0;setInterval(()=>{x.fillStyle='hsl('+(n++*9%360)+',70%,45%)';x.fillRect(0,0,160,90)},40);v.srcObject=c.captureStream(25);
v.onmouseenter=()=>{v.play();const o=document.createElement('div');o.className='over';o.innerHTML='<button>Ativar som</button><span id=t>0:00</span>';v.after(o);v._t=setInterval(()=>{const t=document.getElementById('t');if(t)t.textContent='0:'+String(n%60).padStart(2,'0')},200)};v.onmouseleave=()=>{v.pause();clearInterval(v._t);document.querySelector('.over')?.remove()}}</script>`;
const page = (title, body) => `<!doctype html><meta charset=utf-8><title>${title}</title><style>body{font:20px system-ui;margin:24px}</style>${body}`;
const local = {
  hover: page("Treino vídeo", video("v", 640, 360) + lines(160) + film),
  wheel: page("Treino roda presa", `<div id=v style="width:640px;height:360px;background:#cde">Mapa que usa a roda para o zoom</div>${lines(160)}<script>v.addEventListener('wheel',e=>e.preventDefault(),{passive:false})</script>`),
  inner: page("Treino rolagem interna", `<style>body{margin:0;overflow:hidden}#s{height:100vh;overflow:auto;padding:24px;box-sizing:border-box}</style><div id=s>${lines(160)}</div>`),
  panes: page("Treino dois painéis", `<style>body{margin:0;display:flex;height:100vh;overflow:hidden}#side{width:260px;overflow:auto;background:#eee}#s{flex:1;overflow:auto;padding:24px}</style><div id=side>${Array.from({ length: 90 }, (_, i) => `<p><a href=#${i}>Item ${i + 1}</a></p>`).join("")}</div><div id=s>${lines(160)}</div>`),
  frame: page("Treino quadro", `<p>Antes do quadro</p><iframe id=f title="Vídeo incorporado" width=700 height=420 srcdoc="${page("Interno", lines(60)).replaceAll('"', "&quot;")}"></iframe>${lines(160)}`),
  field: page("Treino campo", `<textarea id=v rows=8 cols=60 autofocus>${"texto do rascunho\n".repeat(40)}</textarea>${lines(160)}`),
  link: page("Treino link", `<p><a id=v href="https://exemplo.com/um-endereco-comprido-que-aparece-na-barra-de-baixo" style="display:block;background:#def;padding:60px">Um link grande</a></p>${lines(160)}`),
  ask: page("Treino permissão", `<button id=v>Local</button>${lines(160)}<script>setTimeout(()=>navigator.geolocation.getCurrentPosition(()=>{},()=>{}),400)</script>`),
  // Draws its own text, like Google Docs: the page is one picture that never changes place.
  canvas: page("Treino desenhado", `<style>body{margin:0;overflow:hidden}</style><canvas id=v width=1180 height=700></canvas><script>window.off=0;const x=v.getContext('2d');function draw(){x.fillStyle='#fff';x.fillRect(0,0,1180,700);x.fillStyle='#111';x.font='22px system-ui';for(let i=0;i<200;i++){const y=40+i*34-off;if(y>-30&&y<730)x.fillText('Linha '+(i+1)+' '+'desenhada '.repeat(1+i%5),40,y)}}draw();addEventListener('wheel',e=>{off=Math.max(0,Math.min(6100,off+e.deltaY));draw()})</script><p style="position:fixed;bottom:0">Barra de baixo</p><p style="position:fixed;top:0;right:0">Menu de cima</p>`),
  short: page("Treino curta", lines(4)),
  feed: page("Treino infinita", `<div id=l>${lines(30)}</div><script>let n=30;addEventListener('scroll',()=>{if(innerHeight+scrollY>document.body.scrollHeight-900){for(let i=0;i<20;i++){const p=document.createElement('p');p.textContent='Linha nova '+(++n);l.append(p)}}})</script>`),
  smooth: page("Treino suave", `<style>html{scroll-behavior:smooth}</style>${lines(160)}`),
  images: page("Treino só imagens", Array.from({ length: 40 }, (_, i) => `<div style="height:420px;background:linear-gradient(${i * 37}deg,hsl(${i * 47},60%,50%),hsl(${i * 91},60%,30%));margin:18px"></div>`).join("")),
  snap: page("Treino encaixe", `<style>html{scroll-snap-type:y mandatory}section{height:100vh;scroll-snap-align:start;font-size:60px}</style>${Array.from({ length: 12 }, (_, i) => `<section>Tela ${i + 1}<p>Descrição ${i + 1}</p><a href=#x${i}>Mais ${i + 1}</a></section>`).join("")}`),
};
const file = (name) => { const path = join(folder, name + ".html"); writeFileSync(path, local[name]); return "file://" + path; };
const youtube = "https://www.youtube.com/results?search_query=receita+de+p%C3%A3o";

// place: where the pointer goes, as the centre of the first visible match. do: what is said, and which way the page must go (0 = must not move).
const CASES = [
  { name: "hover", url: () => file("hover"), place: "video", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1], ["Desce mais um pouco.", 1]] },
  { name: "link", url: () => file("link"), place: "#v", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "tab", url: () => file("link"), place: "tab", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "ask", url: () => file("ask"), place: "p", settle: 2500, do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "full", url: () => file("link"), place: "#v", full: true, do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "two", url: () => file("link"), place: "#v", behind: true, do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "youtube-title", url: () => "https://www.youtube.com/@NASA/videos", place: "#video-title-link, ytd-rich-item-renderer h3 a", settle: 6000, do: [["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "hover-away", url: () => file("hover"), place: "p", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "wheel", url: () => file("wheel"), place: "#v", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "inner", url: () => file("inner"), place: "p", scroller: "#s", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1], ["Vai pro fim.", 1], ["Vai pro fim.", 0], ["Vai pro topo.", -1]] },
  { name: "canvas", url: () => file("canvas"), place: "canvas", inner: "off", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1], ["Rola pra cima.", 0]] },
  { name: "panes", url: () => file("panes"), place: "#side a", scroller: "#s", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "frame", url: () => file("frame"), place: "iframe", inner: "document.querySelector('iframe').contentWindow.scrollY", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "field", url: () => file("field"), place: "textarea", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "short", url: () => file("short"), place: "p", do: [["Rola pra baixo.", 0]] },
  { name: "feed", url: () => file("feed"), place: "p", do: [["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "smooth", url: () => file("smooth"), place: "p", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "images", url: () => file("images"), place: "div", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "snap", url: () => file("snap"), place: "section", do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "edges", url: () => file("hover"), place: "video", do: [["Vai pro fim da página.", 1], ["Rola pra baixo.", 0], ["Volta pro topo da página.", -1], ["Rola pra cima.", 0]] },
  { name: "youtube-search", url: () => youtube, place: "ytd-thumbnail, yt-thumbnail-view-model", settle: 6000, do: [["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "youtube-grid", url: () => "https://www.youtube.com/@NASA/videos", place: "ytd-rich-item-renderer ytd-thumbnail, ytd-rich-item-renderer yt-thumbnail-view-model", settle: 6000, dwell: 4500, do: [["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "youtube-watch", url: () => "https://www.youtube.com/watch?v=jNQXAC9IVRw", place: "#movie_player, video", settle: 6000, do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "youtube-side", url: () => "https://www.youtube.com/watch?v=jNQXAC9IVRw", place: "#related ytd-thumbnail, #related yt-thumbnail-view-model, #related a", settle: 6000, do: [["Rola pra baixo.", 1], ["Rola pra cima.", -1]] },
  { name: "youtube-shorts", url: () => "https://www.youtube.com/shorts", place: "video", settle: 6000, url2: true, do: [["Rola pra baixo.", 2]] },
];

class Page {
  constructor(socket) { this.socket = socket; this.id = 0; this.waiting = new Map(); socket.onmessage = (m) => { const d = JSON.parse(m.data); this.waiting.get(d.id)?.(d); this.waiting.delete(d.id); }; }
  static async open(url) {
    for (let i = 0; i < 60; i++) {
      try {
        const tabs = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
        const tab = tabs.find((t) => t.type === "page" && t.url.startsWith(url.slice(0, 22)));
        if (tab) { const socket = new WebSocket(tab.webSocketDebuggerUrl); await new Promise((ok, no) => { socket.onopen = ok; socket.onerror = no; }); return new Page(socket); }
      } catch {}
      await wait(250);
    }
    throw new Error("no page");
  }
  async send(method, params = {}) {
    const id = ++this.id;
    const answer = new Promise((done) => this.waiting.set(id, done));
    this.socket.send(JSON.stringify({ id, method, params }));
    return (await Promise.race([answer, wait(8000)]))?.result;
  }
  async window(state) { const { windowId } = await this.send("Browser.getWindowForTarget"); await this.send("Browser.setWindowBounds", { windowId, bounds: { windowState: state } }); }
  front() { return this.send("Page.bringToFront"); }
  async js(code) {
    const id = ++this.id;
    const answer = new Promise((done) => this.waiting.set(id, done));
    this.socket.send(JSON.stringify({ id, method: "Runtime.evaluate", params: { expression: code, returnByValue: true, awaitPromise: true } }));
    return (await Promise.race([answer, wait(8000)]))?.result?.result?.value;
  }
}

const asked = process.argv.slice(2).filter((a) => !a.startsWith("--"));
const trace = process.argv.includes("--trace");
let failed = 0, total = 0;
for (const test of CASES.filter((c) => !asked.length || asked.includes(c.name))) {
  const url = test.url();
  const browser = spawn(brave, [`--user-data-dir=${join(folder, "user-" + test.name)}`, `--remote-debugging-port=${port}`, "--mute-audio", "--no-first-run", "--disable-sync", "--no-default-browser-check", "--disable-extensions", "--window-size=1180,820", "--window-position=120,90", url], { stdio: "ignore" });
  try {
    const tab = await Page.open(url);
    await wait(test.settle ?? 1500);
    if (test.full) { await tab.window("fullscreen"); await wait(2500); }
    // Another window of the same browser, opened first and left behind.
    if (test.behind) { await tab.js("window.open('about:blank','_blank','width=700,height=500')"); await wait(1200); await tab.front(); await wait(800); }
    const top = test.inner ? `Math.round(scrollY)+Math.round(${test.inner})` : test.scroller ? `document.querySelector(${JSON.stringify(test.scroller)}).scrollTop` : "Math.round(scrollY)";
    const env = { ...process.env, FLUX_ONLY_APP: bundle, FLUX_ONLY_PID: String(browser.pid), FLUX_QUIET: "1", ...(trace ? { FLUX_TRACE: "1" } : {}) };
    for (const [said, way] of test.do) {
      const spot = test.place === "tab" ? await tab.js("[screenX+140,screenY+18]") : await tab.js(`(()=>{for(const e of document.querySelectorAll(${JSON.stringify(test.place)})){const r=e.getBoundingClientRect();const y=Math.max(r.top,40),b=Math.min(r.bottom,innerHeight-20);if(r.width>40&&b-y>24)return [screenX+(outerWidth-innerWidth)/2+r.left+r.width/2,screenY+outerHeight-innerHeight+(y+b)/2]}return null})()`);
      if (spot) cua("move_cursor", { scope: "desktop", delivery_mode: "foreground", x: spot[0] * 2, y: spot[1] * 2 });
      await wait(spot ? test.dwell ?? 1800 : 300);
      const before = await tab.js(top), address = await tab.js("location.href"), playing = await tab.js("[...document.querySelectorAll('video')].some(v=>!v.paused)");
      const at = Date.now();
      const run = spawnSync(flux, ["--headless", "--profile", "ScrollQA", "--text", said], { env, encoding: "utf8", timeout: 60000 });
      const seconds = (Number(run.stdout.match(/turn ([\d.]+)s/)?.[1]) || (Date.now() - at) / 1000).toFixed(1);
      await wait(700);
      const after = await tab.js(top), moved = way === 2 ? ((await tab.js("location.href")) !== address ? 2 : 0) : Math.sign(Math.abs(after - before) < 4 ? 0 : after - before);
      const told = run.stdout.split("\n").filter((l) => l.startsWith("[flux]") || l.startsWith("[alert]")).map((l) => l.replace(/^\[\w+\] /, "")).join(" ");
      const claims = /^(Rolei|Cheguei|Fui)/.test(told);
      const ok = moved === way && claims === (way !== 0);
      total++; if (!ok) failed++;
      console.log(`${ok ? "ok " : "BAD"} ${test.name.padEnd(15)} ${said.padEnd(27)} ${before}→${after} ${playing ? "(tocando) " : ""}${seconds}s  ${told}`);
      if (trace) console.log(run.stdout.split("\n").filter((l) => l.startsWith("TRACE")).join("\n"));
    }
    tab.socket.close();
  } catch (error) { failed++; total++; console.log("BAD", test.name, String(error)); }
  finally { browser.kill("SIGTERM"); await wait(900); }
}
try { rmSync(folder, { recursive: true, force: true }); } catch {}
console.log(`${total - failed} of ${total}`);
process.exit(failed ? 1 : 0);
