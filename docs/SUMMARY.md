# Summary

[Introduction](README.md)

# Foundations

- [Linear types and effects](linearity-and-effects.md)
- [Bootstrap and self-hosting](bootstrap.md)
- [Canonical AST and per-unit identity](canonical-ast.md)
- [Defined behaviour](defined-behaviour.md)

# Ownership, borrowing and memory

- [Reading through a reference](reading-references.md)
- [The heap and Box\[T\]](heap.md)
- [Boxed slices](boxed-slices.md)
- [Sharing, and why Rc is not expressible](sharing.md)
- [Aliasing: does `&!` mean `&mut`?](aliasing.md)
- [Same place twice: one resource reached twice in a call](same-place-twice.md)
- [A capability with a numeric budget](capability-budget.md)
- [Collections](collections.md)
- [Testing](testing.md)
- [Satisfy: a contract a candidate must meet](satisfy.md)
- [Formatting](formatting.md)
- [The command line in cancho](cli-in-cancho.md)
- [JSON](json.md)
- [Hash map](map.md)
- [HTTP and routing](http.md)
- [The API server](server.md)
- [The server loop as a package](http-server.md)
- [A non-blocking HTTP client](http-client.md)
- [Parallelism: threads and vectorization](parallelism.md)
- [Native sockets](native-sockets.md)
- [UDP](udp.md)
- [Signals](signals.md)
- [Connection peer address](conn-peer.md)
- [Directory handles](directory-handles.md)
- [Removing a directory, making and reading a link](directory-links.md)
- [Routing `cancho vcs` through the command line in cancho](vcs-routing.md)
- [Writing the working copy from cancho (`materialize`, `remove_path`)](vcs-worktree.md)
- [Directory listing](directory-listing.md)
- [Processes](processes.md)
- [Foreign authority](foreign-authority.md)
- [A WebSocket spike](websocket-spike.md)
- [Slicing](slicing.md)
- [Tuples](tuples.md)
- [Shadowing](shadowing.md)
- [Mode polymorphism](mode-polymorphism.md)
- [Function values](function-values.md)
- [Threads: spawn and join](threads.md)
- [Threads that carry more than one value](thread-payloads.md)
- [Atomics and a channel](atomics.md)
- [Effect polymorphism](effect-polymorphism.md)

# Capabilities, effects and authority

- [Command-line arguments](arguments.md)
- [The filesystem capability](filesystem.md)
- [Standard input](standard-input.md)
- [Standard error](standard-error.md)
- [The authority report](authority.md)
- [Narrowing one capability into several](narrowing-into-several.md)
- [Whether \[budget\] is a type-system feature](budget.md)
- [What a program can reach](reach.md)
- [Opaque pointers and c_ptr](opaque-pointers.md)
- [Linking beyond libc](foreign-linking.md)
- [Non-blocking TLS](tls-nonblocking.md)
- [Under a lex-os grant](under-a-grant.md)

# Types and data

- [Floating point](floating-point.md)
- [`f32`, and the program that asked for it](f32.md)
- [Character literals](character-literals.md)
- [Bitwise operators](bitwise.md)
- [Strings](strings.md)
- [UTF-8 decoding](utf8.md)

# Modules and programs

- [A program in more than one file](many-files.md)
- [Modules](modules.md)
- [Private constructors: opaque `pub` types](private-constructors.md)
- [defer](defer.md)

# Networking

- [Net: sockets, taken out of libc](net.md)
- [connect, and an HTTP client](connect.md)
- [listen, and the inbound counterpart](listen.md)

# Standard library

- [What belongs in std](standard-library.md)
- [Shortest round-trip float printing](float-printing.md)
- [sqrt as a builtin](float-math.md)
- [Command-line flags](flags.md)
- [Whether std needs a line reader](line-reading.md)
- [Bulk I/O](bulk-io.md)
- [File handles](file-handles.md)
- [Files larger than memory](large-files.md)
- [File writes](file-writes.md)
- [std.crypto: SHA-256](crypto.md)
- [std.crypto: SHA-512](sha512.md)
- [std.ed25519](ed25519.md)
- [std.chacha20: ChaCha20-Poly1305](chacha20.md)
- [SHA-384, HMAC and HKDF](hkdf.md)
- [A TLS 1.3 client with no C library](tls-pure.md)
- [X25519, and the field it shares with Ed25519](x25519.md)
- [`packages/x509`: strict DER and X.509 certificates](x509.md)
- [`std.bigmod` and `std.rsa`: RSA signature verification](rsa.md)
- [`std.ecdsa`: ECDSA verification on P-256 and P-384](ecdsa.md)
- [`packages/tls`: the TLS 1.3 handshake and record layer](tls-core.md)
- [`packages/x509`: verifying a server's chain](x509-verify.md)
- [TLS parity with the OpenSSL backend](tls-parity.md)
- [`std.ecdh`: P-256 and P-384 key exchange](ecdh.md)
- [`value_barrier`: a value the optimiser cannot see through](value-barrier.md)
- [The pure TLS backend in `cancho-hooks`](tls-hooks.md)
- [TLS 1.3 session resumption](tls-resumption.md)
- [A TLS 1.3 server](tls-server.md)
- [TLS performance: the profile and the design](tls-performance.md)
- [TLS memory per connection](tls-memory.md)
- [Region chunks kept per thread](region-chunk-cache.md)
- [`std.ecdsa_sign`: ECDSA P-256 signing in constant time](ecdsa-sign.md)
- [Ready for post-quantum: `std.mlkem` and the hybrid key exchange](mlkem.md)
- [`std.keccak`: SHA-3 and SHAKE](keccak.md)
- [`std.mlkem`: ML-KEM-768, built](mlkem-results.md)
- [`std.mlkem`: the constant-time audit](mlkem-audit.md)
- [Post-quantum signatures: `std.mldsa` in x509, TLS and SSH](mldsa.md)
- [`std.p256`: faster P-256](p256-fast.md)
- [Hardware AES and carry-less multiply](crypto-builtins.md)
- [Wide multiply and add-with-carry](wide-multiply.md)
- [Multi-block AES-GCM and aggregated GHASH](gcm-wide.md)
- [SHA-256 on the CPU's instructions, and HMAC with the key's pads kept](sha256-builtin.md)

# Compile time and program identity

- [Compile-time evaluation](compile-time.md)
- [Compile-time data](compile-time-data.md)
- [How often a hash actually moves](hash-stability.md)
- [Editions](editions.md)

# Version control: the op log

- [What cancho-vcs would need](vcs.md)
- [The first publish](vcs-publish.md)
- [A complete VCS CLI, agents first](vcs-cli.md)
- [`cancho vcs`, agent first: the principles](vcs-agent-first.md)
- [A package system](package-system.md)

# Backend and performance

- [What the overflow trap costs](overflow-cost.md)
- [cancho against C and Rust](against-c-and-rust.md)
- [The checked purity proof](purity.md)
- [Layout](layout.md)
- [The Computer Language Benchmarks Game](benchmarks-game.md)
- [The price of every check](check-cost.md)
- [Poison instead of a trap](poison.md)
- [What Cranelift can and cannot do](backend-limits.md)
- [The LLVM backend](llvm-backend.md)
- [A backend of cancho's own](native-backend.md)
- [The x86-64 encoder](native-x64.md)
- [Mach-O for macOS](native-macho.md)
- [No linker](native-link.md)
- [WebAssembly target](wasm.md)
- [No system: a bare-metal target](freestanding.md)
- [The memory of the machine, by address: `Mmio`](mmio.md)
- [A capability's literal is part of its type](capability-literals.md)
- [The processor's own registers: `Cpu`](cpu.md)
- [x86-64 with no system, and `cpu_id`](x86-bare.md)
- [x86-64's I/O ports: `port_in8` and `port_out8`](x86-ports.md)
- [A function passed as a value is held to the type it is passed for](function-signatures.md)
- [Every emitted check, priced](emitted-checks.md)
- [Whether cancho can run on a GPU](gpu.md)
- [The constant folder against the backend](differential.md)
- [When the compiler is wrong](internal-errors.md)

# Real programs, ported

- [base64 and sort](porting.md)

# Agent and tooling ergonomics

- [Refusals a machine can read](agent-errors.md)
- [A tool shaped for an agent](agent-tools.md)
- [An agent toolbox](agent-toolbox.md)
- [Fuzzing the compiler](fuzzing.md)
- [The first page](first-page.md)

# Process

- [Related work](related-work.md)
- [Self-hosting, measured](self-hosting.md)

---

[Roadmap: what shipped, and what each slice found](ROADMAP.md)
