# Agent Receipts: architecture specification (version 1)

This document describes how the planned version 1 of Agent Receipts is built:
which Python modules it has, what each one does, and how a request moves
through them.

There is no code yet. Everything here describes the planned version 1 code.
It must agree with:

- `docs/design-brief.md` (the design brief)
- `docs/agent_receipts.apispecs.md` (the API spec, the source of truth for behaviour)
- `docs/agent_receipts.typespec.tsp` (the TypeSpec description of the HTTP API)
- `docs/agent_receipts.funcspecs.md` (the functional spec)

Where this document and the API spec seem to differ, the API spec wins.

## Contents

1. [Architecture overview](#1-architecture-overview)
2. [Block diagram](#2-block-diagram)
3. [Component descriptions](#3-component-descriptions)
4. [Sequence diagrams](#4-sequence-diagrams)
5. [Cross-cutting concerns](#5-cross-cutting-concerns)
6. [Open questions](#6-open-questions)

---

## 1. Architecture overview

### 1.1 The system in short

Agent Receipts is one small Python 3.11+ package, `agent_receipts`. It has two
ways in and one shared core:

- **The CLI** (`agent-receipts check` and `agent-receipts serve`), built with
  `argparse`.
- **The local HTTP API**, built with FastAPI and Pydantic v2, served by
  uvicorn.
- **The core**: a set of plain Python functions that turn a summary and its
  evidence into a receipt. Both ways in call the same core function, so the
  same input always gives the same claims and verdicts.

There is no database, no queue, no cache, no LLM and no network call. Every
check starts from nothing and keeps nothing. The only outside program the
system ever starts is `git`, and only from the CLI `--git` option.

### 1.2 Modules

The package has nine modules. Each one is a component in this document.

| Component (module path) | File | In one line |
| --- | --- | --- |
| `agent_receipts.cli` | `agent_receipts/cli.py` | The command line tool: `check` and `serve`. |
| `agent_receipts.gitdiff` | `agent_receipts/gitdiff.py` | Runs the one fixed `git diff` command for `--git`. |
| `agent_receipts.api` | `agent_receipts/api.py` | Builds the FastAPI app and its three routes. |
| `agent_receipts.middleware` | `agent_receipts/middleware.py` | The request gate: host check, route and method check, token check, body cap, `Cache-Control`. |
| `agent_receipts.models` | `agent_receipts/models.py` | Shared data shapes, limits and input rules (Pydantic models). |
| `agent_receipts.receipt` | `agent_receipts/receipt.py` | The core entry point: runs the steps and builds the receipt. |
| `agent_receipts.claims` | `agent_receipts/claims.py` | Splits the summary into sentences and finds claims. |
| `agent_receipts.evidence` | `agent_receipts/evidence.py` | Reads the diff, test output and shell log once into lookup tables. |
| `agent_receipts.checks` | `agent_receipts/checks.py` | Gives each claim its verdict, reason and evidence quote. |

Two small package files are not components: `agent_receipts/__init__.py`
holds `__version__` (read from the installed package metadata), and
`pyproject.toml` maps the `agent-receipts` command to `agent_receipts.cli:main`.

### 1.3 Architectural patterns

The names below describe what the code does.

- **A one-way checking pipeline.** A check is a straight line of steps:
  validate the input, find the claims, read each piece of evidence once, check
  each claim, then count and assemble. Each step is a plain function that takes
  data and returns data. No step calls back into an earlier one.
- **Two thin front ends over one core function.** The CLI and the HTTP API only
  collect input, call `receipt.build_receipt()`, and present the result. They
  hold no checking rules.
- **One gate in front of the HTTP routes.** Every HTTP request passes through
  one ASGI middleware that makes all the "may this request go on?" decisions
  in the order the API spec fixes. The route handlers only deal with requests
  that have passed the gate.
- **Read once, then look up.** The diff and the shell log are each turned into
  lookup tables (dictionaries) once per check. Claims are checked by looking
  up these tables, never by scanning the evidence again.
- **Fixed rule tables.** Trigger words, stop words, file extensions, runner
  line patterns and claim kind descriptions are module-level constants, built
  once at import. Nothing changes them at run time.

### 1.4 Key design decisions

1. **One input model for both ways in.** `models.ReceiptRequest` (Pydantic v2,
   `extra="forbid"`) holds every field rule: lengths, the non-whitespace
   summary, and the NUL and lone-surrogate check. The API validates the JSON
   body with it. The CLI builds the same model from the files it reads. So the
   rules cannot drift apart.
2. **Safe error messages are made in one place.** `models.validate_request()`
   turns a Pydantic error into a fixed message built only from the four known
   field names and fixed limits. Pydantic's own text (which can echo input) is
   never shown. Both the API (`422`) and the CLI (exit code `2`) use this.
3. **The core never touches the outside world.** `receipt`, `claims`,
   `evidence` and `checks` do no I/O: no files, no processes, no network, no
   clock other than the receipt time stamp, and no environment variables. This
   keeps the HTTP server's promise that it never runs commands or reads files.
4. **Only `gitdiff` runs a process,** and only `cli` calls it. The API package
   path never imports it.
5. **All HTTP gatekeeping is in one raw ASGI middleware,** not in route
   handlers and not split over several middlewares. This makes the order of
   checks (host, route and method, token, body size) easy to read and test.
   It is written as raw ASGI (not Starlette's `BaseHTTPMiddleware`) so it can
   count body bytes as they arrive.
6. **The receipt check runs in a worker thread.** The `POST /v1/receipts`
   handler is a plain `def`, so FastAPI runs it in its thread pool. Reading,
   parsing and validating the body happen first, in an `async` FastAPI
   dependency, so the handler gets a ready `ReceiptRequest`. The dependency
   reads the whole body before it checks anything, so the API spec order
   (body size, then content type, then JSON parsing) holds for chunked
   bodies too.
7. **No partial receipts.** The 200-claim limit is checked after extraction and
   before any claim is checked. Going over it stops the whole check.
8. **Configuration is passed in, not looked up.** The token is read from the
   environment once, in `cli`, and passed to `api.create_app()` inside a small
   settings object. No other module reads the environment.
9. **Prefer plain string methods to regular expressions.** Where a regular
   expression is needed, it is simple (no nested quantifiers, no
   backreferences, no unbounded lookaround) and runs on one sentence or one
   line at a time, as the API spec (section 6.8) requires.
10. **The gate sends every `500`.** `RequestGate` catches any unexpected
    exception from the inner app (and from its own checks), logs it once and
    sends `500 internal_error` through its own wrapped `send`. So a `500` on a
    `/v1/*` path gets `Cache-Control: no-store` like every other response. No
    catch-all `Exception` handler is registered in the app.
11. **Agent text is escaped before it reaches a terminal.** The CLI text table
    replaces every control character with a visible `\xNN` escape (section
    3.1). This choice is not fixed by the API spec, which only allows such
    characters in the input; an escape was chosen over dropping them so the
    user can see that the summary held them.

---

## 2. Block diagram

Each box is one module. A line joins two modules that work together (one
calls or imports the other). Outside libraries and programs (FastAPI,
uvicorn, Pydantic, `git`) are not drawn; they are named in section 3.

```mermaid
flowchart TB
    CLI["agent_receipts.cli<br/>Responsibilities: parses check and serve options, reads input files, prints the receipt as JSON or a text table with control characters escaped, sets exit codes 0, 1 and 2, checks the bind host and token, starts uvicorn<br/>Collaborators: models, receipt, gitdiff, api"]
    GIT["agent_receipts.gitdiff<br/>Responsibilities: runs the fixed git diff command without a shell, reads its output in a capped loop with a 30 second deadline, decodes output as UTF-8 with replacement<br/>Collaborators: cli"]
    API["agent_receipts.api<br/>Responsibilities: builds the FastAPI app, defines the three routes, reads and validates the JSON body, maps errors to the one error shape, runs the check in a worker thread<br/>Collaborators: cli, middleware, models, receipt, claims"]
    MW["agent_receipts.middleware<br/>Responsibilities: host check, route and method check, bearer token check, 5 MB body cap, catches unexpected faults and sends 500, adds Cache-Control no-store to v1 responses<br/>Collaborators: api, models"]
    MOD["agent_receipts.models<br/>Responsibilities: request and response models, enums, limits, input rules, safe validation messages, error body shape, InputError<br/>Collaborators: cli, api, middleware, receipt, claims, checks"]
    REC["agent_receipts.receipt<br/>Responsibilities: runs extraction, applies the 200 claim limit, reads evidence once, checks each claim, cuts long text, counts verdicts, sets overall, id and created_at<br/>Collaborators: cli, api, models, claims, evidence, checks"]
    CLM["agent_receipts.claims<br/>Responsibilities: splits the summary into sentences, applies modal and negation rules, finds paths, commands and triggers, returns claims and the ignored sentence count, holds the claim kind list<br/>Collaborators: receipt, checks, api, models"]
    EVD["agent_receipts.evidence<br/>Responsibilities: reads the diff into a path table, the test output into runner counts, the shell log into a command table<br/>Collaborators: receipt, checks"]
    CHK["agent_receipts.checks<br/>Responsibilities: gives each claim a verdict, a reason and an evidence quote, using the evidence tables and the per kind rules<br/>Collaborators: receipt, claims, evidence, models"]

    CLI --- GIT
    CLI --- API
    CLI --- MOD
    CLI --- REC
    API --- MW
    API --- MOD
    API --- REC
    API --- CLM
    MW --- MOD
    REC --- MOD
    REC --- CLM
    REC --- EVD
    REC --- CHK
    CLM --- MOD
    CLM --- CHK
    EVD --- CHK
    CHK --- MOD
```

---

## 3. Component descriptions

### 3.1 `agent_receipts.cli`

**Purpose.** The command line tool. It is the entry point for both
`agent-receipts check` and `agent-receipts serve`.

**Responsibilities**

- Parse options with `argparse`: `check --summary FILE [--diff FILE | --git]
  [--tests FILE] [--log FILE] [--json]` and `serve [--host HOST] [--port PORT]`.
  `--diff` and `--git` are a mutually exclusive group. `--port` must be 1 to
  65535.
- For `check`:
  - Read each named file as strict UTF-8. A missing, unreadable or non-UTF-8
    file is bad input.
  - Call `gitdiff.read_git_diff()` when `--git` is given.
  - Build the request with `models.validate_request()`, call
    `receipt.build_receipt()`, and print the result.
  - With `--json`, print the receipt with the same JSON shape as the API. Without
    it, print a short text table (one row per claim: index, verdict, kind,
    subject, reason, then the counts and overall result). Control characters
    in printed text are escaped (see below).
  - Exit `0` when `overall` is `pass`, `1` when it is `fail`, `2` on any bad
    input or failure. On exit `2`, print one message to standard error and no
    receipt.
- For `serve`:
  - Read `AGENT_RECEIPTS_TOKEN` once. An empty value counts as not set.
  - Refuse a non-loopback `--host` when no token is set (message to standard
    error, exit `2`). Loopback means `localhost`, any address in
    `127.0.0.0/8`, or `::1`.
  - Build the server settings, call `api.create_app(settings)` and start it with
    `uvicorn.run()`. Ctrl+C stops it with exit code `0`.

**Collaborators**

- Depends on: `models` (`validate_request`, `InputError`, JSON output),
  `receipt` (`build_receipt`), `gitdiff` (`read_git_diff`, `GitDiffError`),
  `api` (`create_app`, `ServerSettings`). Outside: `argparse`, `uvicorn`.
- Depended on by: nothing inside the package. `pyproject.toml` points the
  `agent-receipts` command at `cli.main()`.

**Key behaviours and decisions**

- `main(argv) -> int` returns the exit code, so tests can call it directly.
- Before decoding, each file is read with a byte cap of 8,000,000 bytes (the
  most that 2,000,000 characters of UTF-8 can take). A bigger file is rejected
  without being read into memory. The character limit itself is then checked
  by `models`.
- `argparse` errors normally exit with code `2`, which already matches the
  spec.
- When `--git` is used, `cli` passes `diff_from_git=True` to the core, so
  `false` file claims get the `--git` note in their reason.
- Any unexpected error in `check` is caught at the top, reported with a
  generic message, and gives exit code `2` ("the check could not run").
- The token is never printed.
- **Terminal safety.** `subject` and `reason` come from (or repeat) the
  agent's summary, and the API spec allows control characters in it, so the
  text table never prints them raw. Before a value is put in the table, every
  control character (Unicode category `Cc`: U+0000 to U+001F, U+007F and
  U+0080 to U+009F, which includes ESC, carriage return, newline and tab) is
  replaced with a visible escape of the form `\xNN` (for example ESC becomes
  `\x1b`). This is done by one small helper used for every table cell, so no
  field is missed. A test puts an ANSI escape sequence and a newline in a path
  in the summary and checks the table output holds no ESC or extra line.
- `--json` output uses `json.dumps` with its default `ensure_ascii=True`,
  which escapes every C0 control character and every non-ASCII character, so
  the JSON output is also safe to print to a terminal. The JSON shape is the
  same as the API's.

### 3.2 `agent_receipts.gitdiff`

**Purpose.** Gets the diff for the CLI `--git` option, safely.

**Responsibilities**

- Run exactly this argument list with `subprocess.Popen`, never through a
  shell, in the current folder:

  ```
  git --no-pager -c core.fsmonitor=false diff --no-ext-diff --no-textconv --no-color --no-renames --no-relative --submodule=short --src-prefix=a/ --dst-prefix=b/ HEAD
  ```

- Stop `git` after 30 seconds.
- Read at most 8,000,000 bytes of output. More than that is a failure.
- Decode as UTF-8 with replacement (bad bytes become U+FFFD), once, after all
  output has been read.
- Treat a missing `git`, a non-zero exit code, a timeout or too much output as
  a failure, raised as `GitDiffError` with a short fixed message.

**Collaborators**

- Depends on: nothing in the package. Outside: `subprocess`, the `git`
  program.
- Depended on by: `cli` only.

**Key behaviours and decisions**

- The argument list is a constant. Nothing from the summary or evidence is
  ever passed in.
- **How the process is run.** One method meets both the byte cap and the
  timeout:
  1. Start `git` with `Popen(args, shell=False, stdin=DEVNULL, stdout=PIPE,
     stderr=DEVNULL)`. Standard error is discarded, so `git` can never block
     on a full error pipe and no second buffer grows.
  2. A reader thread reads standard output in chunks of 64 KiB into a list.
     When the total passes 8,000,000 bytes, it marks the result as too large,
     kills the process and stops reading.
  3. The calling thread sets one deadline, 30 seconds after the start, and
     waits for the reader thread with `join(timeout=...)`, using the time left
     until the deadline. A blocking read happens only in the reader thread, so
     it can never hold the caller past the deadline.
  4. If the reader thread is still running at the deadline, the caller kills
     the process (which closes the pipe and ends the reader), waits for both,
     and reports a timeout.
  5. Otherwise the caller calls `wait()` on the process for its exit code
     (with the time left until the deadline), joins the chunks and decodes
     them.
- **Failures mapped to `GitDiffError`.** Each has its own short fixed message:
  `git` not found (`FileNotFoundError` on start), `git` could not be started
  (any other `OSError` on start), timeout, output over 8,000,000 bytes, and a
  non-zero exit code. Every path that ends early kills the process and waits
  for it, so no `git` process is left running.
- The 2,000,000-character limit after decoding is not checked here. It is
  checked by `models`, like every other diff.
- Empty output is returned as `""`, which the core reads as "no files
  changed".

### 3.3 `agent_receipts.api`

**Purpose.** Builds the HTTP application. It turns HTTP requests that passed
the gate into core calls, and core results into JSON responses.

**Responsibilities**

- `ServerSettings`: a small frozen dataclass with `host`, `port` and `token`
  (or `None`).
- `create_app(settings) -> FastAPI`:
  - Create the app with `docs_url=None`, `redoc_url=None`, `openapi_url=None`.
  - Register the three routes: `GET`/`HEAD /health`, `GET`/`HEAD
    /v1/claim-kinds`, `POST /v1/receipts`.
  - Add `middleware.RequestGate` with the settings and the route table.
  - Register exception handlers that turn every error into the one error shape
    (see section 5.1). No catch-all `Exception` handler is registered; the gate
    sends every `500` (section 3.4).
- `GET /health`: return `{"status": "ok", "version": __version__}`.
- `GET /v1/claim-kinds`: return the fixed list from `claims.CLAIM_KINDS`.
- `POST /v1/receipts`:
  - An `async` dependency, `read_receipt_request()`, does these steps in this
    order, matching API spec section 4.7:
    1. Read the whole body. The gate counts its bytes and stops the read with
       `413` when it passes 5,242,880.
    2. Check the content type (`415`).
    3. Decode the bytes with strict UTF-8 (`bytes.decode("utf-8")`, which
       fails on any invalid byte). A failure gives `400 invalid_json`.
    4. Call `json.loads()` on the decoded string, never on the raw bytes. Not
       JSON, or a value that is not a JSON object, gives `400 invalid_json`.
    5. Call `models.validate_request()` (`422`).
  - The handler is a plain `def`, so it runs in FastAPI's worker thread pool.
    It calls `receipt.build_receipt(request)` and returns the receipt.
- Log one line per receipt (see section 5.2).

**Collaborators**

- Depends on: `middleware` (`RequestGate`), `models` (request and response
  models, `InputError`, error body), `receipt` (`build_receipt`), `claims`
  (`CLAIM_KINDS`). Outside: FastAPI, Starlette.
- Depended on by: `cli` (`serve`).

**Key behaviours and decisions**

- The route table (path to allowed methods) is defined once here and given to
  the gate, so the gate's `404` and `405` answers always match the real
  routes.
- The body is read in a dependency rather than as a FastAPI body parameter.
  This lets the code give `415`, `400` and `422` exactly as the spec says,
  instead of FastAPI's default validation errors.
- The body is read in full before the content type is checked. So a chunked
  body over 5,242,880 bytes with a wrong content type gets `413`, as the API
  spec order requires, not `415`.
- The UTF-8 decode is a separate step because `json.loads()` on bytes would
  detect and accept UTF-16 and UTF-32 bodies, which the API spec rejects. A
  test sends a valid JSON object encoded as UTF-16 and expects `400
  invalid_json`.
- `InputError` from the core (the 200-claim limit) becomes `422
  invalid_request` with the core's fixed message.
- The receipt is returned as the `models.Receipt` model, serialised by
  field alias (so the `false` count appears as `"false"`).
- No CORS middleware is added.
- No route ever reads a file or starts a process.

### 3.4 `agent_receipts.middleware`

**Purpose.** The request gate. It decides, before any route code runs,
whether a request may go on.

**Responsibilities**

`RequestGate` is a raw ASGI middleware. For each HTTP request it runs these
checks in this order, and stops at the first that fails:

1. **Host check** (only when no token is set): the name part of the `Host`
   header, without the port and in lower case, must be `localhost`,
   `127.0.0.1`, `[::1]` or the `--host` value. Otherwise `421 invalid_host`.
2. **Route and method**: an unknown path gives `404 not_found`. A known path
   with a wrong method gives `405 method_not_allowed` with an `Allow` header.
3. **Token** (only for paths under `/v1/` and only when a token is set): the
   `Authorization` header must be `Bearer <token>` (the word `Bearer` in any
   case). The token is compared with `hmac.compare_digest` on two `bytes`
   values (see below). Otherwise `401 unauthorized` with `WWW-Authenticate:
   Bearer`.
4. **Body cap**: a `Content-Length` above 5,242,880 gives `413
   payload_too_large` at once, without reading the body. Otherwise the gate
   wraps the ASGI `receive` function and counts the bytes as they arrive. When
   the count passes 5,242,880, it stops reading and answers `413`.

It also adds `Cache-Control: no-store` to every response for a path under
`/v1/`, success or error, by wrapping the ASGI `send` function.

It also catches any unexpected exception raised by the inner app or by its own
checks, logs it once (section 5.2) and sends `500 internal_error` with the
generic message through its wrapped `send`. So a `500` on a `/v1/*` path also
gets `Cache-Control: no-store`.

**Collaborators**

- Depends on: `models` (the error body shape). Outside: Starlette's
  `JSONResponse` to send its error answers, `hmac`, `logging` and
  `traceback`.
- Depended on by: `api`, which installs it and gives it the settings and the
  route table.

**Key behaviours and decisions**

- Non-HTTP traffic (the ASGI `lifespan` events) passes straight through.
- The body cap works for chunked bodies too, because it counts what really
  arrives.
- When the count goes over the cap, the wrapped `receive` raises a private
  `BodyTooLarge` exception. The gate catches it around the inner app call and
  sends the `413`. This works because the body dependency reads the whole body
  before it checks anything else, so no response has started when the cap is
  passed.
- **Unexpected faults.** Around the inner app call, the gate catches
  `BodyTooLarge` first and then any other `Exception`. For the latter it logs
  the fault and sends the `500` itself. It does not re-raise, so Starlette's
  outer server-error middleware and uvicorn never see the fault and never log
  it a second time. If the response has already started when the fault
  happens (which the routes are built to avoid), the gate cannot send a
  `500`; it logs the fault and ends the response.
- **Token compare on bytes.** `hmac.compare_digest` raises `TypeError` for
  `str` values that hold non-ASCII characters, so strings are never compared.
  The token is encoded once as UTF-8 when the gate is built. The
  `Authorization` value is taken as the raw bytes from the ASGI headers,
  never decoded. The gate checks that it starts with `bearer` (ASCII, any
  case) and one space, and passes the rest and the encoded token, both
  `bytes`, to `compare_digest`. Any byte value in the header therefore gives
  `401`, never `500`. A test sends an `Authorization` header with non-ASCII
  bytes and expects `401`.
- The gate never logs header values, so the token cannot reach the log.
- The content type, JSON and field checks are not here. They belong to the one
  route that has a body (`api`), and come after the gate in the spec's order.

### 3.5 `agent_receipts.models`

**Purpose.** The shared vocabulary of the package: data shapes, fixed limits
and input rules. Every other module uses the same types from here.

**Responsibilities**

- Enums: `ClaimKind`, `Verdict`, `Overall`, `EvidenceField`.
- Limits as constants: summary 20,000 characters, each evidence field
  2,000,000 characters, body 5,242,880 bytes, 200 claims, 1,000 characters for
  `text` and `reason`, 500 for `subject` and `evidence`.
- Request model `ReceiptRequest`: Pydantic v2, `extra="forbid"`, with the
  length rules, the "at least one non-whitespace character" rule on `summary`,
  and a field validator that rejects NUL and lone surrogates in all four
  fields.
- Response models matching the TypeSpec: `Claim`, `VerdictCounts`, `Receipt`,
  `ClaimKindInfo`, `ClaimKindList`, `HealthResponse`.
- `validate_request(data: dict) -> ReceiptRequest`: runs the model and, on
  failure, raises `InputError` with one safe message for the first error.
- `InputError`: the one exception for "the input breaks a rule". It carries a
  safe message only.
- `error_body(code, message) -> dict`: builds `{"error": {"code", "message"}}`.

**Collaborators**

- Depends on: nothing in the package. Outside: Pydantic.
- Depended on by: `cli`, `api`, `middleware`, `receipt`, `claims`, `checks`.

**Key behaviours and decisions**

- Safe messages come from one fixed table keyed by Pydantic error type. The
  two custom rules raise `PydanticCustomError` with their own fixed types, so
  they are keyed the same way. `<field>` is one of `summary`, `diff`,
  `test_output`, `shell_log`, and `<limit>` is the field's limit constant from
  this module (never a value taken from the error).

  | Error type | Safe message |
  | --- | --- |
  | `missing` | `summary: is required` |
  | `string_type` | `<field>: must be a string` (`summary`), `<field>: must be a string or null` (evidence fields) |
  | `string_too_short` | `summary: must be at least 1 character` |
  | `string_too_long` | `<field>: must be at most <limit> characters` |
  | `blank_summary` (custom) | `summary: must contain a non-whitespace character` |
  | `invalid_character` (custom) | `<field>: contains an invalid character` |
  | `extra_forbidden` | `extra field not allowed` |
  | Any other type | `<field>: is not valid`, or `invalid request` when the error's location is not one of the four field names |

- The lookup never raises: a type that is not in the table, including one
  added by a later Pydantic release, gets the fixed fallback in the last row.
  The field name is shown only when the error's location is one of the four
  field names. Input values, the error's `msg`, `input` and `ctx`, and
  Pydantic's own text are never used. A test feeds each listed type, and one
  unknown type, through the mapping and checks the exact message.
- The character check uses `"\x00" in value` and a strict UTF-8 encode (which
  fails on a lone surrogate). Both run in C and are fast on 2,000,000
  characters.
- `VerdictCounts` stores the `false` count in a Python field named `false_`
  with the alias `false`, because `False` is a keyword. Output is always
  serialised by alias.
- `created_at` is kept as a string in the form `YYYY-MM-DDTHH:MM:SSZ`, so the
  output format is exact.

### 3.6 `agent_receipts.receipt`

**Purpose.** The core entry point. One function that both ways in call.

**Responsibilities**

`build_receipt(request: ReceiptRequest, *, diff_from_git: bool = False) ->
Receipt` does these steps in order:

1. Call `claims.extract_claims(summary)` to get the claims and the ignored
   sentence count.
2. If there are more than 200 claims, raise `InputError("summary: gives more
   than 200 claims")`. No claim is checked.
3. Read each provided evidence field once with `evidence.read_diff()`,
   `evidence.read_test_output()` and `evidence.read_shell_log()`. A field that
   is not provided stays `None`.
4. Call `checks.check_claim()` for each claim, in order.
5. Cut `text` and `reason` to 1,000 characters and `evidence` to 500, ending
   cut text with `...`.
6. Count the verdicts, set `overall` (`fail` if any claim is `false`, else
   `pass`), make the `id` (`rcpt_` plus `secrets.token_hex(16)`) and
   `created_at` (UTC now, to the second).

**Collaborators**

- Depends on: `models`, `claims`, `evidence`, `checks`. Outside: `secrets`,
  `datetime`.
- Depended on by: `cli`, `api`.

**Key behaviours and decisions**

- This is the only place that knows the order of the steps. The steps
  themselves know nothing about each other's order.
- The result is the same for the same input, apart from `id` and
  `created_at`.
- It has no state between calls and is safe to run in many threads at once.
- Evidence that no claim needs is still read (it was already validated). This
  keeps the code simple, and reading is linear in size.

### 3.7 `agent_receipts.claims`

**Purpose.** Turns the summary text into a list of claims.

**Responsibilities**

- `CLAIM_KINDS`: the fixed list of the six kinds, in the spec's order, each
  with its description and the evidence it is checked against. This is the
  data behind `GET /v1/claim-kinds`.
- `extract_claims(summary) -> Extraction`, where `Extraction` holds the list
  of `FoundClaim` items and `ignored_sentences`. Each `FoundClaim` has `kind`,
  `text` (the sentence), `subject`, and `outside_path` (true for paths
  starting with `/`, `~` or a drive letter, or holding `..`).
- Steps inside, following API spec section 6:
  1. Split into sentences (line breaks, and `.`, `!`, `?` before whitespace or
     the end), never inside backticks. Remove list markers. Drop empty pieces.
  2. Split each sentence into words, keeping backtick spans whole.
  3. Apply the modal, conditional and negation word rules.
  4. Mark paths and commands.
  5. Find triggers left to right, longest phrase first, each word used once.
  6. Pair each trigger with the paths or commands in its reach (at most 8 words
     to the first one, lists joined by `,`, `and`, `or`), and apply the
     linking-word rule that turns `added`, `created`, `removed`, `deleted` into
     `file_changed`.
  7. Number the claims in summary order.

**Collaborators**

- Depends on: `models` (`ClaimKind`, `EvidenceField`).
- Depended on by: `receipt` (`extract_claims`), `checks` (reads `FoundClaim`),
  `api` (`CLAIM_KINDS`).

**Key behaviours and decisions**

- Trigger phrases, stop words, modal and negation words, known extensions,
  extensionless names and framework names are frozen sets or tuples at module
  level.
- Work is done one sentence at a time with string methods and a few simple
  patterns, so it is linear in the length of the summary.
- The examples in API spec section 6.2.7 are the unit tests for this module.

### 3.8 `agent_receipts.evidence`

**Purpose.** Reads each piece of evidence once into facts that are cheap to
look up.

**Responsibilities**

- `read_diff(text) -> DiffFacts`:
  - Find file entries (`diff --git`, `diff --cc`, `diff --combined`, or a
    `---` line followed by `+++` in a plain diff).
  - Read paths (strip `a/` and `b/` only, unquote quoted paths, ignore
    `/dev/null`) and states (`changed`, `added`, `deleted`; a rename is a
    delete plus an add; a copy is an add). The last entry for a path wins.
  - Keep two dictionaries: by full path, and by last path part (a list of full
    paths). Each entry keeps its state and its first line, for quotes.
  - Mark the diff as `empty` (only whitespace) or `unreadable` (text but no
    entry).
- `read_test_output(text) -> TestFacts`:
  - Remove ANSI colour codes, then match each line against the five runner
    line patterns (pytest, jest, vitest, go test, cargo test).
  - Add up passed, failed, errors and skipped per runner. Record which runners
    were seen, the first line that shows a failure, error or zero passed, the
    last recognised line, and whether go test lines were the non-verbose kind.
- `read_shell_log(text) -> ShellFacts`:
  - Skip blank and `#` lines, remove `$ ` and `[exit=N] ` (keeping the exit
    code), split at `&&`, `||`, `;` and `|`, collapse spaces, and skip leading
    `NAME=value`, `sudo`, `env`, `time`, `nohup`, `python -m`, `python3 -m`.
  - Keep each distinct segment once, with the first original line it came from
    and that line's exit code, grouped in a dictionary by its first word.

**Collaborators**

- Depends on: nothing in the package.
- Depended on by: `receipt` (calls the readers), `checks` (reads the facts).

**Key behaviours and decisions**

- Each reader makes one pass over the lines of its input.
- Readers never raise on strange input. Text they cannot read becomes
  "unreadable" or "no commands", and the claims become `unproven`.
- Facts are plain frozen dataclasses, so they are safe to share between
  threads and easy to build in tests.

### 3.9 `agent_receipts.checks`

**Purpose.** Decides the verdict for one claim.

**Responsibilities**

- `check_claim(claim, diff, tests, shell, *, diff_from_git) -> ClaimResult`,
  where `diff`, `tests` and `shell` are the facts from `evidence` or `None`
  when not provided. `ClaimResult` holds `verdict`, `reason` and `evidence`
  (the quoted line or `None`).
- One small function per claim kind, following the verdict tables in API spec
  sections 6.3 to 6.7:
  - File kinds: outside path is `unproven`; a path with `/` looks up the
    full-path table; a bare name looks up the last-part table and combines
    several matches (all agree, none agree, or mixed).
  - `no_changes_to`: also handles the "touched only inside folders" case.
  - `tests_pass`: missing, unreadable or mixed-runner output first, then the
    `false` cases, then the other `unproven` cases; skip count in the reason.
  - `command_run`: looks up segments with the same first word, and matches
    when a segment equals the command or starts with the command plus a space.
    The exit code, when known, goes in the reason.
- Add the `--git` note to the reason of `false` file claims when
  `diff_from_git` is true.

**Collaborators**

- Depends on: `claims` (`FoundClaim`), `evidence` (`DiffFacts`, `TestFacts`,
  `ShellFacts`), `models` (`Verdict`, `ClaimKind`).
- Depended on by: `receipt`.

**Key behaviours and decisions**

- Each check is a pure function of one claim and the facts. Claims never
  affect each other.
- A check only looks up dictionaries. It never rescans the evidence text.
- Reason texts are short fixed templates with the subject or counts filled
  in.

---

## 4. Sequence diagrams

Participants are the planned modules, plus the caller, uvicorn and (for the
CLI) the `git` program. There is no datastore.

In all HTTP diagrams, an unexpected exception anywhere after the gate is
caught by the gate, which logs it and sends `500 internal_error` itself
(sections 3.4 and 5.1). It is shown once per diagram. Responses the app
returns and responses the gate builds both leave through the gate's wrapped
`send`, shown as the last gate arrow.

### 4.1 GET /health

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant U as uvicorn
    participant G as agent_receipts.middleware
    participant A as agent_receipts.api

    C->>U: GET /health
    U->>G: ASGI request
    alt No token set and Host is not a loopback name
        G-->>U: 421 invalid_host
    else Method is not GET or HEAD
        G-->>U: 405 method_not_allowed, Allow GET, HEAD
    else Request passes the gate
        Note over G: No token check for /health
        G->>A: forward request
        alt Normal case
            A-->>G: 200 status ok and version
        else Unexpected fault
            A-->>G: exception raised
            G->>G: log type and stack frames, build 500 internal_error
        end
        G-->>U: response
    end
    U-->>C: HTTP response
```

### 4.2 GET /v1/claim-kinds

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant U as uvicorn
    participant G as agent_receipts.middleware
    participant A as agent_receipts.api
    participant K as agent_receipts.claims

    C->>U: GET /v1/claim-kinds
    U->>G: ASGI request
    alt No token set and Host is not a loopback name
        G-->>U: 421 invalid_host
    else Method is not GET or HEAD
        G-->>U: 405 method_not_allowed, Allow GET, HEAD
    else Token set and Authorization missing or wrong
        G-->>U: 401 unauthorized, WWW-Authenticate Bearer
    else Request passes the gate
        G->>A: forward request
        A->>K: read CLAIM_KINDS
        K-->>A: six kinds in fixed order
        alt Normal case
            A-->>G: 200 claim_kinds list
        else Unexpected fault
            A-->>G: exception raised
            G->>G: log type and stack frames, build 500 internal_error
        end
        G-->>U: response
    end
    Note over G,U: Every response for v1 gets Cache-Control no-store
    U-->>C: HTTP response
```

### 4.3 POST /v1/receipts

```mermaid
sequenceDiagram
    autonumber
    participant C as Client
    participant U as uvicorn
    participant G as agent_receipts.middleware
    participant A as agent_receipts.api
    participant M as agent_receipts.models
    participant R as agent_receipts.receipt
    participant K as agent_receipts.claims
    participant E as agent_receipts.evidence
    participant X as agent_receipts.checks

    C->>U: POST /v1/receipts with JSON body
    U->>G: ASGI request
    alt No token set and Host is not a loopback name
        G-->>U: 421 invalid_host
    else Method is not POST
        G-->>U: 405 method_not_allowed, Allow POST
    else Token set and Authorization missing or wrong
        G-->>U: 401 unauthorized
    else Content-Length above 5242880
        G-->>U: 413 payload_too_large, body not read
    else Request passes the gate
        G->>A: forward request with counting receive
        Note over A: async dependency read_receipt_request reads the whole body first
        alt Body bytes pass 5242880 while reading
            A-->>G: BodyTooLarge raised by the counting receive
            G->>G: stop reading, build 413 payload_too_large
        else Content-Type is not application/json
            A-->>G: 415 unsupported_media_type
        else Body is not strict UTF-8, for example UTF-16
            A-->>G: 400 invalid_json
        else Decoded text is not JSON or not an object
            A-->>G: 400 invalid_json
        else JSON object
            A->>M: validate_request(data)
            alt A field rule fails
                M-->>A: InputError with safe message
                A-->>G: 422 invalid_request
            else All field rules pass
                M-->>A: ReceiptRequest
                Note over A,R: plain def handler runs in a worker thread
                A->>R: build_receipt(request)
                R->>K: extract_claims(summary)
                K-->>R: claims and ignored_sentences
                alt More than 200 claims
                    R-->>A: InputError, no claim checked
                    A-->>G: 422 invalid_request
                else 200 claims or fewer
                    R->>E: read_diff, read_test_output, read_shell_log, for provided fields only
                    E-->>R: DiffFacts, TestFacts, ShellFacts
                    loop each claim in order
                        R->>X: check_claim(claim, facts)
                        X-->>R: verdict, reason, evidence quote
                    end
                    R->>R: cut long text, count verdicts, set overall, id, created_at
                    R-->>A: Receipt
                    A-->>G: 200 receipt, even when overall is fail
                end
            end
        else Unexpected fault
            A-->>G: exception raised
            G->>G: log type and stack frames, build 500 internal_error
        end
        G-->>U: response with Cache-Control no-store
    end
    U-->>C: HTTP response
```

### 4.4 CLI `agent-receipts check`

```mermaid
sequenceDiagram
    autonumber
    actor P as User or CI step
    participant L as agent_receipts.cli
    participant D as agent_receipts.gitdiff
    participant T as git process
    participant M as agent_receipts.models
    participant R as agent_receipts.receipt
    participant K as agent_receipts.claims
    participant E as agent_receipts.evidence
    participant X as agent_receipts.checks

    P->>L: agent-receipts check --summary FILE and options
    alt Options are wrong, for example --diff with --git
        L-->>P: usage error on stderr, exit 2
    else Options are valid
        L->>L: read files as strict UTF-8, byte cap per file
        alt A file is missing, unreadable, too big or not UTF-8
            L-->>P: error on stderr, exit 2
        else Files read
            opt --git given
                L->>D: read_git_diff()
                D->>T: run fixed argument list, no shell, 30 second timeout
                T-->>D: output and exit code
                alt git missing, non-zero exit, timeout or output too large
                    D-->>L: GitDiffError
                    L-->>P: error on stderr, exit 2
                else git succeeded
                    D-->>L: diff text, UTF-8 with replacement
                end
            end
            L->>M: validate_request(fields)
            alt A field rule fails
                M-->>L: InputError with safe message
                L-->>P: error on stderr, exit 2
            else All field rules pass
                M-->>L: ReceiptRequest
                L->>R: build_receipt(request, diff_from_git)
                R->>K: extract_claims(summary)
                K-->>R: claims and ignored_sentences
                alt More than 200 claims
                    R-->>L: InputError
                    L-->>P: error on stderr, exit 2, no receipt
                else 200 claims or fewer
                    R->>E: read the provided evidence once
                    E-->>R: facts
                    loop each claim in order
                        R->>X: check_claim(claim, facts, diff_from_git)
                        X-->>R: verdict, reason, evidence quote
                    end
                    R-->>L: Receipt
                    L->>L: format as JSON or text table
                    alt overall is pass
                        L-->>P: receipt on stdout, exit 0
                    else overall is fail
                        L-->>P: receipt on stdout, exit 1
                    end
                end
            end
        end
    end
```

---

## 5. Cross-cutting concerns

### 5.1 Error handling

**One error shape.** Every HTTP error is `{"error": {"code", "message"}}`,
built by `models.error_body()`. Errors come from three places:

| Where | Errors | How |
| --- | --- | --- |
| `middleware.RequestGate` | `421`, `404`, `405`, `401`, `413`, `500` | Sends the JSON error itself, with the extra headers (`Allow`, `WWW-Authenticate`). For `500`, it catches any unexpected exception around the inner app call, logs it and sends `500 internal_error` with a generic message. |
| `api` body dependency | `415`, `400`, `422` | Raises a small `ApiError(status, code, message)`; one exception handler turns it into the error shape. |
| `api` handler | `422` (200-claim limit) | `InputError` from the core becomes `422`. |

No catch-all `Exception` handler is registered in the app. Such a handler
would run in Starlette's outer server-error middleware, which sends with the
original ASGI `send` and so would skip the gate's `Cache-Control: no-store`
(API spec section 4.5). Because the gate sends the `500`, every response on a
`/v1/*` path, including `500`, carries the header.

Safety nets: handlers for Starlette's `HTTPException` and FastAPI's
`RequestValidationError` also map to the error shape, in case the framework
ever raises them. They should not fire in normal use, because the gate
already handles routes and the body is not a FastAPI body parameter.

**Safe messages.** Messages are fixed text plus, at most, one of the four
field names and a fixed number. Input values, unknown field names, the token
and framework error text never appear. A test sends one marker string in every
field, as an unknown field name and as the token, and checks it never shows up
in any error response.

**The core.** The core raises only `InputError` (the 200-claim limit). Odd or
unreadable evidence is never an error; it gives `unproven`.

**The CLI.** Every failure maps to exit code `2` with one line on standard
error and nothing on standard output. Exit codes `0` and `1` are used only
when a receipt was printed.

### 5.2 Logging

- Standard Python `logging`, logger name `agent_receipts`. When serving, it
  uses uvicorn's logging setup and level. uvicorn's access log stays on.
- `api` logs one `INFO` line per receipt: receipt `id`, claim count, verdict
  counts, `overall` and time taken. It never logs the summary, the evidence,
  headers or the token.
- A `500` is logged once, by the gate, at `ERROR`. The record holds the
  exception type name, the request method, the matched route (one of the
  three fixed paths, or none), and the stack frames
  (file, line number, function name and source line, from
  `traceback.extract_tb`). It never holds the exception message, the
  exception arguments or local variables, because these can quote the summary
  or evidence (for example a Pydantic error raised while building a model).
  So `logger.exception()` and `str(exc)` are not used. The same applies to
  chained exceptions: only their type names and frames are logged. The client
  gets only the generic message.
- Each fault is logged once. The gate does not re-raise, so neither
  Starlette's server-error middleware nor uvicorn logs it again. A test makes
  the handler raise an exception whose message holds a marker string and
  checks the marker is not in the captured log and the fault is logged once.
- The CLI does not log. Its only output is the receipt (stdout) or one error
  message (stderr).

### 5.3 Configuration

| Setting | Source | Read by | Default |
| --- | --- | --- | --- |
| `AGENT_RECEIPTS_TOKEN` | Environment variable | `cli` (`serve`), once at start | Not set. An empty value counts as not set. |
| Host | `--host` | `cli` | `127.0.0.1` |
| Port | `--port` | `cli` | `8000` |

There are no other environment variables and no config files in version 1.
Limits (sizes, 200 claims, timeouts) are constants in `models` and `gitdiff`,
not settings.

### 5.4 Dependency wiring

Wiring is plain function calls. There is no dependency injection container
and no global app object.

1. `cli.main()` parses options.
2. For `serve`, it reads the token, checks the host, builds
   `ServerSettings(host, port, token)` and calls `api.create_app(settings)`.
3. `create_app()` builds the FastAPI app, registers the routes and exception
   handlers, and adds `RequestGate(settings, routes)`. The settings live only
   in the app and the gate.
4. `cli` passes the app object to `uvicorn.run(app, host=..., port=...)`.
5. Route handlers call core functions directly. The only FastAPI `Depends` is
   the body reader for `POST /v1/receipts`.
6. For `check`, `cli` calls `gitdiff`, `models` and `receipt` directly.

Import direction is one way: `cli` imports `api` and `gitdiff`; `api` imports
`middleware`; both front ends import the core (`receipt`, `models`); the core
modules import only each other and `models`. No core module imports `api`,
`middleware`, `cli` or `gitdiff`.

### 5.5 Middleware

Only one middleware is added: `RequestGate` (section 3.4). Starlette always
puts its own server-error middleware outside it. No catch-all handler is
registered there, and the gate catches every unexpected exception itself,
including one in its own checks, so that outer middleware does not send
responses or log faults in normal operation.

| Concern | Rule | Where |
| --- | --- | --- |
| Host check | Only when no token is set. Allowed names: `localhost`, `127.0.0.1`, `[::1]`, the `--host` value. Port ignored, case ignored. Missing `Host` fails. `421`. | Gate, step 1 |
| Route and method | Three routes. `HEAD` allowed where `GET` is. `404` or `405` with `Allow`. | Gate, step 2 |
| Auth | Only `/v1/*`, only when a token is set. Constant-time compare. `401` with `WWW-Authenticate: Bearer`. `/health` never needs it. | Gate, step 3 |
| Body cap | 5,242,880 bytes. `Content-Length` checked first, then bytes counted as they arrive. `413`. | Gate, step 4 |
| Cache control | `Cache-Control: no-store` on every `/v1/*` response, including `500`. | Gate, wraps `send` |
| Unexpected fault | Any exception from the inner app or the gate's own checks gives `500 internal_error` with a generic message. Logged once, without the exception message (section 5.2). | Gate, around the inner app call |
| CORS | None. No CORS headers are sent. | Not added |

### 5.6 Security

- **Bind to loopback by default.** `serve` refuses a non-loopback host unless
  a token is set.
- **DNS rebinding.** Without a token, the `Host` check blocks pages that reach
  the server through another name.
- **Token handling.** Read once, compared in constant time as `bytes` (so a
  non-ASCII header gives `401`, not `500`), never printed, logged or put in a
  message.
- **No input in the log.** A `500` log record holds the exception type and
  stack frames only, never the exception message (section 5.2).
- **Terminal output.** The CLI text table escapes every control character in
  agent-supplied text, so a summary cannot send terminal escape codes that
  hide lines or change the verdict column (section 3.1).
- **Strict UTF-8 body.** The body is decoded with strict UTF-8 before JSON
  parsing, so UTF-16 and UTF-32 bodies get `400` (section 3.3).
- **No commands or files in the server.** The API path never imports
  `gitdiff` and the core does no I/O.
- **Fixed `git` command.** A constant argument list, no shell, safety flags
  that stop user git settings from starting other programs, standard error
  discarded, and a byte cap and timeout that both hold (section 3.2).
- **No hidden surface.** `/docs`, `/redoc` and `/openapi.json` are off.
- **No TLS.** For use across a network, run behind an HTTPS proxy, which
  should also set read timeouts.

### 5.7 Performance limits

| Limit | Value | Enforced by |
| --- | --- | --- |
| Request body | 5,242,880 bytes | `middleware` |
| Summary | 20,000 characters | `models` |
| Each evidence field | 2,000,000 characters | `models` |
| CLI file read | 8,000,000 bytes per file before decoding | `cli` |
| `git` output | 8,000,000 bytes, 30 seconds | `gitdiff` |
| Claims per receipt | 200 | `receipt` |
| Output text | `text`, `reason` 1,000 characters; `subject`, `evidence` 500 | `receipt`, `claims` |

How the work stays bounded:

- Every reader makes one pass over its input, one line or sentence at a time,
  with simple patterns that run in linear time.
- Claims are checked by dictionary lookups. The shell log is grouped by first
  word and deduplicated, so a `command_run` check compares only segments that
  could match.
- The check runs in FastAPI's worker thread pool, so `/health` stays
  responsive while a large check runs.
- A performance test sends the largest allowed input (20,000-character summary
  of trigger words, 2,000,000 characters in each evidence field) and requires
  under 2 seconds on a typical developer laptop. There is no time-limit error
  in version 1.

---

## 6. Open questions

1. **Malformed HTTP before the gate.** uvicorn rejects some broken requests
   (for example a bad `Content-Length`) with its own plain-text `400` before
   any app code runs. Is that acceptable, given the spec says every error uses
   the one JSON shape?
2. **Concurrent large requests.** Version 1 sets no limit on how many checks
   run at once beyond the thread pool size (40 threads by default). Should
   there be a smaller cap to bound memory?
3. **First field that failed.** When several fields break rules, the message
   follows Pydantic's error order (declared fields first, extra fields last).
   Is that the intended meaning of "the first field that failed"?
4. **Version when not installed.** `__version__` comes from the installed
   package metadata. What should `/health` report when the code runs from a
   source tree without being installed?
5. **Logging.** The specs do not ask for a per-receipt log line. Is one
   `INFO` line with the receipt id and counts (no input text) wanted, and
   should it be possible to turn it off?
