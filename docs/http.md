# `std.http` and `std.route`: reading a request and choosing a handler

> **Status: built.** `std/http.cho` (request parser, percent-decoding, query
> lookup, response head) and `std/route.cho` (method + path to a route id);
> tests `tests/lex/http_test.cho` (16) and `route_test.cho` (9), run by
> `cancho test`; `conformance/http.rs`; drivers under `tests/programs/`.
> No sockets, no allocation of their own beyond the router's tables. §6 is
> the evidence, §7 the numbers.

## 1. Why

`json.md` was the first piece of a FastAPI-shaped package; this is the
second and third. A request arrives as bytes and has to become a method, a
path, some headers and a length (`std.http`), and then a decision about
which code runs (`std.route`). `packages/http-request` could read a request
and stream its body to standard output, which is what the two programs that
needed it did, and was no help to a program that wants to *look at* one.

It is a parser and a router, **not a server**: nothing here touches a
socket, so it works the same on bytes from `net.sockets`, from a file, or
from a test. The server loop, body reading and an end-to-end benchmark
against a real framework are the next piece (§8).

## 2. `std.http`: the table

`parse(src, table)` fills a table of integers the caller provides --
offsets into `src`, nothing copied, the shape `std.json`'s tape has -- and
answers the offset where the body starts, or a negative error. `slots(n)`
is how big the table must be for `n` headers; more headers than that is a
refusal, not a truncation.

```
let table = box_slice(heap, http.slots(32), 0);
let n = http.parse(request, contents(w));
if n >= 0 { let id = route.find(router, http.method(request, t), http.path(request, t), p); }
```

`src` may hold more than the head (the start of a body, or the next request
of a pipelined connection): `parse` stops at the blank line and never looks
past it, and its answer is where to resume.

**An error is a value, and says where**: `0 - (position * 16 + code)`,
decoded by `error_code`, `error_position` and `error_message`, the encoding
`std.json` uses. One code is not a refusal: **1 means the head has not all
arrived**, `is_incomplete` says so, and a server reads more and calls
`parse` again. A head longer than `max_head()` (64 KiB) with no blank line
is code 10, not 1, so a peer cannot make a server buffer without bound.

## 3. What is refused, and why

The posture is `std.json`'s: strict, and a refusal says where. Most of what
HTTP/1.1 parsers disagree about is how a message ends, and disagreement
there is **request smuggling**: a proxy and a server that read the same
bytes as two different requests. So the ambiguous ones are refused.

| Code | Refused | Why |
|---|---|---|
| 1 | head not complete | not an error: read more |
| 2 | request line malformed; anything after the version but CRLF | one shape, one parse |
| 3 | method not a token | RFC 9110 §5.6.2 |
| 4 | target empty, with a `#`, or with a byte outside visible ASCII | a fragment is never sent to a server; raw high bytes must be percent-encoded |
| 5 | version other than `HTTP/1.0` and `HTTP/1.1` | nothing here speaks 2 or 0.9 |
| 6 | header with no colon, an empty name, **whitespace before the colon**, a bare line feed or NUL in a value | the classic parser-differential inputs |
| 7 | more headers than the table holds | a limit, said aloud |
| 8 | `Content-Length` that is not 1-15 digits, or repeated with different values | `+5`, `5, 5` and `0x5` all mean different things to different parsers |
| 9 | **obsolete line folding** (a header line starting with space or tab) | RFC 9112 §5.2 lets a server refuse it, and it is how a header is smuggled past a filter |
| 10 | head over 64 KiB with no blank line | bounded buffering |
| 11 | `Transfer-Encoding` other than `chunked`, **or `chunked` together with `Content-Length`** | the textbook CL.TE / TE.CL smuggling pair; RFC 9112 §6.3 says to refuse |
| 12 | HTTP/1.1 with no `Host`, or two | §7.2 |

Line endings are CRLF only; a bare line feed is refused (code 6). A request
with a repeated `Content-Length` that **agrees** is accepted, because RFC
9112 §6.3 allows collapsing it.

**One thing this does not do:** a malformed head is refused only once the
blank line has arrived, so garbage with no terminator gets code 1 until the
limit or the connection's own timeout, not an immediate 400. A server needs
a read timeout regardless, and parsing line by line as bytes arrive would
refuse sooner; nothing needs it yet.

After the table, the accessors: `method`, `target`, `path` (before any `?`,
still percent-encoded), `query`, `version`, `header_count`,
`header_name`/`header_value`, `find_header`/`header` (case-insensitive;
write the name lowercase), `content_length` (-1 for none *or* chunked),
`is_chunked`, `body_start`, and `keeps_alive` (HTTP/1.1 unless it said
`close`, HTTP/1.0 only if it said `keep-alive`; tokens in a
comma-separated `Connection` value are found).

`percent_decode(text, out, plus_is_space)` decodes into a buffer you
provide and answers the length, or -1 for a malformed or truncated escape or
no room -- never "pass it through". `query_value(query, key)` answers the
raw `(start, end)` of the first `key=value`, or `(-1, -1)`; a key with no
`=` has an empty value.

`respond_head(heap, out, status, content_type, length, keep_alive)` appends
the status line, `Content-Type`, `Content-Length`, `Connection` and the
blank line. **It traps** on a `content_type` containing a carriage return,
line feed or NUL, and on a status outside 100-999 or a negative length:
header injection is a program bug, and the place to find it is the first
response, not a client's cookie jar.

`respond_no_content(heap, out, status, keep_alive, extra)` is the head of a
response with **no body at all** -- `204 No Content` and `304 Not Modified` --
which may not carry a `Content-Length` (RFC 9110 §8.6, §15.3.5) and have no use
for the `Content-Type` that `respond_head` always writes. It writes the status
line, `Connection`, the `extra` lines and the blank line. It traps on any other
status (a `200` with no length on a keep-alive connection has no end a client can
find) and on a bad `extra`, like `respond_head_with` (the final CRLF of `extra` is optional: `http-server.md` §13). *Found by building a
service whose `DELETE` wanted a `204`: `respond_head` could only say
`Content-Length: 0` with a type, and the example answered `200` with the deleted
record instead.*

## 4. Decisions

| Question | Answer | Why |
|---|---|---|
| Header table: strings or offsets? | offsets, in the caller's table | the `std.json` answer: no allocation, and the other forty headers are never turned into anything |
| Lenient or strict? | strict | §3. A parser that accepts everything is the other side of a smuggling attack |
| Is `Host` required? | yes for 1.1, not for 1.0 | RFC 9112 §3.2 |
| Chunked bodies | recognised and flagged, **not decoded** | the body is the caller's; a decoder is a stream and belongs with the server loop |
| `Expect: 100-continue`, trailers, upgrades | not handled | nothing has asked |
| Methods | any token | a router decides what it serves |

## 5. `std.route`

A router answers one question: given `GET` and `/users/42/posts`, which of
the routes a program registered is it, and which parts of the path were
parameters? It answers with a route **id the program chose**, and the
program `match`es on it. There is no registry of function values, so
dispatch is a jump the compiler can see, and a handler no route reaches is
one reachability can drop.

```
r = route.add(heap, r, "GET", "/health", 1);
r = route.add(heap, r, "GET", "/users/:id/posts/:post", 2);
r = route.add(heap, r, "GET", "/files/*path", 3);
r = route.add(heap, r, "POST", "/tasks/{id}:cancel", 4);
```

`:name` is one non-empty segment; `*name`, last only, is the rest of the
path, even empty; `{name}` is a parameter that may have literal text before
it, after it, or both, in one segment (`{id}:cancel`, `v{n}`,
`{name}.json`; `{id}` alone is `:id`, §5.2). Parameters come back as `(start, end)` ranges of the path
in pattern order, in a table of `2 * most_params(router)` ints.

**All the rules**, because a router with a hidden rule is a router with a
security bug:

1. **Static by hash.** A pattern with no parameter is found by hash, and
   claims its path (rule 2): if a static route has the path, no
   parameterised route is tried for it, under any method.
2. **The most specific pattern that fits claims the path; then the one
   added first wins.** Two patterns are compared segment by segment from
   the left, and the first segment whose kinds differ decides: a literal
   (`recent`) is more specific than literal text beside a parameter
   (`{id}:cancel`, `v{n}`), which is more specific than a bare parameter
   (`:id`, `{id}`), which is more specific than a rest (`*path`). Of the
   routes whose pattern fits the path under any method, only those that
   rank with the most specific one are tried, whatever order the routes
   were added in; of those, the first added that fits with the method
   wins. So with `GET /shelves/{s}/books/recent` and `GET|POST
   /shelves/{s}/books/{isbn}`, `GET /shelves/x/books/recent` is the first route
   (not the second with `isbn` `recent`), and `POST /shelves/x/books/recent` is
   a 405 whose `allowed` is `GET`; with `GET /items/latest` and `GET|DELETE
   /items/{id}`, `DELETE /items/latest` is a 405 too. With only `GET
   /tasks/{id}` and `POST /tasks/{id}:cancel`, `GET /tasks/7:cancel` is a
   405 whose `allowed` is `POST`, and `/tasks/{id}` alone takes `7:cancel`
   whole. The leftmost difference decides, not the number of literals:
   `/a/b/:y` wins `/a/b/c` from `/a/:x/c`. Two patterns of the same kinds
   (`/n/{a}.b` and `/n/a.{b}`, both fitting `/n/a.b`) are decided by order.
   *Why a claim and not only a preference:* the more specific template is
   another resource (OpenAPI matches concrete paths before templated ones,
   and writes the two as two paths), so a method it lacks is that
   resource's 405, not a request to the broader route with an odd value;
   and `allowed` must list what `find` routes, or a 405 and an `OPTIONS`
   say otherwise than the document. *What changed:* this rule was "the
   first added wins" with one exception (literal text beside a parameter,
   §5.2), and a static route fell through to a parameterised one under
   another method. Under that rule, `GET /shelves/{s}/books/{isbn}`
   declared before `GET /shelves/{s}/books/recent` means the second is never
   reached (cancho-web answered 422 for the `isbn` `recent`), and the 405
   of those paths says `Allow: GET, POST`, which Schemathesis reports as
   ST205. Order is something a reader can see, but OpenAPI does not give
   operations an order, so a layer built on a document cannot keep it.
3. **The path is matched as sent.** `%`-escapes are *not* decoded first:
   `/%75sers` does not match `/users`. The parameters are raw ranges;
   decode them with `http.percent_decode`. Exactly one spelling of a path
   reaches a route, which is what keeps a proxy's access rule and this
   router from disagreeing about which route it was. The prefix and suffix
   of a `{name}` are matched as sent too: `/tasks/7%3Acancel` does not fit
   `/tasks/{id}:cancel`, and fits `/tasks/{id}` with the raw `7%3Acancel`.
4. **No normalisation.** `/a/` is not `/a`; `/a//b` is not `/a/b`; an empty
   segment matches no `:param`; no redirect is issued.
5. **Methods are exact and case-sensitive** (RFC 9110 §9.1). `get` is not
   `GET`.
6. **405 is not 404.** `find` answers `-2` for a path some route has under
   another method, `-1` for a path no route has. `allowed(path)` says *which*
   methods, in the order the routes were added, each once, for the `Allow`
   header of the 405. *(Corrected: this rule said `find` could not say which
   methods and there was no `Allow` header; `allowed` was added later and the
   rule was not changed.)*
7. **The root route `/` is a route.** It matches the path `/` and nothing else
   (rule 4: no normalisation), by hash like any static pattern. *(Found by
   cancho-sheets' `examples/pg-browser`: a router that held `/` trapped, and a
   service died, on the first request with the wrong method for any other route,
   because `allowed` asks every route whether it fits the path and `matches` read
   `pattern[p]` one byte past the end of a pattern whose only segment is empty.
   `find` never reached it: a static pattern is found by hash. Fixed: an empty
   pattern segment is read as nothing and compared with the path's segment. The
   router test against the reference matcher now also asks what a 405 would list,
   with `/` in the table in every run, and `tests/lex/route_test.cho` has the
   reduced case; both fail on the old `matches`, **measured**.)*
8. **One parameter a segment, and braces are syntax.** A segment that does
   not begin with `:` or `*` and holds a `{` or a `}` must be a prefix, one
   `{`, a non-empty name, one `}` and a suffix, with no other brace. `{a}-{b}`
   is refused: `x-y-z` splits two ways and no rule here picks one. A `{` or
   `}` in a pattern was literal text before §5.2; no pattern in the
   repository had one (`grep`), and no valid request target holds one
   unescaped (RFC 3986 §2).

A malformed pattern (rule 8's included), an id below zero, an empty method,
or a second static route for the same method and path **traps at
registration** -- the program is wrong, and a table is written once, at
start. Two parameterised patterns that fit the same paths under one method
(`/a/{x}` and `/a/:y`) are both taken, and the second is never reached;
a layer that declares routes, as cancho-web does, can refuse them itself.

**How lookup scales.** Parameterised routes are indexed by their first
literal segment, so a table of a thousand `/svc17/items/:id` routes costs a
lookup like a table of ten; only routes sharing a first segment, and routes
that *begin* with a parameter, are compared one by one. The first version
scanned every parameterised route in order, and §7 has what that cost.

### 5.1 `http.dechunk`: a chunked request body

`dechunk(src, out) -> (consumed, decoded)` reads the chunked body at `src[0]`
(where `parse` said the body starts) into `out`. `consumed` is the bytes of `src`
the whole body took -- terminating chunk and blank line included, so a pipelined
request is found right after -- and `decoded` the bytes written; `consumed` is
negative when there is no body to return: `-1` not all here yet, `-2` a size that
is not 1-8 hex digits, `-3` framing that is not exactly CRLF, `-4` too large for
`out`, `-5` a chunk extension or trailer. `dechunk_incomplete` and
`dechunk_message` read the code.

**Strict on purpose**: extensions and trailers are where smuggling lives, nothing
here needs them, and refusing is one line where interpreting them is a page.
When more bytes arrive the decode starts again from the first chunk (cost
proportional to the body, bounded by `out`). Tested three ways: unit tests for a
good body, every prefix of one (never wrongly refused -- that is what lets a
server call it again after each read), and each refusal; a differential test
against a second decoder written independently in Rust over 600 generated bodies,
each mutated four ways and cut once, plus overflow sizes -- every one of the six
outcomes reached; and two mutations of the decoder (nine digits allowed; a
trailer treated as "wait") each failing it.

### 5.2 A parameter that is part of a segment

Asked by cancho-web, whose operations are written as OpenAPI paths: the
custom-method style `POST /tasks/{id}:cancel` (Google's API design guide,
AIP-136) and a format suffix `GET /files/{name}.json` are both valid OpenAPI
3.1 path templates, and `:name`, a whole segment, could not say them: the
`:` that starts a parameter cannot also end one.

* **Syntax.** `{name}` inside a segment, with literal text before it, after
  it, or neither. `:name` and `*name` keep their meaning, so no existing
  pattern changes (rule 8 for the braces).
* **Matching.** A path segment fits `prefix{name}suffix` when it starts with
  the prefix, ends with the suffix, and has at least one byte between them;
  that byte range is the parameter, as a range of the raw path like any other.
  The suffix is anchored at the end, so `a.json.json` against `{name}.json`
  is `a.json`. A value never holds a `/`: it is inside one segment.
* **Precedence** is rule 2: literal text beside a parameter ranks between
  a literal and a bare parameter, so `{id}:cancel` claims `7:cancel` from
  `{id}`, whichever was added first. A first version preferred the narrow
  route only among the routes that fit with the request's method, so `GET
  /items/2:archive` fell through to `GET /items/{id}` with `id`
  `2:archive`, and `OPTIONS` listed `GET, POST`; Schemathesis, reading
  cancho-web's document, refused that `Allow` (ST205, "undocumented methods
  advertised: GET" for `OPTIONS /items/{id}:archive`), which is how the
  claim was arrived at. A second version kept the claim to that one case
  and left every other overlap to order; the same failure, on a literal
  segment beside a parameter one, is why rule 2 is now general.
* **Indexing.** A route whose first segment holds a `{` is not indexed by its
  first segment (it is with the routes that begin with a parameter): `/v{n}`
  cannot be found by the hash of `v1`.
* **Cost.** The record keeps eight ints. For a path no static route has,
  `find` makes two passes over the candidates (the bucket and the routes
  that begin with a parameter): one to find the most specific that fits,
  one for the first of its rank with the method; comparing two patterns
  walks their segments. `allowed` does the same over every route. Not
  measured.
* **Evidence.** `tests/lex/route_test.cho` has three tests for it (the
  shapes, an empty value, a missing or escaped suffix, the claim both ways
  round, in a bucket and among the routes that begin with a parameter, a 405
  under a claim and what `allowed` lists, two narrow routes, a bare route
  taking `7:other`; and rule 2 in general: a literal segment added after a
  parameter, a static path and a parameter, the leftmost difference
  deciding, a literal over literal text beside a parameter, a parameter
  over a rest, a route that begins with a parameter outranked by one in the
  bucket, the root and a first-segment rest). The reference matcher
  (`tests/programs/route_reference.awk`) implements rule 2 from this text,
  generates `{p}:x`, `v{p}`, `{p}.j` and `{p}` segments and queries such as
  `7:x`, `v2`, `a.j` and `:x`, and every run adds `GET /a/{p1}` before
  `POST /a/{p1}:x` and `GET /a/v{p1}`, and `PUT /c/{p1}/{p2}` before `GET
  /c/{p1}/a`, and asks one query in twenty under each of `/a/` and `/c/`:
  27, 28 and 23 of its answers are a narrow route winning over the bare one
  added before it, 34, 37 and 36 the literal `a` winning over `{p2}`, and
  83, 116 and 49 a 405 for a method that only a less specific route that
  fits has (seeds 37006, 12345, 777). The router of the first version of
  rule 2 disagrees with it on 131, 176 and 75 answers.
  `tests/commands/http.sh` has seven malformed brace patterns that must
  trap. **Mutants**, applied one at a time to `std/route.cho` (a script
  outside the repository): 19 of the precedence code (a rest ranked with a
  parameter; `{id}` ranked as partial; a partial ranked as bare; a literal
  ranked as partial; a prefix alone ranked as bare; the root's empty segment
  ranked low; no pattern more specific than another; the less specific
  winning; only the first segment compared; a static path falling through;
  the most specific looked for only in the bucket, or only among the routes
  that begin with a parameter, or taken as the first that fits; the
  outranked routes of the bucket, or of the wildcards, still tried; a
  claimed path a 404 under another method; a 405 listing outranked routes,
  deduplicating against one, or taking the first that fits as the most
  specific) each fail `route_test.cho`, and 15 of them the reference
  matcher on its own; 8 of the matching code (an empty value taken; the
  prefix or the suffix not compared; the value's start or end at the
  segment's; a braced first segment indexed; a braced segment read as a
  literal; a braced parameter not counted) each fail both; 6 of
  the refusals (two `{` taken, an empty name, a lone `{`, a `}` before any
  `{`, two `}`, the brace check skipped) each let one of the seven misuse
  patterns through.

## 6. Evidence

| Check | Result |
|---|---|
| 8 parser tests: every refusal code, **with its exact position**; agreeing duplicate `Content-Length`; chunked; the keep-alive rules for 1.0 and 1.1; pipelining stops at the blank line; table too small; a head that never ends; percent-decoding and the query; the response bytes | pass, both backends |
| 9 router tests: static, parameterised, rest, 405, trailing/doubled slashes, escapes not decoded, priority, the root route, typed and decoded parameters, a parameter beside literal text (§5.2) and rule 2, narrow and general | pass |
| **Parser vs `httparse`**: 600 generated valid requests (random methods, targets, 0-6 headers with arbitrary whitespace and values, optional length/chunked/close), each mutated four ways and cut once, 3,600 inputs | **1,089 accepted, every one with the same body offset, method, target, version, header count and every header name and value bytes as `httparse`**; 1,499 incomplete (and where `httparse` has a whole request, it is because of a bare line feed, which this refuses); none of the rest accepted by `httparse` unless counted in the next row |
| ...where this refuses what `httparse` accepts | 55 inputs, all in the categories §3 names: code 6 (21), 11 (17), 12 (9), 2 (4), 8 (4). The test fails for any other code |
| **Never looser**: this accepting what `httparse` refuses | 0 |
| **No trap on any bytes**: 1,500 random byte strings (a fifth fully random, the rest from the grammar's own alphabet, NULs and 0xff included) | driver exits 0 |
| **Router vs a reference matcher** written from §5 alone: 14 random routes, five fixed ones (rule 2) and the root route, 4,000 queries and 1,200 `Allow` lists, three seeds | every answer, every parameter range and every `Allow` list agrees; seed 37006: 772 matched, 910 wrong method, 2,318 no route; 27 narrow and 34 literal winners and 83 405s decided by rule 2 |
| 29 misuse programs (bad pattern, seven malformed braces, negative id, empty method, duplicate static, header injection, bad status, negative length, bad extra header lines) | each dies of SIGILL |

Two things worth saying about how the first of those went. The parser
differential **passed the first time it ran**, which is a reason to read the
counts rather than the green: the statistics line is printed by the test and
shows 1,089 accepted, not a handful. And the router corpus first produced
**no "no route" answers at all** -- a random one-segment route came out as
`/*rest`, which matches everything -- so its first version agreed with the
reference on a table that could not fail on that axis. Fixed by never
generating a root rest route, and the test now asserts every answer occurs
more than a hundred times.

## 7. Measurements

One shared, noisy machine; each figure a spread over three runs, as a
difference between a short and a long run. The request is a browser-sized
head: 427 bytes, a path with two parameters and a query, 9 headers.

| | per request |
|---|---|
| `httparse` (Rust, tuned, SIMD where it can) | 0.26-0.28 µs |
| **`std.http.parse` + `std.route.find`**, 0 to 5,000 routes | **1.0-1.4 µs** |
| Python `http.client.parse_headers` (what `http.server` uses) | ~37 µs |

So **about four times slower than `httparse`** and about **thirty times
faster than Python's parser**. Parse and route together are one to two
microseconds, which is a million requests a second a core before a socket is
involved; the socket is where the time goes.

Before the router was indexed by first segment, parse and route together
cost 4.0 µs a request with 100 routes and 17.5 µs with 1,000, linear in the table. After it, the cost is
flat from none to 5,000. (The benchmark's routes have distinct first
segments, which is the case the index serves; a thousand routes under one
prefix would still be a thousand comparisons, and §8 says so.)

Two optimisations that were tried and measured: the blank-line search went
from a general substring scan to one that looks hard only at line feeds
(1.35 to 1.0 µs, the whole gain); a compile-time table of character classes
instead of comparison chains made **no difference**, and was kept only
because it reads more clearly.

**What is *not* measured here, and not claimed:** a request through a real
socket, a keep-alive connection, or anything against FastAPI. The first
measurement of that, an accept loop, was in the conversation that proposed
this work; a router-backed server is the next thing to build.

## 8. Not done

| Missing | Why it waits |
|---|---|
| ~~A server loop that reads, parses, routes and writes~~ | **Built**: `examples/api`, [`server.md`](server.md), with the requests-a-second figures. Chunked decoding and a configurable buffer are built (§5.1); still missing: streaming a body larger than the buffer to a handler |
| ~~Chunked decoding~~ | **Built** (§5.1): `http.dechunk`. Still not: `Expect: 100-continue`, trailers (refused), chunk extensions (refused) |
| Refusing a malformed head before its blank line arrives | §3, last paragraph |
| ~~`Allow` on a 405~~ | **Built**: `route.allowed(heap, router, path, params, out)` appends `GET, POST` -- registration order, each once -- and `http.respond_head_with` writes the header lines it was handed (anything but `name: value` lines traps, for the reason a header injection does; the last line's CRLF may be left out, `http-server.md` §13, and the server's `reply*` answer a 500 instead of trapping). `examples/api` answers `Allow:` on its 405s |
| Typed parameters (`:id:int`), regex constraints | **Half built, without the grammar**: the handler asks for the type -- `route.param_nat(path, params, i)` (a non-negative decimal of at most 17 digits, else -1), `route.param(path, params, i)` (the matched text), `route.param_decoded(path, params, i, out)` (percent-decoded). A router that refuses a non-number itself still adds a grammar, and nothing has asked |
| Many routes under one prefix | linear within the prefix (§7); a trie would fix it, and nothing has that many |
| Query string into a map | `query_value` is a scan; a map is a few lines for a caller who wants one |
| JSON body binding and validation (what makes FastAPI feel like FastAPI) | no reflection and no macros here: a model is a hand-written function over the `std.json` tape |
