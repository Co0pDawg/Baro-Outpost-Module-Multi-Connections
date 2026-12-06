"""List side-link candidates in a campaign save's player-owned outposts.

Read only: works on the .save file in memory and never writes it. Prints each
player outpost's modules, the geometry of every parent link (the ones the game
already connects), and every pair of unused gaps on different modules that face
each other, with the hull-to-hull distance and the misalignment.

Usage: python -I tools/outpost_pairs.py "<path>/<campaign>.save" [max_distance]
"""

import gzip
import struct
import sys
import xml.etree.ElementTree as ET


def read_save(path):
    """Return {file name: bytes} from a Barotrauma .save (gzip of name/length/bytes records)."""
    data = gzip.open(path).read()
    files, i = {}, 0
    while i < len(data):
        (name_len,) = struct.unpack_from("<i", data, i)
        i += 4
        name = data[i:i + name_len * 2].decode("utf-16-le")
        i += name_len * 2
        (size,) = struct.unpack_from("<i", data, i)
        i += 4
        files[name] = data[i:i + size]
        i += size
    return files


def rect(text):
    """Barotrauma rect "x,y,w,h" (y is the top edge, y up) -> (left, bottom, right, top)."""
    x, y, w, h = map(float, text.split(","))
    return (x, y - h, x + w, y)


def centre(r):
    return ((r[0] + r[2]) / 2, (r[1] + r[3]) / 2)


def touches(a, b, slack):
    return a[0] - slack <= b[2] and b[0] - slack <= a[2] and a[1] - slack <= b[3] and b[1] - slack <= a[3]


def analyse(outpost, label, max_distance):
    modules = outpost.findall("PlacedModule")
    owner, used = {}, set()
    for m in modules:
        for entity_id in filter(None, m.get("EntityIds", "").split(",")):
            owner[int(entity_id)] = int(m.get("Index"))
        used |= {int(m.get("ThisGapId") or 0), int(m.get("PreviousGapId") or 0)}

    gaps, hulls, door_of = {}, {}, {}
    for e in outpost:
        entity_id = int(e.get("ID") or 0)
        if e.tag == "Gap":
            gaps[entity_id] = (rect(e.get("rect")), e.get("horizontal", "").lower() == "true")
        elif e.tag == "Hull":
            hulls[entity_id] = rect(e.get("rect"))
        elif e.tag == "Item" and e.find("Door") is not None:
            for linked in filter(None, (e.get("linked") or "").split(",")):
                door_of[int(linked)] = entity_id

    def own_hull(gap_id):
        """The hull of the gap's own module that touches the gap and is nearest its centre."""
        g = gaps[gap_id][0]
        gx, gy = centre(g)
        best, best_d = None, None
        for hull_id, r in hulls.items():
            if owner.get(hull_id) != owner.get(gap_id) or not touches(g, r, 3):
                continue
            hx, hy = centre(r)
            d = (hx - gx) ** 2 + (hy - gy) ** 2
            if best_d is None or d < best_d:
                best, best_d = r, d
        return best

    def geometry(a, b):
        """(hull-to-hull distance, misalignment, faces, spacing) for two gaps of the same orientation.
        faces: each doorway sits on the side of its own hull that points at the other doorway."""
        ra, horizontal = gaps[a]
        rb = gaps[b][0]
        ca, cb = centre(ra), centre(rb)
        ha, hb = own_hull(a), own_hull(b)
        if ha is None or hb is None:
            return None, None, False, None
        axis = 0 if horizontal else 1  # passage runs left-right, or up-down
        (c1, h1), (c2, h2) = sorted([(ca, ha), (cb, hb)], key=lambda pair: pair[0][axis])
        faces = c1[axis] > centre(h1)[axis] and c2[axis] < centre(h2)[axis]
        spacing = c2[axis] - c1[axis]
        if horizontal:
            return h2[0] - h1[2], abs(ca[1] - cb[1]), faces, spacing
        return h2[1] - h1[3], abs(ca[0] - cb[0]), faces, spacing

    def corridor_blocked(a, b, horizontal, own_a, own_b):
        """Another hull (any module's, or a parent-link hallway's) lies between the two doorways."""
        (c1, r1), (c2, r2) = sorted([(centre(gaps[a][0]), gaps[a][0]), (centre(gaps[b][0]), gaps[b][0])],
                                    key=lambda pair: pair[0][0 if horizontal else 1])
        if horizontal:
            l, r, b_, t = r1[2], r2[0], max(r1[1], r2[1]), min(r1[3], r2[3])
        else:
            b_, t, l, r = r1[3], r2[1], max(r1[0], r2[0]), min(r1[2], r2[2])
        l, b_, r, t = min(l, r) + 2, min(b_, t) + 2, max(l, r) - 2, max(b_, t) - 2
        if l >= r or b_ >= t:
            return False
        return any(h not in (own_a, own_b) and h[0] < r and l < h[2] and h[1] < t and b_ < h[3]
                   for h in hulls.values())

    def size(g):
        r, horizontal = gaps[g]
        return (r[3] - r[1]) if horizontal else (r[2] - r[0])

    print(f"== {label}: {len(modules)} modules, {len(gaps)} gaps, {len(hulls)} hulls")
    for m in modules:
        print(f"  module {m.get('Index'):>2} {m.get('SubmarineInfo')} parent={m.get('PreviousModuleIndex', '-')}")
    for m in modules:
        a, b = int(m.get("ThisGapId") or 0), int(m.get("PreviousGapId") or 0)
        if a in gaps and b in gaps:
            dist, misalign, _, _ = geometry(a, b)
            print(f"  parent link m{m.get('Index')}: gaps {a}/{b} horizontal={gaps[a][1]} "
                  f"hull distance={dist} misalign={misalign} hallway={bool(m.get('HallwayEntityIds'))}")
    unused = sorted(g for g in gaps if g not in used and g in owner)
    found = 0
    for i, a in enumerate(unused):
        for b in unused[i + 1:]:
            if owner[a] == owner[b] or gaps[a][1] != gaps[b][1]:
                continue
            dist, misalign, faces, spacing = geometry(a, b)
            if (dist is None or not faces or spacing > max_distance + 128 or dist < -1 or dist > max_distance
                    or misalign > 0.25 * min(size(a), size(b))
                    or corridor_blocked(a, b, gaps[a][1], own_hull(a), own_hull(b))):
                continue
            found += 1
            print(f"  CANDIDATE gaps {a}(m{owner[a]}, door {door_of.get(a)}) / {b}(m{owner[b]}, door {door_of.get(b)}) "
                  f"horizontal={gaps[a][1]} hull distance={dist} misalign={misalign}")
    if not found:
        print("  no candidates")


def main():
    if len(sys.argv) < 2:
        sys.exit(__doc__)
    max_distance = float(sys.argv[2]) if len(sys.argv) > 2 else 600
    files = read_save(sys.argv[1])
    root = ET.fromstring(files["gamesession.xml"])
    for data in root.iter("PersistentOutpostData"):
        if data.get("IsPlayerOwned") == "True" and data.find("Outpost") is not None:
            analyse(data.find("Outpost"), data.get("OriginalLocationType"), max_distance)


if __name__ == "__main__":
    main()
