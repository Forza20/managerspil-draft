// Draftens regler. Bruges af siden og af test_motor.js. Serveren håndhæver de samme regler i database.sql.
// tilstand: {managere:[navn], valg:[{id}]}
// Hver manager foretager 20 valg i alt: 18 til truppen (spillere og mindst ét GK-hold), én klub som manager
// i en hvilken som helst runde, og en spiller på tribunen (det 19. valg, der ikke er en manager).
const Motor = (() => {
  const RUNDER = 20;
  // Valg nr. i (fra 0): runde og hvem der har tur. Ulige runder 1..n, lige runder n..1.
  function tur(i, n) {
    const runde = Math.floor(i / n) + 1, plads = i % n;
    return { runde, m: runde % 2 ? plads : n - 1 - plads };
  }
  const antal = t => t.managere.length * RUNDER;
  const faerdig = t => t.valg.length >= antal(t);
  // Et valg har id: "s<id>" spiller, "g:<klub>" GK-hold, "m:<klub>" manager (klub)
  const art = id => id.startsWith("g:") ? "gk" : id.startsWith("m:") ? "klub" : "spiller";
  function hold(t, m) {
    let andre = 0;
    return t.valg.map((v, i) => ({ ...v, i, ...tur(i, t.managere.length) })).filter(v => v.m === m)
      .map(v => ({ ...v, plads: art(v.id) === "klub" ? "manager" : ++andre > 18 ? "tribune" : "trup" }));
  }
  // Hvad den, der har tur, har og mangler
  function status(t) {
    const h = hold(t, tur(t.valg.length, t.managere.length).m);
    return { andre: h.filter(v => art(v.id) !== "klub").length, klub: h.some(v => art(v.id) === "klub"), gk: h.some(v => art(v.id) === "gk"), taget: new Set(t.valg.map(v => v.id)), slut: faerdig(t) };
  }
  // Returnerer null, hvis valget er lovligt, ellers grunden. st kan genbruges, når mange valg tjekkes på én gang.
  function fejl(t, id, kendt, st = status(t)) {
    if (st.slut) return "Draften er slut";
    if (!kendt(id)) return "Ukendt valg";
    const a = art(id);
    if (st.taget.has(id)) return a === "gk" ? "GK-holdet er taget" : a === "klub" ? "Klubben er taget som manager" : "Spilleren er taget";
    if (a === "klub") return st.klub ? "Du har allerede en manager" : null;
    if (st.andre >= 19) return "Du mangler en manager";
    if (st.andre === 18 && a === "gk") return "Tribunepladsen er til en spiller";
    if (st.andre === 17 && !st.gk && a !== "gk") return "Du mangler et GK-hold, og det skal være blandt de første 18";
    return null;
  }
  return { RUNDER, tur, antal, faerdig, hold, status, fejl };
})();
if (typeof module !== "undefined") module.exports = Motor;
