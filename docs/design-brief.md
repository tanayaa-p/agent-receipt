# Agent Receipts: design brief for version 1

This brief is the planning input for the specs. There is no code yet. Every spec
describes this planned first version. Keep it simple: it must work today, with
clean and secure code, not cover every future need.

## The problem

A coding agent (Claude Code, Codex, Cursor, Aider and others) ends a task with a
summary such as "Added input validation to src/api.py, all 42 tests pass, and I
removed the unused helper in utils.py." People trust this summary. It is often
wrong: tests were never run, a file was not touched, a test was skipped. Existing
tools scan the code, but nothing checks what the agent said.

## What version 1 does

Given the agent's final summary plus evidence, it splits the summary into
checkable claims, checks each claim against the evidence, and returns a receipt
that marks each claim as one of:

- verified: the evidence supports the claim
- false: the evidence contradicts the claim
- unproven: the evidence needed to decide is missing, or the claim is a kind the
  tool cannot check

Evidence inputs (all plain text, all optional except the summary):

- diff: a unified diff (the output of `git diff`)
- test_output: the raw output of the test run (pytest, jest/vitest, go test,
  cargo test are recognised)
- shell_log: the commands the agent ran, one per line, optionally with their
  exit codes

## Claim kinds version 1 recognises

Claim extraction is rule based (regular expressions over sentences). No LLM and
no API key are needed. Each recognised claim has a kind:

| Kind | Example sentence | Checked against |
| --- | --- | --- |
| tests_pass | "all tests pass", "42 tests passed" | test_output (count and failures) |
| file_changed | "updated src/api.py", "modified utils.py" | diff |
| file_added | "added/created tests/test_api.py" | diff (new file) |
| file_deleted | "removed/deleted old.py" | diff (deleted file) |
| command_run | "ran `npm run lint`", "I ran pytest" | shell_log |
| no_changes_to | "did not touch config.yaml" | diff |

Sentences that match no rule are not claims and are left out of the receipt
(they are counted as `ignored_sentences`).

## Shape of the product

One small Python package, `agent_receipts`, with two ways in that share one core:

1. A command line tool: `agent-receipts check --summary FILE [--diff FILE | --git]
   [--tests FILE] [--log FILE] [--json]`. `--git` runs `git diff HEAD` in the
   current folder. Exit code 0 when no claim is false, 1 when any claim is false,
   2 on bad input. This makes it usable in CI and in agent hooks.
2. A small local HTTP API, started with `agent-receipts serve [--host] [--port]`,
   for editors, dashboards and agent hooks in other languages. It is stateless:
   no database, nothing is stored.

## HTTP API (planned)

- `GET /health` returns `{"status": "ok", "version": "..."}`.
- `GET /v1/claim-kinds` lists the claim kinds above with a description.
- `POST /v1/receipts` takes `{summary, diff?, test_output?, shell_log?}` and
  returns a receipt: `{id, created_at, verdict_counts {verified, false,
  unproven}, overall ("pass" if no claim is false, else "fail"), claims: [{index,
  kind, text, subject, verdict, reason, evidence}], ignored_sentences}`.
  Nothing is stored; `id` is a random identifier for logging.

Rules:

- `summary` is required, 1 to 20,000 characters.
- `diff`, `test_output`, `shell_log` are optional, each at most 2,000,000
  characters. The whole request body is capped at 5 MB (413 when larger).
- Unknown fields are rejected (422).
- Errors use one shape: `{"error": {"code": "...", "message": "..."}}`.
- By default the server binds to 127.0.0.1 only. If the environment variable
  `AGENT_RECEIPTS_TOKEN` is set, every `/v1/*` request must send
  `Authorization: Bearer <token>` (401 otherwise); `/health` stays open. The
  server refuses to bind to a non-loopback host unless a token is set.
- The server never runs commands or reads files named in the input. Only the
  CLI `--git` flag runs `git diff`, with a fixed argument list and fixed safety
  flags (no shell); the API spec gives the exact command.

## Technology

- Python 3.11 or later.
- FastAPI and Pydantic v2 for the HTTP API (request validation comes from
  Pydantic models with `extra="forbid"`), uvicorn to serve. The CLI uses
  argparse from the standard library.
- No database, no queue, no LLM. pytest for tests.
