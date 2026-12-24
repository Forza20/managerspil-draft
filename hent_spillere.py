"""Henter spillerlisten til draften fra ESPN og gemmer data/spillere.json.

Brug: python3 hent_spillere.py
Danmark, Skotland, Portugal og Tyrkiet: kun de faste hold fra regelsættet plus hold,
der har kampe i de europæiske turneringer i sæsonen. Resten: alle hold i rækken.
"""
import json, re, time, unicodedata, urllib.request
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

BASE = "https://site.api.espn.com/apis/site/v2/sports/soccer"
ALLE = {"eng.1": "England", "ger.1": "Tyskland", "ned.1": "Holland", "fra.1": "Frankrig", "ita.1": "Italien", "esp.1": "Spanien"}
KUN_EUROPA = {"den.1": "Danmark", "sco.1": "Skotland", "por.1": "Portugal", "tur.1": "Tyrkiet"}
EUROPA = ["uefa.champions", "uefa.europa", "uefa.europa.conf"]
FASTE = ["kobenhavn", "copenhagen", "brondby", "midtjylland", "fc porto", "benfica", "sporting cp", "galatasaray",
         "fenerbahce", "besiktas", "trabzonspor", "rangers", "celtic"]


def norm(s):
    s = s.lower().replace("ø", "o").replace("æ", "ae").replace("å", "a").replace("ı", "i")
    return re.sub(r"\s+", " ", "".join(c for c in unicodedata.normalize("NFKD", s) if not unicodedata.combining(c)))


def get(sti):
    for forsoeg in range(4):
        try:
            req = urllib.request.Request(f"{BASE}/{sti}", headers={"User-Agent": "managerspil/1.0"})
            with urllib.request.urlopen(req, timeout=30) as r:
                return json.load(r)
        except Exception as e:
            fejl = e
            time.sleep(1 + forsoeg)
    raise RuntimeError(f"{sti}: {fejl}")


def hold(kode):
    return [t["team"] for t in get(f"{kode}/teams?limit=200")["sports"][0]["leagues"][0]["teams"]]


def main():
    i_europa = {t["id"] for k in EUROPA for t in hold(k)}
    jobs = []
    for kode, land in {**ALLE, **KUN_EUROPA}.items():
        for t in hold(kode):
            fast = any(f in norm(t["displayName"]) for f in FASTE)
            if kode in ALLE or t["id"] in i_europa or fast:
                jobs.append((kode, land, t["id"], t["displayName"]))

    def trup(job):
        kode, land, tid, navn = job
        return job, get(f"{kode}/teams/{tid}/roster").get("athletes", [])

    klubber, spillere, set_ = [], [], set()
    with ThreadPoolExecutor(6) as ex:
        for (kode, land, tid, navn), ath in ex.map(trup, jobs):
            klubber.append({"id": f"k{tid}", "navn": navn, "land": land})
            for a in ath:
                pos = (a.get("position") or {}).get("abbreviation", "")
                if pos not in ("D", "M", "F") or a["id"] in set_:  # GK vælges som hold; ukendt position kan være en målmand
                    continue
                set_.add(a["id"])
                spillere.append({"id": f"s{a['id']}", "navn": a["displayName"], "klub": f"k{tid}", "pos": pos})
            if not ath:
                print("ingen trup:", land, navn)
    ud = Path(__file__).parent / "data/spillere.json"
    ud.write_text(json.dumps({"hentet": time.strftime("%Y-%m-%d"), "klubber": klubber, "spillere": spillere},
                             ensure_ascii=False, separators=(",", ":")), encoding="utf-8")
    print(len(klubber), "klubber,", len(spillere), "spillere")


if __name__ == "__main__":
    main()
