export function judge({ typed, closing, view, before, after, message, told }) {
  const checks = []; const check = (group, what, ok, saw, waits = false) => checks.push({ group, what, ok: Boolean(ok), saw, waits: Boolean(waits && !ok) });
  for (const one of typed) {
    check("typed", `${one.what} stays open`, one.open, one.open ? "open" : "CLOSED", one.waits);
    check("typed", `${one.what} keeps its text`, one.open && one.text === one.held, one.open ? (one.text === null ? "the page didn't report" : `"${one.text}"`) : "no tab", one.waits);
    check("typed", `${one.what} is still the same page`, one.open && one.same, one.open ? (one.same ? "same page" : "loaded again") : "no tab", one.waits);
  }
  for (const id of closing) check("closed", `${id} without typed text is closed`, before.includes(id) && !after.includes(id), after.includes(id) ? "STILL OPEN" : before.includes(id) ? "closed" : "wasn't there");
  check("view", "the tab in view stays", after.includes(view), after.includes(view) ? "open" : "CLOSED");
  const really = before.filter((id) => !after.includes(id)).length;
  if (message !== undefined) check("number", "the message has the number of tabs really closed", message === really, `the message says ${message ?? "nothing readable"}, closed ${really}`);
  check("told", "no page is told that it's being left", told === 0, `${told} told`, typed.some((one) => one.waits && !one.open));
  return checks;
}
export function verdict(checks, expect) {
  const failed = checks.filter((c) => !c.ok); const others = failed.filter((c) => c.group === "closed" || c.group === "view");
  if (expect === "fixed") {
    const waits = failed.filter((c) => c.waits).length; const wrong = failed.length - waits; const passed = checks.length - failed.length;
    if (wrong) return { ok: false, text: `NOT FIXED, ${wrong} of ${checks.length} checks failed${waits ? `, ${waits} more are expected until #14460` : ""}` };
    if (waits) return { ok: false, waits: true, text: `NOT COMPLETE, ${passed} of ${checks.length} checks passed, ${waits} are expected until #14460 and don't count as passed` };
    return { ok: true, text: `FIXED, all ${checks.length} checks passed` };
  }
  const lost = failed.filter((c) => c.group === "typed").length;
  if (others.length) return { ok: false, text: "a control failed, this pass proves nothing" };
  return lost ? { ok: true, text: `the known fault is seen, ${lost} checks on typed text failed as expected` } : { ok: false, text: "the known fault is NOT seen, so the test wouldn't notice a missing fix" };
}
