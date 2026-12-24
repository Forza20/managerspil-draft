const M = require("./motor.js"), assert = require("assert"), d = require("./data/spillere.json");
const ids = new Set([...d.spillere.map(s => s.id), ...d.klubber.flatMap(k => ["g:" + k.id])]), kendt = i => ids.has(i), alle = [...ids];
// snake: 1..11, 11..1, 1..11
assert.deepEqual([0, 10, 11, 21, 22].map(i => M.tur(i, 11).m), [0, 10, 10, 0, 0]);
for (let k = 0; k < 20; k++) {
  const t = { managere: Array.from({ length: 11 }, (_, i) => "M" + i), valg: [] };
  while (!M.faerdig(t)) {
    let id; do id = alle[Math.random() * alle.length | 0]; while (M.fejl(t, id, kendt));
    t.valg.push({ id });
  }
  assert.equal(t.valg.length, 209);
  assert.equal(new Set(t.valg.map(v => v.id)).size, 209);
  for (let m = 0; m < 11; m++) {
    const h = M.hold(t, m), a = p => h.filter(v => v.id.startsWith(p)).length;
    assert.equal(h.length, 19); assert(a("g:") >= 1);
    const tri = h.filter(v => v.plads === "tribune"); assert(tri.length === 1 && tri[0].id[0] === "s");
  }
  assert(M.fejl(t, alle[0], kendt));
}
{ // én deltager alene
  const t = { managere: ["A"], valg: [] };
  while (!M.faerdig(t)) { let id; do id = alle[Math.random() * alle.length | 0]; while (M.fejl(t, id, kendt)); t.valg.push({ id }); }
  assert.equal(M.hold(t, 0).length, 19);
}
const s = d.spillere, t = { managere: ["A", "B"], valg: [{ id: s[0].id }] };
assert(M.fejl(t, s[0].id, kendt)); assert(M.fejl(t, "m:" + d.klubber[0].id, kendt)); assert(!M.fejl(t, "g:" + d.klubber[0].id, kendt)); assert(d.spillere.every(s => "DMF".includes(s.pos))); assert(M.fejl(t, "x", kendt)); assert(!M.fejl(t, s[1].id, kendt));
console.log("ok: 20 hele drafts med 11 managere og regelbrud");
