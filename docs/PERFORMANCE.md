# Performance and stability budgets

Each budget is measured by a benchmark (engine: `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing
--filter Benchmark` on macOS, release build; the benchmark suites are skipped without the variable; app:
Instruments on the oldest supported device). A PR that moves a budgeted path states the before/after numbers.
Initial values are targets, to be confirmed by measurement in the lots that build them.

| Path | Budget | Measured in |
|---|---|---|
| Argon2id, 64 MiB, 2 iterations, parallelism 2 | ≤ 1.5× the reference C implementation on the same machine | LOT-005 |
| ChaCha20 / Salsa20 keystream (inner stream, ChaCha20 outer cipher), 1 MiB | No threshold yet: protected values must never show in an unlock profile. Measured: 390 MB/s ChaCha20, 386 MB/s Salsa20 (Linux x86-64 Xeon 2.1 GHz, release, best of 10; `KDBXKIT_BENCHMARK=1`) | LOT-004 |
| Twofish-CBC decryption (outer cipher of Twofish files, G14), 1 MiB | No threshold: read-only legacy cipher. Measured: 177 MB/s (Linux x86-64 Xeon 2.1 GHz, Swift 6.2.4, release, best of 10; `KDBXKIT_BENCHMARK=1`) | LOT-019 |
| Open + decrypt + parse a 5 000-entry database (after KDF) | ≤ 300 ms | LOT-010 |
| Peak memory while parsing that database | ≤ 3× the decrypted XML size; streaming, no DOM | LOT-010, LOT-012 |
| Search across 5 000 entries | ≤ 16 ms per keystroke | LOT-024 |
| Save (serialise + encrypt + verify), 5 000 entries | ≤ 500 ms after KDF | LOT-013, LOT-041 |
| AutoFill extension: launch to list | ≤ 1 s with quick unlock; peak memory measured on device, KDF pre-flight refuses what would not fit | LOT-030, LOT-031 |
| Cold app launch to unlock screen | ≤ 400 ms | LOT-023 |

## Measurements

| Path | Command | Result |
|---|---|---|
| Argon2id, 64 MiB, t=2, p=2 | `KADBIX_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter benchmarkArgon2id` (best of 5, matrix zeroing included) against the wall time of `printf '%s' <32 chars> \| argon2 <32-char salt> -id -t 2 -k 65536 -p 2 -r` | LOT-005, Linux x86-64 cloud container (4 vCPU Xeon 2.1 GHz, AVX-512), Swift 6.2.4: Kadbix 64–77 ms, `argon2` 0~20190702 CLI 61–67 ms wall (process start included): 1.05× to 1.25×, within budget. Zeroing the 64 MiB matrix costs 3–6 ms of that. Apple M4: see the Apple row below |
| Open a KDBX 4 file after the KDF (header hash and HMAC, block HMACs, AES-256-CBC or ChaCha20, GZip) | `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter KDBXPayloadBenchmark` (best of 20) | LOT-008, same Linux container, Swift 6.2.4: the four pykeepass fixtures (2–7 KB) 0.01–0.04 ms; a synthetic 8 MiB payload (4.6 MB GZip, AES-256) 64–67 ms (two runs, before and after the review round). Full open with the fixtures' cheap KDFs (1000 AES rounds, Argon2 1 MiB): 1.6–2.7 ms. No budget for this stage alone; the 300 ms budget (open + decrypt + parse, 5 000 entries) is measured in LOT-010 |
| Open after the KDF + parse a synthetic 5 000-entry KDBX 4 database (50 groups, 5 strings per entry with the password protected, Times, AutoType, 1 000 history items; 5.6 MB XML, GZip, AES-256) | `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter DatabaseParseBenchmark` (best of 10; memory: one parse, Linux `/proc/self/status` peak RSS after `malloc_trim` and a `clear_refs` reset) | LOT-010, same Linux container, Swift 6.2.4: **237–256 ms** open after the KDF + parse (three runs; the parse alone 232–251 ms, of which Foundation's `XMLParser` with an empty delegate takes about 86 ms): within the 300 ms budget. Peak memory of the parse **2.60–2.69× the XML** (14.6–15.1 MB; unchanged after review round 1: 239–242 ms, 2.67–2.69×), within 3×; the model itself holds 1.5–1.6× (8.6–9.0 MB). Feeding the parser through an `InputStream` matters: with `XMLParser(data:)` libxml2 copies the whole document and the peak was 3.5–3.6×. After review round 2 (allowlist pre-scan of the bytes before the parser): 242–256 ms, peak 2.43×. Apple M4: see the Apple row below (peak memory not measured there: the benchmark reads Linux `/proc`) |
| XML pre-scan (`XMLPreScan`, allowlist before `XMLParser`), 100 MB inputs; the 4 000 000 unknown `<a/>` flood | same command, test `preScan` | LOT-010 review round 2, same Linux container, release, three runs: a 100 MB comment 152–167 ms, a CDATA section 93–99 ms, an unterminated declaration 101–112 ms (refused), text 87–89 ms; linear, no allocation, `shouldCancel` every 8 MiB. The flood (16 MB of XML) is refused in 0.66–0.73 s |
| Save a synthetic 5 000-entry database (the parse benchmark's document read into the model; inner header, XML, GZip, AES-256 or ChaCha20, HMAC blocks, read-back check; AES-KDF with one round) | same command, test `saveFiveThousandEntries` (in the parse benchmark's serialized suite, so it never runs beside the memory measurement; best of 10) | LOT-013, same Linux container, Swift 6.2.4, two runs: **AES-256 284–367 ms, ChaCha20 278–319 ms**: within the 500 ms budget. File 293 KB. LOT-041 part 1 (the read-back also compares the model census), same container, one run: AES-256 305 ms, ChaCha20 319 ms: no measurable change |
| Merge two versions of the 5 000-entry vault of the parse benchmark, 500 entries edited on each side, 50 on both (three-way: the opened version too) | `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter mergeFiveThousandEntries` (best of 10) | LOT-016, Linux x86-64 cloud container, Swift 6.2.4, 2026-12-26: **plan 138 ms, merge 70 ms**. No budget yet: it runs once, when a save finds the file changed |
| Wiping of the storage secrets leave (#363): Argon2id 64 MiB t=2 p=2, and the save of 5 000 entries, before and after | the two commands above, old and new builds run in turn, order alternated | Linux x86-64 cloud container, Swift 6.2.4, 2026-12-25: **Argon2id 54.5 ms before, 54.7 ms after** (means of 16 runs each, best of 5 per run; single runs 51–62 ms): no change; **save 431 ms before, 439 ms after** (means of 6 runs each, both ciphers): about 2 % slower, within 500 ms |
| Apple M4 Mac (macOS 27.2, 10 cores, 16 GB), Swift 6.4.2 (Xcode 27.2), release, all of the above | `KDBXKIT_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter Benchmark`; Argon2: `KADBIX_BENCHMARK=1 … --filter benchmarkArgon2id` (three runs) against the `argon2` 20190702 CLI's own timer (Homebrew, `-id -t 2 -k 65536 -p 2`, five runs) | 2026-12-03, master `cffdad4`, Mac session: **Argon2id 64 MiB t=2 p=2 22.3–22.5 ms** vs the CLI 65–70 ms (0.33×, within ≤ 1.5×); ChaCha20 704 MB/s, Salsa20 714 MB/s; Twofish-CBC decrypt 335 MB/s; open after the KDF: pykeepass fixtures 0.011–0.034 ms, synthetic 8 MiB payload 16.5 ms; **5 000 entries open after the KDF + parse 180.6 ms** (parse alone 179.2 ms), within 300 ms; pre-scan 100 MB: comment 80 ms, CDATA 83 ms, unterminated declaration 70 ms, text 45 ms; the 4 000 000 `<a/>` flood refused in 413 ms. iPhone/iPad device figures: still to measure (needs a benchmark run on device) |

## Stability rules

- Parsers never crash: fuzz and property tests on every decoder (LOT-012).
- A save is never reported successful before the written file has been read back and verified (ADR 0004).
- State restoration after the system kills the app; the open item survives fold/unfold and window resizes.
- Crash-free sessions target ≥ 99.9 % from the first TestFlight build (Xcode Organizer; no third-party SDK).
