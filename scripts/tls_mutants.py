#!/usr/bin/env python3
"""Mutation check of `packages/tls` (docs/tls-core.md §7, §10).

    python3 scripts/tls_mutants.py <cancho binary> [--only <text in a mutant's name>] [--shard <k>/<n>]

Each mutant is one of the package's files with one deliberate bug. The
package is copied to a scratch directory, the mutant applied there, and
`tests/programs/tls_driver.cho` built against it. It runs what
`conformance/tls.rs` replays: the five tlslite-ng traces (two of them through a
HelloRetryRequest), the six TLS 1.2 traces against OpenSSL, and the 84
connections of `tests/vectors/tls/liar.txt`, each answer compared byte for
byte, and the engine's rules for offering a ticket
(`tests/vectors/tls/tickets.txt`, through `tests/programs/tls_tickets.cho`).
A mutant of the engine (`tls.cho`) also builds
`tests/programs/tls_many.cho` and serves it `tests/vectors/tls/streams.txt` from
here, 64 connections at once: one byte a read, 65,536, and then with
close_notify cut off. A
mutant is killed when any answer differs, a connection ends otherwise, or a
program traps. The unmutated package is run first and must pass. Exit
status 1 if a mutant survives or fails to build.
"""
import os
import shutil
import socket
import subprocess
import sys
import tempfile
import threading

ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
FILES = ["record.cho", "message.cho", "slot.cho", "cident.cho", "client12.cho", "client.cho", "tls.cho", "saved.cho"]
# The engine (`tls.cho`) is built with the server too (docs/tls-server.md §5.1), whose mutants are
# `scripts/tls_server_mutants.py`'s.
SERVER_FILES = ["hello.cho", "identity.cho", "clientauth.cho", "ticket.cho", "server.cho"]

# (name, file, the text replaced, its replacement). Each `old` must occur exactly once in its file.
MUTANTS = [
    ("the server Finished not checked", "client.cho",
     "            if diff != 0 {\n                code = tls_record.bad_finished();",
     "            if diff != diff {\n                code = tls_record.bad_finished();"),
    ("the transcript missing EncryptedExtensions", "client.cho",
     "            tls_slot.transcript_add(ints, message);\n            ints[tls_slot.i_state()] = tls_slot.state_wait_certificate();",
     "            ints[tls_slot.i_state()] = tls_slot.state_wait_certificate();"),
    ("the ClientHello hashed with its record header", "client.cho",
     "        tls_slot.transcript_add(ints, hello[0..n]);\n        code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), hello[0..n]);",
     "        code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), hello[0..n]);\n"
     "        tls_slot.transcript_add(ints, bytes[tls_slot.b_out()..tls_slot.b_out() + 5 + n]);"),
    # ---- The post-quantum hybrid group (docs/mlkem.md sections 7.2 and 7.4) ----
    ("hybrid: the classical share's scalar is the slot's secret bytes though the hybrid is offered", "client.cho",
     "    if tls_slot.has(ints, tls_slot.f_pq()) {\n        hkdf.expand_label(32, master, \"x25519\", out[0..0], out);",
     "    if false {\n        hkdf.expand_label(32, master, \"x25519\", out[0..0], out);"),
    ("hybrid: its X25519 scalar is the classical share's", "client.cho",
     "    hkdf.expand_label(32, master, \"hybrid x25519\", scalar[0..0], scalar);",
     "    hkdf.expand_label(32, master, \"x25519\", scalar[0..0], scalar);"),
    ("hybrid: the ML-KEM seed is the hybrid's X25519 derivation twice", "client.cho",
     "    hkdf.expand_label(32, master, \"mlkem seed\", seed[0..0], seed);",
     "    hkdf.expand_label(32, master, \"hybrid x25519\", seed[0..0], seed);"),
    ("hybrid: taken though it was not offered", "client.cho",
     "            if group == tls_message.group_x25519mlkem768() && tls_slot.has(ints, tls_slot.f_pq()) && (",
     "            if group == tls_message.group_x25519mlkem768() && ("),
    ("hybrid: taken after a retry to another group", "client.cho",
     "tls_slot.has(ints, tls_slot.f_pq()) && (ints[tls_slot.i_group()] == tls_message.group_x25519() || ints[tls_slot.i_group()] == group) {",
     "tls_slot.has(ints, tls_slot.f_pq()) {"),
    ("hybrid required: a classical ServerHello is only a share not sent", "client.cho",
     "            } else if tls_slot.has(ints, tls_slot.f_pq_require()) {\n                code = tls_record.pq_required();",
     "            } else if false {\n                code = tls_record.pq_required();"),
    ("hybrid required: TLS 1.2 taken", "client.cho",
     "        if code == 0 && tls12 && tls_slot.has(ints, tls_slot.f_pq_require()) {", "        if false {"),
    ("hybrid required: a retry to a classical group followed", "client.cho",
     "    if group != 0 && tls_slot.has(ints, tls_slot.f_pq_require()) {", "    if false {"),
    ("hybrid required: an X25519 share sent too", "client.cho",
     "        if tls_slot.has(ints, tls_slot.f_pq_require()) {\n            sn = 0;\n        } else {",
     "        if false {\n            sn = 0;\n        } else {"),
    ("a retry for X25519, whose share was sent, followed", "client.cho",
     "    if group == tls_message.group_x25519() {\n        // A retry for the group whose share was sent (RFC 8446 §4.1.4).\n        return tls_record.key_share();",
     "    if false {\n        // A retry for the group whose share was sent (RFC 8446 §4.1.4).\n        return tls_record.key_share();"),
    ("hybrid: the client's two secrets in the other order", "client.cho",
     "            if mlkem.decapsulate(seed, share[0..ct], secret[0..32], work) != mlkem.ok() {\n                code = tls_record.key_share();\n            } else if x25519.scalarmult(scalar, share[ct..ct + 32], secret[32..64]) != 0 {",
     "            if mlkem.decapsulate(seed, share[0..ct], secret[32..64], work) != mlkem.ok() {\n                code = tls_record.key_share();\n            } else if x25519.scalarmult(scalar, share[ct..ct + 32], secret[0..32]) != 0 {"),
    ("hybrid: the X25519 half's all-zero secret taken", "client.cho",
     "            } else if x25519.scalarmult(scalar, share[ct..ct + 32], secret[32..64]) != 0 {",
     "            } else if x25519.scalarmult(scalar, share[ct..ct + 32], secret[32..64]) != 0 && false {"),
    ("hybrid: only ML-KEM's half of the secret used", "client.cho",
     "            tls_slot.zero(seed);\n        } else if curve == 0 {", "            tls_slot.zero(seed);\n            tls_slot.zero(secret[32..64]);\n        } else if curve == 0 {"),
    ("hybrid: only X25519's half of the secret used", "client.cho",
     "            tls_slot.zero(seed);\n        } else if curve == 0 {", "            tls_slot.zero(seed);\n            tls_slot.zero(secret[0..32]);\n        } else if curve == 0 {"),
    ("hybrid: its share after X25519's in the ClientHello", "message.cho",
     "    if len(hybrid) > 0 {\n        at = put(out, at, group_x25519mlkem768(), 2);\n        at = put(out, at, len(hybrid), 2);\n        at = copy_to(hybrid, out, at);\n    }\n    if len(share) > 0 {\n        at = put(out, at, group, 2);\n        at = put(out, at, len(share), 2);\n        at = copy_to(share, out, at);\n    }",
     "    if len(share) > 0 {\n        at = put(out, at, group, 2);\n        at = put(out, at, len(share), 2);\n        at = copy_to(share, out, at);\n    }\n    if len(hybrid) > 0 {\n        at = put(out, at, group_x25519mlkem768(), 2);\n        at = put(out, at, len(hybrid), 2);\n        at = copy_to(hybrid, out, at);\n    }"),
    ("hybrid: listed in supported_groups though it is off", "message.cho",
     "    var groups = 6;\n    if pq != 0 {\n        groups = 8;\n    }", "    var groups = 8;"),
    ("hybrid: a server's share of the client's length taken", "message.cho",
     "    if group == group_x25519mlkem768() {\n        return hybrid_server_share_len();\n    }\n    return share_len(group);",
     "    if group == group_x25519mlkem768() {\n        return hybrid_client_share_len();\n    }\n    return share_len(group);"),
    ("hybrid: the engine does not offer it unless told", "tls.cho",
     "        contents(w.meta)[m_pq(w)] = pq_offer();", "        contents(w.meta)[m_pq(w)] = pq_off();"),
    ("the read sequence number not incremented", "client.cho",
     "    ints[tls_slot.i_read_seq()] = ints[tls_slot.i_read_seq()] + 1;", "    ints[tls_slot.i_read_seq()] = ints[tls_slot.i_read_seq()] + 0;"),
    ("the write sequence number not incremented", "slot.cho",
     "    ints[i_write_seq()] = ints[i_write_seq()] + 1;\n    ints[i_out_end()] = ints[i_out_end()] + n;",
     "    ints[i_write_seq()] = ints[i_write_seq()] + 0;\n    ints[i_out_end()] = ints[i_out_end()] + n;"),
    ("the nonce built without the sequence", "record.cho",
     "            s = seq >> 8 * (11 - k) & 255;", "            s = 0;"),
    ("the downgrade sentinel ignored", "message.cho",
     "int_of(b[33]) <= 1 {\n            return tls_record.protocol_version();",
     "int_of(b[33]) <= 1 && false {\n            return tls_record.protocol_version();"),
    ("server_name allowed in a TLS 1.3 ServerHello", "message.cho",
     "if reneg || ems || formats || sni || alpn_at != 0 {", "if reneg || ems || formats || alpn_at != 0 {"),
    ("server_name allowed twice in a TLS 1.2 ServerHello", "message.cho",
     "            if sni || size != 0 {", "            if size != 0 {"),
    ("the HelloRetryRequest random ignored", "message.cho", "    let retry = k == 32;", "    let retry = k == 33;"),
    ("an unexpected extension accepted", "message.cho",
     "            info[1] = at + 4 + size;\n        } else {\n            return tls_record.unsupported_extension();\n        }",
     "            info[1] = at + 4 + size;\n        }"),
    ("the record limit off by one", "record.cho",
     "    let n = int_of(buf[at + 3]) * 256 + int_of(buf[at + 4]);\n    if n > max_ciphertext() {",
     "    let n = int_of(buf[at + 3]) * 256 + int_of(buf[at + 4]);\n    if n >= max_ciphertext() {"),
    ("inner-plaintext padding not stripped", "record.cho",
     "    while last >= 0 && int_of(text[last]) == 0 {", "    while last >= 0 && int_of(text[last]) == 256 {"),
    ("the content type taken from the outer header", "client.cho",
     "    let inner = tls_record.opened_type(got);", "    let inner = kind;"),
    ("the client's keys used for reading", "client.cho",
     "            tls_slot.set_read_keys(ints, bytes, tls_slot.k_server_hs());", "            tls_slot.set_read_keys(ints, bytes, tls_slot.k_client_hs());"),
    ("a KeyUpdate not answered", "client.cho", "        if asked == 1 {", "        if asked == 2 {"),
    ("the CertificateVerify context string misspelled", "client.cho",
     'let label = "TLS 1.3, server CertificateVerify";', 'let label = "TLS 1.3, client CertificateVerify";'),
    ("a partial message not moved to the front", "client.cho",
     "        bytes[tls_slot.b_hs() + k] = bytes[tls_slot.b_hs() + at + k];", "        bytes[tls_slot.b_hs() + k] = bytes[tls_slot.b_hs() + k];"),
    ("a warning-level alert ignored", "client.cho",
     "    ints[tls_slot.i_alert()] = what;\n", "    if level == 1 {\n        return 0;\n    }\n    ints[tls_slot.i_alert()] = what;\n"),
    ("the chain not verified", "slot.cho", "code = from_x509(x509_verify.verify(store, body, ranges, bytes[k_host()..k_host() + ints[i_host_len()]], ints[i_now()], x509_verify.tls_max_intermediates()));", "code = 0;"),
    ("the time not given to the verifier", "slot.cho", "ints[i_now()], x509_verify.tls_max_intermediates()", "0, x509_verify.tls_max_intermediates()"),
    ("an unknown issuer reported as x509-decode", "slot.cho",
     "    if code == x509_verify.unknown_issuer() {\n        return tls_record.x509_unknown_issuer();",
     "    if code == x509_verify.unknown_issuer() {\n        return tls_record.x509_decode();"),
    ("a message allowed to share a record with the next key", "client.cho",
     "    if code == 0 && new_key && at < ints[tls_slot.i_hs_fill()] {",
     "    if code == 0 && new_key && at < 0 {"),
    ("the engine's DRBG key not replaced", "tls.cho", "                key[i] = stream[i];\n", ""),
    ("an area released without clearing", "tls.cho",
     "        clear_area(engine, a, contents(engine.meta)[m_reach(engine, slot)]);\n", ""),
    ("a released area's received data kept", "slot.cho",
     "    zero(bytes[b_recv()..b_recv() + recv]);\n", ""),
    ("a released area's opened record kept", "slot.cho",
     "        zero(bytes[b_plain()..b_plain() + plain]);\n", ""),
    ("the received data's reach not counted", "tls.cho",
     "    if end > contents(engine.meta)[m_reach(engine, slot)] {", "    if false {"),
    ("a handshake's scratch not cleared", "slot.cho",
     "    if reach >= recv_cap() {\n        end = ints_len();", "    if false {\n        end = ints_len();"),
    ("a released area's copy of the core kept", "slot.cho",
     "    zero(bytes[0..cover]);\n", ""),
    ("a server's handshake data past its core kept in a released area", "slot.cho",
     "    if reach >= recv_cap() {\n        cover = bytes_core_len();", "    if false {\n        cover = bytes_core_len();"),
    ("feed with no area free failing the connection", "tls.cho",
     "        // No area free: nothing is taken, as when the engine's buffers are full; the program offers the bytes again.\n        return 0;",
     "        return fail_parked(engine, slot, tls_record.pool());"),
    ("recv on a connection with no area taking one", "tls.cho",
     "    if contents(engine.meta)[m_lease(engine, slot)] == 0 {\n        // A connection without an area has nothing waiting",
     "    if false {\n        // A connection without an area has nothing waiting"),
    ("a word read from the core while an area holds the current one", "tls.cho",
     "    if in_area(engine, slot) {\n        return contents(engine.ints)[ints_of(engine, slot) + field];", "    if false {\n        return contents(engine.ints)[ints_of(engine, slot) + field];"),
    ("event read from the core while an area holds the current one", "tls.cho",
     "    if in_area(engine, slot) {\n        let a = ints_of(engine, slot);\n        return tls_client.event(", "    if false {\n        let a = ints_of(engine, slot);\n        return tls_client.event("),
    ("the engine's slots overlapping", "tls.cho",
     "    return slot * core_len(engine);", "    return slot * (core_len(engine) / 2);"),
    # ---- The work areas (docs/tls-memory.md section 7) ----
    ("the core not copied out after a call", "tls.cho",
     "    tls_slot.copy_words(contents(engine.cints)[ci..ci + m], contents(engine.ints)[ai..ai + m]);\n", ""),
    ("the core not copied in when an area is leased", "tls.cho",
     "    tls_slot.copy_words(contents(engine.ints)[ai..ai + m], contents(engine.cints)[ci..ci + m]);\n", ""),
    ("the bytes of the core not copied in", "tls.cho",
     "    copy_into(contents(engine.bytes)[ab..ab + n], contents(engine.cbytes)[cb..cb + n]);",
     "    copy_into(contents(engine.bytes)[ab..ab], contents(engine.cbytes)[cb..cb]);"),
    ("the bytes of the core not copied out", "tls.cho",
     "    copy_into(contents(engine.cbytes)[cb..cb + n], contents(engine.bytes)[ab..ab + n]);",
     "    copy_into(contents(engine.cbytes)[cb..cb], contents(engine.bytes)[ab..ab]);"),
    ("an idle connection keeping its area", "tls.cho",
     "    if tls_slot.idle(contents(engine.ints)[ai..ai + tls_client.ints_len()]) {", "    if false {"),
    ("an area given back while data waits for recv", "slot.cho",
     " && ints[i_recv_start()] == ints[i_recv_end()] && !keeps_area(ints);", " && !keeps_area(ints);"),
    ("an area given back while bytes wait for the socket", "slot.cho",
     " && ints[i_out_start()] == ints[i_out_end()]", ""),
    ("an area given back with half a record in it", "slot.cho",
     " && ints[i_in_fill()] == 0 && ints[i_hs_fill()] == 0", ""),
    ("an area given back in the middle of a handshake", "slot.cho",
     "    return (s == state_connected() || s == state_closed() || s == state_failed()) &&", "    return (s >= 0) &&"),
    ("a lease when every area is leased", "tls.cho",
     "        if r < 0 {\n            return tls_record.pool();\n        }", "        if r < 0 {\n            return 0;\n        }"),
    ("a connection with no area not failed", "tls.cho",
     "    contents(engine.cints)[ci + tls_slot.i_state()] = tls_slot.state_failed();\n", ""),
    ("a failed connection's keys kept", "tls.cho",
     "    tls_slot.zero(contents(engine.cbytes)[cb + tls_slot.b_keys()..cb + tls_slot.b_keys() + tls_slot.keys_len()]);\n    return code;",
     "    return code;"),
    ("take on a connection with no area asking for one", "tls.cho",
     "        // idle when it came to rest, and every call that could queue anything takes it out of its rest first.\n        return 0;",
     "        return tls_record.pool();"),
    ("a dropped slot keeping its area", "tls.cho",
     "        contents(engine.meta)[m_dirty(engine, slot)] = 0;\n        unlease(engine, slot);\n    }\n    // The core",
     "        contents(engine.meta)[m_dirty(engine, slot)] = 0;\n    }\n    // The core"),
    ("a dropped slot keeping its core", "tls.cho",
     "    tls_slot.zero_words(contents(engine.cints)[ci..ci + tls_slot.ints_core_len()]);\n    let cb = core_bytes(engine, slot);\n"
     "    tls_slot.zero(contents(engine.cbytes)[cb..cb + core_len(engine)]);\n    contents(engine.meta)[m_busy(slot)] = 0;",
     "    contents(engine.meta)[m_busy(slot)] = 0;"),
    # ---- Suites and HelloRetryRequest (docs/tls-parity.md §3.3) ----
    ("SHA-384's transcript never chosen", "slot.cho",
     "        if len(out) == 48 {\n            let copy = alloc_slice[r](crypto.sha512_state_len(), 0);\n            var k = 0;\n            while k < len(copy) {\n                copy[k] = ints[i_transcript384() + k];\n                k = k + 1;\n            }\n            crypto.sha384_final(copy, out);",
     "        if len(out) == 32 {\n            let copy = alloc_slice[r](crypto.sha512_state_len(), 0);\n            var k = 0;\n            while k < len(copy) {\n                copy[k] = ints[i_transcript384() + k];\n                k = k + 1;\n            }\n            crypto.sha384_final(copy, out);"),
    ("SHA-384's binder transcript never chosen", "slot.cho",
     "            crypto.sha384_update(copy, extra);", "            crypto.sha256_update(copy, extra);"),
    ("AES-256-GCM given SHA-256", "record.cho",
     "    if suite == suite_aes_256_gcm_sha384() || suite == 0xc02c || suite == 0xc030 {\n        return 48;",
     "    if suite == suite_aes_256_gcm_sha384() || suite == 0xc02c || suite == 0xc030 {\n        return 32;"),
    ("AES-128-GCM given a 32-byte key", "record.cho",
     "    if suite == suite_aes_128_gcm_sha256() || suite == 0xc02b || suite == 0xc02f {\n        return 16;",
     "    if suite == suite_aes_128_gcm_sha256() || suite == 0xc02b || suite == 0xc02f {\n        return 32;"),
    ("every suite sealed with ChaCha20", "record.cho",
     "    if chacha(suite) {\n        return chacha20.seal(", "    if true {\n        return chacha20.seal("),
    ("the Finished MAC always SHA-256", "client.cho", "        hmac.mac(h, key, th, out);", "        hmac.mac(32, key, th, out);"),
    ("message_hash with the wrong type", "client.cho", "        synthetic[0] = byte_of(254);", "        synthetic[0] = byte_of(253);"),
    ("the transcript not restarted after a retry", "client.cho",
     "        tls_slot.transcript_init(ints);\n        tls_slot.transcript_add(ints, synthetic);", "        tls_slot.transcript_add(ints, synthetic);"),
    ("the cookie not echoed", "client.cho",
     "        let cookie = message[4 + cookie_start..4 + cookie_end];", "        let cookie = message[4..4];"),
    ("a second HelloRetryRequest accepted", "client.cho",
     "            if info[tls_message.sh_retry()] == 1 {\n                code = tls_record.unexpected_message();",
     "            if info[tls_message.sh_retry()] == 2 {\n                code = tls_record.unexpected_message();"),
    ("the suite after a retry not compared", "client.cho",
     "            } else if suite != ints[tls_slot.i_suite()] {", "            } else if false {"),
    # Not here: the ServerHello's group not compared with the share sent. A share of
    # another group always has the wrong length for the key held, so the key exchange
    # refuses it with the same tag; the comparison is defence in depth, and that mutant
    # is equivalent (docs/tls-parity.md §3.3.1).
    ("a retry to X25519 accepted", "message.cho",
     "                if group != group_p256() && group != group_p384() {", "                if group == 0 {"),
    ("a retry that changes nothing accepted", "message.cho",
     "            if group == 0 && cookie == 0 {", "            if group == 0 && cookie == 0 && false {"),
    ("a change_cipher_spec after a retry refused", "client.cho",
     "        let early = state < tls_slot.state_wait_extensions() && !(state == tls_slot.state_wait_server_hello() && tls_slot.has(ints, tls_slot.f_retried()));",
     "        let early = state < tls_slot.state_wait_extensions();"),
    ("the retry's share for the wrong curve", "slot.cho",
     "    if group == tls_message.group_p256() {\n        return 256;", "    if group == tls_message.group_p256() {\n        return 384;"),
    ("the end of the socket taken for close_notify", "client.cho",
     "    if tls_slot.has(ints, tls_slot.f_close_received()) || ints[tls_slot.i_state()] == tls_slot.state_failed() {\n        return 0;",
     "    if true {\n        return 0;"),
    # ---- TLS 1.2 (docs/tls-parity.md §3.4) ----
    ("the PRF's A(i) not chained", "record.cho",
     "            hmac.init(hash_len, st, secret);\n            hmac.update(hash_len, st, a);\n            hmac.final(hash_len, st, a);",
     "            hmac.init(hash_len, st, secret);\n            hmac.final(hash_len, st, a);"),
    ("the PRF's label left out of A(1)", "record.cho",
     "        hmac.update(hash_len, st, label);\n        hmac.update(hash_len, st, seed);\n        hmac.final(hash_len, st, a);",
     "        hmac.update(hash_len, st, seed);\n        hmac.final(hash_len, st, a);"),
    ("the master secret without the extension's label", "client12.cho", '"extended master secret"', '"master secret"'),
    ("the key block's randoms in the wrong order", "client12.cho",
     "        tls_slot.copy_bytes(bytes[tls_slot.k_server_random()..tls_slot.k_server_random() + 32], seed[0..32]);\n        tls_slot.copy_bytes(bytes[tls_slot.k_random()..tls_slot.k_random() + 32], seed[32..64]);",
     "        tls_slot.copy_bytes(bytes[tls_slot.k_server_random()..tls_slot.k_server_random() + 32], seed[32..64]);\n        tls_slot.copy_bytes(bytes[tls_slot.k_random()..tls_slot.k_random() + 32], seed[0..32]);"),
    ("the client writing with the server's key", "client12.cho",
     "        tls_slot.copy_bytes(block[0..kl], bytes[tls_slot.k_write_key()..tls_slot.k_write_key() + kl]);",
     "        tls_slot.copy_bytes(block[kl..2 * kl], bytes[tls_slot.k_write_key()..tls_slot.k_write_key() + kl]);"),
    ("AES-GCM's explicit nonce not read from the record", "record.cho",
     "        out[k] = explicit[k - 4];", "        out[k] = byte_of(0);"),
    ("the explicit nonce sent as zeros", "record.cho",
     "            out[5 + k] = byte_of(seq >> 8 * (7 - k) & 255);", "            out[5 + k] = byte_of(0);"),
    ("the additional data without the sequence number", "record.cho",
     "        out[k] = byte_of(seq >> 8 * (7 - k) & 255);\n        k = k + 1;\n    }\n    out[8]",
     "        out[k] = byte_of(0);\n        k = k + 1;\n    }\n    out[8]"),
    ("the additional data with the ciphertext's length", "record.cho",
     "        aad12(seq, content_type, n, ad);\n        code = aead_open(", "        aad12(seq, content_type, body, ad);\n        code = aead_open("),
    ("TLS 1.2 ChaCha20's nonce built as AES-GCM's", "record.cho",
     "    if chacha(suite) {\n        return nonce(iv, seq, out);", "    if false {\n        return nonce(iv, seq, out);"),
    ("the extended master secret not required", "message.cho",
     "        if !ems {\n            return tls_record.extended_master_secret();", "        if false {\n            return tls_record.extended_master_secret();"),
    ("a TLS 1.2 ServerHello echoing the session id accepted", "message.cho",
     "            if same {\n                return tls_record.decode_error();", "            if same && false {\n                return tls_record.decode_error();"),
    ("a key_share in a TLS 1.2 ServerHello accepted", "message.cho",
     "        if group != 0 || psk {\n            return tls_record.unsupported_extension();", "        if psk {\n            return tls_record.unsupported_extension();"),
    ("a pre_shared_key in a TLS 1.2 ServerHello accepted", "message.cho",
     "        if group != 0 || psk {\n            return tls_record.unsupported_extension();", "        if group != 0 {\n            return tls_record.unsupported_extension();"),
    ("the key exchange's randoms not signed", "client12.cho",
     "            tls_slot.copy_bytes(bytes[tls_slot.k_random()..tls_slot.k_random() + 32], content[0..32]);\n", ""),
    ("the suite's kind of key not checked", "client12.cho",
     "            if tls_record.suite12_ecdsa(ints[tls_slot.i_suite()]) == rsa_key {", "            if false {"),
    ("the server's Finished computed as the client's", "client12.cho",
     'verify_data(ints, bytes, "server finished", want);', 'verify_data(ints, bytes, "client finished", want);'),
    ("the server's Finished not compared", "client12.cho",
     "    if diff != 0 {\n        return tls_record.bad_finished();", "    if diff != diff {\n        return tls_record.bad_finished();"),
    ("a HelloRequest accepted", "client12.cho", "        return tls_record.renegotiation();", "        return 0;"),
    ("the ClientKeyExchange's point length one short", "client12.cho", "            cke[4] = byte_of(size);", "            cke[4] = byte_of(size - 1);"),
    ("TLS 1.2 after a HelloRetryRequest accepted", "client.cho",
     "        if code == 0 && tls12 && tls_slot.has(ints, tls_slot.f_retried()) {", "        if code == 0 && tls12 && false {"),
    ("the server's key exchange point never kept", "client12.cho",
     "            tls_slot.copy_bytes(point, bytes[tls_slot.k_peer()..tls_slot.k_peer() + len(point)]);\n", ""),
    # Resumption (docs/tls-resumption.md).
    ("the binder over the whole ClientHello, not the truncated one", "client.cho",
     "tls_slot.transcript_hash_with(ints, hello[0..n - tls_message.binders_len(h)], th);",
     "tls_slot.transcript_hash_with(ints, hello[0..n], th);"),
    ("the binder key under the external label", "client.cho",
     'hkdf.derive_secret(h, early, "res binder", empty_hash, binder_key);',
     'hkdf.derive_secret(h, early, "ext binder", empty_hash, binder_key);'),
    ("a resumption's early secret from zeros, not the PSK", "client.cho",
     "            if tls_slot.has(ints, tls_slot.f_resumed()) {\n                early_secret(",
     "            if false {\n                early_secret("),
    ("a pre_shared_key accepted when none was offered", "client.cho",
     "if !tls_slot.has(ints, tls_slot.f_psk_offered()) {\n                    code = tls_record.unsupported_extension();",
     "if false {\n                    code = tls_record.unsupported_extension();"),
    ("a suite with another hash accepted for the ticket", "client.cho",
     "} else if tls_record.hash_len(suite) != ints[tls_slot.i_offer_hash()] {\n                    code = tls_record.illegal_psk();",
     "} else if false {\n                    code = tls_record.illegal_psk();"),
    ("a resumption still waiting for a Certificate", "client.cho",
     "            if tls_slot.has(ints, tls_slot.f_resumed()) {\n                // No Certificate",
     "            if false {\n                // No Certificate"),
    ("the resumption master secret under another label", "client.cho",
     '"res master", th2,', '"res mastr", th2,'),
    ("a ticket's PSK without its nonce", "client.cho",
     '"resumption", body[info[tls_message.nst_nonce_start()]..info[tls_message.nst_nonce_end()]],',
     '"resumption", "",'),
    ("the ticket still offered after a retry to another hash", "client.cho",
     "        tls_slot.clear_flag(ints, tls_slot.f_psk_offered());", ""),
    ("a lifetime over 7 days kept as given", "client.cho",
     "        if lifetime > 604800 {\n            lifetime = 604800;", "        if lifetime > 704800 {\n            lifetime = 604800;"),
    ("a ticket over the room kept", "client.cho",
     "te - ts <= tls_slot.ticket_cap()", "te - ts <= 4096"),
    ("a selected identity other than 0 accepted", "message.cho",
     "            if get(b, body, 2) != 0 {\n                return tls_record.illegal_psk();",
     "            if false {\n                return tls_record.illegal_psk();"),
    ("a resumption without a key share not refused as tls-key-share", "message.cho",
     "        } else if group == 0 && psk {", "        } else if false {"),
    ("the ticket offered to a name of the same length", "saved.cho",
     "        if tickets[at + e_host() + k] != host[k] {\n            same = false;",
     "        if false {\n            same = false;"),
    ("the ticket offered after the trust store changed", "saved.cho",
     " || tm[tf(e, 10)] != tm[t_trust()] {", " {"),
    ("the ticket offered after the leaf's notAfter", "saved.cho",
     "same && now_s <= tm[tf(e, 9)] && ", "same && "),
    ("the ticket offered past the maximum age", "saved.cho",
     " && now_s < tm[tf(e, 8)] + tm[t_max_age()]", ""),
    ("the ticket offered past its lifetime", "saved.cho",
     " && now_ms < received + tm[tf(e, 6)] * 1000", ""),
    ("the ticket offered with the clock before it was received", "saved.cho",
     " && now_ms >= received;", ";"),
    ("a ticket's age counted from a whole second", "tls.cho",
     "    let age = now_unix_ms - contents(engine.tmeta)[tls_saved.tf(e, 5)] + ",
     "    let age = now_unix_ms - contents(engine.tmeta)[tls_saved.tf(e, 5)] / 1000 * 1000 + "),
    ("the ticket offered twice", "tls.cho",
     "        tls_slot.zero(random);\n    }\n    tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), e);", "        tls_slot.zero(random);\n    }"),
    ("a forgotten pool kept", "tls.cho",
     "        if pool > 0 && tls_saved.in_pool(contents(engine.tmeta), e, pool) {\n            tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), e);",
     "        if pool < 0 && tls_saved.in_pool(contents(engine.tmeta), e, pool) {\n            tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), e);"),
    ("a forgotten pool keeping its last ticket", "tls.cho",
     "        if pool > 0 && tls_saved.in_pool(contents(engine.tmeta), e, pool) {\n            tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), e);",
     "        if pool > 0 && tls_saved.in_pool(contents(engine.tmeta), e, pool) && tls_saved.held(contents(engine.tmeta), pool) > 1 {\n            tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), e);"),
    ("a pool over its size keeping its oldest", "tls.cho",
     "    while tls_saved.held(contents(engine.tmeta), p) >= contents(engine.tmeta)[tls_saved.t_per_pool()] {",
     "    while false && tls_saved.held(contents(engine.tmeta), p) >= contents(engine.tmeta)[tls_saved.t_per_pool()] {"),
    ("a pool offering its oldest ticket first", "tls.cho",
     "        e = tls_saved.pick(contents(engine.tmeta), pool, true);", "        e = tls_saved.pick(contents(engine.tmeta), pool, false);"),
    ("a ticket the rules refuse kept in its pool", "tls.cho",
     "!tls_saved.may_offer(contents(engine.tickets), contents(engine.tmeta), c, host, now_unix_ms) {\n            tls_saved.wipe(contents(engine.tickets), contents(engine.tmeta), c);",
     "!tls_saved.may_offer(contents(engine.tickets), contents(engine.tmeta), c, host, now_unix_ms) {\n            c = c + 0;"),
    ("a refused ticket not skipped for an older one", "tls.cho",
     "        if pool > 0 && tls_saved.in_pool(contents(engine.tmeta), c, pool) && !tls_saved.may_offer(contents(engine.tickets), contents(engine.tmeta), c, host, now_unix_ms) {",
     "        if pool > 0 && tls_saved.in_pool(contents(engine.tmeta), c, pool) && !tls_saved.may_offer(contents(engine.tickets), contents(engine.tmeta), c, host, now_unix_ms) && false {"),
    ("a handle never issued taken as a pool", "tls.cho",
     "    if p <= 0 || p >= contents(engine.tmeta)[tls_saved.t_next_pool()] {", "    if p <= 0 {"),
    ("every save a new pool", "tls.cho",
     "    if p <= 0 || p >= contents(engine.tmeta)[tls_saved.t_next_pool()] {", "    if true {"),
    ("a close_notify before the handshake taken as a clean close (review E-3)", "client.cho",
     "        if ints[tls_slot.i_state()] != tls_slot.state_connected() {\n            return tls_record.peer_closed();\n        }\n", ""),
    ("a read key installed without preparing it (step 2 of docs/crypto-builtins.md)", "slot.cho",
     "        tls_record.prepare(ints[i_suite()], key, ints[i_read_aead()..i_read_aead() + tls_record.context_len()], bytes[k_read_hw()..k_read_hw() + tls_record.hw_len()]);\n", ""),
    ("a write key installed without preparing it", "slot.cho",
     "        tls_record.prepare(ints[i_suite()], key, ints[i_write_aead()..i_write_aead() + tls_record.context_len()], bytes[k_write_hw()..k_write_hw() + tls_record.hw_len()]);\n", ""),
    ("TLS 1.2's keys not prepared", "client12.cho", "    tls_slot.prepare_keys(ints, bytes);\n", ""),
    ("psk_key_exchange_modes sent only with a ticket, so no server need send one", "message.cho",
     "    if modes || len(ticket) > 0 {", "    if len(ticket) > 0 {"),
    ("resumption never advertised by the engine", "tls.cho",
     "0, 0, 0, contents(engine.tmeta)[tls_saved.t_resume()] == 1, alpn);", "0, 0, 0, false, alpn);"),
    ("the obfuscated age without ticket_age_add", "tls.cho",
     "contents(engine.tmeta)[tls_saved.tf(e, 5)] + contents(engine.tmeta)[tls_saved.tf(e, 7)];", "contents(engine.tmeta)[tls_saved.tf(e, 5)];"),
    # ---- Review findings (#209) ----
    ("a TLS 1.2 record's header version not checked (review E-1)", "record.cho",
     "    if int_of(record[1]) != 3 || int_of(record[2]) != 3 {\n        return protocol_version();",
     "    if false {\n        return protocol_version();"),
    ("send admitting 22 bytes over the content whatever the suite (review E-2)", "client.cho",
     "    let overhead = tls_slot.record_overhead(ints);", "    let overhead = 22;"),
    ("send keeping no room for close_notify (review E-4)", "client.cho",
     "if tls_slot.out_free(ints) < n + overhead + 2 + overhead {", "if tls_slot.out_free(ints) < n + overhead {"),
    ("a KeyUpdate allowed to share a record with the next message (review E-8)", "client.cho",
     " || int_of(message[0]) == tls_message.type_key_update();", ";"),
    # Client certificates and ALPN (docs/tls-parity.md §6).
    ("client auth: CertificateVerify under the server's context string", "client.cho",
     'let label = "TLS 1.3, client CertificateVerify";', 'let label = "TLS 1.3, server CertificateVerify";'),
    ("client auth: the client Certificate left out of the transcript", "client.cho",
     "        tls_slot.transcript_add(ints, cert);\n        code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), cert);\n        if code == 0 {",
     "        code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), cert);\n        if code == 0 {"),
    ("client auth: CertificateVerify left out of the transcript", "client.cho",
     "                tls_slot.transcript_add(ints, cv[0..n]);\n                code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), cv[0..n]);",
     "                code = tls_slot.queue_record(ints, bytes, tls_record.type_handshake(), cv[0..n]);"),
    ("client auth: the request's context not echoed", "client.cho",
     "        cert[4] = byte_of(cn);\n        tls_slot.copy_bytes(bytes[tls_slot.k_context()", "        cert[4] = byte_of(0);\n        tls_slot.copy_bytes(bytes[tls_slot.k_context()"),
    ("client auth: the transcript hash signed without the SHA-256 digest", "client.cho",
     "            crypto.sha256(content, digest);", "            crypto.sha256(content[98..98 + h], digest);"),
    ("client auth: the nonce's hedge never stored (the engine's randomness unused)", "client.cho",
     "    tls_slot.copy_bytes(hedge, bytes[tls_slot.k_sign_hedge()..tls_slot.k_sign_hedge() + 32]);\n", ""),
    ("client auth: an identity's generation not compared", "client12.cho",
     " || tls_cident.generation(cred, id) != ints[tls_slot.i_identity_gen()] {", " {"),
    ("client auth: the identity not chosen again by the host when used", "client12.cho",
     "    return tls_cident.select(cred, bytes[tls_slot.k_host()..tls_slot.k_host() + ints[tls_slot.i_host_len()]]) == id;", "    return true;"),
    ("client auth: TLS 1.2 answered when the engine says not to", "client12.cho",
     "    let allowed = !tls_slot.has(ints, tls_slot.f_tls12()) || tls_cident.tls12_allowed(cred);", "    let allowed = true;"),
    ("client auth: the identity not checked again when the TLS 1.3 flight is sent", "client.cho",
     "            if tls_slot.has(ints, tls_slot.f_cert_send()) && !tls_client12.identity_current(ints, bytes, cred) {",
     "            if false {"),
    ("client auth: the identity not checked again when the TLS 1.2 flight is sent", "client12.cho",
     "        if tls_slot.has(ints, tls_slot.f_cert_send()) && !identity_current(ints, bytes, cred) {", "        if false {"),
    ("client auth: missing_extension sent as decode_error", "slot.cho",
     "    if code == tls_record.missing_extension() {\n        return 109;",
     "    if code == tls_record.missing_extension() {\n        return 50;"),
    ("client auth: a request without signature_algorithms accepted", "message.cho",
     "    if !seen_sigalgs {\n        // RFC 8446", "    if false {\n        // RFC 8446"),
    ("client auth: a wildcard matching an IP address", "cident.cho",
     "                        } else if x509.is_ip_literal(lower) {", "                        } else if false {"),
    ("client auth: a ticket not bounded by the client certificate", "client12.cho",
     "    if client < server || server == 0 {", "    if server == 0 {"),
    ("client auth: no identity ever used", "client12.cho",
     "            tls_slot.set_flag(ints, tls_slot.f_cert_send());", "            tls_slot.clear_flag(ints, tls_slot.f_cert_send());"),
    ("client auth: the authorities ignored", "client12.cho",
     "if to == from || tls_cident.names_issuer(cred, id, body[from..to]) {", "if true {"),
    ("client auth: an empty authorities list is a mismatch", "client12.cho",
     "if to == from || tls_cident.names_issuer(cred, id, body[from..to]) {", "if tls_cident.names_issuer(cred, id, body[from..to]) {"),
    ("client auth: the signature scheme not required", "client12.cho",
     " && info[tls_message.cr_sigalg()] == 1 {", " {"),
    ("client auth: TLS 1.2 digest under the suite's hash", "client12.cho",
     "                let digest = alloc_slice[r](32, byte_of(0));", "                let digest = alloc_slice[r](h, byte_of(0));"),
    ("client auth: TLS 1.2 chain with TLS 1.3's extensions", "client12.cho",
     "let m = tls_cident.list12(cred, id, cert[4..4 + tls_cident.chain_cap() + 3]);",
     "let m = tls_slot.copy_bytes(tls_cident.list(cred, id), cert[7..7 + tls_cident.chain_cap()]) + 3 + 0 * tls_message.put(cert, 4, len(tls_cident.list(cred, id)), 3);"),
    ("client auth: ecdsa_sign not required among TLS 1.2's certificate types", "message.cho",
     "    if ecdsa_type && lists_p256_sha256(b, at + 2, at + 2 + sig) {", "    if lists_p256_sha256(b, at + 2, at + 2 + sig) {"),
    ("client auth: the authorities' names compared by length alone", "cident.cho",
     "if m == len(issuer) && bytes.equal(authorities[p + 2..p + 2 + m], issuer) {", "if m == len(issuer) {"),
    ("client auth: only a chain's first certificate considered for the authorities", "cident.cho",
     "                from = from + 3 + n + 2;\n            }\n        }\n    }\n    return hit;", "                from = len(src);\n            }\n        }\n    }\n    return hit;"),
    ("client auth: TLS 1.2 chain stops after its first certificate", "cident.cho",
     "        from = from + 3 + n + 2;\n    }\n    tls_message.put(out, 0, to - 3, 3);", "        from = len(src);\n    }\n    tls_message.put(out, 0, to - 3, 3);"),
    ("client auth: a wildcard host `*` never matches", "cident.cho",
     "if e - p == 1 && int_of(names[p]) == 42 {", "if false {"),
    ("client auth: any identity chosen whatever the host", "cident.cho",
     "                        } else if x509_names.dns_matches(names[p..e], lower) {", "                        } else if true {"),
    ("client auth: an expired leaf accepted", "cident.cho",
     "                    } else if view[x509.not_after()] < now {", "                    } else if false {"),
    ("client auth: a key that is not the leaf's accepted", "cident.cho",
     "            if m == -92 {\n                code = tls_record.client_key_mismatch();", "            if false {\n                code = tls_record.client_key_mismatch();"),
    ("client auth: a request's authorities list that does not tile accepted", "message.cho",
     "            if size < 2 || get(b, body, 2) != size - 2 || !names_tile(b, body + 2, body + size) {",
     "            if size < 2 || get(b, body, 2) != size - 2 {"),
    ("client auth: signature_algorithms twice accepted", "message.cho",
     "            if seen_sigalgs {\n                return tls_record.extension_repeat();\n            }\n            if size < 4",
     "            if size < 4"),
    ("client auth: an authorities name of length 0 accepted", "message.cho",
     "        if n == 0 || at + 2 + n > to {", "        if at + 2 + n > to {"),
    ("client auth: the engine does not choose the identity by host", "tls.cho",
     "    let id = tls_cident.select(contents(engine.ids), host);", "    let id = 0;"),
    ("client auth: a ticket stamped with the trust generation at its save, not the connection's start", "tls.cho",
     "    contents(engine.tmeta)[tls_saved.tf(e, 10)] = contents(engine.cints)[i + tls_slot.i_trust_gen()];",
     "    contents(engine.tmeta)[tls_saved.tf(e, 10)] = contents(engine.tmeta)[tls_saved.t_trust()];"),
    ("client auth: a new identity leaves saved tickets offerable", "tls.cho",
     "    contents(engine.tmeta)[tls_saved.t_trust()] = contents(engine.tmeta)[tls_saved.t_trust()] + 1;\n    return id;", "    return id;"),
    ("client auth: a replaced identity leaves saved tickets offerable", "tls.cho",
     "    if code == 0 {\n        contents(engine.tmeta)[tls_saved.t_trust()] = contents(engine.tmeta)[tls_saved.t_trust()] + 1;\n    }\n    return code;\n}\n\n// Identity `id` forgotten, its key and chain overwritten.",
     "    return code;\n}\n\n// Identity `id` forgotten, its key and chain overwritten."),
    ("client auth: a removed identity leaves saved tickets offerable", "tls.cho",
     "    let code = tls_cident.remove(contents(engine.ids), id);\n    if code == 0 {\n        contents(engine.tmeta)[tls_saved.t_trust()] = contents(engine.tmeta)[tls_saved.t_trust()] + 1;\n    }\n    return code;",
     "    let code = tls_cident.remove(contents(engine.ids), id);\n    return code;"),
    ("ALPN: an unoffered selection accepted", "client12.cho",
     "    return tls_record.alpn_selected();\n}", "    return 0;\n}"),
    ("ALPN: a selection compared by length alone", "client12.cho",
     "if m == len(name) && bytes.equal(bytes[base + at + 1..base + at + 1 + m], name) {", "if m == len(name) {"),
    ("ALPN: a selection when nothing was offered accepted", "client12.cho",
     "    if total == 0 {\n        return tls_record.unsupported_extension();\n    }", "    if total == 0 {\n        return 0;\n    }"),
    ("ALPN: the selection's start not kept", "client12.cho",
     "            ints[tls_slot.i_alpn_at()] = at + 1;", "            ints[tls_slot.i_alpn_at()] = at;"),
    ("ALPN: the extension left out of the ClientHello", "message.cho",
     "    if len(alpn) > 0 {\n        // application_layer_protocol_negotiation", "    if false {\n        // application_layer_protocol_negotiation"),
    ("ALPN: the answer's list length not checked", "message.cho",
     "    if size < 4 || get(b, body, 2) != size - 2 || int_of(b[body + 2]) != size - 3 {", "    if size < 4 || int_of(b[body + 2]) != size - 3 {"),
    ("ALPN: the answer's name length not checked", "message.cho",
     "    if size < 4 || get(b, body, 2) != size - 2 || int_of(b[body + 2]) != size - 3 {", "    if size < 4 || get(b, body, 2) != size - 2 {"),
    ("ALPN: an empty answer accepted", "message.cho",
     "    if size < 4 || get(b, body, 2) != size - 2 || int_of(b[body + 2]) != size - 3 {",
     "    if size < 3 || get(b, body, 2) != size - 2 || int_of(b[body + 2]) != size - 3 {"),
    ("ALPN: the answer twice accepted in a TLS 1.2 ServerHello", "message.cho",
     "            if alpn_at != 0 {\n                return tls_record.extension_repeat();\n            }\n            alpn_at = alpn_name(b, body, size);",
     "            alpn_at = alpn_name(b, body, size);"),
    ("ALPN: the answer twice accepted in EncryptedExtensions", "message.cho",
     "            if info[0] != 0 {\n                return tls_record.extension_repeat();\n            }\n            let start = alpn_name(b, at + 4, size);",
     "            let start = alpn_name(b, at + 4, size);"),
    ("ALPN: ALPN allowed in a TLS 1.3 ServerHello", "message.cho",
     "if reneg || ems || formats || sni || alpn_at != 0 {", "if reneg || ems || formats || sni {"),
    ("ALPN: an ALPN answer in EncryptedExtensions accepted when none was offered", "message.cho",
     "        } else if kind == 16 && offered {", "        } else if kind == 16 {"),
    ("ALPN: the unoffered selection's alert is handshake_failure", "slot.cho",
     "    if code == tls_record.alpn_selected() || code == tls_record.extension_repeat() {\n        return 47;",
     "    if code == tls_record.alpn_selected() || code == tls_record.extension_repeat() {\n        return 40;"),
    ("ALPN: the engine's default offer never used", "tls.cho",
     "        let n = default_offer(engine, wire);\n        code = start_with_wire", "        let n = 0 * default_offer(engine, wire);\n        code = start_with_wire"),
    ("ALPN: a list over the cap accepted by set_alpn_offer", "cident.cho",
     "            if e - p > 255 || n + 1 + e - p > len(out) {", "            if e - p > 255 {"),
    ("ALPN: a name over 255 bytes accepted", "cident.cho",
     "            if e - p > 255 || n + 1 + e - p > len(out) {", "            if n + 1 + e - p > len(out) {"),
    ("ALPN: the offer copied into the slot truncated", "client.cho",
     "    ints[tls_slot.i_alpn_offer_len()] = len(alpn);", "    ints[tls_slot.i_alpn_offer_len()] = len(alpn) - 1;"),
    # docs/record-in-place.md §2: resting in a work area, and the copies in bulk.
    ("area: a resting connection called again left in its rest", "tls.cho",
     "        if resting(engine, slot) {\n            unrest(engine, slot);\n        }\n        return 0;", "        return 0;"),
    ("area: a resting connection's area passed on without its core taken out", "tls.cho",
     "        unrest(engine, r);\n        core_out(engine, r);\n", "        unrest(engine, r);\n"),
    ("area: a connection comes to rest with its plaintext", "tls.cho",
     "    clear_plain(engine, contents(engine.meta)[m_lease(engine, slot)] - 1, contents(engine.meta)[m_reach(engine, slot)]);\n", ""),
    ("area: more connections rest than may", "tls.cho",
     "    return evict(engine, contents(engine.meta)[r]);", "    return 0;"),
    ("area: the last to rest given back first", "tls.cho",
     "        let first = contents(engine.meta)[r + 2] - 1;", "        let first = contents(engine.meta)[r + 3] - 1;"),
    ("area: a resting connection said to hold its area", "tls.cho",
     " && contents(engine.meta)[m_lease(engine, slot)] != 0 && !resting(engine, slot);", " && contents(engine.meta)[m_lease(engine, slot)] != 0;"),
    ("area: resting areas not counted free", "tls.cho",
     "    return contents(engine.meta)[m_free(engine)] + contents(engine.meta)[m_rest(engine) + 1];", "    return contents(engine.meta)[m_free(engine)];"),
    ("area: a dropped resting connection left in the order", "tls.cho",
     "    if resting(engine, slot) {\n        unrest(engine, slot);\n    }\n    if contents(engine.meta)[m_lease(engine, slot)] != 0 {",
     "    if contents(engine.meta)[m_lease(engine, slot)] != 0 {"),
    ("area: a resting area passed on while one is free", "tls.cho",
     "    if free > 0 && !(handshake && r >= 0) {", "    if free > 0 && r < 0 {"),
    ("area: a handshake writing a free area while one rests", "tls.cho",
     "    if free > 0 && !(handshake && r >= 0) {", "    if free > 0 {"),
    ("area: fewer allowed to rest and none given back", "tls.cho",
     "    evict(engine, n);\n    return n;", "    return n;"),
    ("area: a connection rests with its handshake's scratch", "tls.cho",
     "        if contents(engine.meta)[m_dirty(engine, slot)] == 0 && contents(engine.ints)[ai + tls_slot.i_state()] == tls_slot.state_connected() {",
     "        if contents(engine.ints)[ai + tls_slot.i_state()] == tls_slot.state_connected() {"),
    ("area: a failed connection rests", "tls.cho",
     "        if contents(engine.meta)[m_dirty(engine, slot)] == 0 && contents(engine.ints)[ai + tls_slot.i_state()] == tls_slot.state_connected() {",
     "        if contents(engine.meta)[m_dirty(engine, slot)] == 0 && contents(engine.ints)[ai + tls_slot.i_state()] != tls_slot.state_idle() {"),
    ("area: the core copied a word short", "slot.cho", "    while k < n {\n        room[k] = from[k];", "    while k < n - 1 {\n        room[k] = from[k];"),
    ("area: a word left when an area is cleared", "slot.cho", "    return bignum.zero(out);", "    return bignum.zero(out[0..len(out) - 1]);"),
    # docs/record-in-place.md §4: the record layer sealing in place and opening into the received data.
    ("record layer: the content type not written after the content", "record.cho", "    out[5 + n] = byte_of(content_type);\n", ""),
    ("record layer: the content not copied before sealing", "record.cho", "    copy_into(out[5..5 + n], plaintext);\n", ""),
    ("record layer: the IV left masked after sealing", "record.cho",
     "    xor_seq(iv, seq);\n    if code != 0 {\n        return -10;\n    }\n    return 5 + body;", "    if code != 0 {\n        return -10;\n    }\n    return 5 + body;"),
    ("record layer: the IV left masked after opening", "record.cho",
     "    xor_seq(iv, seq);\n    if code != 0 {\n        return -10;\n    }\n    return inner_of(out[0..text]);", "    if code != 0 {\n        return -10;\n    }\n    return inner_of(out[0..text]);"),
    ("record layer: the sequence number not in the nonce", "record.cho",
     "        iv[k] = byte_of(int_of(iv[k]) ^ seq >> 8 * (11 - k) & 255);", "        iv[k] = byte_of(int_of(iv[k]));"),
    ("record layer: the type byte left in the received data", "slot.cho", "            bytes[b_recv() + e + size] = byte_of(0);\n", ""),
    ("record layer: content over the limit kept in the received data", "slot.cho",
     "            zero(bytes[b_recv() + e..b_recv() + e + room]);\n", ""),
    ("record layer: a record opened in place leaves its plaintext in the input buffer", "slot.cho",
     "    zero(bytes[b_in() + 5..b_in() + 5 + text]);\n    return got;", "    return got;"),
    ("record layer: a record opened in place whose content is not moved", "slot.cho",
     "            copy_within(bytes, b_recv() + e, b_in() + 5, size);\n", ""),
    ("record layer: every record opened in place", "slot.cho", "    if text <= recv_cap() - e {", "    if false {"),
    ("record layer: a handshake message's plaintext left in the received data", "slot.cho",
     "    copy_into(out, bytes[at..at + size]);\n    return zero(bytes[at..at + size]);", "    return copy_into(out, bytes[at..at + size]);"),
    ("record layer: application data counted in the wrong state", "client.cho",
     "    if inner == tls_record.type_application_data() && state == tls_slot.state_connected() && ints[tls_slot.i_hs_fill()] == 0 {",
     "    if inner == tls_record.type_application_data() {"),
]


def cases():
    """Every connection `conformance/tls.rs` replays, as (name, lines, answers)."""
    out = []
    names = sorted(os.listdir(os.path.join(ROOT, "tests/vectors/tls")))
    for name in [n for n in names if n.startswith(("tlslite_", "openssl12_", "openssl13_"))]:
        asked, answered = [], []
        for line in open(os.path.join(ROOT, "tests/vectors/tls", name)):
            line = line.rstrip("\n")
            if line.startswith("= "):
                answered.append(line[2:])
            elif not line.startswith("#"):
                asked.append(line)
        out.append((name, asked, answered))
    # The 84 connections of the lying server, and the 77 about client certificates and ALPN
    # (`scripts/tls_liar_auth.py`, docs/tls-parity.md §6).
    for vectors in ("liar.txt", "liar_auth.txt"):
        for line in open(os.path.join(ROOT, "tests/vectors/tls", vectors)):
            line = line.rstrip("\n")
            if line.startswith("## "):
                out.append((line[3:], [], []))
            elif line.startswith("= "):
                out[-1][2].append(line[2:])
            elif not line.startswith("#"):
                out[-1][1].append(line)
    return out


# Mutants that change no behaviour the client can reach, each with the argument. Such a mutant must survive;
# one that is killed was not equivalent, and the run fails.
EQUIVALENT = {
    "a released area's opened record kept":
        "only a TLS 1.2 record is opened into `b_plain` since docs/record-in-place.md §4.2 (a TLS 1.3 record is opened into "
        "the received data), and no connection here is TLS 1.2 through the engine (docs/tls-memory.md §9, item 3): "
        "unreachable by these tests, not harmless; `tls.residue` would count it",
    "ALPN: an ALPN answer in EncryptedExtensions accepted when none was offered":
        "the parser then returns the protocol's range, and `tls_client12.take_alpn` refuses it with the same tag "
        "(`tls-unsupported-extension`) because the offer is empty: two checks for one rule, and the first is defence in depth",
    "ALPN: a name over 255 bytes accepted":
        "a name over 255 bytes is at least 257 bytes in wire form, which the offer's cap of 256 refuses with the same tag "
        "(`tls-alpn-list`) on the next test; the 255 limit keeps `byte_of(e - p)` from trapping should the cap ever grow",
}


def ticket_cases():
    """`tests/vectors/tls/tickets.txt`'s cases and `tickets_auth.txt`'s, as (name, lines, answers)."""
    out = []
    for vectors in ("tickets.txt", "tickets_auth.txt"):
        for line in open(os.path.join(ROOT, "tests/vectors/tls", vectors)):
            line = line.rstrip("\n")
            if line.startswith("## "):
                out.append((line[3:], [], []))
            elif line.startswith("= "):
                out[-1][2].append(line[2:])
            elif not line.startswith("#"):
                out[-1][1].append(line)
    return out


def build(cancho, program, pkg, out, engine=False):
    files = [os.path.join(pkg, f) for f in (FILES + SERVER_FILES if engine else FILES[:6])]
    x509 = ["verify.cho", "names.cho", "x509.cho", "key.cho"]
    r = subprocess.run([cancho, "build", "--std", os.path.join(ROOT, "tests/programs", program), *files,
                        *[os.path.join(ROOT, "packages/x509", f) for f in x509],
                        "-o", out], capture_output=True, text=True)
    return r.returncode == 0, r.stderr


def replay(driver, connections):
    """The first connection whose answers differ, or None."""
    for name, asked, answered in connections:
        try:
            r = subprocess.run([driver], input="\n".join(asked) + "\n", capture_output=True, text=True, timeout=60)
        except subprocess.TimeoutExpired:
            return f"{name}: timed out"
        if r.stdout.splitlines() != answered:
            return f"{name} (exit {r.returncode})"
    return None


def read_record(conn, got):
    while True:
        if len(got) >= 5 and len(got) >= 5 + int.from_bytes(got[3:5], "big"):
            n = 5 + int.from_bytes(got[3:5], "big")
            rec = bytes(got[:n])
            del got[:n]
            return rec
        try:
            chunk = conn.recv(65536)
        except OSError:
            return None
        if not chunk:
            return None
        got += chunk


def serve_streams(tls_many, chunk, cut):
    """`tls_many` against the recorded streams; None when it ends as it must."""
    streams, seed, want = {}, None, []
    for line in open(os.path.join(ROOT, "tests/vectors/tls/streams.txt")):
        if "seed " in line:
            seed = line.split("seed ")[1][:64]
        if line.startswith("#"):
            continue
        hello, flight, reply, n, digest = line.split()
        streams[bytes.fromhex(hello)] = (bytes.fromhex(flight), bytes.fromhex(reply))
        want.append(f"{n} {digest}")
    listener = socket.socket()
    listener.bind(("127.0.0.1", 0))
    listener.listen(128)

    def handle(conn):
        try:
            got = bytearray()
            hello = read_record(conn, got)
            if hello not in streams:
                return
            flight, reply = streams[hello]
            conn.sendall(flight)
            seen = 0
            while seen < 2:
                r = read_record(conn, got)
                if r is None:
                    return
                seen += r[0] == 23
            if cut:
                conn.sendall(reply[:-24])
                conn.shutdown(socket.SHUT_WR)
            else:
                conn.sendall(reply)
            while read_record(conn, got) is not None:
                pass
        except OSError:
            pass
        finally:
            conn.close()

    def accept():
        for _ in range(64):
            try:
                conn, _ = listener.accept()
            except OSError:
                return
            threading.Thread(target=handle, args=(conn,), daemon=True).start()

    threading.Thread(target=accept, daemon=True).start()
    pem = open(os.path.join(ROOT, "tests/vectors/tls/streams.pem"), "rb").read()
    try:
        r = subprocess.run([tls_many, "127.0.0.1", str(listener.getsockname()[1]), "liar.cancho.test", "64",
                            chunk, seed], input=pem, capture_output=True, timeout=90)
    except subprocess.TimeoutExpired:
        listener.close()
        return "streams: timed out"
    listener.close()
    lines = r.stdout.decode().splitlines()
    if cut:
        if lines[-1:] != ["done ok=0 failed=64"] or any(l.split()[2] != "tls-peer-closed" for l in lines[:64]):
            return f"streams cut short: {lines[-1:]}"
        return None
    if lines[-1:] != ["done ok=64 failed=0"] or sorted(" ".join(l.split()[3:5]) for l in lines[:64]) != sorted(want):
        return f"streams: {lines[-1:]}"
    return None


def pool(cancho, pkg, work):
    """`tests/programs/tls_pool.cho`: the engines with as many areas as slots, with fewer and with one; with server
    tickets and resumption, and with a client identity."""
    exe = os.path.join(work, "tls_pool")
    ok, err = build(cancho, "tls_pool.cho", pkg, exe, engine=True)
    if not ok:
        return "BUILD " + err.strip().splitlines()[0]
    vectors = os.path.join(ROOT, "tests/vectors/tls/echo")
    stdin = b"\0".join(open(os.path.join(vectors, f), "rb").read() for f in ("ca.pem", "first/chain.pem", "first/key.pem"))
    for config in (["8", "8", "40", "1"], ["8", "3", "40", "2"], ["8", "1", "40", "3"], ["5", "2", "60", "5"],
                   ["8", "3", "20", "7", "tickets"], ["6", "1", "20", "8", "tickets", "mutual"]):
        try:
            r = subprocess.run([exe, *config], input=stdin, capture_output=True, timeout=120)
        except subprocess.TimeoutExpired:
            return f"tls_pool {' '.join(config)}: timed out"
        lines = r.stdout.decode().splitlines()
        if r.returncode != 0 or not lines or any(not l.startswith("ok ") for l in lines):
            return f"tls_pool {' '.join(config)}: " + next((l for l in lines if not l.startswith("ok ")), f"exit {r.returncode}")
    return None


def evidence(cancho, pkg, work, engine):
    """None when the package passes everything, else what failed."""
    driver = os.path.join(work, "driver")
    ok, err = build(cancho, "tls_driver.cho", pkg, driver)
    if not ok:
        return "BUILD " + err.strip().splitlines()[0]
    found = replay(driver, cases())
    if found:
        return found
    # The record layer on a slot's own slices (docs/record-in-place.md §4.2).
    opener = os.path.join(work, "record_open")
    ok, err = build(cancho, "record_open.cho", pkg, opener)
    if not ok:
        return "BUILD " + err.strip().splitlines()[0]
    r = subprocess.run([opener], capture_output=True, text=True, timeout=60)
    if r.returncode != 0 or any(not l.startswith("ok ") for l in r.stdout.splitlines()):
        return "record_open: " + next((l for l in r.stdout.splitlines() if not l.startswith("ok ")), f"exit {r.returncode}")
    tickets = os.path.join(work, "tickets")
    ok, err = build(cancho, "tls_tickets.cho", pkg, tickets, engine=True)
    if not ok:
        return "BUILD " + err.strip().splitlines()[0]
    found = replay(tickets, ticket_cases())
    if found or not engine:
        return found
    many = os.path.join(work, "tls_many")
    ok, err = build(cancho, "tls_many.cho", pkg, many, engine=True)
    if not ok:
        return "BUILD " + err.strip().splitlines()[0]
    found = serve_streams(many, "1", False) or serve_streams(many, "65536", False) or serve_streams(many, "65536", True)
    return found or pool(cancho, pkg, work)


def main():
    cancho = sys.argv[1]
    # `--only <text>`, once or more: just the mutants whose name contains one (the unmutated package still runs first).
    only = [sys.argv[i + 1] for i, a in enumerate(sys.argv) if a == "--only"] or None
    work = tempfile.mkdtemp(prefix="tls-mutants-")
    pkg = os.path.join(work, "tls")
    src = os.path.join(ROOT, "packages/tls")
    shutil.copytree(src, pkg)
    base = evidence(cancho, pkg, work, True)
    if base:
        print(f"the unmutated package fails: {base}")
        sys.exit(1)
    print("unmutated: passes")
    survived = 0
    run = [m for m in MUTANTS if only is None or any(o in m[0] for o in only)]
    if "--shard" in sys.argv:
        # Mutant i runs in shard i mod n, so n processes share the list (each builds its own programs), as
        # `tls_server_mutants.py --shard` does.
        k, n = (int(x) for x in sys.argv[sys.argv.index("--shard") + 1].split("/"))
        run = [m for i, m in enumerate(run) if i % n == k]
    for name, file, old, new in run:
        text = open(os.path.join(src, file)).read()
        assert text.count(old) == 1, f"{name}: the text occurs {text.count(old)} times"
        open(os.path.join(pkg, file), "w").write(text.replace(old, new))
        found = evidence(cancho, pkg, work, file in ("tls.cho", "slot.cho", "saved.cho") or "end of the socket" in name)
        shutil.copy(os.path.join(src, file), os.path.join(pkg, file))
        if name in EQUIVALENT:
            if found is None:
                print(f"equivalent {name}: {EQUIVALENT[name]}")
            else:
                survived += 1
                print(f"KILLED, so not equivalent: {name}: {found}")
        elif found is None or found.startswith("BUILD"):
            survived += 1
            print(f"SURVIVED {name}" + (f": {found}" if found else ""))
        else:
            print(f"killed   {name}: {found}")
    shutil.rmtree(work, ignore_errors=True)
    equivalent = sum(1 for m in run if m[0] in EQUIVALENT)
    print(f"{len(run) - survived - equivalent} of {len(run)} mutants killed, {equivalent} equivalent (argued in EQUIVALENT)")
    sys.exit(1 if survived else 0)


if __name__ == "__main__":
    main()
