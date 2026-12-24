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
  // Hvad den, der har tur, har og mangler
  function status(t) {
    const h = hold(t, tur(t.valg.length, t.managere.length).m);
    return { antal: h.length, gk: h.some(v => gk(v.id)), taget: new Set(t.valg.map(v => v.id)), slut: faerdig(t) };
  }
  // Returnerer null, hvis valget er lovligt, ellers grunden. st kan genbruges, når mange valg tjekkes på én gang.
  function fejl(t, id, kendt, st = status(t)) {
    if (st.slut) return "Draften er slut";
    if (!kendt(id)) return "Ukendt valg";
    if (st.taget.has(id)) return gk(id) ? "Målmanden er taget" : "Spilleren er taget";
    if (st.antal === 18 && gk(id)) return "Tribunepladsen er til en spiller";
    if (st.antal === 17 && !st.gk && !gk(id)) return "Du mangler en målmand, og den skal være blandt de første 18";
    return null;
  }
  return { RUNDER, tur, antal, faerdig, hold, status, fejl };
})();
if (typeof module !== "undefined") module.exports = Motor;
