# lean-tool

A 100% pure [`errand-lang`](https://github.com/MavenRain/errand-lang) CLI for Lean 4 proof development:

1. **Fused semantic + `.olean` graph search (`index`, `search`, `search-json`)**:
   - Indexes a Lean 4 file's transitive import closure using [`lean4-olean-graph`](https://github.com/MavenRain/lean4-olean-graph) (`--symbols-tsv --internal-refs-only`) and local Ollama `CodeRankEmbed` embeddings.
   - Packs 768-dimensional L2-normalized embeddings into compact little-endian signed 16-bit integer buffers (`1,536` bytes per declaration, `< 1.5e-5` per-coordinate quantization error).
   - Scores every candidate directly in pure `errand-lang` using zero-copy `bytesSlice` views and `errand-lang`'s core `bytesDotI16` primitive.
   - Prunes unimported, private, and stale declarations against the exact `.olean` closure and applies a `+0.08` 1-hop graph boost (`+85894103` in scaled `32767^2` units) for exact symbol dependency neighbors.
2. **Deterministic single-process Lean 4 tactic probing (`probe`)**:
   - Extracts a target `theorem`/`lemma` signature plus full file preamble (preserving Lean 4 `module` / `public import` headers).
   - Evaluates a 10-tactic battery (`rfl`, `simp`, `simp_all`, `split_ifs <;> assumption`, `split_ifs <;> simp_all`, `aesop`, `omega`, `decide`, `tauto`, `grind`) in a single `lean` invocation by parsing diagnostic line numbers.
   - Confirms the first error-free candidate in isolation (exit 0 and no `sorry` warning) before printing the verified proof.

Zero C helper binaries and zero Python: the entire tool is a single total, typechecked `errand-lang` program ([lean_tool.lang](lean_tool.lang)) compiled to a standalone native binary via `langc build`.

## Prerequisites

- [`errand-lang`](https://github.com/MavenRain/errand-lang) (`langc` with `bytesDotI16` support, commit `d022416` or later)
- [`lean4-olean-graph`](https://github.com/MavenRain/lean4-olean-graph) (`olean-graph` with `--symbols-tsv --internal-refs-only`, commit `f60c998` or later)
- Local Ollama serving `CodeRankEmbed` (default model: `hf.co/brandtcormorant/CodeRankEmbed-Q8_0-GGUF:Q8_0`, overridable via `LEAN_TOOL_MODEL`)
- Lean 4 + `lake` (for `probe` and pre-built `.olean` files for `olean-graph`)

## Build and Test

```sh
# Format check, typecheck, and run all 12 pure errand-lang unit tests
make test

# Compile standalone native binary to build/lean-tool
make build

# Optional: install to ~/.local/bin/lean-tool
make install
```

## Usage

```text
Usage:
  lean-tool index <lean_file> [index_prefix] [repo_dir]
  lean-tool search <lean_file> <query> [top_k] [index_prefix]
  lean-tool search-json <lean_file> <query> [top_k] [index_prefix]
  lean-tool probe <lean_file> <decl_name> [repo_dir]
```

### 1. Build a closure index

```sh
./build/lean-tool index path/to/MyFile.lean
```

This walks the transitive `.olean` import closure of `MyFile.lean` via `olean-graph --symbols-tsv --internal-refs-only`, chunks all public declarations in pure `errand-lang`, embeds them via Ollama `CodeRankEmbed`, and writes two compact files atomically:

- `<prefix>.chunks.tsv`: 6-column TSV metadata (`module`, `line`, `kind`, `name`, `is_priv`, `head`)
- `<prefix>.vecs.bin`: flat packed little-endian `i16` embedding matrix (`N * 1536` bytes)

To keep bump-arena memory strictly bounded on repositories of any size, `index` isolates each module in a child `_index-mod` worker and each 16-declaration batch in a child `_embed-batch` worker (both invoking the same compiled `lean-tool` binary).

### 2. Search within the exact `.olean` import closure

```sh
./build/lean-tool search path/to/MyFile.lean "withQueryLog bind lemma" 8
```

Machine-readable strict RFC 8259 JSON output:

```sh
./build/lean-tool search-json path/to/MyFile.lean "withQueryLog bind lemma" 8
```

### 3. Deterministic tactic probe

```sh
./build/lean-tool probe path/to/MyFile.lean my_theorem_name
```

Outputs `[probe:PASS]` with the verified proof body (exit 0) or `[probe:FAIL]` with diagnostics (exit 1).

## Configuration (Environment Variables)

| Variable | Default | Purpose |
| --- | --- | --- |
| `LEAN_TOOL_REPO` | auto-detected (walks up to `lakefile.toml` / `lakefile.lean`) | Lean 4 Lake project root |
| `LEAN_TOOL_OLEAN_GRAPH` | `olean-graph` | Path to `lean4-olean-graph` executable |
| `LEAN_TOOL_BIN` | `./build/lean-tool` or `lean-tool` | Path to `lean-tool` binary for `index` workers |
| `LEAN_TOOL_OLLAMA` | `http://127.0.0.1:11434/api/embed` | Ollama embeddings endpoint |
| `LEAN_TOOL_MODEL` | `hf.co/brandtcormorant/CodeRankEmbed-Q8_0-GGUF:Q8_0` | Ollama embedding model name |
| `LEAN_TOOL_CACHE_DIR` | `/tmp/lean-tool-cache` | Cache directory for `.tsv` closures, Lean env, and default indexes |
| `LEAN_TOOL_INDEX` | `<cache_dir>/index-<sha16(repo)>` | Default index prefix (`<prefix>.chunks.tsv` + `<prefix>.vecs.bin`) |
| `LEAN_TOOL_JSON` | `0` | Set to `1` to emit JSON from `search` |

## Verified Live Measurements

Tested end-to-end on [ArkLib](https://github.com/Verified-zkEVM/ArkLib) (`ArkLib/Interactive/NonInteractive/Composition/KnowledgeHelpers.lean`, Lean 4.36.0) with local Ollama `CodeRankEmbed-Q8_0` and `lean4-olean-graph --symbols-tsv --internal-refs-only`:

- **Closure projection**: `148` transitive ArkLib + VCVio modules (`4,200` exported public symbols), `1.28 MB` deterministic TSV (45x smaller than the equivalent 58 MB JSON graph).
- **Pure `errand-lang` indexing (`index`)**: `148/148` modules resolved, `2,508` declarations chunked and embedded into `3.85 MB` (`3,852,288` bytes) of packed little-endian `i16` vectors (`91.9s` cold on Apple Silicon).
- **Pure `errand-lang` fused search (`search` / `search-json`)**: `353 ms` end-to-end (including Ollama query embedding, closure loading, 1-hop graph boost, and `bytesDotI16` scoring across all `2,508` vectors), ranking `OracleComp.withQueryLog_bind` `#1` (`0.8250 +graph`).
- **Pure `errand-lang` tactic probing (`probe`)**: `~500 ms` warm end-to-end (`~270 ms` 10-tactic single-process batch + `~230 ms` isolated confirmation) across `rfl`, `simp`, `omega`, and fail-closed rejection on unprovable goals.

## License

MIT. See [LICENSE](LICENSE).
