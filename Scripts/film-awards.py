#!/usr/bin/env python3
"""Refresh RivuletCore/Catalog/FilmAwards.json, the films that won an Oscar, a César or a main prize at Cannes.

    python3 Scripts/film-awards.py

Run it once the year's ceremonies are over. The data is Wikidata's (CC0): an award is recorded on the
film, or on the person with the film it was for. Films carry their IMDb and TMDB ids, as servers do.
"""
import json
import time
import urllib.parse
import urllib.request
from concurrent.futures import ThreadPoolExecutor

PATH = "RivuletCore/Catalog/FilmAwards.json"
# Every award of the first two ceremonies; at Cannes, the official jury's prizes, Un Certain Regard and the Caméra d'Or.
AWARDS = {
    "oscar": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q19020 .",
    "cesar": "?award wdt:P31|wdt:P279|wdt:P361 wd:Q174389 .",
    "cannes": "VALUES ?award { wd:Q179808 wd:Q844804 wd:Q164200 wd:Q510175 wd:Q978420 wd:Q840286 wd:Q586140 wd:Q17354954 wd:Q775091 }",
}
QUERY = """SELECT DISTINCT ?film ?imdb ?tmdb WHERE {
  { SELECT DISTINCT ?award WHERE { %s } }
  { ?film wdt:P166 ?award } UNION { ?won ps:P166 ?award ; pq:P1686 ?film }
  ?film wdt:P345 ?imdb . FILTER(STRSTARTS(?imdb, "tt"))
  OPTIONAL { ?film wdt:P4947 ?tmdb }
}"""


def films(awards):
    url = "https://query.wikidata.org/sparql?format=json&query=" + urllib.parse.quote(QUERY % awards)
    request = urllib.request.Request(url, headers={"User-Agent": "film-awards-list/1.0"})
    for attempt in range(3):
        try:
            with urllib.request.urlopen(request, timeout=60) as reply:
                rows = json.load(reply)["results"]["bindings"]
            return {"imdb": sorted({row["imdb"]["value"] for row in rows}),
                    "tmdb": sorted({row["tmdb"]["value"] for row in rows if "tmdb" in row}, key=int)}
        except OSError:
            if attempt == 2:
                raise
            time.sleep(5)


with ThreadPoolExecutor() as pool:
    found = dict(zip(AWARDS, pool.map(films, AWARDS.values())))
for name, ids in found.items():
    print(name, len(ids["imdb"]), "films,", len(ids["tmdb"]), "TMDB ids")
    if len(ids["imdb"]) < 150:
        raise SystemExit("Too few films, nothing was written")
with open(PATH, "w") as f:
    json.dump(found, f, separators=(",", ":"))
    f.write("\n")
