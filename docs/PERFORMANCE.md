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
| Argon2id, 64 MiB, t=2, p=2 | `KADBIX_BENCHMARK=1 swift test -c release -Xswiftc -enable-testing --package-path Packages/KDBXKit --filter benchmarkArgon2id` (best of 5, matrix zeroing included) against the wall time of `printf '%s' <32 chars> \| argon2 <32-char salt> -id -t 2 -k 65536 -p 2 -r` | LOT-005, Linux x86-64 cloud container (4 vCPU Xeon 2.1 GHz, AVX-512), Swift 6.2.4: Kadbix 64–77 ms, `argon2` 0~20190702 CLI 61–67 ms wall (process start included): 1.05× to 1.25×, within budget. Zeroing the 64 MiB matrix costs 3–6 ms of that. macOS/iOS figure: to measure on the Mac |

## Stability rules

- Parsers never crash: fuzz and property tests on every decoder (LOT-012).
- A save is never reported successful before the written file has been read back and verified (ADR 0004).
- State restoration after the system kills the app; the open item survives fold/unfold and window resizes.
- Crash-free sessions target ≥ 99.9 % from the first TestFlight build (Xcode Organizer; no third-party SDK).
