#!/usr/bin/env python3
"""Packs Natural Earth 1:50m country borders (public domain) into the
compact resource AsterCore bundles for offline country lookup.

    python3 scripts/make-countries.py ne_50m_admin_0_countries.geojson

Source: https://www.naturalearthdata.com (via github.com/nvkelso/natural-earth-vector).
Writes AsterCore/Sources/AsterCore/Resources/countries.json: one entry per
country with its ISO code, display name, bounding box and rings as flat
[lon, lat, lon, lat, ...] lists rounded to 0.001 degrees (about 100 m).
"""
import json
import os
import sys

# Display names that differ from Natural Earth's NAME, matched to the names
# Lightroom and Apple Photos use so "All sources" counts one country once.
NAME_OVERRIDES = {"US": "United States", "TR": "Türkiye", "CZ": "Czech Republic"}

def main(path):
    features = json.load(open(path))["features"]
    countries = []
    for feature in features:
        p = feature["properties"]
        iso = p["ISO_A2_EH"] if p["ISO_A2_EH"] != "-99" else p["ISO_A2"]
        if iso == "-99":
            iso = ""
        name = NAME_OVERRIDES.get(iso, p["NAME"])
        geometry = feature["geometry"]
        polygons = geometry["coordinates"] if geometry["type"] == "MultiPolygon" else [geometry["coordinates"]]
        rings = []
        lons, lats = [], []
        for polygon in polygons:
            shape = []
            for ring in polygon:
                flat = []
                for lon, lat in ring:
                    flat += [round(lon, 3), round(lat, 3)]
                    lons.append(lon)
                    lats.append(lat)
                shape.append(flat)
            rings.append(shape)
        countries.append({
            "iso": iso, "name": name,
            "bbox": [round(min(lons), 3), round(min(lats), 3), round(max(lons), 3), round(max(lats), 3)],
            "polygons": rings,
        })
    countries.sort(key=lambda c: c["name"])
    out = os.path.join(os.path.dirname(__file__), "..", "AsterCore", "Sources", "AsterCore", "Resources", "countries.json")
    os.makedirs(os.path.dirname(out), exist_ok=True)
    with open(out, "w", encoding="utf-8") as f:
        json.dump({"source": "Natural Earth 1:50m Admin 0 Countries, public domain", "countries": countries},
                  f, ensure_ascii=False, separators=(",", ":"))
    print(len(countries), "countries,", os.path.getsize(out), "bytes")

if __name__ == "__main__":
    main(sys.argv[1])
