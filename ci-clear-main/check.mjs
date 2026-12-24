import { spawn, spawnSync } from "node:child_process";
import { chmodSync, mkdirSync, mkdtempSync, openSync, readFileSync, realpathSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { homedir, tmpdir } from "node:os";
import { join, resolve } from "node:path";
import { setTimeout as sleep } from "node:timers/promises";

const [exe, version, outDir, kind, attempt = "1"] = process.argv.slice(2);
const { GpuiControl, gpuiSeedSession } = await import(resolve("scripts/benchmarks/desktop/gpui-driver.mjs"));
const out = resolve(outDir);
mkdirSync(out, { recursive: true });
const began = Date.now();
const steps = [];
const PAGES = ["apple", "banana", "cherry", "damson", "elder"];
const KEY = { back: 33, z: 6, w: 13, t: 17, y: 16, n: 45, delete: 51, escape: 53 };
const clean = (text) => String(text).replaceAll(homedir(), "~");
const say = (list) => (list.length ? list.join(", ") : "none");
const names = (text) => PAGES.filter((one) => text.toLowerCase().includes(one));
const until = async (what, test, ms = 20_000) => {
  let last = "";
  for (const end = Date.now() + ms; Date.now() < end; await sleep(150)) {
    try { const got = await test(); if (got) return got; } catch (error) { last = ` (${error.message})`; }
  }
  throw new Error(`timed out: ${what}${last}`);
};

const server = createServer((request, response) => {
  const name = request.url.slice(1);
  if (![...PAGES, "first"].includes(name)) { response.statusCode = 404; return response.end(); }
  response.setHeader("Content-Type", "text/html");
  response.end(`<!doctype html><title>${name.toUpperCase()}</title><body style="font:40px sans-serif;background:#eef4fb"><p>This is a test page.${name === "apple" ? '<p><a href="/banana">follow this link</a>' : ""}`);
});
await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
const at = (name) => `http://127.0.0.1:${server.address().port}/${name}`;

const locked = () => /CGSSessionScreenIsLocked"\s*=\s*Yes/.test(spawnSync("ioreg", ["-n", "Root", "-d1"], { encoding: "utf8" }).stdout);
const helper = (args, ms = 40_000) => {
  const done = spawnSync(process.env.HAND, args.map(String), { encoding: "utf8", timeout: ms, maxBuffer: 1 << 26 });
  if (done.status !== 0) throw new Error(`${args[0]}: ${`${done.stdout}${done.stderr}`.trim() || done.signal}`);
  return done.stdout.trim();
};
const [wide] = helper(["screen"]).split("x").map(Number);
let current = null;
const hand = (what, ...rest) => {
  if (locked()) throw new Error("the screen is locked");
  return helper([what, current.child.pid, ...rest]);
};
const press = async (key, held = "", ms = 600) => { const said = hand("key", KEY[key], held); await sleep(ms); return said; };
const click = async (box, ms = 900, what = "click") => { hand(what, Math.round(box.x + box.w / 2), Math.round(box.y + box.h / 2)); await sleep(ms); };
let shots = 0;
const shoot = (name) => {
  const file = join(out, `${version}-${kind}-${attempt}-${String(++shots).padStart(2, "0")}-${name}.png`);
  spawnSync("/usr/sbin/screencapture", ["-x", file], { timeout: 20_000 });
  return file;
};
const read = (file) => JSON.parse(helper(["words", file, wide]));
const near = (a, b) => {
  const row = Array.from({ length: b.length + 1 }, (_, i) => i);
  for (let i = 1; i <= a.length; i += 1) for (let j = 1, corner = row[0]++; j <= b.length; j += 1) { const old = row[j]; row[j] = Math.min(old + 1, row[j - 1] + 1, corner + (a[i - 1] === b[j - 1] ? 0 : 1)); corner = old; }
  return row[b.length];
};
const plain = (text) => text.toLowerCase().replace(/[^a-z]/g, "");
const phrase = (lines, wanted, where = () => true) => {
  const parts = wanted.split(" ").map(plain);
  for (const line of lines) for (let i = 0; i + parts.length <= line.words.length; i += 1) {
    const hit = line.words.slice(i, i + parts.length);
    if (!hit.every((word, k) => near(plain(word.text), parts[k]) <= (parts[k].length > 4 ? 1 : 0)) || !where(hit[0])) continue;
    const end = hit.at(-1);
    return { x: hit[0].x, y: hit[0].y, w: end.x + end.w - hit[0].x, h: hit[0].h };
  }
  return null;
};
const find = async (name, wanted, where) => {
  for (let i = 1; i <= 3; i += 1) { const lines = read(shoot(name)); const box = phrase(lines, wanted, where); if (box) return { box, lines }; await sleep(1_000); }
  throw new Error(`NOT REACHED: "${wanted}" isn't readable on the screen`);
};

const frame = [0, 40, 1000, 650];
mkdirSync(join(homedir(), "sm"), { recursive: true });
async function start(from = null) {
  const data = from ?? realpathSync(mkdtempSync(join(homedir(), "sm", "d")));
  if (!from) {
    chmodSync(data, 0o700);
    const session = gpuiSeedSession(at("first"), { onboardingCompleted: true, warnBeforeQuitting: false, ...(kind.startsWith("webkit") ? { engineMode: "webkit" } : {}) });
    session.windows[0].frame = frame;
    writeFileSync(join(data, "session.json"), JSON.stringify(session));
    writeFileSync(join(data, "onboarding.json"), JSON.stringify({ version: 1, completedAt: 1 }));
  }
  const log = join(out, `${version}-${kind}-${attempt}.log`);
  const env = { ...process.env, ARDIA_DATA_DIR: data };
  delete env.ARDIA_BACKGROUND;
  const fd = openSync(log, "a");
  const app = { data, ended: null };
  app.child = spawn(exe, ["--no-onboarding", "--disable-features=MediaRouter"], { env, stdio: ["ignore", fd, fd] });
  app.child.on("exit", (code, signal) => (app.ended = `code ${code}, signal ${signal}`));
  app.child.on("error", (error) => (app.ended = error.message));
  current = app;
  app.control = await GpuiControl.open(data, { alive: () => !app.ended, timeoutMs: 90_000 });
  app.call = (method, params) => app.control.must(method, params, 25_000);
  app.list = () => app.call("tabs.list", {});
  app.closed = () => app.call("closed.list", {});
  return app;
}
const over = async (app, ms = 15_000) => until("the app ends", () => app.ended, ms);
const quit = async (app) => {
  await sleep(1_000);
  try { await app.call("quit"); } catch {}
  await over(app);
  app.control.close();
  await sleep(1_200);
};
const shown = async (app, page) => {
  const tab = await until(page, async () => (await app.list()).find((t) => t.url === at(page) && !t.loading && t.title === page.toUpperCase()));
  await app.call("activate_tab", { tab: tab.id });
  await sleep(700);
  return tab;
};
const windows = async (app) => (await app.call("windows", {})).map((one) => one.id);

async function make() {
  const app = await start();
  const seed = await until("the first page", async () => (await app.list()).find((t) => t.url === at("first") && !t.loading));
  app.a = seed.window;
  await sleep(1_500);
  hand("front");
  for (const page of ["apple", "banana", "cherry"]) { await app.call("new_tab", { url: at(page) }); await shown(app, page); }
  for (const page of ["banana", "cherry"]) {
    const tab = await shown(app, page);
    await press("w", "command");
    await until(`${page} closed with Command W`, async () => !(await app.list()).some((t) => t.id === tab.id));
  }
  await press("n", "command", 1_500);
  const b = await until("the second window", async () => (await windows(app)).find((id) => id !== app.a));
  const blank = (await app.list()).find((t) => t.window === b);
  if (blank) await app.call("tabs.navigate", { tab: blank.id, url: at("damson") }); else await app.call("new_tab", { url: at("damson"), window: b });
  await shown(app, "damson");
  await app.call("new_tab", { url: at("elder"), window: b });
  await shown(app, "elder");
  shoot("two-windows");
  await press("w", "shift+command", 1_500);
  await until("the second window closed", async () => (await windows(app)).length === 1);
  await shown(app, "apple");
  return app;
}

async function look(app, when) {
  const history = names(JSON.stringify(await app.call("history.search", { limit: 50 })));
  const entries = await app.closed();
  const list = [...names(JSON.stringify(entries)), ...entries.filter((one) => one.kind === "window").map(() => "a closed window")];
  hand("front");
  const top = (box) => box.y < 32;
  const { box } = await find(`${when}-menu-bar`, "History", top);
  await click(box, 1_300);
  const lines = read(shoot(`${when}-history-menu`));
  const header = phrase(lines, "Recently Closed", (one) => one.y > 32);
  const last = phrase(lines, "Clear Recently Closed", (one) => one.y > 32);
  await press("escape", "", 700);
  if (!header || !last) throw new Error("NOT REACHED: the History menu isn't readable");
  const rows = lines.filter((line) => line.y > header.y + 4 && line.y < last.y - 4 && line.x > header.x - 30 && line.x < header.x + 300);
  const inMenu = PAGES.filter((page) => rows.some((row) => row.words.some((word) => near(plain(word.text), page) <= 1)));
  steps.push(`${when}: in the history ${say(history)}; in the closed list ${say(list)}; under Recently Closed in the History menu ${rows.length ? rows.map((row) => `"${row.text}"`).join(" ") : "no rows"}`);
  return { history, list, menu: inMenu };
}

async function dialog(range) {
  hand("front");
  await press("delete", "shift+command", 2_500);
  let { box, lines } = await find("dialog", "Last hour");
  if (!phrase(lines, "Time range")) throw new Error("NOT REACHED: the dialog didn't open");
  if (range === "All time") {
    await click(box);
    await click((await find("time-ranges", "All time")).box);
    ({ lines } = await find("dialog-set", "All time"));
  }
  for (const row of ["Browsing history", "Cookies"]) if (!phrase(lines, row)) throw new Error(`NOT REACHED: no "${row}" in the dialog`);
  const ready = phrase(lines, "Clear Data");
  if (!ready) throw new Error("NOT REACHED: no Clear Data button");
  const title = phrase(lines, "Clear Browsing Data", (one) => one.y > 60);
  return { ready, title };
}

async function clear(app, how) {
  if (how === "single") {
    await removeInHistoryPage(app, "banana");
    const left = names(JSON.stringify(await app.call("history.search", { limit: 50 })));
    if (left.length !== 4) throw new Error(`NOT REACHED: the history holds ${say(left)}`);
  } else {
    const { ready } = await dialog(how === "hour" ? "Last hour" : "All time");
    await click(ready, 5_000);
    if (phrase(read(shoot("after-the-click")), "Time range")) throw new Error("NOT REACHED: the dialog is still open");
    steps.push(`"${how === "hour" ? "Last hour" : "All time"}" in the dialog with both boxes as they are, clicked`);
  }
  await shown(app, "apple");
}

async function bringBack(app, key, held, times, what) {
  const back = [];
  for (let i = 0; i < times; i += 1) {
    const known = new Set((await app.list()).map((t) => t.id));
    await press(key, held, 2_600);
    for (const tab of await app.list()) if (!known.has(tab.id)) back.push(...names(tab.url));
  }
  shoot(`after-${what.split(" ")[0].toLowerCase()}`);
  steps.push(`${what} ${times} times brings back: ${say(back)}`);
  return back;
}
const undoAndReopen = async (app) => {
  hand("front");
  return [...(await bringBack(app, "z", "command", 2, "Undo")), ...(await bringBack(app, "t", "shift+command", 4, "Reopen Closed Tab"))];
};

function older(data) {
  const file = join(data, "session.json");
  const saved = JSON.parse(readFileSync(file, "utf8"));
  let changed = 0;
  for (const one of saved.closedTabs ?? []) if (JSON.stringify(one).includes("/banana")) { one.closedAt -= 7_200_000; changed += 1; }
  writeFileSync(file, JSON.stringify(saved));
  const code = "import glob,sqlite3,sys\nn=0\nfor p in glob.glob(sys.argv[1]+'/**/History',recursive=True):\n  c=sqlite3.connect(p); ids=[i for (i,) in c.execute(\"select id from urls where url like '%/banana'\")]\n  for i in ids:\n    c.execute('update urls set last_visit_time=last_visit_time-7200000000 where id=?',(i,)); n+=c.execute('update visits set visit_time=visit_time-7200000000 where url=?',(i,)).rowcount\n  c.commit()\nprint(n)";
  const done = spawnSync("python3", ["-I", "-c", code, data], { encoding: "utf8" });
  if (done.status !== 0) throw new Error(`older: ${done.stderr.trim().split("\n").at(-1)}`);
  if (!changed || !Number(done.stdout)) throw new Error(`NOT REACHED: ${changed} closed tabs and ${done.stdout.trim()} visits made older`);
  return `banana made two hours older: ${changed} closed tab, ${done.stdout.trim()} visit(s)`;
}
const inFile = (data) => {
  const text = readFileSync(join(data, "session.json"), "utf8");
  const doc = JSON.parse(text);
  const has = (rows) => PAGES.slice(1).filter((page) => JSON.stringify(rows ?? []).includes(`/${page}"`));
  return `closed tabs ${say(has(doc.closedTabs))}, closed windows ${say(has(doc.closedWindows))}, anywhere ${say(PAGES.slice(1).filter((page) => text.includes(`/${page}"`)))}`;
};
const again = async (app) => {
  const next = await start(app.data);
  next.a = app.a;
  await shown(next, "apple");
  await sleep(1_500);
  return next;
};

async function removeInHistoryPage(app, page) {
  await press("y", "command", 3_000);
  const { box } = await find("history-page", page.toUpperCase(), (one) => one.x > 230 && one.y > 90);
  await click(box, 1_200, "rightclick");
  await click((await find("row-menu", "Remove from History")).box, 2_500);
  shoot("after-remove");
  const left = names(JSON.stringify(await app.call("history.search", { limit: 50 })));
  if (left.includes(page)) throw new Error(`NOT REACHED: the history still holds ${page}`);
  steps.push(`only ${page} deleted, with "Remove from History" in the History page; the history still holds ${say(left)}`);
}
async function webkitScene() {
  const app = await start();
  await until("the first page", async () => (await app.list()).find((t) => t.url === at("first") && !t.loading));
  await sleep(1_500);
  hand("front");
  await app.call("new_tab", { url: at("apple") });
  const tab = await shown(app, "apple");
  await click((await find("page-a", "follow this link", (one) => one.x > 230)).box, 1_500);
  await until("page B through the link", async () => (await app.list()).some((t) => t.id === tab.id && t.url === at("banana") && !t.loading));
  const engine = (await app.list()).find((t) => t.id === tab.id);
  steps.push(`the tab says: ${JSON.stringify(Object.fromEntries(Object.entries(engine).filter(([key]) => /engine|back|forward/i.test(key))))}`);
  const recorded = names(JSON.stringify(await app.call("history.search", { limit: 50 })));
  if (!recorded.includes("apple")) throw new Error(`NOT REACHED: the history holds ${say(recorded)}`);
  await sleep(1_500);
  if (!kind.includes("open")) { await press("w", "command", 1_500); await until("the tab closed", async () => !(await app.list()).some((t) => t.id === tab.id)); }
  if (!kind.includes("control")) await removeInHistoryPage(app, "apple");
  if (kind.includes("open")) await app.call("activate_tab", { tab: tab.id });
  else await press("t", "shift+command", 3_000);
  const back = await until("page B is on the screen again", async () => (await app.list()).find((t) => t.url === at("banana") && !t.loading));
  await app.call("activate_tab", { tab: back.id });
  await sleep(1_500);
  shoot("before-going-back");
  await press("back", "command", 3_000);
  const now = (await app.list()).find((t) => t.id === back.id);
  const picture = read(shoot("after-going-back"));
  const visible = phrase(picture, "follow this link", (one) => one.x > 230) ? "page A is on the screen" : "page A isn't on the screen";
  await quit(app);
  return `after going back the tab is on ${names(now?.url ?? "")[0] ?? "no test page"}, ${visible}`;
}

async function scene() {
  if (kind.startsWith("webkit")) return webkitScene();
  const [how, when] = kind.split("-");
  let app = await make();
  const before = await look(app, "before");
  if (before.list.length < 3 || before.history.length < 5) throw new Error(`NOT REACHED: closed list ${say(before.list)}`);
  if (how === "hour") {
    await quit(app);
    steps.push(older(app.data));
    app = await again(app);
    await look(app, "before, after the restart");
  }
  let file = "";
  if (how === "hard") {
    steps.push(`session.json before: ${inFile(app.data)}`);
    const { ready, title } = await dialog("All time");
    const area = title ? [title.x - 20, title.y - 10, 420, 260] : [ready.x - 300, ready.y - 230, 400, 230];
    steps.push(hand("clickandkill", ready.x + ready.w / 2, ready.y + ready.h / 2, area.map(Math.round).join(","), join(tmpdir(), "area.png")));
    await over(app);
    app.control.close();
    file = `session.json right after the kill: ${inFile(app.data)} | `;
    app = await again(app);
    if (phrase(read(shoot("after-the-kill")), "Time range")) throw new Error("NOT REACHED: the dialog is open after the start");
  } else {
    await clear(app, how);
    if (when === "restart") {
      await look(app, "after clearing");
      await quit(app);
      steps.push(`session.json after quitting: ${inFile(app.data)}`);
      app = await again(app);
    }
  }
  const after = await look(app, how === "hard" || when === "restart" ? "after the start" : "after clearing");
  const back = await undoAndReopen(app);
  await quit(app);
  const visible = [...new Set([...after.list, ...after.menu])].filter((one) => one !== "apple");
  return `${file}still there: ${say(visible)}; Undo and Reopen bring back: ${say([...new Set(back)])}`;
}

let code = 0;
let result;
try { result = await scene(); } catch (error) { code = 1; shoot("failed"); result = `NO RESULT ${error.message}`; }
console.log(clean(`TRY ${version} | ${kind} | ${attempt} | ${result} | ${((Date.now() - began) / 1000).toFixed(0)} s`));
for (const step of steps) console.log(clean(`  ${step}`));
try { current?.child.kill("SIGKILL"); } catch {}
server.close();
process.exit(code);
