# mcpobserve

Zero-dependency Go observability proxy for **MCP stdio servers**. It spawns the real MCP server as a child process, forwards stdio **verbatim** in both directions, and taps the JSON-RPC stream to export Prometheus metrics on `127.0.0.1:9464/metrics` (default). Go standard library only — adding an external dependency violates the core promise (auditable, offline, single static binary).

## Commands
```bash
make build          # ./bin/mcpobserve
make test           # go test ./...
make smoke          # build proxy + testdata/fakeserver, run scripts/smoke.sh end-to-end
make vet            # go vet ./...
make verify         # full harness: test, race, vet, smoke, static binary, zero deps
make fmt            # gofmt -w .
go test ./internal/jsonrpc -run TestName     # single test
```

## Architecture

Data flow: client stdin → `proxy.relay` (c2s) → server stdin; server stdout → `proxy.relay` (s2c) → client stdout. Each relay forwards raw bytes **first** (chunked, streaming), then parses a copy for metrics (`proxy.observe`). Requests and responses are correlated through a `sync.Map` keyed `(origin direction, id)` — MCP is bidirectional (servers can call clients) and the two sides' id namespaces are independent.

- `main.go` — manual flag parsing (to honour the `--` separator), metrics HTTP server, signal handling, wiring proxy to os stdio.
- `internal/proxy` — child process lifecycle, the two relay goroutines, request/response correlation, all metric emission.
- `internal/jsonrpc` — minimal message parsing + `Kind()` classification (request/notification/response by presence of id/method). Never re-serialises.
- `internal/metrics` — hand-rolled registry (counters, gauges, histograms) emitting Prometheus text exposition format. No client library.
- `testdata/fakeserver` — fake MCP server used only by the smoke test.
- `examples/` — sample client configs (e.g. `claude_desktop_config.json`).

## Invariants (do not break)

- **stdout is the protocol.** All logging goes to stderr or `--log-file`, never stdout.
- **Forward before observing.** Parse failures are counted (`mcp_unparsed_messages_total`) and swallowed; observation must never mutate, drop, or stall the stream. Same for `/metrics`: `WritePrometheus` renders under lock into a buffer and writes to the socket outside the lock — never hold the registry mutex across network I/O.
- **Metric names and labels are public API.** Documented in README.md and asserted in the smoke test — don't rename without updating both and saying why. Label sets are consistent per metric: `tool` is always present on `mcp_requests_total`/`mcp_request_duration_seconds` (empty string outside `tools/call`).
- **Honest cardinality, bounded memory.** `tool` label values are server-defined, not finite by protocol — README says so explicitly; never reintroduce a "bounded by design" claim. The bounds actually enforced: the `--max-message-bytes` parse cap (oversize messages are forwarded, counted, never parsed) and the 10k pending-correlation cap.
- **Correlation is direction-scoped.** Pending requests are keyed `(origin direction, id)`, never raw id alone.
- **Lifecycle must never deadlock.** `Run` gates on the s2c relay and `cmd.Wait` only — never join the c2s relay (it can stay blocked on client stdin forever after the child dies). Context cancellation SIGTERMs the child; `cmd.WaitDelay` escalates to SIGKILL.
- **Chunked `bufio.Reader.ReadSlice`, not `Scanner`** in the relay — large tool results must stream through untruncated with bounded buffering.

## Cross-reference

`~/Projek/abudzar.io` presents this repo as the credibility anchor and links to the GitHub repo and its "Why this exists" section. If you rename or remove README sections, change the repo URL/visibility or alter public positioning, check the landing page for stale links and copy.

## Verification
1. `make verify` passes locally (CI also runs this).
2. `scripts/smoke.sh` confirms exact metric lines in `/metrics`.
3. A built artifact stays zero deps:
   ```bash
   go version -m ./bin/mcpobserve | grep -E '^\s+dep\b' | wc -l   # should be 0
   ```
