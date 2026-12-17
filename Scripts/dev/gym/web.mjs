#!/usr/bin/env node
// Everyday orders on web pages in a disposable, muted Brave, with the pointer resting on a link or on the video, as it does in real use.
// What counts is what happened inside the page, not what Flux says. Usage: node Scripts/dev/gym/web.mjs [name of a case…] [--trace]
import { spawn, spawnSync } from "node:child_process";
import { mkdtempSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join, resolve } from "node:path";

const root = resolve(import.meta.dirname, "../../..");
const flux = join(root, "DerivedData/Build/Products/Debug/Flux.app/Contents/MacOS/Flux");
const brave = "/Applications/Brave Browser.app/Contents/MacOS/Brave Browser";
const folder = mkdtempSync(join(tmpdir(), "flux-web-"));
const port = 9379;
const wait = (ms) => new Promise((done) => setTimeout(done, ms));
const cua = (tool, args) => spawnSync("cua-driver", ["call", tool, JSON.stringify(args)], { encoding: "utf8", timeout: 15000 });

const write = (name, title, body) => { const path = join(folder, name); writeFileSync(path, `<!doctype html><meta charset=utf-8><title>${title}</title><style>body{font:20px system-ui;margin:24px}</style>${body}`); return "file://" + path; };
write("ficha.html", "Ficha", "<h1>Ficha de treino</h1><p>Segunda página.</p><a href=forms.html>Início</a>");
const forms = write("forms.html", "Formulário", `<p><a id=spot style="display:block;background:#def;padding:40px" href="https://exemplo.com/um-endereco-comprido-na-barra-de-baixo">Propaganda</a></p>
<p><a href=ficha.html>Abrir ficha</a> · <a href="ficha.html#2">Contato</a></p>
<p><label>Nome <input id=nome aria-label=Nome></label> <label>Cidade <input id=cidade aria-label=Cidade value=Recife></label></p>
<p><label><input type=checkbox id=aceito> Receber novidades</label></p>
<p><button onclick="document.title='Salvo'">Salvar</button> <button onclick="document.title='Limpo'">Limpar</button></p>
<p><select id=uf aria-label=Estado><option>Bahia<option>Ceará<option>Pará</select></p>${"<p>Texto de treino.</p>".repeat(60)}`);
const watch = "https://www.youtube.com/watch?v=aqz-KE-bpKQ", results = "https://www.youtube.com/results?search_query=big+buck+bunny";
const v = "document.querySelector('video.html5-main-video,video')";
const href = "location.href", tabs = "TABS";

// said, what to look at in the page, and what it must be afterwards given what it was.
const CASES = [
  { name: "forms", url: forms, place: "#spot", do: [
    ["Clica em Salvar.", "document.title", (a) => a === "Salvo"],
    ["Escreve Joana no campo Nome.", "nome.value", (a) => a === "Joana"],
    ["Apaga o que tá escrito em Cidade e escreve Belém.", "cidade.value", (a) => a === "Belém"],
    ["Marca Receber novidades.", "aceito.checked", (a) => a === true],
    ["Aumenta o zoom.", "devicePixelRatio", (a, b) => a > b],
    ["Volta o zoom pro normal.", "devicePixelRatio", (a, b) => a < b],
    ["Recarrega a página.", "performance.timeOrigin", (a, b) => a > b],
    ["Abre uma nova aba.", tabs, (a, b) => a === b + 1],
    ["Fecha a aba.", tabs, (a, b) => a === b - 1],
    ["Clica em Abrir ficha.", href, (a) => a.includes("ficha.html")],
    ["Volta.", href, (a) => a.includes("forms.html")],
    ["Avança.", href, (a) => a.includes("ficha.html")],
  ] },
  { name: "where", url: forms, place: "#spot", do: [["Onde fica o botão Limpar?", "document.title", (a, b, told) => a === b && /Fica aqui|Limpar/.test(told)], [["Onde fica o botão Limpar?", "Clica nele."], "document.title", (a) => a === "Limpo"],
    ["Limpa o campo Cidade.", "cidade.value", (a) => a === ""], ["Escreve Olinda no campo Cidade.", "cidade.value", (a) => a === "Olinda"], ["Escreve antiga no campo Cidade.", "cidade.value", (a) => a === "Olinda antiga"], ["Troca Cidade por Natal.", "cidade.value", (a) => a === "Natal"]] },
  { name: "player", url: watch, place: "#movie_player", settle: 9000, do: [
    ["Pausa o vídeo.", `${v}.paused`, (a) => a === true],
    ["Dá play no vídeo.", `${v}.paused`, (a) => a === false],
    ["Muta o vídeo.", `${v}.muted`, (a) => a === true],
    ["Volta o som do vídeo.", `${v}.muted`, (a) => a === false],
    ["Coloca a velocidade em 1.5.", `${v}.playbackRate`, (a) => a === 1.5],
    ["Velocidade normal.", `${v}.playbackRate`, (a) => a === 1],
    ["Coloca o vídeo em tela cheia.", "!!document.fullscreenElement", (a) => a === true],
    ["Pausa o vídeo.", `${v}.paused`, (a) => a === true],
    ["Sai da tela cheia.", "!!document.fullscreenElement", (a) => a === false],
    ["Dá play no vídeo.", `${v}.paused`, (a) => a === false],
    ["Próximo vídeo.", href, (a, b) => a !== b],
  ] },
  { name: "results", url: results, place: "ytd-thumbnail, yt-thumbnail-view-model", settle: 7000, do: [["Clica no primeiro vídeo.", href, (a) => a.includes("/watch")], ["Volta.", href, (a) => a.includes("/results")]] },
  { name: "search", url: results, place: "a#video-title, ytd-video-renderer h3 a", settle: 7000, do: [["Rola pra baixo.", "scrollY", (a, b) => a > b], ["Clica no primeiro vídeo.", href, (a) => a.includes("/watch") || a.includes("/shorts/")]] },
];

const list = async () => (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).filter((t) => t.type === "page");
async function js(id, code) {
  const tab = (await list()).find((t) => t.id === id);
  if (!tab) return undefined;
  const socket = new WebSocket(tab.webSocketDebuggerUrl);
  await new Promise((ok, no) => { socket.onopen = ok; socket.onerror = no; });
  const answer = new Promise((done) => { socket.onmessage = (m) => done(JSON.parse(m.data)); });
  socket.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { expression: code, returnByValue: true, awaitPromise: true } }));
  const value = (await Promise.race([answer, wait(6000)]))?.result?.result?.value;
  socket.close();
  return value;
}

const asked = process.argv.slice(2).filter((a) => !a.startsWith("--")), trace = process.argv.includes("--trace");
let failed = 0, total = 0;
for (const test of CASES.filter((c) => !asked.length || asked.includes(c.name))) {
  const browser = spawn(brave, [`--user-data-dir=${join(folder, "user-" + test.name)}`, `--remote-debugging-port=${port}`, "--mute-audio", "--autoplay-policy=no-user-gesture-required", "--no-first-run", "--disable-sync", "--no-default-browser-check", "--disable-extensions", "--window-size=1180,820", "--window-position=120,90", test.url], { stdio: "ignore" });
  try {
    let id;
    for (let i = 0; i < 60 && !id; i++) { await wait(250); try { id = (await list()).find((t) => t.url.startsWith(test.url.slice(0, 20)))?.id; } catch {} }
    await wait(test.settle ?? 1500);
    const env = { ...process.env, FLUX_ONLY_APP: "com.brave.Browser", FLUX_ONLY_PID: String(browser.pid), FLUX_QUIET: "1", ...(trace ? { FLUX_TRACE: "1" } : {}) };
    for (const [said, look, right] of test.do) {
      const spot = await js(id, `(()=>{const e=[...document.querySelectorAll(${JSON.stringify(test.place)})].find(e=>{const r=e.getBoundingClientRect();return r.width>40&&r.bottom>60&&r.top<innerHeight-60});if(!e)return null;const r=e.getBoundingClientRect(),t=Math.max(r.top,40),b=Math.min(r.bottom,innerHeight-20);return [screenX+r.left+r.width/2,screenY+outerHeight-innerHeight+(t+b)/2]})()`);
      if (spot) cua("move_cursor", { scope: "desktop", delivery_mode: "foreground", x: spot[0] * 2, y: spot[1] * 2 });
      await wait(1500);
      const see = async () => look === tabs ? (await list()).length : js(id, look);
      const before = await see();
      const run = spawnSync(flux, ["--headless", "--profile", "WebQA", ...[said].flat().flatMap((words) => ["--text", words])], { env, encoding: "utf8", timeout: 60000 });
      let after, ok = false;
      const told = run.stdout.split("\n").filter((l) => /^\[(flux|alert)\]/.test(l)).map((l) => l.replace(/^\[\w+\] /, "")).join(" ");
      for (let i = 0; i < 8 && !ok; i++) { await wait(400); after = await see(); ok = !!right(after, before, told); }
      const honest = ok ? !/^Não/.test(told) : /^Não|não vi|Diga/.test(told);
      total++; if (!ok || !honest) failed++;
      console.log(`${ok && honest ? "ok " : "BAD"} ${test.name.padEnd(8)} ${[said].flat().at(-1).padEnd(50)} ${String(before).slice(-34)} → ${String(after).slice(-34)} ${run.stdout.match(/turn ([\d.]+s)/)?.[1] ?? ""}  ${told}`);
      if (trace) console.log(run.stdout.split("\n").filter((l) => l.startsWith("TRACE")).join("\n"));
    }
  } catch (error) { failed++; total++; console.log("BAD", test.name, String(error)); }
  finally { browser.kill("SIGTERM"); await wait(900); }
}
try { rmSync(folder, { recursive: true, force: true }); } catch {}
console.log(`${total - failed} of ${total}`);
process.exit(failed ? 1 : 0);
