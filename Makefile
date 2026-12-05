# Endless Realm — common commands. Versions are pinned in tools/versions.env.
include tools/versions.env
export

GO        ?= go
GOTOOLCHAIN := go$(GO_VERSION)
export GOTOOLCHAIN
ROOT      := $(abspath .)
TOOLS     := $(ROOT)/.tools
PROTOC    := $(TOOLS)/bin/protoc
PATH      := $(TOOLS)/bin:$(PATH)
export PATH

# Interpolation of ${GO_VERSION} / ${POSTGRES_IMAGE} in docker-compose.yml.
# Raw `docker compose up` still works: the compose file keeps `:-` defaults.
COMPOSE   ?= docker compose --env-file tools/versions.env

.PHONY: dev test proto proto-check run vet smoke wait-healthz client-test fixtures-parity data-validate sync-client-data check-client-data ledger-schema-check

# Starts Postgres and the game server. Connect the Godot client to
# ws://localhost:8080/ws (configure the address; do not hard-code localhost
# if testing on an Android device).
dev:
	$(COMPOSE) up --build

# CI runs `make test` with GOFLAGS='-timeout=3m -count=1' (PR #5). Go applies
# only the flags each subcommand knows, so `go vet` ignores those test flags.
# -count=1 is also on the test command line so a local `make test` without
# GOFLAGS does not reuse cached results; a duplicate -count=1 is harmless.
# Do not add -timeout here: a command-line timeout would override CI's GOFLAGS.
vet:
	cd server && $(GO) vet ./...

test: vet
	cd server && $(GO) test -race -count=1 ./...

run:
	cd server && $(GO) run ./cmd/server

# Headless GUT 9.7.1 for the Godot client. Installs the addon if missing.
# Override the binary with GODOT=/path/to/godot if it is not on PATH.
GODOT ?= godot
client-test:
	@if [ ! -f client/project.godot ]; then echo "client/project.godot not found" >&2; exit 1; fi
	@if [ ! -f client/addons/gut/gut_cmdln.gd ]; then \
		.github/scripts/install-gut.sh client $(GUT_VERSION) $(GUT_SHA256); \
	fi
	@mkdir -p client/test_results
	$(GODOT) --headless --path client --import
	@# GUT exits 0 when a test script fails to parse (it just skips it). The post-run
	@# hook in client/.gutconfig.json fails that run; check-gut-log.sh is the backstop.
	set -o pipefail; $(GODOT) --headless --path client -s addons/gut/gut_cmdln.gd \
		-gdir=res://tests -ginclude_subdirs -gexit \
		-gjunit_xml_file=res://test_results/junit.xml 2>&1 | tee client/test_results/gut.log
	.github/scripts/check-gut-log.sh client/test_results/gut.log client/tests
	python3 .github/scripts/check-junit.py client/test_results/junit.xml

# Keep a packed copy of the shared data pack under client/data (res://data)
# so editor and export load the same files. data/ remains the source of truth.
# Every data/*.json and data/dungeons/*.json is synced; schema/ and README stay only in data/.
sync-client-data:
	@mkdir -p client/data client/data/dungeons
	@cp -f data/*.json client/data/
	@if [ -d data/dungeons ]; then cp -f data/dungeons/*.json client/data/dungeons/; fi

check-client-data:
	@set -e; \
	for f in data/*.json; do \
		b=$$(basename "$$f"); \
		if [ ! -f "client/data/$$b" ] || ! cmp -s "$$f" "client/data/$$b"; then \
			echo "client/data/$$b is out of sync with data/$$b. Run 'make sync-client-data' and commit the copy." >&2; \
			exit 1; \
		fi; \
	done; \
	for f in client/data/*.json; do \
		b=$$(basename "$$f"); \
		if [ ! -f "data/$$b" ]; then \
			echo "client/data/$$b has no source in data/. Remove it or add the source file." >&2; \
			exit 1; \
		fi; \
	done; \
	if [ -d data/dungeons ]; then \
		mkdir -p client/data/dungeons; \
		for f in data/dungeons/*.json; do \
			[ -f "$$f" ] || continue; \
			b=$$(basename "$$f"); \
			if [ ! -f "client/data/dungeons/$$b" ] || ! cmp -s "$$f" "client/data/dungeons/$$b"; then \
				echo "client/data/dungeons/$$b is out of sync with data/dungeons/$$b. Run 'make sync-client-data' and commit the copy." >&2; \
				exit 1; \
			fi; \
		done; \
		for f in client/data/dungeons/*.json; do \
			[ -f "$$f" ] || continue; \
			b=$$(basename "$$f"); \
			if [ ! -f "data/dungeons/$$b" ]; then \
				echo "client/data/dungeons/$$b has no source in data/dungeons/. Remove it or add the source file." >&2; \
				exit 1; \
			fi; \
		done; \
	fi

# Shared data pack: JSON parse + schema checks (requires check-jsonschema),
# pattern-reference and damage_key checks (content-v0.1 §5), the offline ledger
# schema check (stdlib sqlite3 only), and packed-copy sync.
data-validate:
	python3 .github/scripts/validate-data.py
	python3 .github/scripts/test_validate_data.py
	python3 .github/scripts/check-ledger-schema.py
	@$(MAKE) check-client-data

# Go and GDScript must agree on fixtures/pcg32, fixtures/patterns, and
# fixtures/gear. Runs server/internal/sim tests (including the golden
# PCG32 and pattern fixtures), server/internal/gear (gear parity runner),
# and the full GUT suite, which includes test_pcg32.gd, test_pattern.gd,
# test_combat.gd, and test_gear_parity.gd.
# fixtures/gear/ is not loaded by the pattern or PCG32 globbers.
fixtures-parity:
	cd server && $(GO) test -race -count=1 ./internal/sim ./internal/gear
	@$(MAKE) client-test

# Regenerates server/internal/protocol/v1/protocol.pb.go from proto/v1.
# Generated Go is committed so `go test` does not require protoc.
proto: $(PROTOC) $(TOOLS)/bin/protoc-gen-go
	$(PROTOC) -I proto \
		--go_out=server \
		--go_opt=module=github.com/Karyu42/endless-realm/server \
		proto/v1/protocol.proto

# GDScript codecs for the Godot host (pinned generator, separate from the
# Go `proto` target for now). See tools/proto/gen-gdscript-proto.sh.
proto-gdscript:
	GODOT="$(GODOT)" tools/proto/gen-gdscript-proto.sh

# Fails if `make proto` would change or add committed files.
proto-check: proto
	@if [ -n "$$(git status --porcelain --untracked-files=all -- proto server/internal/protocol/v1)" ]; then \
		echo "make proto changed or added files. Run 'make proto' and commit the result." >&2; \
		git status --porcelain --untracked-files=all -- proto server/internal/protocol/v1; \
		git diff -- proto server/internal/protocol/v1; \
		exit 1; \
	fi
	@git diff --exit-code -- proto server/internal/protocol/v1

# Compose up, wait until /healthz is ready, run the CI smoke bot, then down.
# Requires Docker. Without Docker, run `make run` and in another shell:
#   cd server && go run ./cmd/bot -url ws://127.0.0.1:8080/ws -clients=1 -seed=1 -mult=1.0
smoke:
	$(COMPOSE) up --build --detach --wait --wait-timeout 300
	@status=0; \
	$(MAKE) wait-healthz || status=$$?; \
	if [ $$status -eq 0 ]; then \
		mkdir -p $(TOOLS); \
		(cd server && $(GO) build -o $(TOOLS)/er-bot ./cmd/bot) || status=$$?; \
	fi; \
	if [ $$status -eq 0 ]; then \
		$(TOOLS)/er-bot -url ws://127.0.0.1:8080/ws -clients=1 -seed=1 -mult=1.0 || status=$$?; \
	fi; \
	$(COMPOSE) down --remove-orphans || true; \
	exit $$status

wait-healthz:
	@i=0; \
	while [ $$i -lt 50 ]; do \
		if curl -sf http://127.0.0.1:8080/healthz >/dev/null 2>&1; then exit 0; fi; \
		if python3 -c 'import urllib.request,sys; sys.exit(0 if urllib.request.urlopen("http://127.0.0.1:8080/healthz", timeout=1).status==200 else 1)' 2>/dev/null; then exit 0; fi; \
		i=$$((i+1)); sleep 0.1; \
	done; \
	echo "server /healthz did not become ready" >&2; exit 1

$(PROTOC):
	@mkdir -p $(TOOLS)
	@os=$$(uname -s | tr '[:upper:]' '[:lower:]'); \
	arch=$$(uname -m); \
	case $$arch in x86_64) arch=x86_64 ;; aarch64|arm64) arch=aarch_64 ;; *) echo "unsupported arch $$arch"; exit 1 ;; esac; \
	case $$os in linux) os=linux ;; darwin) os=osx ;; *) echo "unsupported os $$os"; exit 1 ;; esac; \
	curl -fsSL -o /tmp/protoc.zip \
	  "https://github.com/protocolbuffers/protobuf/releases/download/v$(PROTOC_VERSION)/protoc-$(PROTOC_VERSION)-$$os-$$arch.zip"; \
	unzip -o /tmp/protoc.zip -d $(TOOLS) >/dev/null; \
	rm -f /tmp/protoc.zip

$(TOOLS)/bin/protoc-gen-go:
	@mkdir -p $(TOOLS)/bin
	GOBIN=$(TOOLS)/bin $(GO) install google.golang.org/protobuf/cmd/protoc-gen-go@$(PROTOC_GEN_GO_VERSION)

# Load test of the headless Godot lobby host (docs/tech/loadtest.md): 8, 25
# and 50 Go bot clients, 60 s each. Override with LOADTEST_CLIENTS=8,50 and
# LOADTEST_DURATION=30. Writes loadtest-results/results.{json,md}. Linux only.
LOADTEST_CLIENTS  ?= 8,25,50
LOADTEST_DURATION ?= 60
LOADTEST_MAX_P99_MS ?= 40
LOADTEST_MAX_SKIPPED_TICKS ?= 0
loadtest-godot:
	python3 tools/loadtest/godot_host_loadtest.py --godot "$(GODOT)" \
		--clients $(LOADTEST_CLIENTS) --duration $(LOADTEST_DURATION) \
		--max-p99-ms $(LOADTEST_MAX_P99_MS) --max-skipped-ticks $(LOADTEST_MAX_SKIPPED_TICKS)

ledger-schema-check:
	python3 .github/scripts/check-ledger-schema.py
