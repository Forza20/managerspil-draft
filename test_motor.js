const { Motor, Vinter } = require("./motor.js"), assert = require("assert"), d = require("./data/spillere.json");
const ids = new Set([...d.spillere.map(s => s.id), ...d.klubber.flatMap(k => ["g:" + k.id])]), kendt = i => ids.has(i), alle = [...ids];
const ting = new Map([...d.spillere, ...d.klubber.map(k => ({ id: "g:" + k.id, navn: k.navn, pos: "G" }))].map(x => [x.id, x])), pos = i => ting.get(i).pos;
const M = { ...Motor, fejl: (t, id, kendt) => Motor.fejl(t, id, kendt, Motor.status(t, pos)) };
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
    const p = Motor.taelPos(h.filter(v => v.plads === "trup").map(v => v.id), pos); assert(p.D >= 3 && p.D + p.M >= 7);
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
{ // vinterdraft: rækkefølge efter regelsættet, og tilfældige forløb holder trupperne lovlige
  const n = 3, rk = r => [0, 1, 2].map(i => Vinter.tur(r * n + i, w).m);
  const w = { managere: ["A", "B", "C"], stilling: [1, 0, 2], sidste: [2, 1, 0], valg: [] };
  assert.deepEqual([0, 1, 2, 3, 4, 5].map(rk), [[2, 0, 1], [1, 0, 2], [0, 1, 2], [2, 1, 0], [0, 1, 2], [2, 1, 0]]);
}
{ const u = { D: 5, M: 7, F: 5, G: 1 }, l = { D: d.spillere.filter(s => s.pos === "D"), M: d.spillere.filter(s => s.pos === "M"), F: d.spillere.filter(s => s.pos === "F"), G: [...ting.values()].filter(s => s.pos === "G") };
  for (let k = 0; k < 200; k++) {
    const w = { managere: ["A", "B", "C", "D"], stilling: [3, 1, 0, 2], sidste: [0, 1, 2, 3], valg: [], trupper: [0, 1, 2, 3].map(m => [...Object.entries(u).flatMap(([p, c]) => l[p].slice(m * c, m * c + c).map(x => ({ ...x, tribune: false }))), { ...l.F[100 + m], tribune: true }]) };
    const info = i => ting.get(i), start = w.trupper.flat().map(x => x.id);
    while (!Vinter.faerdig(w)) {
      const st = Vinter.status(w, info);
      if (Math.random() < .2) { w.valg.push({ art: "pas" }); continue; }
      const ind = Math.random() < .3 ? start[Math.random() * start.length | 0] : alle[Math.random() * alle.length | 0], ud = st.h[st.m][Math.random() * 19 | 0].id;
      if (!Vinter.fejl(st, ind, kendt) && !Vinter.fejlUd(st, info(ind), ud)) w.valg.push({ art: "valg", ind, ud });
    }
    const h = Vinter.trupper(w, info); assert.equal(new Set(h.flat().map(x => x.id)).size, 76);
    for (const x of h) { const p = Motor.taelPos(x.filter(y => !y.tribune), y => y.pos); assert(x.length === 19 && p.G >= 1 && p.D >= 3 && p.D + p.M >= 7 && x.filter(y => y.tribune).length === 1 && x.find(y => y.tribune).pos !== "G"); }
  }
}
console.log("ok: 200 vinterdrafts, 20 hele drafts med 11 managere og regelbrud");
