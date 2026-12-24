import { spawn } from "node:child_process";
import { mkdtempSync, readFileSync, existsSync } from "node:fs";
import os from "node:os";
import path from "node:path";
import { setTimeout as sleep } from "node:timers/promises";
const source = readFileSync(new URL("./clean.mjs", import.meta.url), "utf8"); const SITES = JSON.parse(/const SITES = (\[.*?\]);/.exec(source)[1]);
const data = mkdtempSync(path.join(os.tmpdir(), "c")); const child = spawn(process.argv[2], [`--user-data-dir=${data}`, "--no-first-run", "--no-default-browser-check", "--no-sandbox", "--password-store=basic", "--remote-debugging-port=0", "about:blank"], { stdio: "ignore" });
const port = path.join(data, "DevToolsActivePort"); for (let i = 0; i < 100 && !existsSync(port); i++) await sleep(200); const at = readFileSync(port, "utf8").split("\n")[0];
for (const site of SITES) {
  let line = "no answer";
  try {
    const target = await (await fetch(`http://127.0.0.1:${at}/json/new?${encodeURIComponent(site)}`, { method: "PUT" })).json(); const socket = new WebSocket(target.webSocketDebuggerUrl); await new Promise((done, fail) => { socket.onopen = done; socket.onerror = fail; }); await sleep(6_000);
    const answer = new Promise((done) => { socket.onmessage = (m) => { const got = JSON.parse(m.data); if (got.id === 1) done(got.result?.result?.value ?? got.result?.exceptionDetails?.text); }; setTimeout(() => done("no answer"), 8_000); });
    socket.send(JSON.stringify({ id: 1, method: "Runtime.evaluate", params: { includeCommandLineAPI: true, returnByValue: true, expression: "JSON.stringify({leave:(getEventListeners(window).beforeunload||[]).length+(window.onbeforeunload?1:0),title:document.title.slice(0,50)})" } }));
    const got = JSON.parse(await answer); line = `${got.leave ? "LISTENS for leaving" : "doesn't listen"} | "${got.title}"`; socket.close(); await fetch(`http://127.0.0.1:${at}/json/close/${target.id}`);
  } catch (error) { line = `no answer (${String(error.message ?? error).slice(0, 60)})`; }
  console.log(`ROW CHROME ${site.replace("https://", "").split("/")[0]} | ${line}`);
}
child.kill("SIGKILL"); process.exit(0);
