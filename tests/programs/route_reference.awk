# route_reference.awk -- the reference matcher `std.route` is held to (docs/http.md section 5), written from the rules and not from the library: segments, `:name`, `*name`,
# `{name}` with a prefix or a suffix or neither; the most specific pattern that fits claims the path under every method (compared from the left, at the
# first segment whose kinds differ: a literal, then literal text beside a parameter, then a bare parameter, then a rest), and of the routes that rank
# with it, the first added with the method wins (tests/commands/http.sh). Two runs of it, with the same seed (a Park-Miller generator, small enough to be exact in an awk number):
#     awk -v mode=gen -v seed=N -f route_reference.awk       prints the script `tests/programs/route_driver.cho` reads: R (a route), Q (a query), A (the methods a 405 lists)
#     awk -v mode=check -v seed=N -v out=FILE -f route_reference.awk    makes the same script again and compares FILE (what the driver printed) with the reference, line by line
# `check` prints `ok queries=N matched=A wrong_method=B no_route=C allowed_root=D routes=R` or one line per difference (`DIFF ...`).

function below(n) { seed = (seed * 16807) % 2147483647; return seed % n }
function is_static(p) { return index(p, ":") == 0 && index(p, "*") == 0 && index(p, "{") == 0 }
# How specific a pattern segment is: 3 a literal, 2 literal text beside a `{name}`, 1 a bare parameter, 0 a rest.
function rank(seg) {
    if (substr(seg, 1, 1) == "*") return 0
    if (substr(seg, 1, 1) == ":") return 1
    if (index(seg, "{") == 0) return 3
    return (seg ~ /^\{[^{}]*\}$/) ? 1 : 2
}
# 1 if pattern A is the more specific, -1 if B is, 0 if neither: the first segment from the left whose ranks differ decides.
function spec(a, b,    na, nb, sa, sb, i, ra, rb) {
    na = split(substr(a, 2), sa, "/"); if (na == 0) { na = 1; sa[1] = "" }
    nb = split(substr(b, 2), sb, "/"); if (nb == 0) { nb = 1; sb[1] = "" }
    for (i = 1; i <= na && i <= nb; i++) { ra = rank(sa[i]); rb = rank(sb[i]); if (ra != rb) return ra > rb ? 1 : -1 }
    return 0
}
function fit(i, path) { return is_static(rp[i]) ? (rp[i] == path) : segs(rp[i], path) }
# The route whose pattern is the most specific of those that fit PATH under any method (the first added of equals), or 0.
function top(path,    i, t) {
    t = 0
    for (i = 1; i <= nr; i++) if (fit(i, path) && (t == 0 || spec(rp[i], rp[t]) > 0)) t = i
    return t
}

# Does PATTERN match PATH? The parameters (offsets into PATH) are left in PS, PE and NP.
function segs(pattern, path,    s, pn, pseg, on, oseg, off_s, off_e, at, i, seg, ob, cb, pre, suf) {
    NP = 0
    s = substr(pattern, 2)
    if (s == "") { pn = 1; pseg[1] = "" } else pn = split(s, pseg, "/")
    s = substr(path, 2)
    if (s == "") { on = 1; oseg[1] = "" } else on = split(s, oseg, "/")
    at = 1
    for (i = 1; i <= on; i++) { off_s[i] = at; off_e[i] = at + length(oseg[i]); at += length(oseg[i]) + 1 }
    for (i = 1; i <= pn; i++) {
        seg = pseg[i]
        if (i > on) return 0
        if (substr(seg, 1, 1) == "*") { NP++; PS[NP] = off_s[i]; PE[NP] = length(path); return 1 }
        if (substr(seg, 1, 1) == ":") {
            if (off_s[i] == off_e[i]) return 0
            NP++; PS[NP] = off_s[i]; PE[NP] = off_e[i]
        } else if (index(seg, "{") > 0) {
            ob = index(seg, "{"); cb = index(seg, "}")
            pre = substr(seg, 1, ob - 1); suf = substr(seg, cb + 1)
            if (length(oseg[i]) < length(pre) + length(suf) + 1) return 0
            if (substr(oseg[i], 1, length(pre)) != pre || substr(oseg[i], length(oseg[i]) - length(suf) + 1) != suf) return 0
            NP++; PS[NP] = off_s[i] + length(pre); PE[NP] = off_e[i] - length(suf)
        } else if (oseg[i] != seg) return 0
    }
    return on == pn
}

# The id the router must answer (-1 no route, -2 a route with another method), and the parameters in PS, PE, NP.
function find(method, path,    i, t) {
    NP = 0
    t = top(path)
    if (t == 0) return -1
    for (i = 1; i <= nr; i++) if (spec(rp[i], rp[t]) == 0 && rm[i] == method && fit(i, path)) { if (is_static(rp[i])) NP = 0; return rid[i] }
    NP = 0
    return -2
}

# Whether a route under METHOD fits PATH, though the path is claimed by a more specific pattern that lacks it.
function outranked(method, path,    i, t) {
    t = top(path)
    for (i = 1; i <= nr; i++) if (rm[i] == method && fit(i, path) && spec(rp[i], rp[t]) < 0) return 1
    return 0
}

# The methods of the routes `find` would try for PATH, once each, in order, joined by ", ".
function allowed(path,    i, t, list) {
    list = ""
    t = top(path)
    if (t == 0) return list
    for (i = 1; i <= nr; i++) if (spec(rp[i], rp[t]) == 0 && fit(i, path) && index("," list ",", "," rm[i] ",") == 0) list = (list == "" ? rm[i] : list ", " rm[i])
    return list
}

function build(    t, n, i, r, segstr, pattern, method, dup, j, lit, path, k) {
    split("GET POST PUT", METHODS, " ")
    split("a b users x1 files", LIT, " ")
    split("{p}:x v{p} {p}.j", PART, " ")
    split("7:x v2 a.j :x v .j v.j", QPART, " ")
    nr = 0
    for (t = 0; t < 14; t++) {
        n = 1 + below(4)
        segstr = ""
        for (i = 0; i < n; i++) {
            r = below(8)
            if (r == 0) seg = ":p" i
            else if (r == 1 && i > 0 && i + 1 == n) seg = "*rest"
            else if (r == 2) seg = PART[1 + below(3)]
            else if (r == 3) seg = "{p" i "}"
            else seg = LIT[1 + below(5)]
            segstr = segstr "/" seg
        }
        pattern = (below(12) == 0) ? "/" : segstr
        method = METHODS[1 + below(3)]
        dup = 0
        if (is_static(pattern)) for (j = 1; j <= nr; j++) if (rm[j] == method && rp[j] == pattern) dup = 1
        if (dup) continue
        nr++; rm[nr] = method; rp[nr] = pattern; rid[nr] = nr - 1
    }
    dup = 0
    for (j = 1; j <= nr; j++) if (rm[j] == "GET" && rp[j] == "/") dup = 1
    if (!dup) { nr++; rm[nr] = "GET"; rp[nr] = "/"; rid[nr] = nr - 1 }
    # A bare parameter added before two narrower routes that share its paths, one of them under another method, and two parameters added
    # before a literal in the second: rule 2 is asked by every run, not only when the dice allow.
    split("/a/{p1} /a/{p1}:x /a/v{p1} /c/{p1}/{p2} /c/{p1}/a", FIXED, " ")
    split("GET POST GET PUT GET", FIXEDM, " ")
    for (j = 1; j <= 5; j++) { nr++; rm[nr] = FIXEDM[j]; rp[nr] = FIXED[j]; rid[nr] = nr - 1 }
    nq = 4000
    for (k = 1; k <= nq; k++) {
        n = below(6)
        path = ""
        for (i = 0; i < n; i++) {
            r = below(13)
            if (r == 0) lit = ""
            else if (r == 1) lit = "%41"
            else if (r == 2) lit = "42"
            else if (r == 3) lit = "zzz"
            else if (r == 10) lit = QPART[1 + below(7)]
            else lit = LIT[1 + below(5)]
            path = path "/" lit
        }
        if (path == "" || below(10) == 0) path = path "/"
        qm[k] = METHODS[1 + below(3)]
        qp[k] = path
        if (k % 20 == 0) qp[k] = "/a/" QPART[1 + below(7)]
        if (k % 20 == 10) qp[k] = "/c/" LIT[1 + below(5)] "/" (below(2) ? "a" : "zzz")
    }
    na = 1200
}

BEGIN {
    build()
    if (mode == "gen") {
        for (i = 1; i <= nr; i++) print "R " rm[i] " " rp[i] " " rid[i]
        for (k = 1; k <= nq; k++) print "Q " qm[k] " " qp[k]
        for (k = 1; k <= na; k++) print "A " qp[k]
        exit 0
    }
    n = 0
    while ((getline line < out) > 0) { n++; got[n] = line }
    bad = 0
    if (n != nq + na) { print "DIFF the driver printed " n " lines, wanted " (nq + na); bad = 1 }
    for (k = 1; k <= nq && k <= n; k++) {
        id = find(qm[k], qp[k])
        nw = split(got[k], w, " ")
        ok = (w[1] == id)
        for (j = 1; ok && j <= NP; j++) if (w[2 * j] != PS[j] || w[2 * j + 1] != PE[j]) ok = 0
        if (!ok) { print "DIFF " qm[k] " " qp[k] ": wanted " id " (" NP " parameters), the driver said '" got[k] "'"; bad = 1 }
        if (segs("/a/{p1}", qp[k]) && (id == rid[nr - 3] || id == rid[nr - 2])) narrow++
        if (segs("/c/{p1}/{p2}", qp[k]) && id == rid[nr]) literal++
        if (id == -2 && outranked(qm[k], qp[k])) claim++
        if (id >= 0) matched++; else if (id == -2) wrong++; else none++
    }
    root = 0
    for (k = 1; k <= na && nq + k <= n; k++) {
        want = allowed(qp[k])
        if (got[nq + k] != want) { print "DIFF allowed for " qp[k] ": wanted '" want "', the driver said '" got[nq + k] "'"; bad = 1 }
        if (qp[k] == "/" && want != "") root++
    }
    if (root == 0) { print "DIFF the corpus must ask what the root route allows"; bad = 1 }
    if (claim == 0) { print "DIFF the corpus must ask rule 2: a path a more specific route claims, under a method only a less specific one has"; bad = 1 }
    if (literal == 0) { print "DIFF the corpus must ask rule 2: a literal segment added after a parameter in its place"; bad = 1 }
    if (narrow == 0) { print "DIFF the corpus must ask rule 2: a narrower route added after a bare one"; bad = 1 }
    if (matched <= 100 || wrong <= 100 || none <= 100) { print "DIFF the corpus must exercise every answer: matched " matched ", wrong method " wrong ", no route " none; bad = 1 }
    if (!bad) print "ok queries=" nq " matched=" matched " wrong_method=" wrong " no_route=" none " allowed_root=" root " narrow=" narrow " literal=" literal " claimed=" claim " routes=" nr
    exit bad
}
