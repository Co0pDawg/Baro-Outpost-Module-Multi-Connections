"""List side-link candidates in a campaign save's player-owned outposts.

Read only: works on the .save file in memory and never writes it. Prints each
player outpost's modules, the geometry of every parent link (the ones the game
already connects), the pairs the mod would connect (CANDIDATE) and the facing
pairs it would not, with the reason (NEAR MISS).

It applies the mod's rules where the save holds the data: unused gaps on a
module's edge only (exactly one of the module's own hulls touches the gap), the
two doorways facing each other, hull-to-hull distance over 32 px and at most
max_distance, doorway centres at most 4 px apart across the passage, no other
hull in the corridor (module hulls, parent-link hallway hulls and other side
hallway hulls; a side hallway touching either doorway is the pair's own), each
doorway in one pair at most.

It cannot apply what the save does not hold: a door's UseBetweenOutpostModules
(item prefab), a module's nomulticonnect flag (module file) and the docking
port check (DockingPort component, item prefab). So it may list a pair the mod
skips, never the reverse.

Usage: python -I tools/outpost_pairs.py "<path>/<campaign>.save" [max_distance]
"""

import gzip
import struct
import sys
import xml.etree.ElementTree as ET

MIN_HULL_DISTANCE = 32  # vanilla MinTwoDoorHallwayLength
MAX_MISALIGN = 4
NEAR_MISALIGN = 64
SPACING_MARGIN = 128  # doorway centres at most max_distance + this apart, along the passage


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


def contains(r, x, y):
    return r[0] <= x <= r[2] and r[1] <= y <= r[3]


def overlaps(a, b):
    return b[0] < a[2] and a[0] < b[2] and b[1] < a[3] and a[1] < b[3]


def probes(g, horizontal):
    """Where Gap.FindHulls looks for the gap's hulls: 1 px past each end."""
    if horizontal:
        return [(g[0] - 1, (g[1] + g[3]) / 2), (g[2] + 1, (g[1] + g[3]) / 2)]
    return [((g[0] + g[2]) / 2, g[3] + 1), ((g[0] + g[2]) / 2, g[1] - 1)]


def ids(text):
    return [int(entity_id) for entity_id in filter(None, (text or "").split(","))]


def analyse(outpost, label, max_distance):
    modules = outpost.findall("PlacedModule")
    owner, parent_hallway, used, names = {}, set(), set(), {}
    for m in modules:
        index = int(m.get("Index"))
        names[index] = m.get("SubmarineInfo")
        for entity_id in ids(m.get("EntityIds")):
            owner[entity_id] = index
        parent_hallway |= set(ids(m.get("HallwayEntityIds")))
        used |= {int(m.get("ThisGapId") or 0), int(m.get("PreviousGapId") or 0)}

    gaps, hulls, door_of = {}, {}, {}
    for e in outpost:
        entity_id = int(e.get("ID") or 0)
        if e.tag == "Gap":
            gaps[entity_id] = (rect(e.get("rect")), e.get("horizontal", "").lower() == "true",
                               e.get("IsDisabled", "").lower() == "true")
        elif e.tag == "Hull":
            hulls[entity_id] = rect(e.get("rect"))
        elif e.tag == "Item" and e.find("Door") is not None:
            for linked in ids(e.get("linked")):
                door_of[linked] = entity_id
    side_hulls = {h for h in hulls if h not in owner and h not in parent_hallway}
    side_gaps = [g for g in gaps if g not in owner and g not in parent_hallway and not gaps[g][2]]

    def own_hulls(gap_id):
        """The gap's own module's hulls that touch it, nearest the gap's centre first."""
        g = gaps[gap_id][0]
        gx, gy = centre(g)
        found = [h for h, r in hulls.items() if owner.get(h) == owner[gap_id] and touches(g, r, 3)]
        return sorted(found, key=lambda h: (centre(hulls[h])[0] - gx) ** 2 + (centre(hulls[h])[1] - gy) ** 2)

    def side_hulls_at(gap_id):
        g, horizontal, _ = gaps[gap_id]
        return {h for h in side_hulls for x, y in probes(g, horizontal) if contains(hulls[h], x, y)}

    def hallway_of(start):
        """start plus every side hull joined to it through an enabled side gap: one hallway."""
        result, changed = set(start), True
        while changed:
            changed = False
            for g in side_gaps:
                linked = side_hulls_at(g)
                if len(linked) == 2 and len(linked & result) == 1:
                    result |= linked
                    changed = True
        return result

    def measure(x, y):
        """A facing pair (a = left or bottom doorway), or None."""
        horizontal = gaps[x][1]
        axis = 0 if horizontal else 1
        a, b = sorted([x, y], key=lambda gap_id: centre(gaps[gap_id][0])[axis])
        ha, hb = hulls[doorway[a]], hulls[doorway[b]]
        ca, cb = centre(gaps[a][0]), centre(gaps[b][0])
        if not (ca[axis] > centre(ha)[axis] and cb[axis] < centre(hb)[axis]):
            return None
        distance = hb[0] - ha[2] if horizontal else hb[1] - ha[3]
        offset = cb[1 - axis] - ca[1 - axis]
        return {"a": a, "b": b, "horizontal": horizontal, "distance": distance, "offset": offset,
                "misalign": abs(offset), "spacing": cb[axis] - ca[axis]}

    def corridor(pair):
        ra, rb = gaps[pair["a"]][0], gaps[pair["b"]][0]
        if pair["horizontal"]:
            l, r, b, t = min(ra[2], rb[0]), max(ra[2], rb[0]), max(ra[1], rb[1]), min(ra[3], rb[3])
        else:
            b, t, l, r = min(ra[3], rb[1]), max(ra[3], rb[1]), max(ra[0], rb[0]), min(ra[2], rb[2])
        l, b, r, t = l + 2, b + 2, r - 2, t - 2
        return None if l >= r or b >= t else (l, b, r, t)

    def blocked(pair, own_hallway):
        c = pair["corridor"]
        if c is None:
            return False
        own = {doorway[pair["a"]], doorway[pair["b"]]} | own_hallway
        return any(h not in own and overlaps(c, r) for h, r in hulls.items())

    def reasons(pair):
        found = []
        if pair["misalign"] > MAX_MISALIGN:
            if pair["horizontal"]:
                direction = "down" if pair["offset"] > 0 else "up"
            else:
                direction = "left" if pair["offset"] > 0 else "right"
            m = pair["misalign"]
            found.append(f"offset {m:.0f} px: move {names[owner[pair['b']]]} {m:.0f} px {direction}")
        if pair["distance"] <= MIN_HULL_DISTANCE:
            needed = MIN_HULL_DISTANCE + 1 - pair["distance"]
            found.append(f"too close ({pair['distance']:.0f} px, needs > {MIN_HULL_DISTANCE}): move "
                         f"{names[owner[pair['b']]]} {needed:.0f} px {'right' if pair['horizontal'] else 'up'}")
        return found

    def describe(pair, with_offset=True):
        """with_offset=False for a NEAR MISS line, whose reason states any offset itself."""
        def end(gap_id):
            return f"{names[owner[gap_id]]}(m{owner[gap_id]}) gap {gap_id} door {door_of.get(gap_id)}"
        text = (f"{'left-right' if pair['horizontal'] else 'up-down'} {end(pair['a'])} <-> {end(pair['b'])}: "
                f"hull distance {pair['distance']:.0f} px")
        return text + (f", offset {pair['misalign']:.0f} px" if with_offset else "")

    print(f"== {label}: {len(modules)} modules, {len(gaps)} gaps, {len(hulls)} hulls, "
          f"{len(side_hulls)} side hallway hulls")
    for m in modules:
        print(f"  module {m.get('Index'):>2} {m.get('SubmarineInfo')} parent={m.get('PreviousModuleIndex', '-')}")
    for m in modules:
        a, b = int(m.get("ThisGapId") or 0), int(m.get("PreviousGapId") or 0)
        if a in gaps and b in gaps and own_hulls(a) and own_hulls(b):
            horizontal = gaps[a][1]
            axis = 0 if horizontal else 1
            (ca, ha), (cb, hb) = sorted([(centre(gaps[g][0]), hulls[own_hulls(g)[0]]) for g in (a, b)],
                                        key=lambda pair: pair[0][axis])
            distance = hb[0] - ha[2] if horizontal else hb[1] - ha[3]
            print(f"  parent link m{m.get('Index')}: gaps {a}/{b} horizontal={horizontal} "
                  f"hull distance={distance:.0f} misalign={abs(cb[1 - axis] - ca[1 - axis]):.0f} "
                  f"hallway={bool(m.get('HallwayEntityIds'))}")

    # Unused doorways on a module's edge, with the own hull nearest each.
    doorway = {}
    for g in gaps:
        if g in owner and g not in used:
            own = own_hulls(g)
            if len(own) == 1:
                doorway[g] = own[0]
    unused = sorted(doorway)

    candidates, near = [], []
    for i, x in enumerate(unused):
        for y in unused[i + 1:]:
            if owner[x] == owner[y] or gaps[x][1] != gaps[y][1]:
                continue
            pair = measure(x, y)
            if pair is None or pair["distance"] > max_distance or pair["misalign"] > NEAR_MISALIGN:
                continue
            at_a, at_b = side_hulls_at(pair["a"]), side_hulls_at(pair["b"])
            hall_a = hallway_of(at_a)
            pair["hallway"] = hallway_of(hall_a) if hall_a & at_b else None
            pair["orphan"] = None
            if pair["hallway"] is None and (at_a or at_b):
                pair["orphan"] = pair["a"] if at_a else pair["b"]
            pair["corridor"] = corridor(pair)
            why = reasons(pair)
            if blocked(pair, pair["hallway"] or hallway_of(at_a | at_b)):
                why.append("corridor blocked")
            if why:
                pair["reason"] = "; ".join(why)
                near.append(pair)
            elif pair["spacing"] <= max_distance + SPACING_MARGIN:
                candidates.append(pair)

    def rank(pair):
        return 0 if pair["hallway"] else 1 if pair["orphan"] else 2

    candidates.sort(key=lambda p: (rank(p), p["distance"] + p["misalign"], p["a"]))
    taken, accepted = set(), []
    for pair in candidates:
        if pair["a"] in taken or pair["b"] in taken:
            continue
        c = pair["corridor"]
        if c is not None and any(o["corridor"] is not None and overlaps(c, o["corridor"]) for o in accepted):
            pair["reason"] = "corridor blocked"
            near.append(pair)
            continue
        taken |= {pair["a"], pair["b"]}
        accepted.append(pair)

    for pair in accepted:
        note = ""
        if pair["hallway"]:
            note = " [hallway present]"
        elif pair["orphan"]:
            note = f" [orphan hallway at gap {pair['orphan']}]"
        print(f"  CANDIDATE {describe(pair)}{note}")
    # A near miss on a doorway already in an accepted pair would give stale advice: not listed.
    for pair in near:
        if pair["a"] not in taken and pair["b"] not in taken:
            print(f"  NEAR MISS {describe(pair, with_offset=False)}: {pair['reason']}")
    if not accepted and not any(p["a"] not in taken and p["b"] not in taken for p in near):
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
