// Draftens regler. Bruges af siden og af test_motor.js. Serveren håndhæver de samme regler i database.sql.
// tilstand: {managere:[navn], valg:[{id}]}
// Hver deltager foretager 19 valg i alt: 18 til truppen (spillere og mindst ét GK-hold) og til sidst en spiller på tribunen.
// GK vælges som en klub, aldrig som en bestemt målmand.
const Motor = (() => {
  const RUNDER = 19;
  // Valg nr. i (fra 0): runde og hvem der har tur. Ulige runder 1..n, lige runder n..1.
  function tur(i, n) {
    const runde = Math.floor(i / n) + 1, plads = i % n;
    return { runde, m: runde % 2 ? plads : n - 1 - plads };
  }
  const antal = t => t.managere.length * RUNDER;
  const faerdig = t => t.valg.length >= antal(t);
  // Et valg har id: "s<id>" spiller eller "g:<klub>" GK-hold
  const gk = id => id.startsWith("g:");
  function hold(t, m) {
    return t.valg.map((v, i) => ({ ...v, i, ...tur(i, t.managere.length) })).filter(v => v.m === m)
      .map(v => ({ ...v, plads: v.runde === RUNDER ? "tribune" : "trup" }));
  }
  // De 18 skal kunne stille et hold: mindst 1 målmand, 3 forsvarsspillere og højst 3 angribere.
  // pos(id) giver "G", "D", "M" eller "F". Returnerer, hvor mange valg der er bundet af kravene.
  const mangler = p => Math.max(0, 1 - p.G) + Math.max(0, 3 - p.D, 7 - p.D - p.M);
  const taelPos = (ids, pos) => { const p = { G: 0, D: 0, M: 0, F: 0 }; for (const i of ids) p[pos(i)]++; return p; };
  // Hvad den, der har tur, har og mangler
  function status(t, pos) {
    const h = hold(t, tur(t.valg.length, t.managere.length).m);
    return { antal: h.length, p: taelPos(h.map(v => v.id), pos), pos, taget: new Set(t.valg.map(v => v.id)), slut: faerdig(t) };
  }
  // Returnerer null, hvis valget er lovligt, ellers grunden. st kan genbruges, når mange valg tjekkes på én gang.
  function fejl(t, id, kendt, st) {
    if (st.slut) return "Draften er slut";
    if (!kendt(id)) return "Ukendt valg";
    if (st.taget.has(id)) return gk(id) ? "Målmanden er taget" : "Spilleren er taget";
    if (st.antal === 18 && gk(id)) return "Tribunepladsen er til en spiller";
    if (st.antal < 18) {
      const p = { ...st.p }; p[st.pos(id)]++;
      if (mangler(p) > 17 - st.antal) return !p.G ? "Du mangler en målmand, og den skal være blandt de første 18"
        : p.D < 3 ? "Resten af truppen skal være forsvarsspillere, så du har mindst tre" : "Resten af truppen skal være forsvars- eller midtbanespillere, så du kan stille et hold";
    }
    return null;
  }
  return { RUNDER, tur, antal, faerdig, hold, status, fejl, taelPos };
})();

// Vinterdraften: 6 runder, hvor man vælger en ny spiller og afgiver en, eller melder pas.
// tilstand: {managere:[navn], stilling:[manager nr., bedste først], sidste:[samme for sidste sæson], trupper:[[{id,navn,klub,pos,tribune}]], valg:[{art,ind,ud}]}
const Vinter = (() => {
  const RUNDER = 6;
  const vendt = l => [...l].reverse();
  // Runde 1: sidste i stillingen først. Runde 2: førende først. Runde 3 og 5: sommerdraftens rækkefølge bagfra. Runde 4 og 6: forfra.
  const orden = (t, runde) => runde === 1 ? vendt(t.stilling) : runde === 2 ? t.stilling : runde % 2 ? vendt(t.sidste) : t.sidste;
  function tur(i, t) { const n = t.managere.length, runde = Math.floor(i / n) + 1; return { runde, m: orden(t, runde)[i % n] }; }
  const antal = t => t.managere.length * RUNDER;
  const faerdig = t => t.valg.length >= antal(t);
  // Trupperne lige nu. info(id) slår navn, klub og position op for nye spillere. Den nye overtager pladsen, også på tribunen.
  function trupper(t, info) {
    const h = t.trupper.map(l => l.map(x => ({ ...x })));
    t.valg.forEach((v, i) => {
      if (v.art !== "valg") return;
      const m = tur(i, t).m, j = h[m].findIndex(x => x.id === v.ud);
      h[m][j] = { ...info(v.ind), tribune: h[m][j].tribune, ny: true };
    });
    return h;
  }
  const stoppet = (t, m) => t.valg.some((v, i) => v.art === "stop" && tur(i, t).m === m);
  function status(t, info) {
    const slut = faerdig(t), m = slut ? -1 : tur(t.valg.length, t).m, h = trupper(t, info);
    return { slut, m, h, taget: new Set(h.flat().map(x => x.id)), afgivet: new Set(t.valg.filter((v, i) => v.art === "valg" && tur(i, t).m === m).map(v => v.ud)) };
  }
  function fejl(st, id, kendt) {
    if (st.slut) return "Vinterdraften er slut";
    if (!kendt(id)) return "Ukendt valg";
    if (st.taget.has(id)) return id.startsWith("g:") ? "Målmanden er taget" : "Spilleren er taget";
    return st.afgivet.has(id) ? "Du har selv afgivet den spiller i denne draft" : null;
  }
  // Må den, der har tur, afgive ud, når ind er valgt?
  function fejlUd(st, ind, ud) {
    const h = st.h[st.m], u = h.find(x => x.id === ud);
    if (!u) return "Vælg en spiller fra din egen trup, som du afgiver";
    if (u.tribune) return ind.pos === "G" ? "Tribunepladsen er til en spiller" : null;
    const tael = l => { const p = Motor.taelPos(l.filter(x => !x.tribune), x => x.pos); return { G: p.G, D: p.D, DM: p.D + p.M }; };
    const foer = tael(h), efter = tael(h.map(x => x === u ? ind : x));
    if (efter.G < 1) return "Du skal have mindst én målmand i truppen";
    if (efter.D < Math.min(3, foer.D)) return "Du skal have mindst tre forsvarsspillere i truppen";
    if (efter.DM < Math.min(7, foer.DM)) return "Du skal have mindst syv forsvars- og midtbanespillere for at kunne stille et hold";
    return null;
  }
  return { RUNDER, orden, tur, antal, faerdig, trupper, stoppet, status, fejl, fejlUd };
})();
if (typeof module !== "undefined") module.exports = { Motor, Vinter };
