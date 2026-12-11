# Agent Receipts: architecture specification gaps and opportunities

Reviewed file: `docs/agent_receipts.archspecs.md`
Checked against: `docs/agent_receipts.apispecs.md`, `docs/agent_receipts.typespec.tsp`, `docs/agent_receipts.funcspecs.md` and `docs/design-brief.md`
Scope: whether the planned architecture covers what the specs need, whether its diagrams and component descriptions are accurate, and whether it is more complex than the specs require. Nothing here asks for a change to the specified behaviour.

## How to read this document

- Each item says what the gap is, why it matters, what to do, its priority and its disposition.
- Disposition follows one rule: High and Medium are `Address`. Low is `Defer`.
- Items are numbered in priority order, High first.
- "Design-to-spec fit" marks items where the architecture is more complex than the specs need.

## Checks that came up clean

- The module list (nine modules) matches the module table, the component sections and the block diagram.
- Every component in the block diagram exists in section 3. The collaborator lists in the block diagram match the "depends on" and "depended on by" lists in section 3, and the import rules in 5.4 have no cycle.
- Every public method has a sequence diagram: `GET /health`, `GET /v1/claim-kinds`, `POST /v1/receipts` and the CLI `check`.
- The check order in the gate (host, route and method, token, body size) matches API spec section 4.7 for everything except the content type step (item 2).
- The 200-claim limit is checked after extraction and before any claim is checked, as the API spec requires.
- The `false` count alias, the receipt `id` and `created_at` formats, the limits table (5.7) and the configuration table (5.3) match the API spec.
- Mermaid syntax: all five diagrams have balanced `alt`, `opt`, `loop` and `end` blocks, no semicolons or `#` in message text, and the block diagram nodes use quoted labels with `<br/>` and no raw newlines. No mermaid renderer is installed here, so this was checked by reading and by a script, not by rendering.
- Participants: no datastore, queue or service appears that does not exist. `uvicorn` and the `git` process are real and are reached.

---

## Gaps and opportunities

### 1. 500 responses skip the gate, so they lose `Cache-Control: no-store`, and the diagrams show the wrong path

- **Description:** Section 5.5 says Starlette puts its own server-error middleware outside `RequestGate`, and that the catch-all `500` handler lives there. A catch-all `Exception` handler is run by that outer middleware, which sends the response with the original ASGI `send`, not the gate's wrapped `send`. So a `500` on a `/v1/*` path does not get `Cache-Control: no-store`. The API spec (4.5) requires it on every `/v1/*` response. Sequence diagrams 4.1, 4.2 and 4.3 show `A-->>G: 500 internal_error` and then `G-->>U: response with Cache-Control no-store`. That path cannot happen as designed. Section 3.4 and 5.1 also say the gate adds the header to "success or error".
- **Why it matters:** The design does not meet a spec rule for one error code, and three diagrams describe a flow that does not exist. A test written from the diagrams would fail.
- **Recommended action:** Make the gate catch unexpected exceptions around the inner app call, log them, and send the `500` itself through its own wrapped `send`. Then the catch-all `Exception` handler is not needed (see item 14). Redraw the "Unexpected fault" branch in 4.1, 4.2 and 4.3 to show the gate sending it. If the owner prefers to keep the catch-all handler, instead state that `500` responses are given the header by the handler itself and fix the diagrams.
- **Priority:** High
- **Disposition:** Done

### 2. Content type is checked before the streamed body size, which reverses the spec order for chunked bodies

- **Description:** API spec 4.7 fixes the order: body size, then content type, then JSON parsing. The architecture checks the content type first, inside the body dependency (3.3 and diagram 4.3, where the `415` branch comes before the streamed `413` branch), and only then reads the body. For a request with a wrong content type and a chunked body over 5,242,880 bytes (no `Content-Length`), the spec gives `413` and the architecture gives `415`. Section 3.4 also says "the body is always read before any response starts", which is not true when `415` is sent first.
- **Why it matters:** The status code differs from the spec for that input. Clients and tests that rely on the fixed order will see different results.
- **Recommended action:** Have the dependency read the whole body (the gate counts the bytes) before it checks the content type. Update diagram 4.3 and the sentence in 3.4.
- **Priority:** Medium
- **Disposition:** Done

### 3. Token compare can raise on non-ASCII input and turn a `401` into a `500`

- **Description:** Section 3.4 says the token is compared with `hmac.compare_digest`, but not what types are compared. `hmac.compare_digest` raises `TypeError` for `str` values that hold non-ASCII characters. ASGI header values are bytes, and a client can send any byte value. The token from the environment can also be non-ASCII.
- **Why it matters:** Anyone who can reach the server can send a bad `Authorization` header and trigger a `500` with a logged stack trace, instead of the `401` the spec requires. It also fills the error log with traces.
- **Recommended action:** State that the gate compares bytes: the token is encoded once as UTF-8 at start, the header value is taken as raw bytes, and `compare_digest` gets two `bytes` values. Add a test with a non-ASCII header.
- **Priority:** Medium
- **Disposition:** Done

### 4. The CLI text table prints agent-controlled text to the terminal with no control character handling

- **Description:** The text table (3.1) prints `subject` and `reason` for each claim. The summary is written by an agent, and API spec 4.4 allows control characters such as ESC in all fields. A path or command in the summary can hold terminal escape codes, and `reason` repeats the subject. The architecture does not say the table strips or escapes them. JSON output is safe because JSON escapes control characters.
- **Why it matters:** The tool's purpose is to distrust the agent's text. Printing it raw to a terminal lets a false summary change what the user sees (hide lines, change the title, overwrite the verdict column). This is a secure-code gap in the one module that prints it.
- **Recommended action:** State in 3.1 that the table replaces every control character (including ESC and newline) in printed text with a visible placeholder. Add it to 5.6 and add a test.
- **Priority:** Medium
- **Disposition:** Done

### 5. `gitdiff` says it uses `subprocess.run` and also says it caps output while reading in chunks; these do not fit together

- **Description:** Section 3.2 says to run the command with `subprocess.run`, and also says output is read from the pipe in chunks so the 8,000,000-byte cap holds. `subprocess.run` with captured output reads everything into memory before any cap can be checked, and it cannot stop early on size. A chunked read needs `Popen`, a loop that kills the process when the cap is passed, and a way to keep the 30 second limit across the loop (a blocking read can wait past it). The section also says nothing about standard error: if it is a pipe that nobody reads, `git` can block on a full pipe until the timeout, and if it is captured it is another unbounded buffer.
- **Why it matters:** As written, the byte cap and the timeout, which are the two protections on the one place a process starts, cannot both be met. A large repository change could use a lot of memory or hang until the timeout.
- **Recommended action:** Describe one working method in 3.2: `Popen` with standard error discarded (or capped), a read loop with a total deadline, kill and wait on overflow or timeout, and decode only after the loop. Name the failure types it maps to `GitDiffError`.
- **Priority:** Medium
- **Disposition:** Done

### 6. The safe message table has no stated fallback for error types it does not list

- **Description:** Section 3.5 says safe messages come "from a small table keyed by Pydantic error type" and gives three examples. It does not say what happens for a type not in the table, for example a missing `summary`, a wrong type, `string_too_short` or an unexpected type from a future Pydantic release. The API spec needs a message for each (`summary: must be at least 1 character` is its own example).
- **Why it matters:** A missing key either raises inside the error path (turning a client error into a `500`) or, if the code falls back to Pydantic's text, echoes input. Both break the spec rule that messages never include input.
- **Recommended action:** List the full set of error types and their fixed messages in 3.5, and define one fixed fallback (for example `<field>: is not valid` or `invalid request`) that never uses Pydantic text. Add a test that feeds each error type.
- **Priority:** Medium
- **Disposition:** Done

### 7. Logging a `500` stack trace can write input text to the log, against the logging rule

- **Description:** Section 5.2 says the log never holds the summary or evidence, but a `500` logs the full stack trace at `ERROR`. The trace includes the exception text. A Pydantic error raised while building the response model, or any exception that quotes its input, can include summary or evidence text. Also, when the catch-all handler sits in Starlette's server-error middleware, that middleware re-raises after sending the response, so uvicorn logs the same fault a second time with its own trace.
- **Why it matters:** The spec promises that no input text reaches the log. Input here comes from an untrusted agent and can hold secrets from the repository (diffs, test output).
- **Recommended action:** In 5.2, log the exception type, the receipt id (if any) and the stack frames without the exception message, or log the message only for exception types known to be safe. State that each fault is logged once (the gate handler in item 1 solves the double log).
- **Priority:** Medium
- **Disposition:** Done

### 8. The JSON decode step is not specified, and `json.loads` on bytes accepts UTF-16 and UTF-32

- **Description:** Section 3.3 says the dependency "parses JSON (400 when not UTF-8, not JSON or not an object)" but not how. If the code passes the raw bytes to `json.loads`, Python detects UTF-16 and UTF-32 bodies and accepts them. The API spec says the body must be UTF-8 and anything else gives `400`.
- **Why it matters:** A non-UTF-8 body would be accepted with `200` where the spec requires `400`, and the check would be missed by tests that only send invalid UTF-8 bytes.
- **Recommended action:** State that the dependency decodes the bytes with strict UTF-8 first (error gives `400 invalid_json`) and then calls `json.loads` on the string. Add a test with a UTF-16 body.
- **Priority:** Medium
- **Disposition:** Done

### 9. Parsing and validating a 5 MB body runs on the event loop

- **Description:** Section 1.4 (decision 6) and 3.3 put reading, JSON parsing and `validate_request` in an `async` dependency, so they run on the event loop. The API spec (6.8) and 5.7 say the check runs off the event loop so `/health` stays responsive. Only `build_receipt` runs in the thread pool. Parsing 5 MB of JSON, the NUL and surrogate checks over up to 6,000,000 characters, and the length checks are fast C code, but they still block every other request while they run, and many large requests at once stack up.
- **Why it matters:** The claim in 5.7 that `/health` stays responsive during a large check is only partly true. The effect is small for one request and larger under concurrent large requests.
- **Recommended action:** Either move the parse and validate step into the worker thread (an `async` dependency that reads the bytes, then `run_in_threadpool` for decode, parse and validate) or reword 5.7 to say only the claim checking is off the loop and the parse cost is accepted for version 1.
- **Priority:** Low
- **Disposition:** Defer

### 10. The block diagram hides dependency direction and the outside programs

- **Description:** The block diagram uses undirected lines (`---`), but section 5.4 relies on a strict one-way import direction. A reader cannot see from the diagram that `cli` imports `api` and not the reverse, or that `models` imports nothing. The diagram also leaves out `uvicorn`, FastAPI and `git`, while the sequence diagrams show `uvicorn` and `git`. The node labels also repeat the full CRC text, which makes them very long and hard to read.
- **Why it matters:** The diagram is the first thing a reviewer reads, and it does not show the rule that keeps the core free of I/O.
- **Recommended action:** Use arrows from importer to imported module. Add the outside programs as one small group of nodes (or state in the diagram note that they are left out on purpose). Keep labels to the module name and a short purpose, since the CRC detail is in section 3.
- **Priority:** Low
- **Disposition:** Defer

### 11. Some error and request paths are in no sequence diagram

- **Description:** (a) The `404 not_found` path and the `HEAD` method are not shown in 4.1, 4.2 or 4.3, though the gate handles them (5.5). (b) Diagram 4.4 has no branch for the "unexpected error caught at the top, generic message, exit 2" rule in 3.1, though the HTTP diagrams show their `500`. (c) `agent-receipts serve` start up has no diagram, so the host refusal (exit 2), the token read, the `create_app` wiring and the `uvicorn.run` call are only in text (3.1 and 5.4). (d) Diagram 4.3 shows `check_claim(claim, facts)` while 3.9 requires a `diff_from_git` argument, and 4.3 omits the final `401` header that 4.2 shows.
- **Why it matters:** The task needs every error flow shown where it is handled. These are small, but they are the cases most likely to be left out of the code and tests.
- **Recommended action:** Add a short `serve` start up diagram, a generic-error branch to 4.4, a `404` branch to the gate alt blocks, and fix the `check_claim` call in 4.3.
- **Priority:** Low
- **Disposition:** Defer

### 12. It is not clear whether the body cap applies to the two `GET` routes

- **Description:** Section 3.4 and 5.5 say the gate runs the body cap "for each HTTP request", but diagrams 4.1 and 4.2 show no `413`, and the API spec lists no `413` for the `GET` endpoints.
- **Why it matters:** A `GET` with a large `Content-Length` would get `413` by the text and a normal answer by the diagrams. Implementers will pick one at random.
- **Recommended action:** State that the body cap applies to `POST /v1/receipts` only (the only route that reads a body), or state that it applies to all and show it in 4.1 and 4.2.
- **Priority:** Low
- **Disposition:** Defer

### 13. `ServerSettings.port` is never used (design-to-spec fit)

- **Description:** `ServerSettings` holds `host`, `port` and `token` (3.3). The app and the gate use `host` (for the host check) and `token`. The port is passed to `uvicorn.run` directly and nothing in `api` or `middleware` reads it.
- **Why it matters:** An unused field is extra surface and invites code that reads it later. The owner wants the simplest design that works.
- **Recommended action:** Drop `port` from `ServerSettings`, or state which module uses it.
- **Priority:** Low
- **Disposition:** Defer

### 14. The unreachable "safety net" error handlers add code that tests cannot reach (design-to-spec fit)

- **Description:** Section 5.1 registers handlers for `HTTPException` and `RequestValidationError` "in case the framework ever raises them", and says they "should not fire in normal use". The gate answers `404` and `405` before the router sees the request, and the route has no FastAPI-validated parameters. With the gate-level `500` handling from item 1, the architecture has six error paths (gate responses, `ApiError`, `InputError`, catch-all, `HTTPException`, `RequestValidationError`) for three routes.
- **Why it matters:** Code that cannot be reached cannot be tested and is easy to get wrong. It is more than the specs need.
- **Recommended action:** Remove the two safety-net handlers, or keep one handler that maps any other `HTTPException` to the error shape and cover it with a single test that forces it. Note the decision in 5.1.
- **Priority:** Low
- **Disposition:** Defer

### 15. `cli` imports `api` and its web stack at start up, even for `check` (opportunity)

- **Description:** Section 5.4 has `cli` import `api` and `gitdiff`. If `cli` does this at the top of the file, every `agent-receipts check` run (often a CI step or an agent hook) also imports FastAPI, Starlette, Pydantic and uvicorn, which adds start up time. Importing `api` only inside `serve` would avoid this for `check`, apart from Pydantic, which `models` needs anyway.
- **Why it matters:** Hooks run on every agent task, so start up time is paid often. It is also a simple, low-risk change.
- **Recommended action:** State in 3.1 that `cli` imports `api` and `uvicorn` inside the `serve` branch only, and `gitdiff` inside the `--git` branch.
- **Priority:** Low
- **Disposition:** Defer

### 16. "The API package path never imports `gitdiff`" is not enforced and is partly misleading

- **Description:** Sections 1.4 (decision 4) and 5.6 present this as a security property. But `cli` imports both `api` and `gitdiff`, and `serve` runs in the same process as `cli`, so `gitdiff` is loaded in the server process. Nothing stops a route from calling it, and nothing checks that the core does no I/O.
- **Why it matters:** The promise that the server never runs a command rests on a convention. A later change could break it unnoticed.
- **Recommended action:** Reword the claim to "no module reachable from a route calls `gitdiff`", and add an import-boundary test (for example a test that parses the imports of `receipt`, `claims`, `evidence`, `checks` and `api` and fails on `subprocess`, `os` or `gitdiff`). Lazy imports (item 15) also help.
- **Priority:** Low
- **Disposition:** Defer

### 17. Non-HTTP ASGI traffic is passed straight through, including WebSocket

- **Description:** Section 3.4 says non-HTTP traffic (the ASGI `lifespan` events) passes through. A WebSocket scope is also not HTTP. If uvicorn is installed with a WebSocket library, a WebSocket upgrade request reaches the gate and skips the host check and the token check. The router has no WebSocket routes, so it closes the connection, and nothing leaks today.
- **Why it matters:** Skipping the gate by scope type is an easy hole to open later, and the DNS rebinding protection is meant to cover every request.
- **Recommended action:** Pass through only the `lifespan` scope. For a `websocket` scope, close the connection at once without calling the app. Add a one line note to 3.4 and 5.5.
- **Priority:** Low
- **Disposition:** Defer

### 18. The `Host` name rules for IPv6 and the `--host` value are not described

- **Description:** Section 3.4 says to use "the name part of the `Host` header, without the port". For `[::1]:8000` a split on `:` gives the wrong name. The allowed list uses the bracket form `[::1]`, but `--host` is given as `::1` (no brackets) on the command line, so the `--host` value must be normalised before it is compared.
- **Why it matters:** A naive implementation either blocks the valid IPv6 loopback host or lets a crafted `Host` through.
- **Recommended action:** Add to 3.4: parse the header by taking the bracketed part as one name, otherwise split at the last `:` followed by digits; lower-case; and add brackets to an IPv6 `--host` value before building the allowed set. Add tests for `[::1]:8000` and `--host ::1`.
- **Priority:** Low
- **Disposition:** Defer

### 19. `__version__` read at import can break the whole program when the package is not installed

- **Description:** Section 1.2 says `__init__.py` reads `__version__` from package metadata. If that runs at import time and the package is not installed (a source checkout), `importlib.metadata` raises `PackageNotFoundError` when the package is imported, which breaks `check` as well, not only `/health`. Open question 4 only asks about `/health`.
- **Why it matters:** The CLI could fail to start for a reason unrelated to its input.
- **Recommended action:** Say that a missing metadata entry gives a fixed fallback string, and that the import never raises. Close open question 4 with that answer.
- **Priority:** Low
- **Disposition:** Defer

### 20. Exit code for a failed `serve` start (for example port in use) is not defined and conflicts with 5.1

- **Description:** Section 5.1 says every CLI failure maps to exit code `2`. But when the port is busy, `uvicorn.run` logs the error and calls `sys.exit(1)`, and `main(argv) -> int` does not catch `SystemExit`. Exit code `1` means "a claim is false" for `check`. The API spec does not say what `serve` returns for this, and the spec itself notes port 8000 is often taken (open question 5).
- **Why it matters:** The same code means two different things, and the stated rule "every failure is 2" is not true for `serve`.
- **Recommended action:** Catch `SystemExit` and `OSError` around `uvicorn.run` and return `2` with one message on standard error, or narrow the sentence in 5.1 to `check` only.
- **Priority:** Low
- **Disposition:** Defer

### 21. Some helper types are not in any component description

- **Description:** `ApiError(status, code, message)` is used in 3.3 and 5.1 but is not listed in the responsibilities of `api` or `models`. The `InputError` handler is not listed among the exception handlers in 3.3. The private `BodyTooLarge` is in 3.4. `ClaimResult`, `FoundClaim`, `Extraction`, `DiffFacts`, `TestFacts` and `ShellFacts` appear in the CRC text but not in the block diagram labels.
- **Why it matters:** The CRC and block diagram are meant to be the full list of what each component owns. Small gaps hide where a type lives (an `ApiError` in `api` or in `models`).
- **Recommended action:** Add `ApiError` and the handler list to 3.3 (or put `ApiError` in `models` next to `InputError`), and list the data types in each module's responsibilities.
- **Priority:** Low
- **Disposition:** Defer

### 22. Open question 5 asks about a logging choice that 5.2 has already made

- **Description:** Section 5.2 specifies a per-receipt `INFO` line. Open question 5 then asks whether one is wanted and whether it can be turned off. A way to turn it off would be a setting, but 5.3 says there are no other settings.
- **Why it matters:** The document answers and asks the same thing, and the answer to the open question changes the configuration table.
- **Recommended action:** Keep the log line, mark it as a decision (not a question), and say it is controlled only by uvicorn's log level. Remove the question or state what in 5.3 would change.
- **Priority:** Low
- **Disposition:** Defer

### 23. Required packages and Python versions are not listed

- **Description:** The architecture names FastAPI, Pydantic v2, uvicorn, Starlette and pytest, and Python 3.11+, but gives no list of runtime and test dependencies or their minimum versions. `pyproject.toml` is described only for its command mapping. It also does not say whether uvicorn is installed with extras (which would add a WebSocket library, see item 17) or what the HTTP test client needs.
- **Why it matters:** The first code change has to decide this, and the choices affect security (extras) and start up size.
- **Recommended action:** Add a short dependency table to 1.2 or 5.3: runtime packages with minimum versions, the test packages, and a statement that plain `uvicorn` (no extras) is used.
- **Priority:** Low
- **Disposition:** Defer

### 24. The CLI byte cap is the same for the summary file as for evidence files

- **Description:** Section 3.1 reads every file with a cap of 8,000,000 bytes. A summary is at most 20,000 characters, which is at most 80,000 bytes. A summary file of 8 MB is read into memory and then rejected by `models`.
- **Why it matters:** It is harmless but wasteful, and the cap is easy to set per file.
- **Recommended action:** Use 80,000 bytes for `--summary` and 8,000,000 for the evidence files.
- **Priority:** Low
- **Disposition:** Defer

### 25. With `--git`, the check runs `git` (up to 30 seconds) before the summary is checked

- **Description:** In diagram 4.4 and 3.1 the order is: read files, run `git`, then `validate_request` on all four fields together. A bad or empty summary file is only found after `git` has run.
- **Why it matters:** A hook with a broken summary waits for `git` for nothing. The cost is small unless the repository is large.
- **Recommended action:** Check the summary on its own right after it is read (the same model rule), and run `git` only after it passes. Keep one rule set in `models`.
- **Priority:** Low
- **Disposition:** Defer

---

## Questions for the owner

1. Should the gate itself send the `500` (item 1), or do you want to keep the framework catch-all handler and add the header there?
2. For a chunked body over 5 MB with a wrong content type, do you want `413` (the API spec order) or `415`? The API spec says `413`; this review assumes that stands.
3. Is it fine for the CLI text table to replace control characters with a placeholder (item 4)?
4. Should a busy port on `serve` exit with code `2` (item 20)?

---

## Summary table

| # | Item | Priority | Disposition |
| --- | --- | --- | --- |
| 1 | 500 responses skip the gate: no `Cache-Control`, wrong diagrams | High | Done |
| 2 | Content type checked before streamed body size | Medium | Done |
| 3 | Token compare can raise on non-ASCII input | Medium | Done |
| 4 | CLI text table prints raw control characters | Medium | Done |
| 5 | `gitdiff` run, cap, timeout and standard error do not fit together | Medium | Done |
| 6 | No fallback for unlisted Pydantic error types | Medium | Done |
| 7 | `500` stack trace logging can write input text | Medium | Done |
| 8 | JSON decode step not specified (UTF-16 accepted) | Medium | Done |
| 9 | Parse and validate of 5 MB body runs on the event loop | Low | Defer |
| 10 | Block diagram hides direction and outside programs | Low | Defer |
| 11 | Some error and request paths are in no diagram | Low | Defer |
| 12 | Body cap on `GET` routes unclear | Low | Defer |
| 13 | `ServerSettings.port` unused (design-to-spec fit) | Low | Defer |
| 14 | Unreachable safety-net handlers (design-to-spec fit) | Low | Defer |
| 15 | `cli` imports the web stack even for `check` | Low | Defer |
| 16 | "API never imports `gitdiff`" not enforced | Low | Defer |
| 17 | WebSocket scope passes through the gate | Low | Defer |
| 18 | `Host` parsing for IPv6 and `--host` not described | Low | Defer |
| 19 | `__version__` import can break the program | Low | Defer |
| 20 | Exit code for failed `serve` start undefined | Low | Defer |
| 21 | Helper types missing from component descriptions | Low | Defer |
| 22 | Open question 5 already decided in 5.2 | Low | Defer |
| 23 | Dependencies and versions not listed | Low | Defer |
| 24 | Same CLI byte cap for summary and evidence files | Low | Defer |
| 25 | `git` runs before the summary is checked | Low | Defer |

Counts: 25 items. High 1, Medium 7, Low 17.
